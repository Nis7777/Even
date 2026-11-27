import CoreGraphics
import Vision

/// Vision analysis of an already-captured upright still. Never opens a capture session.
enum StillAnalysis {
    struct Landmarks {
        /// Eye centres sorted by image x (image-left first), nose tip, all in upright pixels.
        let eyes: [CGPoint]
        let nose: CGPoint
        let contour: [CGPoint]
        let browY: Double
        var anchors: [CGPoint] { eyes + [nose] }
    }

    static func landmarks(_ image: CGImage) -> Landmarks? {
        let request = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        guard (try? handler.perform([request])) != nil,
              let faces = request.results, faces.count == 1, let face = faces.first, let lm = face.landmarks else { return nil }
        let size = CGSize(width: image.width, height: image.height)
        let box = face.boundingBox
        func pixels(_ region: VNFaceLandmarkRegion2D?) -> [CGPoint] {
            (region?.normalizedPoints ?? []).map {
                VisionPoint(x: box.minX + $0.x * box.width, y: box.minY + $0.y * box.height).pixel(in: size).cg
            }
        }
        func centre(_ pts: [CGPoint]) -> CGPoint? {
            guard !pts.isEmpty else { return nil }
            return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
        }
        let candidates = [centre(pixels(lm.leftPupil)) ?? centre(pixels(lm.leftEye)),
                          centre(pixels(lm.rightPupil)) ?? centre(pixels(lm.rightEye))].compactMap { $0 }
        let nosePoints = pixels(lm.nose)
        guard candidates.count == 2, let noseTip = nosePoints.max(by: { $0.y < $1.y }) else { return nil }
        let brows = pixels(lm.leftEyebrow) + pixels(lm.rightEyebrow)
        let browY = brows.isEmpty ? Double(candidates.map(\.y).min()!) : Double(brows.map(\.y).reduce(0, +)) / Double(brows.count)
        return Landmarks(eyes: candidates.sorted { $0.x < $1.x }, nose: noseTip, contour: pixels(lm.faceContour), browY: browY)
    }

    static func faceShape(_ image: CGImage) -> FaceShape {
        guard let lm = landmarks(image) else { return .unsure }
        return FaceShapeEstimator.estimate(FaceProportions.from(contour: lm.contour, browY: lm.browY))
    }

    /// Median colour inside the brow contours for a starting fill shade.
    static func browShade(_ image: CGImage, contours: [[CGPoint]]) -> ShadeSetting? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let data = ctx.data else { return nil }
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var samples = [(Double, Double, Double)]()
        for ring in contours where ring.count > 3 {
            let path = CGMutablePath(); path.addLines(between: ring); path.closeSubpath()
            let box = path.boundingBoxOfPath.integral
            for y in stride(from: Int(box.minY), to: Int(box.maxY), by: 2) where y >= 0 && y < h {
                for x in stride(from: Int(box.minX), to: Int(box.maxX), by: 2) where x >= 0 && x < w {
                    guard path.contains(CGPoint(x: x, y: y)) else { continue }
                    // Bitmap memory is top-down: row 0 is the top of the upright image.
                    let i = (y * w + x) * 4
                    samples.append((Double(px[i]), Double(px[i + 1]), Double(px[i + 2])))
                }
            }
        }
        guard samples.count > 20 else { return nil }
        // Darkest third approximates hair rather than skin.
        let sorted = samples.sorted { ($0.0 + $0.1 + $0.2) < ($1.0 + $1.1 + $1.2) }
        let hair = sorted.prefix(max(1, sorted.count / 3))
        let n = Double(hair.count)
        return ShadeSetting(red: hair.map { $0.0 }.reduce(0, +) / n / 255,
                            green: hair.map { $0.1 }.reduce(0, +) / n / 255,
                            blue: hair.map { $0.2 }.reduce(0, +) / n / 255)
    }
}
