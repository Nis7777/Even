import BrowTracking
import Observation
import SwiftUI
import UIKit

enum Route: Equatable {
    case welcome
    case permissionDenied
    case unsupported
    case scan
    case score
    case quiz(next: QuizNext)
    case map
    case picker
    case mirror
    case home
    case touchUp
    case growOut
    case salonCapture
    case diary

    /// Screens that need the live camera surface.
    var usesCamera: Bool {
        switch self {
        case .scan, .map, .picker, .mirror, .touchUp, .growOut, .salonCapture: true
        default: false
        }
    }
}

enum QuizNext: Equatable { case map, home }

/// Where a paywall was opened and the premium action to resume once after purchase.
struct PaywallContext: Identifiable, Equatable {
    let id = UUID()
    let source: Route
    let pending: AppAction?
    var textLed = false
    static func == (a: PaywallContext, b: PaywallContext) -> Bool { a.id == b.id }
}

/// The current free scan: temporary unless the user saves or exports.
struct ScanSession {
    let id = UUID()
    let frame: FrozenFrame
    let record: ScanRecord
}

/// Frozen Brow Map: before/after snapshots and guide lines in both view and pixel space.
struct BrowMapSnapshot {
    let before: UIImage
    let after: UIImage
    let viewSize: CGSize
    let viewLines: [[(CGPoint, CGPoint)]]
    let pixelLines: [[(CGPoint, CGPoint)]]
    let frame: FrozenFrame?
}

@MainActor @Observable
final class AppModel {
    let store: LocalStore
    let camera = CameraController()
    let commerce = StoreService()
    let reminders = ReminderScheduler()
    let scoreConfig = ScoreConfig.bundled()

    private(set) var route: Route
    private var history: [Route] = []
    var paywall: PaywallContext?
    var showSettings = false
    var exportRequest: ExportRequest?
    var alert: AppAlert?

    var scan: ScanSession?
    var map: BrowMapSnapshot?
    /// Wearer-verified outline from the latest scan (automatic registration + corrected contour).
    var verifiedRegistration: SavedBrowProfile?
    @ObservationIgnored private var adoptedGeneration = -1
    /// Profile to open after a notification tap.
    var focusedProfileID: UUID?

    init(store: LocalStore? = nil) {
        let store = store ?? LocalStore()
        self.store = store
        route = store.preferences.completedFirstCheck ? .home : .welcome
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-UITestFixtures") {
            camera.fixtureMode = true
            if ProcessInfo.processInfo.arguments.contains("-ResetState") { store.eraseAll(); route = .welcome }
        }
        if ProcessInfo.processInfo.arguments.contains("-ForcePremium") { commerce.debugForcePremium = true }
        #endif
        commerce.start()
        TempFiles.cleanOnLaunch()
    }

    var access: Access { commerce.access }
    var prefs: Preferences { store.preferences }

    // MARK: Navigation

    func go(_ next: Route, replace: Bool = false) {
        if !replace && next != route { history.append(route) }
        route = next
        syncCamera()
    }

    func back() {
        route = history.popLast() ?? (prefs.completedFirstCheck ? .home : .welcome)
        syncCamera()
    }

    func resetTo(_ root: Route) {
        history = []
        route = root
        syncCamera()
    }

    var canGoBack: Bool { !history.isEmpty }

    /// Start or stop the shared camera to match the visible screen.
    func syncCamera() {
        if route.usesCamera {
            camera.start()
        } else {
            camera.stop()
        }
    }

    func sceneBecameActive() {
        Task { await commerce.reconcile() }
        if route.usesCamera {
            camera.stop()
            camera.start()
        }
    }

    func sceneLeftForeground() { camera.stop() }

    // MARK: Entry

    func beginCheck() {
        guard CameraController.hasTrueDepth || camera.fixtureMode else { go(.unsupported); return }
        switch CameraController.permission {
        case .denied, .restricted: go(.permissionDenied)
        default: map = nil; verifiedRegistration = nil; go(.scan)
        }
    }

    /// Accept a lock as a free Brow Check. Low confidence returns a retry message and stays on scan.
    @discardableResult
    func completeScan(_ frame: FrozenFrame) -> Bool {
        guard let metrics = frame.metrics else {
            alert = .lowConfidence; return false
        }
        let confidence = metrics.confidence()
        // A wearer-verified outline is accepted even when the automatic edge confirmation was weak.
        guard confidence >= scoreConfig.minimumConfidence || frame.userVerified else { alert = .lowConfidence; return false }
        let score = ScoreEngine.score(differences: metrics.differences, config: scoreConfig)
        let shape = StillAnalysis.faceShape(frame.image)
        let suggested = prefs.quiz.suggestedStyle ?? shape.suggestedStyle
        let record = ScanRecord(id: UUID(), date: frame.date, confidence: confidence, metrics: metrics, score: score,
                                faceShape: shape, suggestedStyle: suggested)
        scan = ScanSession(frame: frame, record: record)
        store.updatePreferences { $0.completedFirstCheck = true }
        go(.score)
        return true
    }

    /// On a fresh lock, make the verified outline the measured baseline once. Returns true if adopted.
    func adoptVerifiedIfNeeded() -> Bool {
        guard let registration = verifiedRegistration, camera.isLocked, camera.lockGeneration != adoptedGeneration else { return false }
        adoptedGeneration = camera.lockGeneration
        return camera.camera.adoptVerifiedBaseline(registration) != nil
    }

    func continueToMap() {
        if prefs.quiz.isComplete || prefs.quizOffered == true { go(.map) } else { go(.quiz(next: .map)) }
    }

    // MARK: Premium gating

    /// Runs `perform` if allowed, otherwise opens the paywall and resumes once after purchase.
    func require(_ action: AppAction, from source: Route? = nil, textLed: Bool = false, perform: @escaping () -> Void) {
        if EntitlementRules.allowed(action, access: access) { perform(); return }
        pendingAfterPurchase = perform
        paywall = PaywallContext(source: source ?? route, pending: action, textLed: textLed)
    }

    @ObservationIgnored private var pendingAfterPurchase: (() -> Void)?

    func paywallFinished(purchased: Bool) {
        paywall = nil
        let action = pendingAfterPurchase
        pendingAfterPurchase = nil
        if purchased, access.isPremium { action?() }
    }

    // MARK: Profiles

    var selectedProfile: ShapeProfile? {
        store.profile(focusedProfileID ?? prefs.selectedProfileID) ?? store.profiles.last
    }

    func openFromNotification(profileID: UUID?) {
        if let id = profileID, store.profile(id) != nil {
            focusedProfileID = id
            resetTo(.home)
            go(.touchUp)
        } else {
            resetTo(.home)
        }
    }

    func eraseEverything() {
        reminders.cancelAll()
        store.eraseAll()
        scan = nil; map = nil; verifiedRegistration = nil
        TempFiles.cleanAll()
        resetTo(.welcome)
    }
}

enum AppAlert: Identifiable, Equatable {
    case lowConfidence, message(String)
    var id: String {
        switch self {
        case .lowConfidence: "low"
        case .message(let m): m
        }
    }
    var text: String {
        switch self {
        case .lowConfidence: String(localized: "That scan wasn't clear enough to score. Let's try again in even light.")
        case .message(let m): m
        }
    }
}
