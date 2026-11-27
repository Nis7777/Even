import ARKit
import simd

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>

public struct SkinPin: Codable {
    public let indices: [Int]
    public let weights: [Float]
    func point(_ vertices: [V3]) -> V3? {
        guard indices.count == 3, weights.count == 3,
              indices.allSatisfy(vertices.indices.contains),
              weights.allSatisfy({ $0.isFinite && $0 >= -0.001 && $0 <= 1.001 }),
              abs(weights.reduce(0,+)-1) < 0.002 else { return nil }
        return vertices[indices[0]] * weights[0] + vertices[indices[1]] * weights[1] + vertices[indices[2]] * weights[2]
    }
}

public struct BrowShape: Codable {
    public let version: Int
    // Anatomical left then right. Upper edge medial-to-lateral followed by reversed lower edge.
    public var sides: [[SkinPin]]
}

func cross2(_ a: V2, _ b: V2) -> Float { a.x*b.y - a.y*b.x }

struct FaceFrame {
    let anchorID: UUID
    let vertices: [V3]
    let indices: [Int16]
    private(set) var projection: simd_float3x3
    let view: simd_float4x4
    private(set) var width: Float
    private(set) var height: Float
    private(set) var pixels: [V2]
    let depths: [Float]

    let clockwise: Bool
    init(_ frame: ARFrame, _ anchor: ARFaceAnchor, clockwise: Bool) {
        self.clockwise = clockwise
        anchorID = anchor.identifier
        vertices = anchor.geometry.vertices
        indices = anchor.geometry.triangleIndices
        let k = frame.camera.intrinsics
        let t = frame.camera.transform.inverse * anchor.transform
        let w = Float(frame.camera.imageResolution.width)
        let h = Float(frame.camera.imageResolution.height)
        projection = k; view = t; width = w; height = h
        var p = [V2](), d = [Float]()
        for vertex in vertices {
            let camera = t * SIMD4(vertex, 1)
            let z = -camera.z
            d.append(z)
            let raw = k * V3(camera.x, -camera.y, z)
            // Raw image rotated CCW (.left), top-left coordinates, unmirrored.
            p.append(clockwise ? V2(h-raw.y/z,raw.x/z) : V2(raw.y / z, w - raw.x / z))
        }
        pixels = p; depths = d
    }

    /// True when the wearer's left (+x in face space) lands on the right half of this oriented image,
    /// i.e. the image is a camera's-eye (unmirrored) view. Decided from the tracked geometry rather than
    /// assumed, because the front-camera buffer orientation is not guaranteed across devices.
    var wearerLeftOnImageRight: Bool { project(V3(0.03,0,0)).x > project(V3(0,0,0)).x }

    /// Orders two image-space observations as wearer-left then wearer-right, independent of
    /// Vision's left/right naming. `leftIsRight`: the wearer's left appears on the image's right.
    func anatomical<T>(_ a: T?, _ b: T?, leftIsRight: Bool, x: (T) -> Float) -> [T?] {
        let mid = project(V3(0,0,0)).x
        func isWearerLeft(_ v: T) -> Bool { leftIsRight ? x(v) > mid : x(v) < mid }
        if let a, !isWearerLeft(a) { return [b,a] }
        if let b, isWearerLeft(b) { return [b,a] }
        return [a,b]
    }

    /// Same geometry expressed in an image resized by `f` (for a downscaled full-resolution still).
    func scaled(by f: Float) -> FaceFrame {
        var copy = self
        copy.projection = simd_float3x3(diagonal: SIMD3<Float>(f,f,1)) * projection
        copy.width = width*f; copy.height = height*f
        copy.pixels = pixels.map { $0*f }
        return copy
    }

    func project(_ point: V3) -> V2 {
        let c = view * SIMD4(point, 1)
        let raw = projection * V3(c.x, -c.y, -c.z)
        return clockwise ? V2(height-raw.y/raw.z,raw.x/raw.z) : V2(raw.y / raw.z, width - raw.x / raw.z)
    }

    func pin(_ p: V2) -> SkinPin? {
        var nearest = Float.infinity
        var result: SkinPin?
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = Int(indices[i]), b = Int(indices[i+1]), c = Int(indices[i+2])
            guard let (weights,distance) = rayWeights(p,pixels[a],pixels[b],pixels[c],depths:V3(depths[a],depths[b],depths[c])), distance < nearest else { continue }
            nearest = distance
            result = SkinPin(indices: [a,b,c], weights: [weights.x,weights.y,weights.z])
        }
        return result
    }
}

public struct BrowMeasurements {
    /// Each array holds start offset, arch height, arch position, tail length and thickness in millimetres.
    public let left: [Float]
    public let right: [Float]
    public var difference: [Float] { zip(left,right).map { $0.0 - $0.1 } }
}

func metrics(_ ring: [V3]) -> [Float] {
    let n = ring.count / 2
    guard n >= 3 else { return [] }
    let centers = (0..<n).map { (ring[$0] + ring[ring.count-1-$0])/2 }
    let axis = simd_normalize(centers[n-1] - centers[0])
    let rises = centers.map { point -> Float in
        let delta = point - centers[0]
        return (delta - simd_dot(delta,axis)*axis).y
    }
    let peak = rises.indices.max { rises[$0] < rises[$1] } ?? n/2
    var tail: Float = 0
    for i in (peak+1)..<n { tail += simd_distance(centers[i-1],centers[i]) }
    let widths = (n/3...2*n/3).map { simd_distance(ring[$0],ring[ring.count-1-$0]) }.sorted()
    return [abs(centers[0].x), rises[peak], simd_dot(centers[peak]-centers[0],axis), tail, widths[widths.count/2]].map { $0*1000 }
}

/// Closed centripetal Catmull–Rom curve through `p`, sampled `steps` times per segment. Passes through
/// every contour point, so geometry is unchanged at the samples; only the drawing between them is smooth.
func smoothClosed(_ p: [CGPoint], steps: Int = 6) -> [CGPoint] {
    let n = p.count
    guard n > 3, steps > 1 else { return p }
    func knot(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGFloat { t + max(1e-3, sqrt(hypot(b.x-a.x, b.y-a.y))) }
    func mix(_ a: CGPoint, _ b: CGPoint, _ ta: CGFloat, _ tb: CGFloat, _ t: CGFloat) -> CGPoint {
        let w = (t-ta)/(tb-ta)
        return CGPoint(x: a.x + (b.x-a.x)*w, y: a.y + (b.y-a.y)*w)
    }
    var out = [CGPoint]()
    out.reserveCapacity(n*steps)
    for i in 0..<n {
        let p0 = p[(i-1+n)%n], p1 = p[i], p2 = p[(i+1)%n], p3 = p[(i+2)%n]
        let t0: CGFloat = 0, t1 = knot(p0,p1,t0), t2 = knot(p1,p2,t1), t3 = knot(p2,p3,t2)
        for s in 0..<steps {
            let t = t1 + (t2-t1)*CGFloat(s)/CGFloat(steps)
            let a1 = mix(p0,p1,t0,t1,t), a2 = mix(p1,p2,t1,t2,t), a3 = mix(p2,p3,t2,t3,t)
            let b1 = mix(a1,a2,t0,t2,t), b2 = mix(a2,a3,t1,t3,t)
            out.append(mix(b1,b2,t1,t2,t))
        }
    }
    return out
}
