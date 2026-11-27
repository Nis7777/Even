import Foundation

/// Six proposed launch styles. Natural is the free style.
enum StyleID: String, Codable, CaseIterable, Identifiable {
    case natural, softArch, definedArch, straight, bold, lifted
    var id: String { rawValue }
    var title: String {
        switch self {
        case .natural: String(localized: "Natural & fluffy")
        case .softArch: String(localized: "Soft arch")
        case .definedArch: String(localized: "Defined arch")
        case .straight: String(localized: "Straight")
        case .bold: String(localized: "Bold")
        case .lifted: String(localized: "Lifted")
        }
    }
    var summary: String {
        switch self {
        case .natural: String(localized: "Follows your own brows")
        case .softArch: String(localized: "Rounded, slightly raised peak")
        case .definedArch: String(localized: "Sharper curve at the peak")
        case .straight: String(localized: "Lower, flatter line")
        case .bold: String(localized: "Fuller middle, tapered ends")
        case .lifted: String(localized: "Raised outer third")
        }
    }
    var isFree: Bool { self == .natural }
}

/// Per-side adjustment in engine units: lift is a fraction of brow width, thickness and tail are multipliers.
struct SideAdjustment: Codable, Equatable {
    var lift: Float = 0
    var thickness: Float = 1
    var tail: Float = 1

    static let liftRange: ClosedRange<Float> = -0.14...0.14
    static let thicknessRange: ClosedRange<Float> = 0.5...1.8
    static let tailRange: ClosedRange<Float> = 0.5...1.5

    func clamped() -> SideAdjustment {
        SideAdjustment(lift: lift.clamped(to: Self.liftRange),
                       thickness: thickness.clamped(to: Self.thicknessRange),
                       tail: tail.clamped(to: Self.tailRange))
    }
}

struct StyleDesign: Codable, Equatable {
    var style: StyleID = .natural
    var left = SideAdjustment()
    var right = SideAdjustment()

    func adjustment(_ side: Side) -> SideAdjustment { side == .left ? left : right }
    mutating func set(_ side: Side, _ value: SideAdjustment) {
        if side == .left { left = value.clamped() } else { right = value.clamped() }
    }
    /// Copy the wearer's left controls to the right. Reflection happens in face-local space in the engine.
    func copyingLeftToRight() -> StyleDesign { var d = self; d.right = left; return d }
}

/// Versioned preset table. Engine applies the style curve; these are starting slider offsets.
enum PresetTable {
    static let version = "presets-0.1-proposed"
    static func defaults(for style: StyleID) -> SideAdjustment {
        switch style {
        case .natural, .softArch, .definedArch, .straight, .lifted: SideAdjustment()
        case .bold: SideAdjustment(lift: 0, thickness: 1.05, tail: 0.95)
        }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(range.upperBound, max(range.lowerBound, self)) }
}
