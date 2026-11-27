import CoreGraphics
import Foundation

enum FaceShape: String, Codable, CaseIterable, Identifiable {
    case oval, round, square, heart, long, unsure
    var id: String { rawValue }
    var title: String {
        switch self {
        case .oval: String(localized: "Oval")
        case .round: String(localized: "Round")
        case .square: String(localized: "Square")
        case .heart: String(localized: "Heart")
        case .long: String(localized: "Long")
        case .unsure: String(localized: "Not sure")
        }
    }
    /// Tentative style suggestion. The user can always choose another starting style.
    var suggestedStyle: StyleID {
        switch self {
        case .oval: .softArch
        case .round: .definedArch
        case .square: .softArch
        case .heart: .natural
        case .long: .straight
        case .unsure: .natural
        }
    }
}

/// Face proportions in a consistent unit (pixels of one upright image).
struct FaceProportions: Equatable {
    var upperWidth: Double      // temples / cheekbone top
    var cheekWidth: Double      // widest contour span
    var jawWidth: Double        // lower third
    var visibleLength: Double   // brow line to chin
    var hairlineVisible: Bool

    /// Builds proportions from a jaw contour (any order, upright image coordinates, y down) and the mean brow y.
    static func from(contour: [CGPoint], browY: Double, hairlineVisible: Bool = false) -> FaceProportions? {
        guard contour.count >= 7, browY.isFinite else { return nil }
        let top = contour.map(\.y).min()!, chin = contour.map(\.y).max()!
        let height = Double(chin - top)
        guard height > 1 else { return nil }
        func width(atFraction f: Double) -> Double {
            let y = Double(top) + height * f
            let band = contour.filter { abs(Double($0.y) - y) <= height * 0.12 }
            guard let lo = band.map(\.x).min(), let hi = band.map(\.x).max() else { return 0 }
            return Double(hi - lo)
        }
        let all = contour.map(\.x)
        let cheek = Double(all.max()! - all.min()!)
        return FaceProportions(upperWidth: width(atFraction: 0.05), cheekWidth: cheek,
                               jawWidth: width(atFraction: 0.75), visibleLength: Double(chin) - browY,
                               hairlineVisible: hairlineVisible)
    }
}

enum FaceShapeEstimator {
    /// Approximate only: the camera usually misses the hairline, so the forehead is estimated.
    static func estimate(_ p: FaceProportions?) -> FaceShape {
        guard let p, p.cheekWidth > 0, p.visibleLength > 0, p.jawWidth > 0,
              [p.upperWidth, p.cheekWidth, p.jawWidth, p.visibleLength].allSatisfy(\.isFinite) else { return .unsure }
        // Brow-to-chin is roughly two thirds of face length on a frontal face.
        let length = p.visibleLength * 1.5
        let ratio = length / p.cheekWidth
        let jaw = p.jawWidth / p.cheekWidth
        let upper = p.upperWidth / max(1, p.jawWidth)
        guard (0.9...2.2).contains(ratio) else { return .unsure }
        if ratio > 1.55 { return .long }
        if upper > 1.25 && jaw < 0.78 { return .heart }
        if jaw > 0.88 && ratio < 1.4 { return .square }
        if ratio < 1.28 { return .round }
        return .oval
    }
}
