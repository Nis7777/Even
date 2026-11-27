import XCTest
@testable import Brow

final class ScoreTests: XCTestCase {
    func testIdenticalBrowsScore100() throws {
        let m = NeutralMetrics(left: [9, 5, 20, 18, 7], right: [9, 5, 20, 18, 7], residualPixels: [1, 1])
        let s = try XCTUnwrap(ScoreEngine.score(differences: m.differences))
        XCTAssertEqual(s.value, 100)
        XCTAssertEqual(s.reliableFeatures, 5)
        XCTAssertEqual(s.configVersion, ScoreConfig.proposed.version)
    }

    func testKnownTwoMillimetreArchDisplacement() throws {
        // 2 mm / 4 mm range = 0.5 penalty on one of five features → mean 0.1 → 90.
        let m = NeutralMetrics(left: [9, 7, 20, 18, 7], right: [9, 5, 20, 18, 7], residualPixels: [1, 1])
        XCTAssertEqual(try XCTUnwrap(ScoreEngine.score(differences: m.differences)).value, 90)
        let insight = try XCTUnwrap(ScorePresentation.insights(m).first)
        XCTAssertEqual(insight.feature, .archHeight)
        XCTAssertEqual(insight.larger, .left, "Positive difference means anatomical left is larger")
        XCTAssertEqual(insight.approxMM, 2)
    }

    func testSwappedSidesFlipDirectionNotScore() throws {
        let a = NeutralMetrics(left: [9, 7, 20, 18, 7], right: [9, 5, 20, 18, 7], residualPixels: [1, 1])
        let b = NeutralMetrics(left: a.right, right: a.left, residualPixels: [1, 1])
        XCTAssertEqual(ScoreEngine.score(differences: a.differences)?.value, ScoreEngine.score(differences: b.differences)?.value)
        XCTAssertEqual(ScorePresentation.insights(b).first?.larger, .right)
    }

    func testMissingTailUsesRemainingFeatures() throws {
        let m = NeutralMetrics(left: [9, 5, 20, .nan, 7], right: [9, 5, 20, 18, 7], residualPixels: [1, 1])
        let s = try XCTUnwrap(ScoreEngine.score(differences: m.differences))
        XCTAssertEqual(s.reliableFeatures, 4)
        XCTAssertNil(s.penalties[BrowFeature.tailLength.rawValue])
    }

    func testTooFewReliableFeaturesGivesNoScore() {
        XCTAssertNil(ScoreEngine.score(differences: [1, nil, nil, nil, 2]))
    }

    func testPenaltyClampsAtOne() {
        XCTAssertEqual(ScoreEngine.score(differences: [60, 40, 100, 100, 30])?.value, 0)
    }

    func testNoiseSuppressedGivesSimilarHeadline() {
        let m = NeutralMetrics(left: [9.2, 5.2, 20.5, 18.5, 7.1], right: [9, 5, 20, 18, 7], residualPixels: [1, 1])
        XCTAssertTrue(ScorePresentation.insights(m).isEmpty)
        XCTAssertEqual(ScorePresentation.headline(for: []), ScorePresentation.headline(for: ScorePresentation.insights(m)))
    }

    func testBundledConfigMatchesProposal() {
        let bundle = Bundle(for: AppModel.self)
        XCTAssertEqual(ScoreConfig.bundled(bundle), .proposed)
    }

    func testConfidenceNeedsBothResiduals() {
        XCTAssertEqual(NeutralMetrics(left: [], right: [], residualPixels: [1, nil]).confidence(), 0)
        XCTAssertGreaterThan(NeutralMetrics(left: [], right: [], residualPixels: [1, 2]).confidence(), 0.5)
    }
}

final class QuizAndGuideTests: XCTestCase {
    private func answers(method: BrowMethod = .maintenance, goal: BrowGoal = .cleaner, history: BrowHistory = .notOverPlucked,
                         tools: Set<GuideTool> = Set(GuideTool.allCases)) -> QuizAnswers {
        var a = QuizAnswers()
        a.method = method; a.goal = goal; a.history = history; a.tools = tools; a.toolsAnswered = true
        a.experience = .confident
        return a
    }

    func testRemovalSuppression() {
        XCTAssertTrue(answers().removalAllowed)
        XCTAssertFalse(QuizAnswers().removalAllowed, "Skipped quiz must not unlock removal")
        XCTAssertFalse(answers(goal: .growOut).removalAllowed)
        XCTAssertFalse(answers(history: .overPlucked).removalAllowed)
        XCTAssertFalse(answers(method: .makeupOnly).removalAllowed)
    }

    func testGrowOutAndMakeupOnlyYieldZeroRemovalSteps() {
        for a in [answers(goal: .growOut), answers(method: .makeupOnly), answers(history: .overPlucked)] {
            for side in Side.allCases {
                XCTAssertFalse(GuideBuilder.steps(for: side, answers: a, growOut: false).contains { $0.isRemoval })
            }
        }
        XCTAssertFalse(GuideBuilder.steps(for: .left, answers: answers(), growOut: true).contains { $0.isRemoval })
    }

    func testDefaultSequenceOrder() {
        let kinds = GuideBuilder.steps(for: .left, answers: answers(), growOut: false).map(\.kind)
        XCTAssertEqual(kinds, [.trace, .tidyOutside, .brush, .trim, .fill, .set])
    }

    func testPencilOnlyOffersTraceAndFill() {
        let kinds = GuideBuilder.steps(for: .right, answers: answers(tools: [.pencil]), growOut: false).map(\.kind)
        XCTAssertEqual(kinds, [.trace, .fill])
    }

    func testGelOnlyOffersSet() {
        let kinds = GuideBuilder.steps(for: .right, answers: answers(tools: [.gel]), growOut: false).map(\.kind)
        XCTAssertEqual(kinds, [.set])
    }

    func testNoToolsOffersObservation() {
        let kinds = GuideBuilder.steps(for: .left, answers: answers(tools: []), growOut: false).map(\.kind)
        XCTAssertEqual(kinds, [.observe, .compare])
    }

    func testRazorMethodPrefersRazor() {
        let step = GuideBuilder.steps(for: .left, answers: answers(method: .razor), growOut: false).first { $0.kind == .tidyOutside }
        XCTAssertEqual(step?.tool, .razor)
    }

    func testLiftedGoalSuggestsSixthStyle() {
        var a = answers(goal: .lifted); a.style = .straight
        XCTAssertEqual(a.suggestedStyle, .lifted)
        a.goal = .fuller
        XCTAssertEqual(a.suggestedStyle, .straight)
    }

    func testQuizCompletion() {
        var a = QuizAnswers()
        XCTAssertEqual(a.firstUnanswered, .method)
        a.method = .salon; a.goal = .fuller; a.history = .unsure; a.style = .bold
        a.toolsAnswered = true; a.experience = .new; a.frequency = .never; a.spend = .zero
        XCTAssertTrue(a.isComplete)
        XCTAssertNil(a.reminderDays)
        XCTAssertEqual(a.explanation, .detailed)
    }

    func testPreferencesGoalOverrideAppliesEverywhere() {
        var p = Preferences()
        p.quiz = answers()
        XCTAssertTrue(p.removalAllowed)
        p.goalOverride = .growOut
        XCTAssertFalse(p.removalAllowed)
        XCTAssertTrue(p.isGrowOut)
    }
}

final class MirrorSessionTests: XCTestCase {
    private func machine() -> MirrorSessionMachine {
        var a = QuizAnswers(); a.tools = [.pencil]; a.toolsAnswered = true; a.goal = .fuller
        return MirrorSessionMachine(steps: [.left: GuideBuilder.steps(for: .left, answers: a, growOut: false),
                                            .right: GuideBuilder.steps(for: .right, answers: a, growOut: false)])
    }

    func testSpokenAndTappedAdvanceOnlyOnce() {
        var m = machine()
        m.choose(.left)
        let token = m.token
        XCTAssertTrue(m.advance(token: token))
        XCTAssertFalse(m.advance(token: token), "Second command with the same token must not advance")
        XCTAssertEqual(m.phase, .step(.left, 0))
    }

    func testFullSessionReachesRescan() {
        var m = machine()
        m.choose(.right)
        var guardCount = 0
        while m.phase != .rescanInvite && guardCount < 50 { m.advance(token: m.token); guardCount += 1 }
        XCTAssertEqual(m.phase, .rescanInvite)
    }

    func testPauseRetainsStep() {
        var m = machine()
        m.choose(.left); m.advance(token: m.token)
        let before = m.phase
        m.pause()
        XCTAssertFalse(m.advance(token: m.token))
        m.resume(locked: false)
        XCTAssertFalse(m.advance(token: m.token))
        m.resume(locked: true)
        XCTAssertEqual(m.phase, before)
        XCTAssertTrue(m.advance(token: m.token))
    }

    func testSwitchSide() {
        var m = machine()
        m.choose(.left)
        m.switchSide()
        XCTAssertEqual(m.activeSide, .right)
    }
}

final class CommerceRulesTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    func testLifetimeWithExpiredAnnualStillHasAccess() {
        let owned = [OwnedTransaction(productID: ProductCatalog.annual, expirationDate: now.addingTimeInterval(-10)),
                     OwnedTransaction(productID: ProductCatalog.lifetime)]
        XCTAssertEqual(EntitlementRules.access(owned, now: now), .premium(.lifetime))
    }

    func testExpiryRevocationAndUpgrade() {
        XCTAssertEqual(EntitlementRules.access([OwnedTransaction(productID: ProductCatalog.monthly, expirationDate: now.addingTimeInterval(-1))], now: now), .free)
        XCTAssertEqual(EntitlementRules.access([OwnedTransaction(productID: ProductCatalog.monthly, expirationDate: now.addingTimeInterval(60))], now: now), .premium(.monthly))
        XCTAssertEqual(EntitlementRules.access([OwnedTransaction(productID: ProductCatalog.lifetime, revocationDate: now)], now: now), .free)
        XCTAssertEqual(EntitlementRules.access([OwnedTransaction(productID: ProductCatalog.annual, expirationDate: now.addingTimeInterval(60), isUpgraded: true)], now: now), .free)
        XCTAssertEqual(EntitlementRules.access([OwnedTransaction(productID: "unknown", expirationDate: now.addingTimeInterval(60))], now: now), .free)
    }

    func testFreeJourneyStaysFree() {
        for action in [AppAction.scan, .shareResult, .previewMap, .artistExport, .firstStyle, .manageData, .restore] {
            XCTAssertTrue(EntitlementRules.allowed(action, access: .free), "\(action)")
        }
        for action in [AppAction.premiumStyle, .editShape, .fill, .mirror, .zoom, .voice, .strayFinder, .saveShape, .touchUp, .growOutSession, .progressCapture, .timelapse] {
            XCTAssertFalse(EntitlementRules.allowed(action, access: .free), "\(action)")
            XCTAssertTrue(EntitlementRules.allowed(action, access: .premium(.monthly)))
        }
    }

    func testSavingsOnlyFromLowerBoundInSameCurrency() {
        XCTAssertNil(SavingsCopy.monthsToCoverAnnual(band: .zero, annualPrice: 29.99, currencyCode: "EUR"))
        XCTAssertNil(SavingsCopy.monthsToCoverAnnual(band: .upTo10, annualPrice: 29.99, currencyCode: "EUR"))
        XCTAssertNil(SavingsCopy.monthsToCoverAnnual(band: .tenTo25, annualPrice: 29.99, currencyCode: "USD"))
        XCTAssertNil(SavingsCopy.monthsToCoverAnnual(band: nil, annualPrice: 29.99, currencyCode: "EUR"))
        XCTAssertEqual(SavingsCopy.monthsToCoverAnnual(band: .tenTo25, annualPrice: 29.99, currencyCode: "EUR"), 3)
        XCTAssertEqual(SavingsCopy.monthsToCoverAnnual(band: .over25, annualPrice: 29.99, currencyCode: "eur"), 2)
    }
}

final class FaceShapeTests: XCTestCase {
    func testUnsureWithoutData() {
        XCTAssertEqual(FaceShapeEstimator.estimate(nil), .unsure)
        XCTAssertEqual(FaceShapeEstimator.estimate(FaceProportions(upperWidth: 1, cheekWidth: 0, jawWidth: 1, visibleLength: 1, hairlineVisible: false)), .unsure)
    }

    func testClassification() {
        XCTAssertEqual(FaceShapeEstimator.estimate(.init(upperWidth: 100, cheekWidth: 100, jawWidth: 80, visibleLength: 110, hairlineVisible: false)), .long)
        XCTAssertEqual(FaceShapeEstimator.estimate(.init(upperWidth: 95, cheekWidth: 100, jawWidth: 92, visibleLength: 88, hairlineVisible: false)), .square)
        XCTAssertEqual(FaceShapeEstimator.estimate(.init(upperWidth: 95, cheekWidth: 100, jawWidth: 82, visibleLength: 82, hairlineVisible: false)), .round)
        XCTAssertEqual(FaceShapeEstimator.estimate(.init(upperWidth: 98, cheekWidth: 100, jawWidth: 72, visibleLength: 96, hairlineVisible: false)), .heart)
        XCTAssertEqual(FaceShapeEstimator.estimate(.init(upperWidth: 90, cheekWidth: 100, jawWidth: 82, visibleLength: 96, hairlineVisible: false)), .oval)
    }

    func testStyleSuggestionAlwaysExists() {
        for shape in FaceShape.allCases { XCTAssertTrue(StyleID.allCases.contains(shape.suggestedStyle)) }
    }
}
