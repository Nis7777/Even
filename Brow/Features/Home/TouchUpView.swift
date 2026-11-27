import BrowTracking
import SwiftUI

/// Registers a fresh lock to the saved baseline and highlights repeatable added detail outside the contour.
struct TouchUpView: View {
    @Environment(AppModel.self) private var model
    @State private var phase: Phase = .fitting
    @State private var highlights: [CGPoint] = []
    @State private var confirmReplace = false
    @State private var handled = 0

    enum Phase: Equatable { case fitting, confirm, weak, scanning, results, noBaseline }

    private var camera: CameraController { model.camera }
    private var growOut: Bool { model.prefs.isGrowOut }

    var body: some View {
        ZStack {
            LockGate(controller: camera) {
                ZStack {
                    Canvas { ctx, _ in
                        for p in highlights {
                            ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)),
                                       with: .color(Theme.rose), lineWidth: 2.5)
                        }
                    }
                    .allowsHitTesting(false)
                    .ignoresSafeArea()
                    VStack(spacing: 12) {
                        HStack { CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }; Spacer() }
                            .padding(.horizontal, 16)
                        Spacer()
                        panel
                    }
                    .padding(.bottom, 28)
                }
            }
            if !camera.hasFit {
                VStack { HStack { CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }; Spacer() }.padding(16); Spacer() }
            }
        }
        .onChange(of: camera.lockGeneration) { _, g in onLock(g) }
        .onAppear { if camera.isLocked { onLock(camera.lockGeneration) } }
        .onChange(of: camera.isLocked) { _, locked in if !locked { highlights = [] } }
        .confirmationDialog("Replace your touch-up baseline?", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("Replace baseline", role: .destructive) { saveBaseline() }
        } message: { Text("Future touch-ups will compare against your brows as they are now.") }
    }

    @ViewBuilder private var panel: some View {
        VStack(spacing: 10) {
            switch phase {
            case .fitting:
                message(String(localized: "Fitting your saved shape…"))
            case .confirm:
                message(String(localized: "Does the outline sit on your brows?"))
                HStack {
                    Button("Refit") { camera.recalibrate(); phase = .fitting }.buttonStyle(CameraControlStyle())
                    Button("Yes") { startCompare() }.buttonStyle(CameraControlStyle())
                }
            case .weak:
                message(String(localized: "Your saved shape didn't line up well enough to compare. Try again in even light, or just compare the outline by eye."))
                HStack {
                    Button("Try again") { camera.recalibrate(); phase = .fitting }.buttonStyle(CameraControlStyle())
                    Button("Compare by eye") { phase = .results; highlights = [] }.buttonStyle(CameraControlStyle())
                }
            case .scanning:
                message(String(localized: "Hold still — checking just outside your outline…"))
            case .results:
                if growOut {
                    message(String(localized: "Grow-out mode: compare your growth with the outline. Removal hints are off."))
                } else if highlights.isEmpty {
                    message(String(localized: "No clear new hairs found outside your outline. Lighting, makeup and fine hairs can hide them, so look closely too."))
                } else {
                    message(String(localized: "Circles mark new dark detail outside your outline. Check each one in the mirror before doing anything."))
                }
                HStack {
                    Button("Replace baseline") { confirmReplace = true }.buttonStyle(CameraControlStyle())
                    Button("Done") { finish() }.buttonStyle(CameraControlStyle())
                }
            case .noBaseline:
                message(String(localized: "There's no touch-up baseline for this shape yet. Save one now to compare next time."))
                HStack {
                    Button("Save baseline") { saveBaseline() }.buttonStyle(CameraControlStyle())
                    Button("Not now") { finish() }.buttonStyle(CameraControlStyle())
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func message(_ text: String) -> some View {
        Text(text).multilineTextAlignment(.center).foregroundStyle(.white)
            .padding(12).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }

    private func onLock(_ g: Int) {
        guard g > handled, let profile = model.selectedProfile, let revision = profile.current else { return }
        handled = g
        highlights = []
        guard profile.isCompatible, camera.camera.restore(revision.engineProfile) else { phase = .weak; return }
        if growOut, let shade = profile.shade { camera.camera.fillColor = shade.uiColor.withAlphaComponent(shade.intensity) }
        phase = .confirm
    }

    private func startCompare() {
        guard let profile = model.selectedProfile, let revision = profile.current else { return }
        if growOut { phase = .results; return }
        guard let baseline = revision.touchUp else { phase = .noBaseline; return }
        phase = .scanning
        sample(baseline, revision: revision.id, remaining: 3, found: [])
    }

    /// Only present candidates that repeat across successive locked observations.
    private func sample(_ baseline: TouchUpReference, revision: UUID, remaining: Int, found: [[CGPoint]]) {
        guard remaining > 0 else {
            highlights = Self.repeatable(found)
            phase = .results
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard camera.isLocked, let result = camera.camera.touchUpCandidates(baseline, revision: revision) else {
                phase = .weak; return
            }
            sample(baseline, revision: revision, remaining: remaining - 1, found: found + [Array(result.joined())])
        }
    }

    static func repeatable(_ frames: [[CGPoint]]) -> [CGPoint] {
        guard let last = frames.last else { return [] }
        return last.filter { p in
            frames.dropLast().filter { frame in frame.contains { hypot($0.x - p.x, $0.y - p.y) < 8 } }.count >= 1
        }
    }

    private func saveBaseline() {
        guard let profile = model.selectedProfile, let revision = profile.current,
              let reference = camera.camera.touchUpReference(revision: revision.id) else {
            model.alert = .message(String(localized: "Hold still until your brows are locked, then try again.")); return
        }
        try? model.store.replaceTouchUpBaseline(TouchUpReferenceBox(value: reference), profile: profile.id)
        phase = .results
    }

    private func finish() {
        if let profile = model.selectedProfile, let days = model.prefs.reminder.days {
            Task { await model.reminders.schedule(profile: profile.id, name: profile.name, days: days, growOut: growOut) }
        }
        model.resetTo(.home)
    }
}
