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
    /// Points per brow edge. More columns let the outline follow the real brow curve.
    static let samples = 13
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
            // A column may fail (glare, a stray hair, the band touching the window); up to two
            // failed columns are filled from their neighbours instead of discarding the brow.
            var top = [V2?](), bottom = [V2?](), xs = [Float]()
            let radius = max(5,Int(span*0.18))
            // A brow band is rarely thicker than ~28 % of its width; stop before eyelid or brow-bone shadow.
            let maxBand = max(3,Int(span*0.28))
            for i in 0..<samples {
                let fraction = 0.04 + 0.92*Float(i)/Float(samples-1)
                let x = sorted[0].x + span*fraction
                xs.append(x)
                let near = sorted.sorted { abs($0.x-x) < abs($1.x-x) }.prefix(2)
                let center = near.map(\.y).reduce(0,+)/Float(near.count)
                let column = (-radius...radius).map { dy -> Float in
                    let p = V2(x,center+Float(dy))
                    return (luma.value(p-V2(1,0))+luma.value(p)+luma.value(p+V2(1,0)))/3
                }
                let ranked = column.sorted()
                let dark = ranked[ranked.count/6], light = ranked[ranked.count*5/6]
                let threshold = dark + (light-dark)*0.42
                guard light-dark > 7, light > 30,
                      let seed = column.indices.filter({ column[$0] <= threshold }).min(by: { abs($0-radius) < abs($1-radius) })
                else { top.append(nil); bottom.append(nil); continue }
                var a = seed, b = seed
                // Grow toward whichever side is darker so the band stays centred on the hair.
                while b-a < maxBand {
                    let up = a > 0 && column[a-1] <= threshold ? column[a-1] : nil
                    let down = b+1 < column.count && column[b+1] <= threshold ? column[b+1] : nil
                    if let u = up, down == nil || u <= down! { a -= 1 }
                    else if down != nil { b += 1 }
                    else { break }
                }
                guard b-a >= 1 else { top.append(nil); bottom.append(nil); continue }
                top.append(V2(x,center+Float(a-radius)))
                bottom.append(V2(x,center+Float(b-radius)))
            }
            guard top.compactMap({ $0 }).count >= samples - samples/4,
                  let filledTop = fillGaps(top, xs), let filledBottom = fillGaps(bottom, xs) else { return nil }
            var top2 = filledTop, bottom2 = filledBottom
            if xMean(sorted) < Float(luma.height)*Float(box.midX) { top2.reverse(); bottom2.reverse() }
            return top2 + bottom2.reversed()
        }
        return [curve(landmarks.leftEyebrow),curve(landmarks.rightEyebrow)]
    }

    /// Linear interpolation over missing columns; end columns keep their x and the nearest known y.
    static func fillGaps(_ values: [V2?], _ xs: [Float]) -> [V2]? {
        let known = values.indices.filter { values[$0] != nil }
        guard let first = known.first, let last = known.last else { return nil }
        return values.indices.map { i in
            if let v = values[i] { return v }
            if i < first { return V2(xs[i], values[first]!.y) }
            if i > last { return V2(xs[i], values[last]!.y) }
            let lo = known.last { $0 < i }!, hi = known.first { $0 > i }!
            let t = Float(i-lo)/Float(hi-lo)
            return values[lo]!*(1-t) + values[hi]!*t
        }
    }

    /// Variance of the Laplacian inside the brow boxes: higher means crisper hair edges.
    static func sharpness(_ rings: [[V2]], _ luma: Luma) -> Float {
        var sum: Float = 0, squares: Float = 0, count: Float = 0
        for ring in rings where !ring.isEmpty {
            guard let lo = ring.map(\.x).min(), let hi = ring.map(\.x).max(),
                  let up = ring.map(\.y).min(), let down = ring.map(\.y).max() else { continue }
            var y = up
            while y <= down {
                var x = lo
                while x <= hi {
                    let p = V2(x,y)
                    let lap = 4*luma.value(p) - luma.value(p-V2(1,0)) - luma.value(p+V2(1,0)) - luma.value(p-V2(0,1)) - luma.value(p+V2(0,1))
                    sum += lap; squares += lap*lap; count += 1
                    x += 1
                }
                y += 1
            }
        }
        guard count > 10 else { return 0 }
        let mean = sum/count
        return squares/count - mean*mean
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

