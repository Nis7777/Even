import CoreGraphics
import Foundation

// Distinct coordinate types. Each conversion is explicit so mirroring happens exactly once.

/// Vision normalized point: origin bottom-left, 0…1, upright (oriented) image.
struct VisionPoint: Equatable { var x: CGFloat; var y: CGFloat }
/// Upright, unmirrored image pixel: origin top-left.
struct PixelPoint: Equatable { var x: CGFloat; var y: CGFloat; var cg: CGPoint { CGPoint(x: x, y: y) } }
/// Display point in a selfie (mirrored) view.
struct ViewPoint: Equatable { var x: CGFloat; var y: CGFloat; var cg: CGPoint { CGPoint(x: x, y: y) } }
/// Pixel in an exported image or video frame.
struct ExportPoint: Equatable { var x: CGFloat; var y: CGFloat }
/// Head-local metres (ARKit face anchor space, +x toward the wearer's left).
struct HeadPoint: Equatable { var x: Float; var y: Float; var z: Float; var mm: (Float, Float, Float) { (x * 1000, y * 1000, z * 1000) } }

extension VisionPoint {
    func pixel(in size: CGSize) -> PixelPoint { PixelPoint(x: x * size.width, y: (1 - y) * size.height) }
}

/// Mirrors BrowCamera's selfie transform (aspect-fill, optional zoom around a focus, horizontal mirror).
/// The live view takes its transform from the engine; this type serves frozen stills, exports and fixtures.
struct SelfieViewport: Equatable {
    var imageSize: CGSize
    var viewSize: CGSize
    var zoom: CGFloat = 1
    var focus: CGPoint? = nil   // pixel space, used when zoom > 1
    var mirrored = true

    /// Pixel → view, matching the engine's math for mirrored output.
    var pixelToView: CGAffineTransform {
        let w = imageSize.width, h = imageSize.height
        guard w > 0, h > 0, viewSize.width > 0, viewSize.height > 0 else { return .identity }
        let z = min(3, max(1, zoom))
        let scale = max(viewSize.width / w, viewSize.height / h) * z
        let center = (z > 1 ? focus : nil) ?? CGPoint(x: w / 2, y: h / 2)
        let dy = min(0, max(viewSize.height - h * scale, viewSize.height / 2 - center.y * scale))
        if mirrored {
            let dx = min(w * scale, max(viewSize.width, viewSize.width / 2 + center.x * scale))
            return CGAffineTransform(a: -scale, b: 0, c: 0, d: scale, tx: dx, ty: dy)
        } else {
            let dx = max(viewSize.width - w * scale, min(0, viewSize.width / 2 - center.x * scale))
            return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: dy)
        }
    }

    func view(_ p: PixelPoint) -> ViewPoint {
        let q = p.cg.applying(pixelToView); return ViewPoint(x: q.x, y: q.y)
    }
    func pixel(_ v: ViewPoint) -> PixelPoint {
        let q = v.cg.applying(pixelToView.inverted()); return PixelPoint(x: q.x, y: q.y)
    }
    /// Visible crop of the image in pixel space.
    var visiblePixelRect: CGRect {
        CGRect(origin: .zero, size: viewSize).applying(pixelToView.inverted()).standardized
    }
    /// Pixel → export, rendering exactly what the view shows at a different output resolution.
    func export(_ p: PixelPoint, outputSize: CGSize) -> ExportPoint {
        let v = view(p)
        return ExportPoint(x: v.x * outputSize.width / viewSize.width, y: v.y * outputSize.height / viewSize.height)
    }
    func exportTransform(outputSize: CGSize) -> CGAffineTransform {
        pixelToView.concatenating(CGAffineTransform(scaleX: outputSize.width / viewSize.width, y: outputSize.height / viewSize.height))
    }
}

/// Least-squares similarity (rotation, uniform scale, translation) between matched points.
struct Similarity: Equatable {
    var a: Double, b: Double, tx: Double, ty: Double
    static let identity = Similarity(a: 1, b: 0, tx: 0, ty: 0)
    var scale: Double { (a * a + b * b).squareRoot() }
    var affine: CGAffineTransform { CGAffineTransform(a: a, b: b, c: -b, d: a, tx: tx, ty: ty) }

    func apply(_ p: CGPoint) -> CGPoint {
        CGPoint(x: a * p.x - b * p.y + tx, y: b * p.x + a * p.y + ty)
    }

    static func fit(from source: [CGPoint], to target: [CGPoint]) -> Similarity? {
        guard source.count == target.count, source.count >= 2 else { return nil }
        let n = Double(source.count)
        let sx = source.map { Double($0.x) }.reduce(0, +) / n, sy = source.map { Double($0.y) }.reduce(0, +) / n
        let tx = target.map { Double($0.x) }.reduce(0, +) / n, ty = target.map { Double($0.y) }.reduce(0, +) / n
        var num1 = 0.0, num2 = 0.0, den = 0.0
        for (p, q) in zip(source, target) {
            let x = Double(p.x) - sx, y = Double(p.y) - sy
            let u = Double(q.x) - tx, v = Double(q.y) - ty
            num1 += x * u + y * v
            num2 += x * v - y * u
            den += x * x + y * y
        }
        guard den > 1e-9 else { return nil }
        let a = num1 / den, b = num2 / den
        guard (a * a + b * b) > 1e-12, a.isFinite, b.isFinite else { return nil }
        return Similarity(a: a, b: b, tx: tx - (a * sx - b * sy), ty: ty - (b * sx + a * sy))
    }

    /// Mean distance between transformed source and target points.
    static func residual(_ s: Similarity, _ source: [CGPoint], _ target: [CGPoint]) -> Double {
        guard !source.isEmpty else { return .infinity }
        return zip(source, target).map { p, q in
            let r = s.apply(p); return Double(hypot(r.x - q.x, r.y - q.y))
        }.reduce(0, +) / Double(source.count)
    }
}

enum ElapsedDays {
    /// Day 1 is the first selected capture's calendar day.
    static func day(of date: Date, first: Date, calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: first), day = calendar.startOfDay(for: date)
        return (calendar.dateComponents([.day], from: start, to: day).day ?? 0) + 1
    }
}
