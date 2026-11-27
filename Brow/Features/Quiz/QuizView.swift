import SwiftUI

struct QuizView: View {
    let next: QuizNext
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0

    private var answers: QuizAnswers { model.prefs.quiz }
    private var question: QuizQuestion { QuizQuestion.allCases[index] }

    var body: some View {
        CreamScreen {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Button { goBack() } label: {
                        Label("Back", systemImage: "chevron.left").frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    }
                    Spacer()
                    Text("\(index + 1) of \(QuizQuestion.allCases.count)")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.ink.opacity(0.6))
                    Spacer()
                    Button("Skip") { finish() }
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityHint("Your guide uses general defaults until you finish the questions.")
                }
                ProgressView(value: Double(index + 1), total: Double(QuizQuestion.allCases.count))
                    .tint(Theme.roseText)
                    .accessibilityHidden(true)
                Text(question.prompt)
                    .font(Theme.display(.title2))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                ScrollView {
                    VStack(spacing: 10) { choices }
                }
                if question.allowsMultiple {
                    Button("Continue") {
                        set { $0.toolsAnswered = true }
                        advance()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("quizContinue")
                }
            }
            .padding(20)
            .id(index)
            .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: index)
        .onAppear { index = answers.firstUnanswered?.rawValue ?? 0 }
    }

    @ViewBuilder private var choices: some View {
        switch question {
        case .method: single(BrowMethod.allCases, answers.method, \.title) { v in set { $0.method = v } }
        case .goal: single(BrowGoal.allCases, answers.goal, \.title) { v in set { $0.goal = v } }
        case .history: single(BrowHistory.allCases, answers.history, \.title) { v in set { $0.history = v } }
        case .style: single(StylePreference.allCases, answers.style, \.title) { v in set { $0.style = v } }
        case .tools:
            ForEach(GuideTool.allCases) { tool in
                ChoiceRow(title: tool.title, selected: answers.tools.contains(tool), multiple: true) {
                    set { a in if a.tools.contains(tool) { a.tools.remove(tool) } else { a.tools.insert(tool) } }
                }
            }
            Text("No tools? Leave everything unticked and continue.")
                .font(.footnote).foregroundStyle(Theme.ink.opacity(0.6))
        case .experience: single(Experience.allCases, answers.experience, \.title) { v in set { $0.experience = v } }
        case .frequency: single(VisitFrequency.allCases, answers.frequency, \.title) { v in set { $0.frequency = v } }
        case .spend: single(SpendBand.allCases, answers.spend, \.title) { v in set { $0.spend = v } }
        }
    }

    private func single<T: Identifiable & Equatable>(_ options: [T], _ current: T?, _ title: KeyPath<T, String>,
                                                       choose: @escaping (T) -> Void) -> some View {
        ForEach(options) { option in
            ChoiceRow(title: option[keyPath: title], selected: current == option) {
                choose(option)
                advance()
            }
        }
    }

    /// Persist at each step; derived defaults recompute from the stored answers.
    private func set(_ change: (inout QuizAnswers) -> Void) {
        model.store.updatePreferences { prefs in
            change(&prefs.quiz)
            if !prefs.styleChosenByUser, let style = prefs.quiz.suggestedStyle { prefs.design.style = style }
        }
    }

    private func advance() {
        if index + 1 < QuizQuestion.allCases.count { index += 1; return }
        finish()
    }

    /// Answers given so far are kept; Home offers to finish personalising later.
    private func finish() {
        model.store.updatePreferences { $0.quizOffered = true }
        switch next {
        case .map: model.go(.map, replace: true)
        case .home: model.resetTo(.home)
        }
    }

    private func goBack() {
        if index > 0 { index -= 1 } else { model.back() }
    }
}
