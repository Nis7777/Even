import Foundation

/// Versioned prototype scoring configuration. Ranges are proposals until tuned on annotated repeat scans.
struct ScoreConfig: Codable, Equatable {
    var version: String
    /// Feature-specific reference range in mm (BrowFeature order). A difference equal to the range scores a full penalty.
    var referenceRangeMM: [Float]
    /// Differences at or below this are treated as measurement noise (BrowFeature order).
    var noiseMM: [Float]
    /// Displayed rounding step in mm.
    var displayStepMM: Float
    var minimumReliableFeatures: Int
    /// Scans below this confidence return to scan instead of scoring.
    var minimumConfidence: Float

    static let proposed = ScoreConfig(
        version: "score-0.1-proposed",
        referenceRangeMM: [6, 4, 10, 10, 3],
        noiseMM: [0.8, 0.6, 1.5, 1.5, 0.5],
        displayStepMM: 0.5,
        minimumReliableFeatures: 3,
        minimumConfidence: 0.25)

    /// Loads ScoreConfig.json from the bundle, falling back to the compiled proposal.
    static func bundled(_ bundle: Bundle = .main) -> ScoreConfig {
        guard let url = bundle.url(forResource: "ScoreConfig", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(ScoreConfig.self, from: data),
              config.referenceRangeMM.count == BrowFeature.allCases.count,
              config.noiseMM.count == BrowFeature.allCases.count,
              config.referenceRangeMM.allSatisfy({ $0 > 0 }) else { return .proposed }
        return config
    }
}

struct BrowScore: Codable, Equatable {
    let value: Int
    let configVersion: String
    let penalties: [Float?]
    let reliableFeatures: Int
}

/// App-defined similarity index. It cannot establish beauty or clinical accuracy.
enum ScoreEngine {
    static func score(differences: [Float?], config: ScoreConfig = .proposed) -> BrowScore? {
        var penalties = [Float?]()
        var sum: Float = 0
        var count = 0
        for (index, difference) in differences.enumerated() {
            guard index < config.referenceRangeMM.count, let difference, difference.isFinite else {
                penalties.append(nil); continue
            }
            let penalty = min(1, max(0, abs(difference) / config.referenceRangeMM[index]))
            penalties.append(penalty)
            sum += penalty
            count += 1
        }
        guard count >= config.minimumReliableFeatures else { return nil }
        let value = Int((100 * (1 - sum / Float(count))).rounded())
        return BrowScore(value: max(0, min(100, value)), configVersion: config.version, penalties: penalties, reliableFeatures: count)
    }
}

struct DifferenceInsight: Equatable, Identifiable {
    let feature: BrowFeature
    /// Side that measures larger.
    let larger: Side
    let approxMM: Float
    var id: Int { feature.rawValue }

    var sentence: String {
        let side = larger == .left ? String(localized: "left") : String(localized: "right")
        let mm = ScorePresentation.format(approxMM)
        switch feature {
        case .startOffset: return String(localized: "Your \(side) brow starts about \(mm) farther from the centre.")
        case .archHeight: return String(localized: "Your \(side) arch rises about \(mm) higher.")
        case .archPosition: return String(localized: "Your \(side) arch peaks about \(mm) farther out.")
        case .tailLength: return String(localized: "Your \(side) tail is about \(mm) longer.")
        case .thickness: return String(localized: "Your \(side) brow is about \(mm) thicker in the middle.")
        }
    }
}

enum ScorePresentation {
    /// Rank differences by confidence-adjusted magnitude and keep the clearest one or two above noise.
    static func insights(_ metrics: NeutralMetrics, config: ScoreConfig = .proposed, limit: Int = 2) -> [DifferenceInsight] {
        let confidence = max(0.05, metrics.confidence())
        let ranked = BrowFeature.allCases.compactMap { feature -> (DifferenceInsight, Float)? in
            guard let d = metrics.difference(feature), abs(d) > config.noiseMM[feature.rawValue] else { return nil }
            let rounded = round(abs(d), step: config.displayStepMM)
            guard rounded > 0 else { return nil }
            let weight = abs(d) / config.referenceRangeMM[feature.rawValue] * confidence
            return (DifferenceInsight(feature: feature, larger: d > 0 ? .left : .right, approxMM: rounded), weight)
        }
        return ranked.sorted { $0.1 > $1.1 }.prefix(limit).map { $0.0 }
    }

    static func headline(for insights: [DifferenceInsight]) -> String {
        insights.isEmpty
            ? String(localized: "Your brows are similar within this scan's resolution.")
            : String(localized: "Here's where your brows differ most.")
    }

    static func round(_ value: Float, step: Float) -> Float {
        guard step > 0 else { return value }
        return (value / step).rounded() * step
    }

    static func format(_ mm: Float) -> String {
        let number = Double(mm).formatted(.number.precision(.fractionLength(0...1)))
        return String(localized: "\(number) mm")
    }
}
