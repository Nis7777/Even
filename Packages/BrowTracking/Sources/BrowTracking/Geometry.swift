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
    let projection: simd_float3x3
    let view: simd_float4x4
    let width: Float
    let height: Float
    let pixels: [V2]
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

