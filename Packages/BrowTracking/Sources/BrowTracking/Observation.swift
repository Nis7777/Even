import Vision
import CoreVideo
import simd

/// Access is synchronous while the frame's luma plane is locked.
struct Luma {
    let bytes: UnsafePointer<UInt8>
    let stride: Int
    let width: Int
    let height: Int
    let clockwise: Bool
    func value(_ p: V2) -> Float {
        let x = min(width-1,max(0,clockwise ? Int(p.y) : width-1-Int(p.y)))
        let y = min(height-1,max(0,clockwise ? height-1-Int(p.x) : Int(p.x)))
        return Float(bytes[y*stride+x])
    }
}

enum Observe {
    static let samples = 9
    static func rings(_ buffer: CVPixelBuffer, _ luma: Luma) -> [[V2]?] {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: luma.clockwise ? .right : .left,options:[:])
        guard (try? handler.perform([request])) != nil, let faces = request.results,
              faces.count == 1, let face = faces.first, let landmarks = face.landmarks else { return [nil,nil] }
        let box = face.boundingBox
        func curve(_ region: VNFaceLandmarkRegion2D?) -> [V2]? {
            guard let points = region?.normalizedPoints, points.count >= 3 else { return nil }
            let pixels = points.map { p in V2(Float(box.minX + p.x*box.width)*Float(luma.height),
                                              Float(1-box.minY-p.y*box.height)*Float(luma.width)) }
            let sorted = pixels.sorted { $0.x < $1.x }
            let span = sorted.last!.x - sorted.first!.x
            guard span > 12 else { return nil }
            // Trace hair bands in vertical columns around the sparse Vision landmark band.
            var top = [V2](), bottom = [V2]()
            for i in 0..<samples {
                let fraction = 0.04 + 0.92*Float(i)/Float(samples-1)
                let x = sorted[0].x + span*fraction
                let near = sorted.sorted { abs($0.x-x) < abs($1.x-x) }.prefix(2)
                let center = near.map(\.y).reduce(0,+)/Float(near.count)
                let radius = max(4,Int(span*0.16))
                let column = (-radius...radius).map { dy -> Float in
                    let p = V2(x,center+Float(dy))
                    return (luma.value(p-V2(1,0))+luma.value(p)+luma.value(p+V2(1,0)))/3
                }
                let ranked = column.sorted()
                let dark = ranked[ranked.count/6], light = ranked[ranked.count*5/6]
                guard light-dark > 9, light > 35 else { return nil }
                let threshold = dark + (light-dark)*0.48
                let seed = column.indices.filter { column[$0] <= threshold }.min { abs($0-radius) < abs($1-radius) }
                guard let seed else { return nil }
                var a = seed, b = seed
                while a > 0 && column[a-1] <= threshold { a -= 1 }
                while b+1 < column.count && column[b+1] <= threshold { b += 1 }
                guard a > 0, b+1 < column.count else { return nil }
                top.append(V2(x,center+Float(a-radius)))
                bottom.append(V2(x,center+Float(b-radius)))
            }
            if xMean(sorted) < Float(luma.height)*Float(box.midX) { top.reverse(); bottom.reverse() }
            return top + bottom.reversed()
        }
        return [curve(landmarks.leftEyebrow),curve(landmarks.rightEyebrow)]
    }

    static func xMean(_ points: [V2]) -> Float { points.map(\.x).reduce(0,+)/Float(points.count) }

    static func contains(_ p: V2, _ polygon: [V2]) -> Bool {
        var inside = false
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i+1)%polygon.count]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { inside.toggle() }
        }
        return inside
    }

    static func strays(_ ring: [V2], _ luma: Luma) -> [V2] {
        guard let lo = ring.map(\.x).min(), let hi = ring.map(\.x).max(),
              let up = ring.map(\.y).min(), let down = ring.map(\.y).max(), hi-lo >= 65 else { return [] }
        let band = max(4,min(14,(hi-lo)*0.08))
        var candidates = [V2]()
        for y in Swift.stride(from: Int(up-band), through: Int(down+band), by: 2) {
            for x in Swift.stride(from: Int(lo), through: Int(hi), by: 2) {
                let p = V2(Float(x),Float(y))
                guard !contains(p,ring) else { continue }
                let distance = ring.indices.map { i -> Float in
                    let a = ring[i], d = ring[(i+1)%ring.count]-a
                    let t = min(1,max(0,simd_dot(p-a,d)/max(0.001,simd_dot(d,d))))
                    return simd_distance(p,a+t*d)
                }.min() ?? 0
                guard distance > 2, distance < band else { continue }
                for direction in [V2(0,1),simd_normalize(V2(1,1)),simd_normalize(V2(-1,1))] {
                    let normal = V2(-direction.y,direction.x)*3
                    let ridge = max(luma.value(p),max(luma.value(p-2*direction),luma.value(p+2*direction)))
                    if min(luma.value(p-normal),luma.value(p+normal))-ridge > 19 {
                        candidates.append(p); break
                    }
                }
            }
        }
        return candidates
    }
}

