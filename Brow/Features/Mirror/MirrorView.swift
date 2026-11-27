import BrowTracking
import SwiftUI

struct MirrorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var session: MirrorSessionMachine?
    @State private var voice = VoiceGuide()
    @State private var listening = false
    @State private var voiceAvailable = false
    @State private var zoomed = false
    @State private var strayFinder = false
    @State private var fitState: FitState = .waiting
    @State private var handledLock = 0

    enum FitState: Equatable { case waiting, confirm, ready, failed }

    private var camera: CameraController { model.camera }
    private var prefs: Preferences { model.prefs }
    private var growOut: Bool { prefs.isGrowOut }

    var body: some View {
        ZStack {
            LockGate(controller: camera) {
                content
            }
            if !camera.hasFit {
                VStack {
                    HStack { CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { close() }; Spacer() }
                        .padding(.horizontal, 16)
                    Spacer()
                    if session != nil {
                        Text("Paused — hold still to continue. Your step is kept.")
                            .font(.subheadline).foregroundStyle(.white)
                            .padding(10).background(.black.opacity(0.55), in: Capsule()).padding(.bottom, 40)
                    }
                }
            }
        }
        .onAppear {
            setup()
            if camera.isLocked { onLock(camera.lockGeneration) }
        }
        .onDisappear { voice.stop(); camera.camera.enableStrayFinder(false) }
        .onChange(of: camera.lockGeneration) { _, g in onLock(g) }
        .onChange(of: camera.hasFit) { _, fit in
            // Pause only when the fit is lost, not when one side is briefly unconfirmed.
            if fit { session?.resume(locked: true); narrate() } else { session?.pause(); voice.stopListening() }
        }
    }

    // MARK: Setup

    private func setup() {
        let answers = prefs.effectiveAnswers
        session = MirrorSessionMachine(steps: [
            .left: GuideBuilder.steps(for: .left, answers: answers, growOut: growOut),
            .right: GuideBuilder.steps(for: .right, answers: answers, growOut: growOut)
        ])
        voice.onNext = { token in advance(token) }
        voice.onListeningChange = { listening = $0 }
        Task {
            await voice.prepare()
            voiceAvailable = voice.availability == .available
        }
    }

    private func onLock(_ generation: Int) {
        guard generation > handledLock else { return }
        handledLock = generation
        // A new lock invalidates any previous registration: re-register the saved shape.
        if let profile = model.selectedProfile, let revision = profile.current, profile.isCompatible {
            fitState = camera.camera.restore(revision.engineProfile) ? .confirm : .failed
            camera.camera.fillColor = profile.shade.map { $0.uiColor.withAlphaComponent($0.intensity) }
        } else {
            let delay = model.adoptVerifiedIfNeeded() ? 0.5 : 0
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { camera.apply(prefs.design) }
            fitState = .confirm
        }
        camera.camera.activeSide = session?.activeSide?.engine
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch fitState {
        case .waiting, .confirm:
            fitCheck
        case .failed:
            refitPrompt
        case .ready:
            guide
        }
    }

    private var fitCheck: some View {
        VStack(spacing: 12) {
            topControls
            Spacer()
            Text("Does the outline sit on your brows?").font(.headline).foregroundStyle(.white)
                .padding(12).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Button("Refit") { fitState = .waiting; camera.recalibrate() }.buttonStyle(CameraControlStyle())
                Button("Yes, start") { fitState = .ready; narrate() }.buttonStyle(CameraControlStyle())
            }
            .padding(.bottom, 32)
        }
    }

    private var refitPrompt: some View {
        VStack(spacing: 12) {
            topControls
            Spacer()
            Text("Your saved shape couldn't be fitted to this scan. Face the phone in even light and try again, or redesign your shape.")
                .multilineTextAlignment(.center).foregroundStyle(.white)
                .padding(12).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Button("Try again") { fitState = .waiting; camera.recalibrate() }.buttonStyle(CameraControlStyle())
                Button("Redesign") { model.go(.picker, replace: true) }.buttonStyle(CameraControlStyle())
            }
            .padding(.bottom, 32)
        }
    }

    private var guide: some View {
        ZStack {
            // Tap-to-advance surface sits under the controls so controls never advance by accident.
            Color.clear.contentShape(Rectangle())
                .onTapGesture { advance(session?.token ?? "") }
                .accessibilityElement()
                .accessibilityLabel("Next step")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { advance(session?.token ?? "") }
            VStack(spacing: 10) {
                topControls
                stepCard
                Spacer()
                bottomControls
            }
        }
    }

    private var topControls: some View {
        HStack(spacing: 8) {
            CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { close() }
            Spacer()
            if fitState == .ready {
                CameraIconButton(title: String(localized: "Previous step"), symbol: "chevron.backward") {
                    session?.back(); syncSide(); narrate()
                }
                CameraIconButton(title: String(localized: "Switch brow"), symbol: "arrow.left.arrow.right") {
                    session?.switchSide(); syncSide(); narrate()
                }
                CameraIconButton(title: zoomed ? String(localized: "Full face") : String(localized: "Zoom"),
                                 symbol: zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass") { toggleZoom() }
                CameraIconButton(title: prefs.soundEnabled ? String(localized: "Mute instructions") : String(localized: "Speak instructions"),
                                 symbol: prefs.soundEnabled ? "speaker.wave.2" : "speaker.slash") {
                    model.store.updatePreferences { $0.soundEnabled.toggle() }
                }
                if voiceAvailable {
                    CameraIconButton(title: prefs.voiceEnabled ? String(localized: "Stop listening for next") : String(localized: "Listen for next"),
                                     symbol: prefs.voiceEnabled ? "mic" : "mic.slash") {
                        model.store.updatePreferences { $0.voiceEnabled.toggle() }
                        if !prefs.voiceEnabled { voice.stopListening() } else { narrate() }
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 8)
    }

    @ViewBuilder private var stepCard: some View {
        if let session {
            VStack(spacing: 6) {
                Text(stepTitle(session)).font(.headline)
                if let detail = stepDetail(session) { Text(detail).font(.subheadline).multilineTextAlignment(.center) }
                if listening { Label("Say \u{201C}next\u{201D}", systemImage: "waveform").font(.caption) }
                if camera.state == .obscured {
                    Label("Keep the active brow uncovered", systemImage: "hand.raised").font(.caption)
                }
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
            .id(session.token)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: session.token)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var bottomControls: some View {
        if let session {
            VStack(spacing: 10) {
                switch session.phase {
                case .pickSide:
                    HStack {
                        ForEach(Side.allCases) { side in
                            Button("Start with \(side.shortTitle.lowercased())") {
                                self.session?.choose(side); syncSide(); narrate()
                            }
                            .buttonStyle(CameraControlStyle())
                        }
                    }
                case .rescanInvite, .finished:
                    Button("Check my symmetry") { finishSession(); model.beginCheck() }.buttonStyle(PrimaryButtonStyle())
                    Button("Done") { finishSession(); model.resetTo(.home) }.buttonStyle(CameraControlStyle())
                default:
                    if strayFinderAllowed {
                        Toggle(isOn: $strayFinder) { Label("Stray Finder · Beta", systemImage: "sparkle.magnifyingglass") }
                            .toggleStyle(.button).buttonStyle(CameraControlStyle())
                            .onChange(of: strayFinder) { _, on in
                                if on {
                                    model.require(.strayFinder) { camera.camera.enableStrayFinder(true) }
                                    if !model.access.isPremium { strayFinder = false }
                                } else {
                                    camera.camera.enableStrayFinder(false)
                                }
                            }
                        if strayFinder {
                            Text("Highlights are hints, not instructions. Look closely before removing anything. No highlight doesn't mean no strays.")
                                .font(.caption).foregroundStyle(.white).multilineTextAlignment(.center)
                        }
                    }
                    Text("Tap anywhere or say \u{201C}next\u{201D}").font(.caption).foregroundStyle(.white.opacity(0.85))
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 28)
        }
    }

    /// Removal-oriented overlay is never offered during grow-out or when removal is suppressed.
    private var strayFinderAllowed: Bool {
        prefs.removalAllowed && !growOut && zoomed && camera.hasFit
    }

    private func stepTitle(_ s: MirrorSessionMachine) -> String {
        switch s.phase {
        case .pickSide: String(localized: "Which brow first?")
        case .confirmOutline(let side): String(localized: "\(side.title): check the outline")
        case .step: s.currentStep?.instruction ?? ""
        case .switchSide(let side): String(localized: "\(side.title) done. Switch to your \(side.other.shortTitle.lowercased()) brow.")
        case .rescanInvite: String(localized: "Both brows done")
        case .finished: String(localized: "All done")
        }
    }

    private func stepDetail(_ s: MirrorSessionMachine) -> String? {
        switch s.phase {
        case .confirmOutline: String(localized: "Make sure the outline sits where you want it before you start.")
        case .step: s.currentStep?.tool.map { String(localized: "Tool: \($0.title)") }
        case .rescanInvite: String(localized: "Run a free symmetry check to see the result.")
        default: nil
        }
    }

    // MARK: Actions

    /// Spoken "next" and a simultaneous tap carry the same token, so only one advances.
    private func advance(_ token: String) {
        guard camera.hasFit, fitState == .ready, var s = session else { return }
        guard s.advance(token: token) else { return }
        session = s
        syncSide()
        narrate()
        if s.phase == .rescanInvite { scheduleReminder() }
    }

    private func narrate() {
        guard fitState == .ready, let session, camera.hasFit else { return }
        let text = [stepTitle(session), stepDetail(session)].compactMap { $0 }.joined(separator: ". ")
        let listen = prefs.voiceEnabled && voiceAvailable
        voice.narrate(text, token: session.token, sound: prefs.soundEnabled, listen: listen)
    }

    private func syncSide() {
        let side = session?.activeSide
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            camera.camera.activeSide = side?.engine
        }
    }

    /// Zoom applies one crop to camera and geometry; stepped over 180 ms so both move together.
    private func toggleZoom() {
        model.require(.zoom) {
            zoomed.toggle()
            if !zoomed { strayFinder = false; camera.camera.enableStrayFinder(false) }
            if camera.camera.activeSide == nil { camera.camera.activeSide = (session?.activeSide ?? .left).engine }
            let target: CGFloat = zoomed ? 2 : 1
            let start = camera.camera.zoom
            guard !reduceMotion else { camera.camera.zoom = target; return }
            for i in 1...6 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03 * Double(i)) {
                    let f = CGFloat(i) / 6, eased = 1 - pow(1 - f, 2)
                    camera.camera.zoom = start + (target - start) * eased
                }
            }
        }
    }

    private func scheduleReminder() {
        guard let profile = model.selectedProfile, let days = prefs.reminder.days else { return }
        Task { await model.reminders.schedule(profile: profile.id, name: profile.name, days: days, growOut: growOut) }
    }

    private func finishSession() {
        voice.stop()
        camera.camera.enableStrayFinder(false)
        camera.camera.zoom = 1
        camera.camera.activeSide = nil
    }

    private func close() {
        finishSession()
        model.back()
    }
}
