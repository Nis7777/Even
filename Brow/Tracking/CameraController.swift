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
    }

    var isLocked: Bool { state == .locked }
    var cue: ScanCue { ScanCue(state: state, progress: progress, hint: hint) }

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
        camera.stop()
        state = .idle; progress = 0; hint = nil; result = nil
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
            if r.state == .locked { lockGeneration += 1 }
        }
        updateTimes.append(Date())
        if updateTimes.count > 30 { updateTimes.removeFirst(updateTimes.count - 30) }
        announceIfNeeded()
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

    var size: CGSize { CGSize(width: image.width, height: image.height) }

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
    enum Kind: Equatable { case idle, setup, permission, unsupported, holding, turning, locked, covered, paused, failed }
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
                ? ScanCue(.holding, String(localized: "Hold still"), String(localized: "Relax your forehead."), "timer")
                : ScanCue(.holding, String(localized: "Hold still"), nil, "timer")
        }
        if hint.contains("30") || hint.localizedCaseInsensitiveContains("away") {
            return ScanCue(.holding, String(localized: "Move to 30–40 cm away"), String(localized: "About a forearm's length from your face."), "arrow.up.and.down")
        }
        if hint.localizedCaseInsensitiveContains("light") {
            return ScanCue(.holding, String(localized: "Move into even light"), String(localized: "Face a window or lamp so both brows are lit."), "sun.max")
        }
        if hint.localizedCaseInsensitiveContains("straight") || hint.localizedCaseInsensitiveContains("relax") {
            return ScanCue(.holding, String(localized: "Look straight ahead and hold still"), String(localized: "Relax your forehead."), "eye")
        }
        return ScanCue(.holding, hint, nil, "timer")
    }
}
