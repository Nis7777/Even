import ARKit
import AVFoundation
import BrowTracking
import Observation
import UIKit

/// Owns the single BrowCamera for the app. All calls on the main actor.
@MainActor @Observable
final class CameraController {
    @ObservationIgnored let camera = BrowCamera()

    private(set) var state: TrackingState = .idle
    private(set) var progress: Float = 0
    private(set) var hint: String?
    private(set) var result: TrackingResult?
    private(set) var isRunning = false
    /// Time the current state began; used to offer manual placement when stuck.
    private(set) var stateSince = Date()
    private(set) var updateTimes: [Date] = []
    /// Incremented on each fresh lock so screens can react once per lock.
    private(set) var lockGeneration = 0
    var debugOverlay = false
    /// Changes when the frozen editing frame is replaced by the full-resolution still.
    private(set) var frozenFrameVersion = 0
    /// True while a steady full-resolution photo is being taken; `stillRetry` after a moved attempt.
    private(set) var capturingStill = false
    private(set) var stillRetry = false

    /// The instruction on screen. Changes between "hold" instructions must persist for 0.7 s before
    /// they replace the current one, so a single noisy frame never makes the text flicker.
    private(set) var cue = ScanCue(state: .idle, progress: 0, hint: nil)
    @ObservationIgnored private var pendingCue: (cue: ScanCue, since: Date)?
    @ObservationIgnored private var lastAnnounced: ScanCue?
    @ObservationIgnored var fixtureMode = false

    static var hasTrueDepth: Bool {
        ARFaceTrackingConfiguration.isSupported &&
        AVCaptureDevice.default(.builtInTrueDepthCamera, for: .video, position: .front) != nil
    }
    static var permission: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }

    init() {
        camera.backgroundColor = .black
        camera.isOpaque = true
        camera.contentMode = .redraw
        // The engine delivers updates on the main thread.
        camera.onUpdate = { [weak self] r in MainActor.assumeIsolated { self?.receive(r) } }
        camera.onFrozenFrameChanged = { [weak self] in MainActor.assumeIsolated { self?.frozenFrameVersion += 1 } }
    }

    /// Fit confirmed by fresh image observations on both sides (required for removal guidance).
    var isLocked: Bool { state == .locked }
    /// A fit exists and follows the face mesh, even if one side is momentarily unconfirmed.
    var hasFit: Bool { state == .locked || (state == .obscured && lockGeneration > 0) }

    func start() {
        guard !isRunning, !fixtureMode else { return }
        isRunning = true
        stateSince = Date()
        camera.start()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        camera.enableStrayFinder(false)
        camera.activeSide = nil
        camera.zoom = 1
        camera.fillColor = nil
        capturingStill = false
        camera.stop()
        state = .idle; progress = 0; hint = nil; result = nil
        cue = ScanCue(state: .idle, progress: 0, hint: nil); pendingCue = nil
    }

    /// Restart from setup: discard the current lock and calibration.
    func restart() {
        let wasRunning = isRunning
        stop()
        if wasRunning || !fixtureMode { start() }
    }

    func recalibrate() { camera.recalibrate() }

    private func receive(_ r: TrackingResult) {
        let previous = state
        result = r
        progress = r.progress
        hint = r.guidance
        if r.state != previous {
            state = r.state
            stateSince = Date()
            // A fresh fit, not a re-confirmation after a brief .obscured, starts a new lock generation.
            if r.state == .locked && previous != .obscured { lockGeneration += 1 }
        }
        updateTimes.append(Date())
        if updateTimes.count > 30 { updateTimes.removeFirst(updateTimes.count - 30) }
        updateCue()
        announceIfNeeded()
    }

    private func updateCue() {
        let next = ScanCue(state: state, progress: progress, hint: hint)
        guard next != cue else { pendingCue = nil; return }
        let debounced: Set<ScanCue.Kind> = [.holding, .turning]
        // State changes (lock, loss, permission, interruption) show immediately; hold hints settle first.
        guard debounced.contains(next.kind) && debounced.contains(cue.kind) else {
            cue = next; pendingCue = nil; return
        }
        if let pending = pendingCue, pending.cue == next {
            if Date().timeIntervalSince(pending.since) >= 0.7 { cue = next; pendingCue = nil }
        } else {
            pendingCue = (next, Date())
        }
    }

    /// Announce scan state transitions to VoiceOver once per change.
    private func announceIfNeeded() {
        let c = cue
        guard c.kind != lastAnnounced?.kind || c.title != lastAnnounced?.title else { return }
        lastAnnounced = c
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .announcement, argument: c.title)
    }

    var updatesPerSecond: Double {
        guard let first = updateTimes.first, let last = updateTimes.last, updateTimes.count > 1 else { return 0 }
        let span = last.timeIntervalSince(first)
        return span > 0 ? Double(updateTimes.count - 1) / span : 0
    }

    // MARK: Capture helpers

    /// Takes a full-resolution photo while the wearer keeps facing the phone, retrying if they moved.
    /// `done(true)` means a steady still is ready for `beginEditing`; false falls back to the video frame.
    func captureSteadyStill(maxAttempts: Int = 3, done: @escaping (Bool) -> Void) {
        capturingStill = true
        stillRetry = false
        var attempt = 0
        func tryOnce() {
            attempt += 1
            camera.captureStill { [weak self] ok in
                MainActor.assumeIsolated {
                    guard let self, self.capturingStill else { return }
                    if ok || attempt >= maxAttempts || !self.hasFit {
                        self.capturingStill = false
                        if ok { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        done(ok)
                        return
                    }
                    self.stillRetry = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { tryOnce() }
                }
            }
        }
        tryOnce()
    }

    func cancelStillCapture() { capturingStill = false }

    /// Frozen, upright, unmirrored frame with contours in its pixel space.
    func freeze() -> FrozenFrame? {
        guard state == .locked, let captured = camera.captureFrame(), let r = result else { return nil }
        let image = captured.0, contours = captured.1
        var metrics: NeutralMetrics?
        if let m = r.measurements, m.left.count == 5, m.right.count == 5 {
            metrics = NeutralMetrics(left: m.left, right: m.right, residualPixels: r.residualPixels)
        }
        return FrozenFrame(image: image, contours: contours, metrics: metrics, viewSnapshot: camera.snapshot(), date: Date())
    }

    /// View-space points → upright pixel space of the current frame.
    func pixel(fromView p: CGPoint) -> CGPoint? {
        guard let t = camera.imageToViewTransform() else { return nil }
        return p.applying(t.inverted())
    }
}

/// A frozen accepted frame and its exact projection.
struct FrozenFrame {
    let image: CGImage
    /// Anatomical left then right, upper edge medial→lateral then reversed lower edge, image pixels.
    let contours: [[CGPoint]]
    /// Neutral measurements at the accepted frame (nil when the engine had none).
    let metrics: NeutralMetrics?
    let viewSnapshot: UIImage?
    let date: Date
    /// The wearer confirmed or corrected this outline on the frozen, zoomed frame.
    var userVerified = false

    var size: CGSize { CGSize(width: image.width, height: image.height) }
    func verified() -> FrozenFrame { var f = self; f.userVerified = true; return f }

    /// Bounding box around both contours.
    var browBounds: CGRect? {
        let pts = contours.joined()
        guard let minX = pts.map(\.x).min(), let maxX = pts.map(\.x).max(),
              let minY = pts.map(\.y).min(), let maxY = pts.map(\.y).max() else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

/// User-facing scan cue derived from the engine's state and the specific failed check.
struct ScanCue: Equatable {
    enum Kind: Hashable { case idle, setup, permission, unsupported, holding, turning, locked, covered, paused, failed }
    let kind: Kind
    let title: String
    let detail: String?
    let symbol: String

    init(state: TrackingState, progress: Float, hint: String?) {
        switch state {
        case .idle:
            self = ScanCue(.idle, String(localized: "Starting camera…"), nil, "camera")
        case .permissionDenied:
            self = ScanCue(.permission, String(localized: "Camera access is off"), String(localized: "Allow camera access in Settings to check your brows."), "camera")
        case .unsupported:
            self = ScanCue(.unsupported, String(localized: "This iPhone isn't supported"), String(localized: "Even needs a Face ID front camera."), "faceid")
        case .lookingForFace:
            self = ScanCue(.setup, String(localized: "Bring your face into the frame"), String(localized: "Hold the phone at eye height."), "person.crop.square")
        case .holdStill:
            self = ScanCue.holdCue(hint: hint, progress: progress)
        case .turnSlowly:
            self = ScanCue(.turning, String(localized: "Turn slightly left, then right"), String(localized: "Slowly, just a little each way."), "arrow.left.and.right")
        case .locked:
            self = ScanCue(.locked, String(localized: "Locked"), nil, "checkmark.circle")
        case .obscured:
            self = ScanCue(.covered, String(localized: "Keep both brows uncovered"), String(localized: "Move your hand or hair away from your brows."), "hand.raised")
        case .interrupted:
            self = ScanCue(.paused, String(localized: "Camera paused"), String(localized: "Return to Even to continue."), "pause.circle")
        case .failed(let message):
            self = ScanCue(.failed, String(localized: "Tracking stopped"), message, "exclamationmark.triangle")
        }
    }

    private init(_ kind: Kind, _ title: String, _ detail: String?, _ symbol: String) {
        self.kind = kind; self.title = title; self.detail = detail; self.symbol = symbol
    }

    /// Maps the engine's specific failing condition to one instruction at a time.
    private static func holdCue(hint: String?, progress: Float) -> ScanCue {
        guard let hint else {
            return progress > 0
                ? ScanCue(.holding, String(localized: "Hold still"), String(localized: "Keep your forehead relaxed."), "timer")
                : ScanCue(.holding, String(localized: "Hold still"), nil, "timer")
        }
        let h = hint.lowercased()
        if h.contains("farther") || h.contains("away") {
            return ScanCue(.holding, String(localized: "Move the phone a little farther away"), String(localized: "About 30–40 cm, a forearm's length."), "arrow.up.and.down")
        }
        if h.contains("closer") {
            return ScanCue(.holding, String(localized: "Bring the phone a little closer"), String(localized: "About 30–40 cm, a forearm's length."), "arrow.up.and.down")
        }
        if h.contains("left brow") {
            return ScanCue(.holding, String(localized: "Your left brow isn't clear"), String(localized: "Turn toward the light and move hair away from it."), "sun.max")
        }
        if h.contains("right brow") {
            return ScanCue(.holding, String(localized: "Your right brow isn't clear"), String(localized: "Turn toward the light and move hair away from it."), "sun.max")
        }
        if h.contains("light") {
            return ScanCue(.holding, String(localized: "Move into even light"), String(localized: "Face a window or lamp so both brows are lit."), "sun.max")
        }
        if h.contains("straight") {
            return ScanCue(.holding, String(localized: "Look straight at the phone"), nil, "eye")
        }
        if h.contains("relax") {
            return ScanCue(.holding, String(localized: "Relax your forehead"), String(localized: "Let your brows rest naturally."), "face.smiling")
        }
        if h.contains("uncovered") {
            return ScanCue(.covered, String(localized: "Keep both brows uncovered"), nil, "hand.raised")
        }
        if h.contains("hold still") {
            return ScanCue(.holding, String(localized: "Hold still"), nil, "timer")
        }
        return ScanCue(.holding, hint, nil, "timer")
    }
}
