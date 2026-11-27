import Foundation

enum StepKind: String, Codable {
    case trace, tidyOutside, trim, brush, fill, set, observe, compare
    var isRemoval: Bool { self == .tidyOutside || self == .trim }
}

struct GuideStep: Identifiable, Equatable, Codable {
    let id: String
    let side: Side
    let kind: StepKind
    let tool: GuideTool?
    let instruction: String
    let spoken: String
    var isRemoval: Bool { kind.isRemoval }
}

/// Builds one side's ordered guide. Exclusions apply first (goal, history, method), then unavailable tools.
enum GuideBuilder {
    static func steps(for side: Side, answers: QuizAnswers, growOut: Bool) -> [GuideStep] {
        let removal = answers.removalAllowed && !growOut
        let tools = answers.toolsAnswered ? answers.tools : Set(GuideTool.allCases)
        let detail = answers.explanation
        var steps = [GuideStep]()
        func add(_ kind: StepKind, _ tool: GuideTool?, _ short: String, _ long: String) {
            let text = detail == .detailed ? long : short
            steps.append(GuideStep(id: "\(side.rawValue)-\(steps.count)-\(kind.rawValue)", side: side, kind: kind,
                                   tool: tool, instruction: text, spoken: text))
        }
        let fillTool = [GuideTool.pencil, .powder, .pomade].first { tools.contains($0) }

        // 1. Trace
        if let fillTool, fillTool == .pencil || fillTool == .powder {
            add(.trace, fillTool,
                String(localized: "Lightly trace the outline."),
                String(localized: "Use light, short strokes to trace just inside the white outline. Keep the pressure soft so you can adjust it."))
        }
        // 2. Outside-only tidy (removal)
        if removal {
            let remover: GuideTool? = answers.method == .razor
                ? (tools.contains(.razor) ? .razor : (tools.contains(.tweezers) ? .tweezers : nil))
                : (tools.contains(.tweezers) ? .tweezers : (tools.contains(.razor) ? .razor : nil))
            if let remover {
                add(.tidyOutside, remover,
                    String(localized: "Remove only hairs fully outside the outline."),
                    remover == .razor
                        ? String(localized: "Hold the skin taut and glide the razor only over hairs that sit completely outside the outline. Never cross the line.")
                        : String(localized: "Pluck one hair at a time, only where it sits completely outside the outline. When in doubt, leave it."))
            }
        }
        // 3. Brush / trim
        if tools.contains(.spoolie) {
            add(.brush, .spoolie,
                String(localized: "Brush hairs up and out."),
                String(localized: "Brush the hairs upward and outward with the spoolie so you can see their true length."))
        }
        if removal && tools.contains(.scissors) {
            add(.trim, .scissors,
                String(localized: "Trim only tips above the top line."),
                String(localized: "After brushing up, snip only the tips that extend above the top of the outline. Trim less than you think."))
        }
        // 4. Fill / set
        if let fillTool {
            add(.fill, fillTool,
                String(localized: "Fill sparse areas inside the outline."),
                String(localized: "Use hair-like strokes to fill sparse areas inside the outline, starting from the middle and working outward."))
        }
        if tools.contains(.gel) {
            add(.set, .gel,
                String(localized: "Set the hairs with gel."),
                String(localized: "Brush gel through the hairs in the direction they grow to set the shape."))
        }
        if steps.isEmpty {
            add(.observe, nil,
                String(localized: "Look at where your brow sits against the outline."),
                String(localized: "Compare your brow with the outline. Notice where it is fuller or sparser. No tools needed for this step."))
            add(.compare, nil,
                String(localized: "Compare with your chosen shape."),
                String(localized: "Switch between your current brow and the chosen shape to see the difference."))
        }
        return steps
    }
}

/// Session state with a session ID plus the current step token, so a spoken command and a
/// simultaneous tap advance only once.
struct MirrorSessionMachine: Equatable {
    enum Phase: Equatable {
        case pickSide
        case confirmOutline(Side)
        case step(Side, Int)
        case switchSide(from: Side)
        case rescanInvite
        case finished
    }

    let sessionID: UUID
    private(set) var phase: Phase = .pickSide
    private(set) var completedSides: Set<Side> = []
    private(set) var paused = false
    let stepsBySide: [Side: [GuideStep]]

    init(sessionID: UUID = UUID(), steps: [Side: [GuideStep]]) {
        self.sessionID = sessionID; self.stepsBySide = steps
    }

    var token: String {
        switch phase {
        case .pickSide: "\(sessionID)-pick"
        case .confirmOutline(let s): "\(sessionID)-confirm-\(s.rawValue)"
        case .step(let s, let i): "\(sessionID)-step-\(s.rawValue)-\(i)"
        case .switchSide(let s): "\(sessionID)-switch-\(s.rawValue)"
        case .rescanInvite: "\(sessionID)-rescan"
        case .finished: "\(sessionID)-done"
        }
    }

    var activeSide: Side? {
        switch phase {
        case .confirmOutline(let s), .step(let s, _): s
        case .switchSide(let s): s
        default: nil
        }
    }

    var currentStep: GuideStep? {
        if case .step(let s, let i) = phase { return stepsBySide[s]?[i] }
        return nil
    }

    var containsRemoval: Bool { stepsBySide.values.joined().contains { $0.isRemoval } }

    mutating func choose(_ side: Side) {
        guard phase == .pickSide else { return }
        phase = .confirmOutline(side)
    }

    /// Advance only when `token` matches the current step. Returns true if the session moved.
    @discardableResult mutating func advance(token expected: String) -> Bool {
        guard !paused, expected == token else { return false }
        switch phase {
        case .pickSide: return false
        case .confirmOutline(let s):
            phase = (stepsBySide[s]?.isEmpty ?? true) ? finish(s) : .step(s, 0)
        case .step(let s, let i):
            let count = stepsBySide[s]?.count ?? 0
            phase = i + 1 < count ? .step(s, i + 1) : finish(s)
        case .switchSide(let s):
            phase = .confirmOutline(s.other)
        case .rescanInvite:
            phase = .finished
        case .finished: return false
        }
        return true
    }

    mutating func back() {
        guard !paused else { return }
        switch phase {
        case .confirmOutline: if completedSides.isEmpty { phase = .pickSide }
        case .step(let s, let i): phase = i > 0 ? .step(s, i - 1) : .confirmOutline(s)
        default: break
        }
    }

    /// Explicit side switch keeps progress on the other side.
    mutating func switchSide() {
        guard !paused, let s = activeSide else { return }
        phase = .confirmOutline(s.other)
    }

    mutating func pause() { paused = true }
    /// Resume only after the face is locked again; the step is retained.
    mutating func resume(locked: Bool) { if locked { paused = false } }

    private mutating func finish(_ side: Side) -> Phase {
        completedSides.insert(side)
        return completedSides.count == 2 ? .rescanInvite : .switchSide(from: side)
    }
}
