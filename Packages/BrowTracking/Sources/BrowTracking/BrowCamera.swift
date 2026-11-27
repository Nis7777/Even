import ARKit
import AVFoundation
import CoreImage
import UIKit
import simd
import ImageIO

public enum BrowSide: Int { case left, right }
public enum TrackingState: Equatable {
    case idle, permissionDenied, unsupported, lookingForFace, holdStill, turnSlowly, locked, obscured, interrupted, failed(String)
}
public struct TrackingResult {
    public let state: TrackingState
    public let progress: Float
    public let visibleSides: [BrowSide]
    public let measurements: BrowMeasurements?
    public let shape: BrowShape?
    public let residualPixels: [Float?]
    public internal(set) var guidance: String?
    /// Debug text: camera orientation decision and whether the face geometry agrees with it.
    public internal(set) var diagnostics: String? = nil
}

private struct Packet {
    let image: CGImage
    let rings: [[V2]]
    let strays: [V2]
    let result: TrackingResult
    let mesh: FaceFrame?
    let baseline: BrowShape?
    var trueView = true
    /// Sharpest calibration frame of this fit (present once locked).
    var sharpest: (image: CGImage, mesh: FaceFrame)? = nil
    /// Automatically detected outline used for registration and live confirmation (differs from
    /// `baseline` once the wearer has corrected the outline).
    var reference: BrowShape? = nil
}

/// Main-thread API. Mount one instance in a UIViewRepresentable. AR and Vision run on the serial worker.
public final class BrowCamera: UIView, ARSessionDelegate {
    public var onUpdate: ((TrackingResult) -> Void)?
    /// Called on the main thread when the frozen editing frame is replaced (e.g. by the full-resolution
    /// still), so overlays can re-read `handlePositions(side:)`.
    public var onFrozenFrameChanged: (() -> Void)?
    /// Longest side of the full-resolution still kept for editing and export (memory and draw cost).
    public var stillMaxDimension: CGFloat = 3000
    /// A steady full-resolution still taken before editing, used by the next `beginEditing`.
    private var pendingStill: (image: CGImage, mesh: FaceFrame, trueView: Bool)?
    public var activeSide: BrowSide? { didSet { setNeedsDisplay() } }
    public var zoom: CGFloat = 1 { didSet { setNeedsDisplay() } }
    public var fillColor: UIColor? { didSet { setNeedsDisplay() } }
    public func enableStrayFinder(_ enabled: Bool) { worker.async { self.showStrays = enabled } }
    private let session = ARSession()
    private let worker = DispatchQueue(label: "brow.camera.processing", qos: .userInitiated)
    private let callbacks = DispatchQueue(label:"brow.camera.frames")
    private let slot = DispatchSemaphore(value:1)
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private var packet: Packet?
    private var running = false
    private var generation = 0
    private var showStrays = false
    private var tracking = Tracker()
    private var lastProcessed = -Double.infinity
    private var observing = false
    private var editing = false
    private var designBase: BrowShape?
    private let deliveryLock = NSLock()
    private var pending: (Packet?,TrackingState)?
    private var deliveryScheduled = false
    /// Whether the oriented camera image is a camera's-eye (unmirrored) view. Taken from ARKit's own
    /// portrait display transform (a reflection there means the buffer still needs mirroring), so the
    /// display mirrors only when needed and selfie mirroring is applied exactly once on every device.
    private var imageIsTrueView = true

    public func start() {
        precondition(Thread.isMainThread)
        stop()
        guard ARFaceTrackingConfiguration.isSupported,
              AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front) != nil else { publish(.unsupported); return }
        let token = generation
        AVCaptureDevice.requestAccess(for: .video) { allowed in DispatchQueue.main.async {
            guard self.generation == token else { return }
            guard allowed else { self.publish(.permissionDenied); return }
            self.running = true
            self.session.delegateQueue = self.callbacks
            self.session.delegate = self
            let config = ARFaceTrackingConfiguration()
            config.maximumNumberOfTrackedFaces = 1
            // The format Apple recommends for high-resolution still capture (also sharper live video).
            if let format = ARFaceTrackingConfiguration.recommendedVideoFormatForHighResolutionFrameCapturing {
                config.videoFormat = format
            }
            self.session.run(config, options: [.resetTracking,.removeExistingAnchors])
            self.publish(.lookingForFace)
        } }
        if !observing {
            observing = true
            NotificationCenter.default.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        }
    }
    @objc private func background() { stop() }
    public func stop() {
        generation += 1; running = false
        session.pause(); session.delegate = nil
        callbacks.sync {}
        worker.sync { tracking = Tracker(); lastProcessed = -.infinity }
        deliveryLock.lock(); pending = nil; deliveryLock.unlock()
        editing = false; designBase = nil; packet = nil; pendingStill = nil; setNeedsDisplay()
    }
    deinit { session.pause(); NotificationCenter.default.removeObserver(self) }
    public func recalibrate() { worker.async { self.tracking.reset() } }
    /// Freeze the display for editing. Uses, in order: a steady full-resolution still taken with
    /// `captureStill`, the sharpest calibration frame (`sharpest`), or the current frame. With `upgrade`,
    /// a video frame is replaced by a full-resolution still if the face has not moved meanwhile.
    public func beginEditing(sharpest: Bool = false, upgrade: Bool = true) -> Bool {
        guard var p = packet, p.result.state == .locked, let shape = p.result.shape else { return false }
        func project(_ mesh: FaceFrame) -> [[V2]]? {
            let rings = shape.sides.map { side in side.compactMap { $0.point(mesh.vertices).map(mesh.project) } }
            return rings.allSatisfy({ $0.count == Observe.samples*2 }) ? rings : nil
        }
        if let still = pendingStill, still.mesh.anchorID == p.mesh?.anchorID, still.trueView == p.trueView,
           let rings = project(still.mesh) {
            pendingStill = nil
            packet = Packet(image:still.image,rings:rings,strays:[],result:p.result,mesh:still.mesh,baseline:p.baseline,
                            trueView:p.trueView,sharpest:p.sharpest,reference:p.reference)
            setNeedsDisplay()
            editing = true
            return true
        }
        if sharpest, let best = p.sharpest, best.mesh.anchorID == p.mesh?.anchorID, let rings = project(best.mesh) {
            p = Packet(image:best.image,rings:rings,strays:[],result:p.result,mesh:best.mesh,baseline:p.baseline,
                       trueView:p.trueView,sharpest:p.sharpest,reference:p.reference)
            packet = p
            setNeedsDisplay()
        }
        editing = true
        if upgrade { upgradeFrozenFrame() }
        return true
    }

    /// Take a full-resolution still now, while the wearer is still facing the phone. Calls back on the
    /// main thread with true only if the face stayed steady from the request until the still arrived,
    /// so the still is sharp and its outline exact; the next `beginEditing` then uses it.
    public func captureStill(completion: @escaping (Bool) -> Void) {
        guard let start = packet?.mesh, packet?.result.state == .locked else { completion(false); return }
        pendingStill = nil
        session.captureHighResolutionFrame { [weak self] frame, error in
            guard let self else { return }
            guard let frame, error == nil else { DispatchQueue.main.async { completion(false) }; return }
            self.worker.async {
                let still = self.makeStill(frame)
                DispatchQueue.main.async {
                    guard let still, still.mesh.anchorID == start.anchorID,
                          Self.steady(start.view, still.mesh.view),
                          let live = self.packet?.mesh, Self.steady(live.view, still.mesh.view) else { completion(false); return }
                    self.pendingStill = still
                    completion(true)
                }
            }
        }
    }

    /// Face-to-camera pose change small enough (8 mm, ~4°) that a still taken between them is sharp.
    static func steady(_ a: simd_float4x4, _ b: simd_float4x4) -> Bool {
        let d = simd_distance(SIMD3(a.columns.3.x,a.columns.3.y,a.columns.3.z), SIMD3(b.columns.3.x,b.columns.3.y,b.columns.3.z))
        return d < 0.008 && abs(simd_dot(simd_quatf(a).vector, simd_quatf(b).vector)) > 0.9993
    }
    public func endEditing() { editing = false }

    /// Replace the frozen frame with a full-resolution still taken now, projected through that still's
    /// own face mesh so the outline stays exact. Keeps the video frame if the device can't capture one.
    private func upgradeFrozenFrame() {
        guard let anchorID = packet?.mesh?.anchorID else { return }
        session.captureHighResolutionFrame { [weak self] frame, error in
            guard let self, let frame, error == nil else { return }
            self.worker.async {
                guard let still = self.makeStill(frame) else { return }
                DispatchQueue.main.async { self.installStill(still, anchorID: anchorID) }
            }
        }
    }

    private func makeStill(_ frame: ARFrame) -> (image: CGImage, mesh: FaceFrame, trueView: Bool)? {
        guard let anchor = frame.anchors.compactMap({ $0 as? ARFaceAnchor }).first, anchor.isTracked else { return nil }
        let arDisplay = frame.displayTransform(for:.portrait,viewportSize:CGSize(width:320,height:480))
        let clockwise = arDisplay.b > 0
        let trueView = arDisplay.a*arDisplay.d - arDisplay.b*arDisplay.c < 0
        let mesh = FaceFrame(frame,anchor,clockwise:clockwise)
        let oriented = CIImage(cvPixelBuffer: frame.capturedImage).oriented(clockwise ? .right : .left)
        let longest = max(oriented.extent.width, oriented.extent.height)
        guard longest > 0 else { return nil }
        let factor = min(1, stillMaxDimension/longest)
        guard let full = ci.createCGImage(oriented, from: oriented.extent) else { return nil }
        guard factor < 1 else { return (full, mesh, trueView) }
        // Downscale with high-quality interpolation; the mesh projection is scaled to match.
        let w = Int((CGFloat(full.width)*factor).rounded()), h = Int((CGFloat(full.height)*factor).rounded())
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                  space:full.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(full,in:CGRect(x:0,y:0,width:w,height:h))
        guard let scaled = ctx.makeImage() else { return nil }
        return (scaled, mesh.scaled(by: Float(CGFloat(w)/CGFloat(full.width))), trueView)
    }

    private func installStill(_ still: (image: CGImage, mesh: FaceFrame, trueView: Bool), anchorID: UUID) {
        guard editing, let p = packet, let frozen = p.mesh, still.mesh.anchorID == anchorID, still.trueView == p.trueView,
              Self.steady(frozen.view, still.mesh.view), let shape = p.result.shape else { return }
        let rings = shape.sides.map { side in side.compactMap { $0.point(still.mesh.vertices).map(still.mesh.project) } }
        guard rings.allSatisfy({ $0.count == Observe.samples*2 }) else { return }
        packet = Packet(image:still.image,rings:rings,strays:[],result:p.result,mesh:still.mesh,baseline:p.baseline,
                        trueView:p.trueView,sharpest:p.sharpest,reference:p.reference)
        setNeedsDisplay()
        onFrozenFrameChanged?()
    }
    /// Freeze a tracked frame for user-placed start, arch and tail landmarks on each brow.
    public func beginManualPlacement() -> Bool {
        guard packet?.mesh != nil, packet?.result.state == .holdStill else { return false }
        editing = true
        return true
    }
    /// Controls are wearer-left then wearer-right, each in medial/start, arch, lateral/tail order.
    /// Thickness is the full central band width in view points. A turn check still follows.
    @discardableResult public func fitManual(controls: [[CGPoint]], thickness: [CGFloat]) -> Bool {
        guard editing, let p = packet, let mesh = p.mesh, let t = transform(for:p),
              controls.count == 2, thickness.count == 2 else { return false }
        var sides = [[SkinPin]](), measurements = [[Float]]()
        for side in 0..<2 {
            guard controls[side].count == 3, thickness[side].isFinite, thickness[side]>0 else { return false }
            let keys = controls[side].map { pt -> V2 in
                let q = pt.applying(t.inverted()); return V2(Float(q.x),Float(q.y))
            }
            let width = simd_distance(keys[0],keys[2])
            let band = Float(thickness[side]/abs(t.a))
            guard width>12, band>1, band<width*0.45 else { return false }
            var upper = [V2](), lower = [V2]()
            for i in 0..<Observe.samples {
                let f = Float(i)/Float(Observe.samples-1)
                let part = f<0.625 ? 0 : 1
                let u = part == 0 ? f/0.625 : (f-0.625)/0.375
                let c = keys[part]*(1-u)+keys[part+1]*u
                let dy = band*0.5*(0.2+0.8*sin(.pi*f))
                upper.append(c-V2(0,dy)); lower.append(c+V2(0,dy))
            }
            let pins = (upper+lower.reversed()).compactMap(mesh.pin)
            guard pins.count == Observe.samples*2 else { return false }
            sides.append(pins); measurements.append(metrics(pins.compactMap { $0.point(mesh.vertices) }))
        }
        let shape = BrowShape(version:1,sides:sides)
        let values = BrowMeasurements(left:measurements[0],right:measurements[1])
        worker.async { self.tracking.manual(shape,values,identity:mesh.anchorID) }
        editing = false
        return true
    }
    /// Replace the measured baseline with the outline edited on the frozen frame (user-verified
    /// start, arch, tail and edges). Returns the recomputed neutral measurements in mm.
    /// Live confirmation against fresh image observations still follows before removal guidance.
    @discardableResult public func commitEditedBaseline() -> BrowMeasurements? {
        guard editing, let p = packet, let mesh = p.mesh, let shape = p.result.shape, shape.sides.count == 2 else { return nil }
        let values = shape.sides.map { side in metrics(side.compactMap { $0.point(mesh.vertices) }) }
        guard values.allSatisfy({ $0.count == 5 && $0.allSatisfy(\.isFinite) }) else { return nil }
        let measured = BrowMeasurements(left: values[0], right: values[1])
        let reference = p.reference ?? p.baseline
        worker.async { self.tracking.manual(shape, measured, identity: mesh.anchorID, reference: reference) }
        editing = false
        return measured
    }

    /// Make `shape` the measured baseline of the current fit, keeping `reference` for confirmation.
    func adoptBaseline(_ shape: BrowShape, _ measured: BrowMeasurements, identity: UUID, reference: BrowShape?) {
        worker.async { self.tracking.manual(shape, measured, identity: identity, reference: reference) }
    }

    /// True while a frozen frame is shown for editing.
    public var isEditing: Bool { editing }

    public func handlePositions(side: BrowSide) -> [CGPoint] {
        guard let p = packet else { return [] }
        return p.rings[side.rawValue].compactMap(displayPoint)
    }
    /// Stored mesh topology is validated against the current face before rendering.
    public func useShape(_ shape: BrowShape?) { worker.async { self.tracking.target = shape } }
    /// Edit an outline on a frozen snapshot of the currently displayed mesh.
    public func moveHandle(side: BrowSide, index: Int, to point: CGPoint) {
        guard editing, var packet, let mesh = packet.mesh, let transform = transform(for: packet),
              var shape = packet.result.shape, shape.sides[side.rawValue].indices.contains(index) else { return }
        let p = point.applying(transform.inverted())
        let candidate = V2(Float(p.x),Float(p.y))
        let ring = packet.rings[side.rawValue]
        guard let lo = ring.map(\.x).min(), let hi = ring.map(\.x).max(),
              simd_distance(candidate,ring[index]) < (hi-lo)*0.25,
              let pin = mesh.pin(candidate) else { return }
        shape.sides[side.rawValue][index] = pin
        var rings = packet.rings; rings[side.rawValue][index] = candidate
        let r = packet.result
        let updated = TrackingResult(state:r.state,progress:r.progress,visibleSides:r.visibleSides,measurements:r.measurements,shape:shape,residualPixels:r.residualPixels)
        packet = Packet(image:packet.image,rings:rings,strays:[],result:updated,mesh:mesh,baseline:packet.baseline,trueView:packet.trueView,sharpest:packet.sharpest,reference:packet.reference)
        self.packet = packet
        useShape(shape); setNeedsDisplay()
    }
    /// Host addition: upright-pixel → view-point transform of the displayed frame (selfie mirror and zoom
    /// included). Lets the app convert view-space guides into the pixel space of captureFrame() without
    /// duplicating the engine's display math. nil before the first frame or with an empty view.
    /// The pixel space is that of `captureFrame()` (upright, unmirrored).
    public func imageToViewTransform() -> CGAffineTransform? {
        guard let packet, let t = transform(for: packet) else { return nil }
        return captureFlip(width: CGFloat(packet.image.width)).concatenating(t)
    }
    /// Maps capture (unmirrored) pixels to oriented-image pixels; identity when they are the same.
    private func captureFlip(width: CGFloat) -> CGAffineTransform {
        imageIsTrueView ? .identity : CGAffineTransform(a:-1,b:0,c:0,d:1,tx:width,ty:0)
    }
    public func snapshot() -> UIImage? {
        guard packet != nil, bounds.width > 0, bounds.height > 0 else { return nil }
        return UIGraphicsImageRenderer(bounds: bounds).image { _ in draw(bounds) }
    }
    /// Full-resolution, upright, unmirrored image plus contours in the same top-left pixel coordinates.
    public func captureFrame() -> (CGImage,[[CGPoint]])? {
        guard let p = packet, p.result.state == .locked else { return nil }
        let rings = p.rings.map { ring in ring.map { CGPoint(x:CGFloat($0.x),y:CGFloat($0.y)) } }
        guard !imageIsTrueView else { return (p.image,rings) }
        // The camera buffer arrived mirrored: flip once so the capture is a camera's-eye view.
        let w = p.image.width, h = p.image.height
        guard let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                  space:p.image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x:CGFloat(w),y:0); ctx.scaleBy(x:-1,y:1)
        ctx.draw(p.image,in:CGRect(x:0,y:0,width:w,height:h))
        guard let flipped = ctx.makeImage() else { return nil }
        let flip = captureFlip(width:CGFloat(w))
        return (flipped,rings.map { $0.map { $0.applying(flip) } })
    }
    func changeDesign(_ transform: (FaceFrame,BrowShape) -> BrowShape?) {
        guard let mesh = packet?.mesh, let shape = designBase ?? packet?.baseline, let updated = transform(mesh,shape) else { return }
        useShape(updated)
    }
    func adoptMap(_ shape: BrowShape) { designBase = shape; useShape(shape) }
    /// Automatic outline of the current fit, used for registration comparisons.
    func referenceShape() -> BrowShape? { packet?.reference ?? packet?.baseline }
    func lockedFrame() -> (FaceFrame,BrowShape,BrowShape,CGImage)? {
        guard let p = packet, p.result.state == .locked, let mesh = p.mesh, let base = p.baseline,
              let shape = p.result.shape else { return nil }
        return (mesh,base,shape,p.image)
    }
    func displayPoint(_ p: V2) -> CGPoint? {
        guard let packet, let t = transform(for:packet) else { return nil }
        return CGPoint(x:CGFloat(p.x),y:CGFloat(p.y)).applying(t)
    }
    func changeCurrent(_ transform: (FaceFrame,BrowShape) -> BrowShape?) {
        guard let mesh = packet?.mesh, let shape = packet?.result.shape, let updated = transform(mesh,shape) else { return }
        useShape(updated)
    }
    private func publish(_ state: TrackingState) {
        packet = nil; setNeedsDisplay()
        onUpdate?(TrackingResult(state: state, progress: 0, visibleSides: [], measurements: nil, shape: nil,residualPixels: [nil,nil]))
    }
    public func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard slot.wait(timeout:.now()) == .success else { return }
        worker.async {
            defer { self.slot.signal() }
            self.process(frame)
        }
    }
    private func process(_ frame: ARFrame) {
        guard frame.timestamp-lastProcessed >= 1/30.5 else { return }
        lastProcessed = frame.timestamp
        let buffer = frame.capturedImage
        let arDisplay = frame.displayTransform(for:.portrait,viewportSize:CGSize(width:320,height:480))
        let clockwise = arDisplay.b > 0
        let trueView = arDisplay.a*arDisplay.d - arDisplay.b*arDisplay.c < 0
        let orientation: CGImagePropertyOrientation = clockwise ? .right : .left
        let image = CIImage(cvPixelBuffer: buffer).oriented(orientation)
        guard let cg = ci.createCGImage(image,from: image.extent) else { return }
        guard let anchor = frame.anchors.compactMap({ $0 as? ARFaceAnchor }).first, anchor.isTracked else {
            tracking.reset()
            let result = TrackingResult(state:.lookingForFace,progress:0,visibleSides:[],measurements:nil,shape:nil,residualPixels:[nil,nil])
            display(Packet(image:cg,rings:[[],[]],strays:[],result:result,mesh:nil,baseline:nil,trueView:trueView), state: .lookingForFace); return
        }
        let mesh = FaceFrame(frame,anchor,clockwise:clockwise)
        CVPixelBufferLockBaseAddress(buffer,.readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
        guard let address = CVPixelBufferGetBaseAddressOfPlane(buffer,0) else { return }
        let luma = Luma(bytes: UnsafePointer(address.assumingMemoryBound(to: UInt8.self)),stride: CVPixelBufferGetBytesPerRowOfPlane(buffer,0),width: Int(mesh.width),height: Int(mesh.height),clockwise:clockwise)
        var output = tracking.update(frame,anchor,mesh,luma,showStrays,trueView:trueView,image:cg)
        var result = output.result
        result.diagnostics = "trueView \(trueView) geometryAgrees \(mesh.wearerLeftOnImageRight == trueView) rotate \(clockwise ? "right" : "left")"
        output = FrameOutput(rings:output.rings,strays:output.strays,result:result)
        let best = tracking.base == nil ? nil : tracking.sharpest.map { (image: $0.image, mesh: $0.mesh) }
        display(Packet(image:cg,rings:output.rings,strays:output.strays,result:output.result,mesh:mesh,baseline:tracking.base,
                       trueView:trueView,sharpest:best,reference:tracking.reference ?? tracking.base),state: output.result.state)
    }
    private func display(_ next: Packet?, state: TrackingState) {
        deliveryLock.lock()
        pending = (next,state)
        guard !deliveryScheduled else { deliveryLock.unlock(); return }
        deliveryScheduled = true
        deliveryLock.unlock()
        DispatchQueue.main.async {
            self.deliveryLock.lock()
            let item = self.pending
            self.pending = nil; self.deliveryScheduled = false
            self.deliveryLock.unlock()
            guard self.running, let (next,state) = item else { return }
            if self.editing { return }
            if next?.baseline == nil { self.designBase = nil }
            if let next { self.imageIsTrueView = next.trueView }
            // A frozen frame carries its own image, mesh and contour, so editing never depends on live
            // tracking: moving the phone closer or losing the face does not cancel it.
            if self.editing { return }
            self.packet = next; self.setNeedsDisplay()
            if let next { self.onUpdate?(next.result) } else { self.publish(state) }
        }
    }
    public func sessionWasInterrupted(_ session: ARSession) { worker.async { self.tracking.reset(); self.display(nil,state:.interrupted) } }
    public func sessionInterruptionEnded(_ session: ARSession) { DispatchQueue.main.async { if self.running { self.start() } } }
    public func session(_ session: ARSession,didFailWithError error: Error) { worker.async { self.tracking.reset(); self.display(nil,state:.failed(error.localizedDescription)) } }

    private func transform(for p: Packet) -> CGAffineTransform? {
        let w = CGFloat(p.image.width), h = CGFloat(p.image.height)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let z = min(3,max(1,zoom)), scale = max(bounds.width/w,bounds.height/h)*z
        var center = CGPoint(x:w/2,y:h/2)
        if z > 1, let side = activeSide, !p.rings[side.rawValue].isEmpty {
            let points = p.rings[side.rawValue]
            let mean = points.reduce(V2.zero,+)/Float(points.count)
            center = CGPoint(x:CGFloat(mean.x),y:CGFloat(mean.y))
        }
        let dy = min(0,max(bounds.height-h*scale,bounds.midY-center.y*scale))
        if imageIsTrueView {
            // Mirror a camera's-eye image so the wearer's left appears on the screen's left.
            let dx = min(w*scale,max(bounds.width,bounds.midX+center.x*scale))
            return CGAffineTransform(a:-scale,b:0,c:0,d:scale,tx:dx,ty:dy)
        }
        // Already mirrored by the camera pipeline: show it as is.
        let dx = max(bounds.width-w*scale,min(0,bounds.midX-center.x*scale))
        return CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:dx,ty:dy)
    }
    public override func draw(_ rect: CGRect) {
        UIColor.black.setFill(); UIRectFill(bounds)
        guard let p = packet, let t = transform(for:p), let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState(); defer { ctx.restoreGState() }; ctx.concatenate(t)
        UIImage(cgImage:p.image).draw(in:CGRect(x:0,y:0,width:CGFloat(p.image.width),height:CGFloat(p.image.height)))
        for (i,ring) in p.rings.enumerated() where !ring.isEmpty {
            // Smooth curve through the pinned points instead of straight segments.
            let curve = smoothClosed(ring.map { CGPoint(x:CGFloat($0.x),y:CGFloat($0.y)) })
            let path = UIBezierPath()
            for (j,pt) in curve.enumerated() {
                if j == 0 { path.move(to:pt) } else { path.addLine(to:pt) }
            }
            path.close()
            let alpha: CGFloat = activeSide == nil || activeSide?.rawValue == i ? 1 : 0.35
            fillColor?.withAlphaComponent(0.22*alpha).setFill()
            if fillColor != nil { path.fill() }
            path.lineJoinStyle = .round
            // Fine hairline outline: a soft dark halo for contrast under a thin white line.
            UIColor.black.withAlphaComponent(0.45*alpha).setStroke(); path.lineWidth = 1.6/abs(t.a); path.stroke()
            UIColor.white.withAlphaComponent(0.95*alpha).setStroke(); path.lineWidth = 0.75/abs(t.a); path.stroke()
        }
        UIColor.systemYellow.setFill()
        for q in p.strays { ctx.fillEllipse(in:CGRect(x:CGFloat(q.x)-1,y:CGFloat(q.y)-1,width:2,height:2)) }
    }
}

