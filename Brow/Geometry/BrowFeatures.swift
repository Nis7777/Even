import Foundation

/// Sides are always named by the wearer's anatomy, never by screen position.
enum Side: String, Codable, CaseIterable, Identifiable, Hashable {
    case left, right
    var id: String { rawValue }
    var other: Side { self == .left ? .right : .left }
    var title: String { self == .left ? String(localized: "Left brow") : String(localized: "Right brow") }
    var shortTitle: String { self == .left ? String(localized: "Left") : String(localized: "Right") }
    /// Index used by the tracking engine (anatomical left = 0).
    var engineIndex: Int { self == .left ? 0 : 1 }
}

/// Engine metric order: medial offset, peak height, peak position, tail length, median thickness (mm).
enum BrowFeature: Int, CaseIterable, Codable, Identifiable {
    case startOffset, archHeight, archPosition, tailLength, thickness
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .startOffset: String(localized: "Start")
        case .archHeight: String(localized: "Arch height")
        case .archPosition: String(localized: "Arch position")
        case .tailLength: String(localized: "Tail")
        case .thickness: String(localized: "Thickness")
        }
    }
}

/// Neutral measurements captured before styling. Arrays follow `BrowFeature` order in millimetres.
struct NeutralMetrics: Codable, Equatable {
    var left: [Float]
    var right: [Float]
    /// Image-space fit residual per side (pixels). nil = no reliable comparison.
    var residualPixels: [Float?]

    init(left: [Float], right: [Float], residualPixels: [Float?] = [nil, nil]) {
        self.left = left; self.right = right; self.residualPixels = residualPixels
    }

    func value(_ feature: BrowFeature, side: Side) -> Float? {
        let values = side == .left ? left : right
        guard values.indices.contains(feature.rawValue) else { return nil }
        let v = values[feature.rawValue]
        return v.isFinite ? v : nil
    }

    /// Positive means the wearer's left is larger.
    func difference(_ feature: BrowFeature) -> Float? {
        guard let l = value(feature, side: .left), let r = value(feature, side: .right) else { return nil }
        return l - r
    }

    var differences: [Float?] { BrowFeature.allCases.map(difference) }

    /// 0…1 confidence from both sides' residuals. Missing residual on either side = 0.
    func confidence(residualLimit: Float = 6) -> Float {
        let values = residualPixels.map { r -> Float in
            guard let r, r.isFinite else { return 0 }
            return max(0, min(1, 1 - r / residualLimit))
        }
        return values.min() ?? 0
    }
}
