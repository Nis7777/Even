import UIKit
import Vision
import simd

public struct SavedBrowProfile: Codable {
    public let measured: BrowShape
    public let designed: BrowShape
}

extension BrowCamera {
    /// Save the neutral registration (the automatic outline) along with the edited or designed pins.
    public func savedProfile() -> SavedBrowProfile? {
        guard let (mesh,base,shape,_) = lockedFrame(), !mesh.vertices.isEmpty else { return nil }
        return SavedBrowProfile(measured:referenceShape() ?? base,designed:shape)
    }

    /// Register a saved profile to the current fit: one bounded translation per side between the
    /// saved and current automatic outlines, applied to the saved design and re-pinned.
    private func registered(_ profile: SavedBrowProfile) -> (FaceFrame,BrowShape)? {
        guard let (mesh,base,_,_) = lockedFrame() else { return nil }
        let current = referenceShape() ?? base
        guard profile.measured.version == current.version, profile.designed.version == current.version,
              profile.measured.sides.count == 2, profile.designed.sides.count == 2, current.sides.count == 2 else { return nil }
        var next = current
        for s in 0..<2 {
            let n = current.sides[s].count
            guard profile.measured.sides[s].count == n, profile.designed.sides[s].count == n else { return nil }
            // Fit one bounded translation per side. Per-point matching would deform a
            // saved salon outline into the newly grown outline and erase its history.
            var shift = V3.zero
            for i in 0..<n {
                guard let src = profile.measured.sides[s][i].point(mesh.vertices),
                      let now = current.sides[s][i].point(mesh.vertices) else { return nil }
                shift += (now-src)/Float(n)
            }
            guard simd_length(shift)<0.005 else { return nil }
            for i in 0..<n {
                guard let dst = profile.designed.sides[s][i].point(mesh.vertices),
                      let pin = mesh.pin(mesh.project(dst+shift)) else { return nil }
                next.sides[s][i] = pin
            }
        }
        return (mesh,next)
    }

    /// Reapply design offsets to newly detected neutral brows, then pin on the current surface.
    @discardableResult public func restore(_ profile: SavedBrowProfile) -> Bool {
        guard let (_,next) = registered(profile) else { return false }
        useShape(next); return true
    }

    /// Make a wearer-verified outline from an earlier capture the measured baseline of this fit
    /// (so mapping and styling start from the corrected brows). Returns the measurements in mm.
    @discardableResult public func adoptVerifiedBaseline(_ profile: SavedBrowProfile) -> BrowMeasurements? {
        guard let (mesh,next) = registered(profile) else { return nil }
        let values = next.sides.map { side in metrics(side.compactMap { $0.point(mesh.vertices) }) }
        guard values.allSatisfy({ $0.count == 5 }) else { return nil }
        let measured = BrowMeasurements(left:values[0],right:values[1])
        let reference = referenceShape()
        worker.async { self.tracking.manual(next,measured,identity:mesh.anchorID,reference:reference) }
        return measured
    }

    /// Return the three guide segments per side in view points and optionally apply the
    /// proposed start, peak and tail positions. Request on a neutral, frontal locked frame.
    public func mappingLines(apply: Bool = false) -> [[(CGPoint,CGPoint)]]? {
        guard let (mesh,base,_,image) = lockedFrame() else { return nil }
        let req = VNDetectFaceLandmarksRequest()
        guard (try? VNImageRequestHandler(cgImage:image,options:[:]).perform([req])) != nil,
              let face = req.results?.first, let lm = face.landmarks else { return nil }
        func pixels(_ region: VNFaceLandmarkRegion2D?) -> [V2] {
            (region?.normalizedPoints ?? []).map {
                V2(Float(face.boundingBox.minX+$0.x*face.boundingBox.width)*Float(image.width),
                   Float(1-face.boundingBox.minY-$0.y*face.boundingBox.height)*Float(image.height))
            }
        }
        let nose = pixels(lm.nose)
        var guides = [[(CGPoint,CGPoint)]](), proposed = base
        for s in 0..<2 {
            let ring = base.sides[s].compactMap { $0.point(mesh.vertices).map(mesh.project) }
            let n = ring.count/2
            // Pick the eye under this brow by position; Vision's left/right naming is not trusted.
            guard !ring.isEmpty else { return nil }
            let browX = Observe.xMean(ring)
            let candidates = [(pixels(lm.leftEye),pixels(lm.leftPupil)),(pixels(lm.rightEye),pixels(lm.rightPupil))]
                .filter { !$0.0.isEmpty }
            guard let (eye,pupil) = candidates.min(by: { abs(Observe.xMean($0.0)-browX) < abs(Observe.xMean($1.0)-browX) }) else { return nil }
            guard n == Observe.samples, let pupil = pupil.first, let lo = eye.map(\.x).min(), let hi = eye.map(\.x).max() else { return nil }
            let sign: Float = ring[n-1].x > ring[0].x ? 1 : -1
            guard let wing = nose.max(by:{ sign*$0.x < sign*$1.x }), let corner = eye.max(by:{ sign*$0.x < sign*$1.x }) else { return nil }
            // Iris boundary is an estimate from pupil and eye width. The eye-corner ray uses a measured landmark.
            let refs = [wing+V2(0,-1),pupil+V2(sign*(hi-lo)*0.19,0),corner]
            let controls = [0,n*2/3,n-1]
            var deltas = [Float](), lines = [(CGPoint,CGPoint)]()
            for (ref,k) in zip(refs,controls) {
                let center = (ring[k]+ring[ring.count-1-k])*0.5
                let direction = ref-wing
                guard direction.y < -0.01 else { return nil }
                let end = wing+direction*((center.y-wing.y)/direction.y)
                guard let from = displayPoint(wing), let to = displayPoint(end) else { return nil }
                deltas.append(end.x-center.x); lines.append((from,to))
            }
            guides.append(lines)
            if apply {
                for i in ring.indices {
                    let j = min(i,ring.count-1-i), part = j <= controls[1] ? 0 : 1
                    let f = Float(j-controls[part])/Float(controls[part+1]-controls[part])
                    let dx = (1-f)*deltas[part]+f*deltas[part+1]
                    let limit = abs(ring[n-1].x-ring[0].x)*0.18
                    guard let pin = mesh.pin(ring[i]+V2(max(-limit,min(limit,dx)),0)) else { return nil }
                    proposed.sides[s][i] = pin
                }
            }
        }
        if apply { adoptMap(proposed) }
        return guides
    }
}

