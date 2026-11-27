import CoreGraphics
import Foundation
import BrowTracking

/// Temporary by default. A still is retained only on explicit save/export.
struct ScanRecord: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let confidence: Float
    let metrics: NeutralMetrics
    let score: BrowScore?
    let faceShape: FaceShape
    let suggestedStyle: StyleID
}

enum ProfileSource: String, Codable { case designed, salon }

struct ShapeRevision: Codable, Identifiable {
    let id: UUID
    let createdAt: Date
    /// Measured neutral registration plus the designed/salon pins.
    let engineProfile: SavedBrowProfile
    let design: StyleDesign
    /// Exterior-band baseline captured with this exact revision, stored only with consent.
    var touchUp: TouchUpReference?
    var touchUpCapturedAt: Date?
    /// Filename of the frozen reference still in protected storage.
    var referenceStill: String?
}

struct ShapeProfile: Codable, Identifiable {
    static let schemaVersion = 1
    /// ARKit face geometry topology this profile was pinned to.
    static let topologyVersion = "arkit-face-1220"

    let id: UUID
    var name: String
    let createdAt: Date
    var schema = ShapeProfile.schemaVersion
    var topology = ShapeProfile.topologyVersion
    var source: ProfileSource
    var revisions: [ShapeRevision]
    var shade: ShadeSetting?

    var current: ShapeRevision? { revisions.last }
    var isCompatible: Bool { schema <= Self.schemaVersion && topology == Self.topologyVersion }
}

struct ShadeSetting: Codable, Equatable {
    var red: Double, green: Double, blue: Double
    var intensity: Double = 0.6
}

enum ReminderRhythm: Codable, Equatable {
    case off
    case everyDays(Int)
    var days: Int? { if case .everyDays(let d) = self { d } else { nil } }
}

struct ProgressEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let profileID: UUID
    let revisionID: UUID
    let photoFile: String
    let thumbFile: String
    /// Stable alignment anchors in photo pixels: left eye centre, right eye centre, nose tip (wearer anatomy).
    let anchors: [CGPoint]
    let imageSize: CGSize
}

struct Preferences: Codable, Equatable {
    var quiz = QuizAnswers()
    /// Current goal can be changed intentionally in Settings; grow-out takes effect immediately everywhere.
    var goalOverride: BrowGoal?
    var guideDetail: ExplanationLength?
    var reminder: ReminderRhythm = .off
    var reminderPrompted = false
    var selectedProfileID: UUID?
    var design = StyleDesign()
    /// A deliberate shape edit takes precedence over later quiz suggestions.
    var styleChosenByUser = false
    var completedFirstCheck = false
    /// The quiz was shown (finished or skipped), so "See my map" no longer routes through it.
    /// Optional so stores written before this field existed still decode.
    var quizOffered: Bool?
    var voiceEnabled = true
    var soundEnabled = true

    var goal: BrowGoal? { goalOverride ?? quiz.goal }
    var isGrowOut: Bool { goal == .growOut }
    var effectiveAnswers: QuizAnswers {
        var a = quiz; a.goal = goal; return a
    }
    var removalAllowed: Bool { effectiveAnswers.removalAllowed }
}

/// On-disk index. Photos and stills are separate protected files referenced by name.
struct StoreIndex: Codable {
    var version = 1
    var preferences = Preferences()
    var profiles: [ShapeProfile] = []
    var progress: [ProgressEntry] = []
}
