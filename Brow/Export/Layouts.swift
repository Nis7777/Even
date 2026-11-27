import CoreGraphics
import UIKit

/// Shared contour drawing for stills and clips. Matches the live engine stroke (black under white).
/// Closed centripetal Catmull–Rom curve (same algorithm as the engine's live drawing).
enum Spline {
    static func closed(_ p: [CGPoint], steps: Int = 6) -> [CGPoint] {
        let n = p.count
        guard n > 3, steps > 1 else { return p }
        func knot(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGFloat { t + max(1e-3, sqrt(hypot(b.x - a.x, b.y - a.y))) }
        func mix(_ a: CGPoint, _ b: CGPoint, _ ta: CGFloat, _ tb: CGFloat, _ t: CGFloat) -> CGPoint {
            let w = (t - ta) / (tb - ta)
            return CGPoint(x: a.x + (b.x - a.x) * w, y: a.y + (b.y - a.y) * w)
        }
        var out = [CGPoint]()
        out.reserveCapacity(n * steps)
        for i in 0..<n {
            let p0 = p[(i - 1 + n) % n], p1 = p[i], p2 = p[(i + 1) % n], p3 = p[(i + 2) % n]
            let t0: CGFloat = 0, t1 = knot(p0, p1, t0), t2 = knot(p1, p2, t1), t3 = knot(p2, p3, t2)
            for s in 0..<steps {
                let t = t1 + (t2 - t1) * CGFloat(s) / CGFloat(steps)
                let a1 = mix(p0, p1, t0, t1, t), a2 = mix(p1, p2, t1, t2, t), a3 = mix(p2, p3, t2, t3, t)
                let b1 = mix(a1, a2, t0, t2, t), b2 = mix(a2, a3, t1, t3, t)
                out.append(mix(b1, b2, t1, t2, t))
            }
        }
        return out
    }
}

enum ContourRenderer {
    static func path(_ points: [CGPoint], fraction: CGFloat = 1) -> UIBezierPath {
        let path = UIBezierPath()
        guard points.count > 1 else { return path }
        let ring = Spline.closed(points)
        let closed = ring + [ring[0]]
        if fraction >= 1 {
            path.move(to: closed[0]); closed.dropFirst().forEach { path.addLine(to: $0) }; path.close()
            return path
        }
        let lengths = zip(closed, closed.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var remaining = lengths.reduce(0, +) * max(0, fraction)
        path.move(to: closed[0])
        for (i, len) in lengths.enumerated() {
            if remaining >= len { path.addLine(to: closed[i + 1]); remaining -= len; continue }
            let f = len > 0 ? remaining / len : 0
            path.addLine(to: CGPoint(x: closed[i].x + (closed[i + 1].x - closed[i].x) * f,
                                     y: closed[i].y + (closed[i + 1].y - closed[i].y) * f))
            break
        }
        return path
    }

    /// Draws in the current UIKit context; `t` maps image pixels to output points.
    static func draw(_ contours: [[CGPoint]], transform t: CGAffineTransform, scale: CGFloat,
                     fraction: CGFloat = 1, fill: UIColor? = nil, alpha: [CGFloat] = [1, 1]) {
        for (i, ring) in contours.enumerated() where ring.count > 2 {
            let mapped = ring.map { $0.applying(t) }
            let p = path(mapped, fraction: fraction)
            let a = i < alpha.count ? alpha[i] : 1
            if let fill, fraction >= 1 { fill.withAlphaComponent(0.22 * a).setFill(); p.fill() }
            p.lineJoinStyle = .round; p.lineCapStyle = .round
            UIColor.black.withAlphaComponent(0.85 * a).setStroke(); p.lineWidth = 2.6 * scale; p.stroke()
            UIColor.white.withAlphaComponent(a).setStroke(); p.lineWidth = 1.2 * scale; p.stroke()
        }
    }
}

/// One layout model for the score still, the score clip and the artist reference.
/// Exports are unmirrored (as others see you) and carry anatomical side labels.
struct ShareLayout {
    enum Kind { case score, artist }
    let kind: Kind
    let frame: FrozenFrame
    let outputSize: CGSize
    var record: ScanRecord?
    var insights: [DifferenceInsight] = []
    var styleName: String?
    var guideLines: [[(CGPoint, CGPoint)]] = []
    var date: Date?

    static let videoSize = CGSize(width: 1080, height: 1920)
    static let artistSize = CGSize(width: 1200, height: 1500)

    /// Crop in image pixels around the brows; score keeps brows in the upper-middle, artist runs hairline to nose.
    var crop: CGRect {
        let image = CGRect(origin: .zero, size: frame.size)
        guard let b = frame.browBounds, b.width > 10 else { return image }
        let aspect = outputSize.width / outputSize.height
        var width = kind == .artist ? b.width * 1.45 : b.width * 1.7
        var height = width / aspect
        if height > image.height { height = image.height; width = height * aspect }
        if width > image.width { width = image.width; height = width / aspect }
        let centerX = b.midX
        let browAnchor: CGFloat = kind == .artist ? 0.38 : 0.36
        var rect = CGRect(x: centerX - width / 2, y: b.midY - height * browAnchor, width: width, height: height)
        rect.origin.x = min(max(0, rect.origin.x), image.width - width)
        rect.origin.y = min(max(0, rect.origin.y), image.height - height)
        return rect
    }

    var pixelToOutput: CGAffineTransform {
        let c = crop
        let s = outputSize.width / c.width
        return CGAffineTransform(translationX: -c.minX, y: -c.minY).concatenating(CGAffineTransform(scaleX: s, y: s))
    }

    /// Labels placed beside each brow by its own contour (wearer-left appears on the image's right).
    func sideLabelPositions() -> [(Side, CGPoint)] {
        Side.allCases.compactMap { side in
            let ring = frame.contours.indices.contains(side.engineIndex) ? frame.contours[side.engineIndex] : []
            guard !ring.isEmpty else { return nil }
            let mapped = ring.map { $0.applying(pixelToOutput) }
            let x = mapped.map(\.x).reduce(0, +) / CGFloat(mapped.count)
            let top = mapped.map(\.y).min() ?? 0
            return (side, CGPoint(x: x, y: top - outputSize.height * 0.035))
        }
    }

    // MARK: Drawing

    /// Draw one frame. `time` nil renders the final still state.
    func draw(in rect: CGRect, time: Double? = nil) {
        let t = time ?? 4
        let s = outputSize.width / 1080
        UIColor(white: 0, alpha: 1).setFill(); UIRectFill(rect)
        if kind == .score, t >= 4.4 { drawEndCard(rect, scale: s); return }
        UIImage(cgImage: frame.image).draw(in: CGRect(origin: .zero, size: frame.size).applying(pixelToOutput))

        switch kind {
        case .artist:
            drawGuideLines(scale: s)
            ContourRenderer.draw(frame.contours, transform: pixelToOutput, scale: s * 2.4)
            drawSideLabels(scale: s)
            drawArtistCaption(rect, scale: s)
        case .score:
            let lineFraction = CGFloat(min(1, max(0, t - 1)))
            if t >= 1 { ContourRenderer.draw(frame.contours, transform: pixelToOutput, scale: s * 2.4, fraction: lineFraction) }
            if t >= 1 { drawSideLabels(scale: s, alpha: lineFraction) }
            drawScoreText(rect, time: t, scale: s)
        }
    }

    private func drawGuideLines(scale s: CGFloat) {
        UIColor(named: "Rose")?.withAlphaComponent(0.95).setStroke()
        for side in guideLines {
            for (a, b) in side {
                let p = UIBezierPath()
                p.move(to: a.applying(pixelToOutput)); p.addLine(to: b.applying(pixelToOutput))
                p.lineWidth = 3 * s
                p.setLineDash([12 * s, 8 * s], count: 2, phase: 0)
                p.stroke()
            }
        }
    }

    private func drawSideLabels(scale s: CGFloat, alpha: CGFloat = 1) {
        for (side, point) in sideLabelPositions() {
            let text = side == .left ? String(localized: "Left") : String(localized: "Right")
            drawPill(text, center: point, scale: s, alpha: alpha)
        }
    }

    private func drawPill(_ text: String, center: CGPoint, scale s: CGFloat, alpha: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 34 * s, weight: .semibold),
                                                    .foregroundColor: UIColor.white.withAlphaComponent(alpha)]
        let size = (text as NSString).size(withAttributes: attrs)
        let box = CGRect(x: center.x - size.width / 2 - 16 * s, y: center.y - size.height / 2 - 8 * s,
                         width: size.width + 32 * s, height: size.height + 16 * s)
        UIColor.black.withAlphaComponent(0.55 * alpha).setFill()
        UIBezierPath(roundedRect: box, cornerRadius: box.height / 2).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 16 * s, y: box.minY + 8 * s), withAttributes: attrs)
    }

    /// Text stays inside the central 80% width and out of the bottom 20%.
    private var textColumn: CGRect {
        CGRect(x: outputSize.width * 0.1, y: outputSize.height * 0.52, width: outputSize.width * 0.8, height: outputSize.height * 0.28)
    }

    private func drawScoreText(_ rect: CGRect, time t: Double, scale s: CGFloat) {
        let column = textColumn
        let backing = CGRect(x: 0, y: column.minY - 40 * s, width: outputSize.width, height: outputSize.height - column.minY + 40 * s)
        UIColor.black.withAlphaComponent(0.45).setFill(); UIRectFill(backing)
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let title = t < 2 ? String(localized: "Are your brows even?") : String(localized: "Brow symmetry")
        (title as NSString).draw(in: CGRect(x: column.minX, y: column.minY, width: column.width, height: 60 * s),
                                 withAttributes: [.font: UIFont.systemFont(ofSize: 44 * s, weight: .semibold),
                                                  .foregroundColor: UIColor.white, .paragraphStyle: para])
        guard t >= 2, let value = record?.score?.value else { return }
        let f = min(1, max(0, (t - 2) / 0.65))
        let eased = 1 - pow(1 - f, 3)
        let shown = Int((Double(value) * eased).rounded())
        ("\(shown)" as NSString).draw(in: CGRect(x: column.minX, y: column.minY + 70 * s, width: column.width, height: 200 * s),
                                     withAttributes: [.font: UIFont.systemFont(ofSize: 180 * s, weight: .bold),
                                                      .foregroundColor: UIColor.white, .paragraphStyle: para])
        guard t >= 3 else { return }
        let lines = insights.isEmpty ? [ScorePresentation.headline(for: [])] : insights.map(\.sentence)
        (lines.joined(separator: "\n") as NSString).draw(
            in: CGRect(x: column.minX, y: column.minY + 290 * s, width: column.width, height: column.maxY - column.minY - 290 * s + 120 * s),
            withAttributes: [.font: UIFont.systemFont(ofSize: 36 * s, weight: .regular),
                             .foregroundColor: UIColor.white, .paragraphStyle: para])
    }

    private func drawEndCard(_ rect: CGRect, scale s: CGFloat) {
        (UIColor(named: "Cream") ?? .white).setFill(); UIRectFill(rect)
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let ink = UIColor(named: "Ink") ?? .black
        ("Even" as NSString).draw(in: CGRect(x: outputSize.width * 0.1, y: outputSize.height * 0.38, width: outputSize.width * 0.8, height: 160 * s),
                                  withAttributes: [.font: UIFont.systemFont(ofSize: 120 * s, weight: .bold), .foregroundColor: ink, .paragraphStyle: para])
        (String(localized: "Check your brows") as NSString).draw(
            in: CGRect(x: outputSize.width * 0.1, y: outputSize.height * 0.38 + 170 * s, width: outputSize.width * 0.8, height: 60 * s),
            withAttributes: [.font: UIFont.systemFont(ofSize: 40 * s, weight: .regular), .foregroundColor: ink, .paragraphStyle: para])
    }

    private func drawArtistCaption(_ rect: CGRect, scale s: CGFloat) {
        var parts = [String]()
        if let styleName { parts.append(styleName) }
        if let date { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        guard !parts.isEmpty else { return }
        let text = parts.joined(separator: " · ")
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 34 * s, weight: .medium), .foregroundColor: UIColor.white]
        let size = (text as NSString).size(withAttributes: attrs)
        let box = CGRect(x: (outputSize.width - size.width) / 2 - 18 * s, y: outputSize.height * 0.06,
                         width: size.width + 36 * s, height: size.height + 18 * s)
        UIColor.black.withAlphaComponent(0.5).setFill()
        UIBezierPath(roundedRect: box, cornerRadius: box.height / 2).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 18 * s, y: box.minY + 9 * s), withAttributes: attrs)
    }

    /// Render a still with no metadata beyond what JPEG requires.
    func renderStill() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: outputSize, format: format).image { ctx in
            draw(in: CGRect(origin: .zero, size: outputSize))
        }
    }
}
