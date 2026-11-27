import ARKit
import simd

struct FrameOutput {
    let rings: [[V2]]
    let strays: [V2]
    let result: TrackingResult
}

struct LocalFilter {
    var value: V3
    var speed = V3.zero
    var time: Double
    mutating func sample(_ p: V3, _ now: Double) -> V3 {
        let dt = Float(max(0.001,min(0.25,now-time)))
        func alpha(_ hz: Float) -> Float { 1/(1+1/(2*Float.pi*hz*dt)) }
        speed += alpha(1)*((p-value)/dt-speed)
        value += alpha(1.8+18*simd_length(speed))*(p-value)
        time = now
        return value
    }
}

final class Tracker {
    /// Accepted calibration samples needed, and minimum hold duration.
    static let targetSamples = 24
    static let minimumHold = 1.5
    /// Collection pauses (keeping samples) on a failing check; only a long failure discards them.
    static let discardAfter = 3.0
    /// An observation gap longer than this marks a side unreliable.
    static let missTolerance = 0.6

    var target: BrowShape? { didSet { filters = [[],[]] } }
    private(set) var base: BrowShape?
    /// Automatic outline kept for live confirmation after the wearer corrects `base`.
    private(set) var reference: BrowShape?
    private var measurement: BrowMeasurements?
    private var identity: UUID?
    private var holds = [[[V3]]]()
    private var start = 0.0
    private var lastVision = -Double.infinity
    private var residuals: [Float?] = [nil,nil]
    private var valid = [false,false]
    private var lastSeen: [Double] = [-.infinity,-.infinity]
    private var badSince: Double?
    private var failingSince: Double?
    private var lastHint: String?
    private var previousPosition: V3?
    private var previousRotation: simd_quatf?
    private var turned = [false,false]
    private var filters: [[LocalFilter]] = [[],[]]
    private var previousCandidates: [[V2]] = [[],[]]
    private var stableCandidates: [[V2]] = [[],[]]
    /// Sharpest, most frontal accepted calibration frame, with the mesh tracked in that same frame.
    private(set) var sharpest: (image: CGImage, mesh: FaceFrame, score: Float)?

    func reset() {
        target = nil
        base = nil; reference = nil; measurement = nil; identity = nil; holds = []
        lastVision = -.infinity; badSince = nil; failingSince = nil; lastHint = nil
        previousPosition = nil; previousRotation = nil
        valid = [false,false]; residuals = [nil,nil]; turned = [false,false]; lastSeen = [-.infinity,-.infinity]
        filters = [[],[]]; previousCandidates = [[],[]]; stableCandidates = [[],[]]
        sharpest = nil
    }
    func manual(_ shape: BrowShape, _ values: BrowMeasurements, identity id: UUID, reference ref: BrowShape? = nil) {
        guard identity == id else { return }
        base = shape; reference = ref; target = nil; measurement = values
        holds = []; valid = [false,false]; turned = [false,false]
        badSince = nil; lastVision = -.infinity; lastSeen = [-.infinity,-.infinity]
        sharpest = nil
    }

    private var calibrationProgress: Float { min(1,Float(holds.count)/Float(Self.targetSamples)) }

    func update(_ frame: ARFrame,_ anchor: ARFaceAnchor,_ mesh: FaceFrame,_ luma: Luma,_ strays: Bool, trueView: Bool, image: CGImage) -> FrameOutput {
        let now = frame.timestamp
        if identity != anchor.identifier { reset(); identity = anchor.identifier }
        let pose = mesh.view
        let position = V3(pose.columns.3.x,pose.columns.3.y,pose.columns.3.z)
        let rotation = simd_quatf(pose)
        let cameraInFace = pose.inverse.columns.3
        let yaw = atan2(cameraInFace.x,cameraInFace.z)
        func output(_ state: TrackingState,_ progress: Float = 0,_ rings: [[V2]] = [[],[]],_ dots: [V2] = [], hint: String? = nil) -> FrameOutput {
            let visible = [BrowSide.left,.right].filter { !rings[$0.rawValue].isEmpty }
            return FrameOutput(rings:rings,strays:dots,result:TrackingResult(state:state,progress:progress,visibleSides:visible,measurements:measurement,shape:base == nil ? nil : (target ?? base),residualPixels:residuals,guidance:hint))
        }
        guard case .normal = frame.camera.trackingState else { reset(); return output(.lookingForFace) }
        let observing = now-lastVision >= (base == nil ? 0.055 : 0.115)
        // Vision's left/right naming is not trusted: order observations by the face pose.
        let raw: [[V2]?] = observing ? Observe.rings(frame.capturedImage,luma) : [nil,nil]
        let obs = mesh.anatomical(raw[0],raw[1],leftIsRight:trueView) { Observe.xMean($0) }
        if observing { lastVision = now }

        if base == nil {
            guard observing else { return output(.holdStill,calibrationProgress,hint:lastHint) }
            // Samples are stored in head-local coordinates, so small head or phone motion does not
            // corrupt them. Frames taken while moving are skipped, not used to wipe the collection.
            let moving = (previousPosition.map { simd_distance(position,$0) > 0.012 } ?? false) ||
                         (previousRotation.map { abs(simd_dot(rotation.vector,$0.vector)) < 0.9985 } ?? false)
            previousPosition = position; previousRotation = rotation
            let shapes = anchor.blendShapes
            let relaxed = [ARFaceAnchor.BlendShapeLocation.browInnerUp,.browDownLeft,.browDownRight,.browOuterUpLeft,.browOuterUpRight].allSatisfy { (shapes[$0]?.floatValue ?? 0) < 0.45 }
            var problem: String?
            var local: [[V3]] = []
            let distance = -position.z
            if distance < 0.22 { problem = "Move the phone a little farther away." }
            else if distance > 0.52 { problem = "Bring the phone a little closer." }
            else if abs(yaw) > 0.21 { problem = "Look straight at the phone." }
            else if !relaxed { problem = "Relax your forehead." }
            else if moving { problem = "Hold still." }
            else if obs[0] == nil && obs[1] == nil { problem = "Show both brows in even light." }
            else if obs[0] == nil { problem = "Your left brow isn't clear. Move into even light." }
            else if obs[1] == nil { problem = "Your right brow isn't clear. Move into even light." }
            else {
                local = [obs[0]!,obs[1]!].map { $0.compactMap { mesh.pin($0)?.point(mesh.vertices) } }
                if !local.allSatisfy({ $0.count == Observe.samples*2 }) { problem = "Hold still." }
            }
            if let problem {
                if failingSince == nil { failingSince = now }
                if now-(failingSince ?? now) > Self.discardAfter { holds = []; sharpest = nil }
                lastHint = problem
                return output(.holdStill,calibrationProgress,hint:problem)
            }
            failingSince = nil; lastHint = nil
            if holds.isEmpty { start = now }
            holds.append(local)
            // Prefer crisp hair edges, then a frontal pose.
            let score = Observe.sharpness([obs[0]!,obs[1]!],luma) * (1 - 0.3*min(1,abs(yaw)/0.21))
            if score > (sharpest?.score ?? -1) { sharpest = (image,mesh,score) }
            guard holds.count >= Self.targetSamples, now-start >= Self.minimumHold else {
                return output(.holdStill,calibrationProgress)
            }
            var fitted = [[SkinPin]](), values = [[Float]]()
            for side in 0..<2 {
                var points = [V3]()
                for i in local[side].indices {
                    var median = V3.zero
                    for axis in 0..<3 {
                        let samples = holds.map { $0[side][i][axis] }.sorted()
                        median[axis] = samples[samples.count/2]
                    }
                    points.append(median)
                }
                let pins = points.compactMap { mesh.pin(mesh.project($0)) }
                guard pins.count == points.count else { holds = []; return output(.holdStill,hint:"Hold still.") }
                fitted.append(pins); values.append(metrics(points))
            }
            base = BrowShape(version:1,sides:fitted)
            measurement = BrowMeasurements(left:values[0],right:values[1])
            holds = []; valid = [true,true]; lastSeen = [now,now]
        }
        guard let base else { return output(.holdStill) }
        if let t = target, t.version != 1 || t.sides.count != 2 || !t.sides.allSatisfy({ $0.count == Observe.samples*2 && $0.allSatisfy { $0.point(mesh.vertices) != nil } }) { target = nil }
        let shape = target ?? base
        var rings = [[V2]](), dots = [V2]()
        for side in 0..<2 {
            if observing {
                // Confirm tracking against the automatic outline: a wearer's correction is intentional,
                // so it must not read as a tracking error.
                let original = (reference ?? base).sides[side].compactMap { $0.point(mesh.vertices).map(mesh.project) }
                if let live = obs[side], live.count == original.count {
                    let errors = zip(live,original).map { simd_distance($0.0,$0.1) }.sorted()
                    let residual = errors[errors.count*4/5]
                    residuals[side] = residual
                    let span = (live.map(\.x).max() ?? 0)-(live.map(\.x).min() ?? 0)
                    valid[side] = residual < max(4,span*0.08)
                    lastSeen[side] = now
                } else if now-lastSeen[side] > Self.missTolerance {
                    // A single missed Vision result is not evidence of occlusion; a sustained gap is.
                    valid[side] = false; residuals[side] = nil
                }
            }
            // Like a face filter, the outline follows the tracked 3D mesh every frame. Vision only
            // confirms it; an unconfirmed side stays drawn but blocks the locked (removal-safe) state.
            if !valid[side] { previousCandidates[side] = []; stableCandidates[side] = [] }
            let points = shape.sides[side].compactMap { $0.point(mesh.vertices) }
            if filters[side].count != points.count {
                filters[side] = points.map { LocalFilter(value:$0,time:now) }
            }
            let ring = points.indices.map { i in mesh.project(filters[side][i].sample(points[i],now)) }
            rings.append(ring)
            if strays && observing && valid[side] {
                let found = Observe.strays(ring,luma)
                stableCandidates[side] = found.filter { p in previousCandidates[side].contains { simd_distance($0,p)<2.5 } }
                previousCandidates[side] = found
            }
            if strays && valid[side] { dots += stableCandidates[side] }
        }
        // The fit stays pinned to the mesh while ARKit tracks the face; only losing the face resets it.
        // Sides Vision cannot currently confirm report .obscured so guidance can pause removal steps.
        if observing {
            if yaw < -0.09 { turned[0] = true }
            if yaw > 0.09 { turned[1] = true }
        }
        if valid.contains(false) {
            if badSince == nil { badSince = now }
            return output(.obscured,1,rings)
        }
        badSince = nil
        return output(.locked,1,rings,dots)
    }
}
