import Foundation

// The eight quiz questions, in order. Pages 3–10 of the brief were not in the handoff, so the wording
// here follows the implementation plan's description of each answer's effect.

enum BrowMethod: String, Codable, CaseIterable, Identifiable {
    case makeupOnly, razor, salon, maintenance
    var id: String { rawValue }
    var title: String {
        switch self {
        case .makeupOnly: String(localized: "Makeup only — pencil, powder or gel")
        case .razor: String(localized: "I shape them with a brow razor")
        case .salon: String(localized: "A salon or artist shapes them")
        case .maintenance: String(localized: "I tweeze and trim at home")
        }
    }
}

enum BrowGoal: String, Codable, CaseIterable, Identifiable {
    case fuller, cleaner, lifted, symmetry, growOut
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fuller: String(localized: "Look fuller")
        case .cleaner: String(localized: "Look cleaner and tidier")
        case .lifted: String(localized: "Look more lifted")
        case .symmetry: String(localized: "Look more even")
        case .growOut: String(localized: "Grow them out")
        }
    }
}

enum BrowHistory: String, Codable, CaseIterable, Identifiable {
    case overPlucked, notOverPlucked, unsure
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overPlucked: String(localized: "Yes, they've been over-plucked")
        case .notOverPlucked: String(localized: "No")
        case .unsure: String(localized: "I'm not sure")
        }
    }
}

enum StylePreference: String, Codable, CaseIterable, Identifiable {
    case naturalFluffy, softArch, definedArch, straight, bold
    var id: String { rawValue }
    var style: StyleID {
        switch self {
        case .naturalFluffy: .natural
        case .softArch: .softArch
        case .definedArch: .definedArch
        case .straight: .straight
        case .bold: .bold
        }
    }
    var title: String { style.title }
}

enum GuideTool: String, Codable, CaseIterable, Identifiable {
    case tweezers, razor, scissors, spoolie, pencil, powder, gel, pomade
    var id: String { rawValue }
    var title: String {
        switch self {
        case .tweezers: String(localized: "Tweezers")
        case .razor: String(localized: "Brow razor")
        case .scissors: String(localized: "Brow scissors")
        case .spoolie: String(localized: "Spoolie brush")
        case .pencil: String(localized: "Brow pencil")
        case .powder: String(localized: "Brow powder")
        case .gel: String(localized: "Brow gel")
        case .pomade: String(localized: "Pomade")
        }
    }
    var removesHair: Bool { self == .tweezers || self == .razor || self == .scissors }
    var fills: Bool { self == .pencil || self == .powder || self == .pomade }
}

enum Experience: String, Codable, CaseIterable, Identifiable {
    case new, some, confident
    var id: String { rawValue }
    var title: String {
        switch self {
        case .new: String(localized: "New to this")
        case .some: String(localized: "I've done it a few times")
        case .confident: String(localized: "Confident")
        }
    }
}

enum ExplanationLength: String, Codable { case detailed, standard, brief }

enum VisitFrequency: String, Codable, CaseIterable, Identifiable {
    case never, everyTwoToThreeWeeks, monthly, everyFewMonths
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: String(localized: "Never")
        case .everyTwoToThreeWeeks: String(localized: "Every 2–3 weeks")
        case .monthly: String(localized: "About monthly")
        case .everyFewMonths: String(localized: "Every few months")
        }
    }
    var reminderDays: Int? {
        switch self {
        case .never: nil
        case .everyTwoToThreeWeeks: 18
        case .monthly: 30
        case .everyFewMonths: 75
        }
    }
}

/// Monthly brow spend in euros. Only the lower bound is used for any comparison.
enum SpendBand: String, Codable, CaseIterable, Identifiable {
    case zero, upTo10, tenTo25, over25
    var id: String { rawValue }
    var lowerBoundEUR: Decimal {
        switch self {
        case .zero, .upTo10: 0
        case .tenTo25: 10
        case .over25: 25
        }
    }
    var title: String {
        switch self {
        case .zero: String(localized: "Nothing")
        case .upTo10: String(localized: "Up to €10 a month")
        case .tenTo25: String(localized: "€10–25 a month")
        case .over25: String(localized: "More than €25 a month")
        }
    }
}

enum QuizQuestion: Int, CaseIterable, Identifiable {
    case method, goal, history, style, tools, experience, frequency, spend
    var id: Int { rawValue }
    var prompt: String {
        switch self {
        case .method: String(localized: "How do you usually shape your brows?")
        case .goal: String(localized: "What would you like your brows to do?")
        case .history: String(localized: "Have your brows been over-plucked in the past?")
        case .style: String(localized: "Which style do you like most?")
        case .tools: String(localized: "Which tools do you have?")
        case .experience: String(localized: "How experienced are you with brows?")
        case .frequency: String(localized: "How often do you get them done professionally?")
        case .spend: String(localized: "Roughly how much do you spend on brows each month?")
        }
    }
    var allowsMultiple: Bool { self == .tools }
}

struct QuizAnswers: Codable, Equatable {
    var method: BrowMethod?
    var goal: BrowGoal?
    var history: BrowHistory?
    var style: StylePreference?
    var tools: Set<GuideTool> = []
    var toolsAnswered = false
    var experience: Experience?
    var frequency: VisitFrequency?
    var spend: SpendBand?

    func isAnswered(_ q: QuizQuestion) -> Bool {
        switch q {
        case .method: method != nil
        case .goal: goal != nil
        case .history: history != nil
        case .style: style != nil
        case .tools: toolsAnswered
        case .experience: experience != nil
        case .frequency: frequency != nil
        case .spend: spend != nil
        }
    }
    var isComplete: Bool { QuizQuestion.allCases.allSatisfy(isAnswered) }
    var firstUnanswered: QuizQuestion? { QuizQuestion.allCases.first { !isAnswered($0) } }

    // MARK: Derived defaults (recomputed whenever an answer changes)

    /// Over-plucked history, grow-out goal and makeup-only method all suppress removal everywhere.
    /// Removal also stays off until method and history are known (e.g. after skipping the quiz).
    var removalAllowed: Bool {
        method != nil && history != nil &&
        goal != .growOut && history != .overPlucked && method != .makeupOnly
    }
    var isGrowOut: Bool { goal == .growOut }
    var explanation: ExplanationLength {
        switch experience {
        case .new, nil: .detailed
        case .some: .standard
        case .confident: .brief
        }
    }
    var reminderDays: Int? { frequency?.reminderDays }
    var isSalonUser: Bool { method == .salon || (frequency != nil && frequency != .never) }
    /// A lifted goal suggests the sixth style even though the quiz offers five preferences.
    var suggestedStyle: StyleID? {
        if goal == .lifted { return .lifted }
        return style?.style
    }
}
