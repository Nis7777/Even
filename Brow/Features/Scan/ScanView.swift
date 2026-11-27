import BrowTracking
import SwiftUI

struct ScanView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage: Stage = .setup
    @State private var handledLock = 0
    @State private var edited = false
    @State private var lostDuringReview = false

    enum Stage: Equatable { case setup, live, manual, review(Side) }

    private var camera: CameraController { model.camera }

    var body: some View {
        ZStack {
            switch stage {
            case .setup:
                ScanSetupCard { stage = .live }
                    .transition(.opacity)
            case .manual:
                ManualPlacementView(controller: camera) { stage = .live }
            case .review(let side):
                review(side)
            case .live:
                live
            }
        }
        .onChange(of: camera.lockGeneration) { _, generation in beginReview(generation) }
        .onChange(of: camera.state) { _, state in
            if state == .permissionDenied { model.go(.permissionDenied, replace: true) }
            if state == .unsupported { model.go(.unsupported, replace: true) }
            // Losing the face while the frame is frozen ends the review; the fit must be redone.
            if case .review = stage, !camera.camera.isEditing, !camera.hasFit {
                resetView(); stage = .live; lostDuringReview = true
            }
        }
        .alert("Tracking was lost", isPresented: $lostDuringReview) {
            Button("OK", role: .cancel) {}
        } message: { Text("Hold still again for a moment and we'll pick up from there.") }
    }

    private var live: some View {
        ZStack {
            ScanOverlay(controller: camera)
            VStack {
                HStack {
                    CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }
                    Spacer()
                    #if DEBUG
                    CameraIconButton(title: "Debug overlay", symbol: "ladybug") { camera.debugOverlay.toggle() }
                    #endif
                    CameraIconButton(title: String(localized: "Setup help"), symbol: "questionmark") { stage = .setup }
                }
                .padding(.horizontal, 16)
                Spacer()
                if camera.debugOverlay { HStack { TrackingDebugOverlay(controller: camera); Spacer() }.padding(.horizontal) }
                bottomActions
            }
        }
    }

    @ViewBuilder private var bottomActions: some View {
        VStack(spacing: 10) {
            if stuck {
                Button { if camera.camera.beginManualPlacement() { stage = .manual } } label: {
                    Label("Place brows by hand", systemImage: "hand.point.up.left")
                }
                .buttonStyle(CameraControlStyle())
                .accessibilityHint("Mark the start, arch and tail of each brow yourself.")
            }
            if camera.cue.kind == .failed || camera.cue.kind == .paused {
                Button { camera.restart() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    .buttonStyle(CameraControlStyle())
            }
            #if DEBUG
            if camera.fixtureMode {
                Button("Simulate lock (fixture)") {
                    if let frame = Fixtures.frozenFrame() { model.completeScan(frame) }
                }
                .buttonStyle(CameraControlStyle())
                .accessibilityIdentifier("simulateLock")
            }
            #endif
        }
        .padding(.bottom, 32)
    }

    /// Offer manual placement when the light/contrast check keeps failing.
    private var stuck: Bool {
        camera.state == .holdStill && camera.cue.symbol == "sun.max" && Date().timeIntervalSince(camera.stateSince) > 6
    }

    // MARK: Review on the frozen, zoomed frame

    private func review(_ side: Side) -> some View {
        ZStack {
            OutlineEditor(controller: camera, side: side, onStale: { resetView(); stage = .live; lostDuringReview = true },
                          onEdit: { edited = true })
                .id(side)
            VStack(spacing: 10) {
                VStack(spacing: 4) {
                    Text(side == .left ? "Check your left brow" : "Check your right brow").font(.headline)
                    Text("The outline should hug the hairs, not the skin around them. Drag a dot to correct it.")
                        .font(.subheadline).multilineTextAlignment(.center)
                }
                .foregroundStyle(.white)
                .padding(12)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16).padding(.top, 60)
                Spacer()
                HStack(spacing: 10) {
                    Button { restartScan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                        .buttonStyle(CameraControlStyle())
                    Button { advanceReview(from: side) } label: {
                        Text(side == .left ? "Looks right · Next brow" : "Looks right · Done").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .accessibilityIdentifier("confirmOutline")
                }
                .padding(.horizontal, 16).padding(.bottom, 36)
            }
        }
        .ignoresSafeArea()
    }

    /// On a fresh lock, freeze the frame and zoom onto the first brow for confirmation.
    private func beginReview(_ generation: Int) {
        guard generation > handledLock, camera.isLocked, stage == .live else { return }
        handledLock = generation
        guard camera.camera.beginEditing(sharpest: true) else { return }
        edited = false
        focus(.left)
        stage = .review(.left)
    }

    private func focus(_ side: Side) {
        camera.camera.activeSide = side.engine
        camera.camera.zoom = 2.4
    }

    private func resetView() {
        camera.camera.zoom = 1
        camera.camera.activeSide = nil
    }

    private func advanceReview(from side: Side) {
        if side == .left {
            focus(.right)
            stage = .review(.right)
            return
        }
        // Capture the frozen frame with its exact (possibly corrected) projection, then adopt it.
        resetView()
        guard var frame = camera.freeze() else { restartScan(); return }
        if edited {
            guard let m = camera.camera.commitEditedBaseline(), m.left.count == 5, m.right.count == 5 else { restartScan(); return }
            frame = FrozenFrame(image: frame.image, contours: frame.contours,
                                metrics: NeutralMetrics(left: m.left, right: m.right,
                                                        residualPixels: frame.metrics?.residualPixels ?? [nil, nil]),
                                viewSnapshot: frame.viewSnapshot, date: frame.date, userVerified: true)
        } else {
            camera.camera.endEditing()
            frame = frame.verified()
        }
        if !model.completeScan(frame) { stage = .live }
    }

    private func restartScan() {
        resetView()
        camera.camera.endEditing()
        camera.recalibrate()
        stage = .live
    }
}

/// First pre-scan instruction and calibration help. Hidden during live capture.
struct ScanSetupCard: View {
    let start: () -> Void
    var body: some View {
        CreamScreen {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Image("ScanSetup")
                        .resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityHidden(true)
                    Text("Before you start").font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                    setupRow("iphone", String(localized: "Hold your phone at eye height, about 30–40 cm away."))
                    setupRow("sun.max", String(localized: "Face even light, like a window. Avoid a bright light behind you."))
                    setupRow("scissors", String(localized: "Pull hair and glasses away from your brows and forehead."))
                    setupRow("face.smiling", String(localized: "Relax your face and hold still for about two seconds."))
                }
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                Button("Start", action: start)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.horizontal, 24).padding(.bottom, 12)
                    .accessibilityIdentifier("startScan")
            }
        }
    }

    private func setupRow(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).frame(width: 28).foregroundStyle(Theme.roseText).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Manual start/arch/tail placement and thickness on the frozen tracked frame.
struct ManualPlacementView: View {
    let controller: CameraController
    let done: () -> Void
    @State private var handles: [[CGPoint]] = []
    @State private var thickness: [CGFloat] = [14, 14]
    @State private var failed = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Canvas { ctx, _ in
                    for side in handles {
                        guard side.count == 3 else { continue }
                        var path = Path(); path.addLines(side)
                        ctx.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    }
                }
                .allowsHitTesting(false)
                ForEach(0..<handles.count, id: \.self) { s in
                    ForEach(0..<handles[s].count, id: \.self) { i in
                        Circle().fill(Theme.rose).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                            .position(handles[s][i])
                            .gesture(DragGesture().onChanged { handles[s][i] = $0.location })
                            .accessibilityLabel(label(side: s, index: i))
                            .accessibilityAdjustableAction { dir in
                                handles[s][i].x += dir == .increment ? 2 : -2
                            }
                    }
                }
                VStack(spacing: 10) {
                    Text("Drag the dots to the start, arch and tail of each brow.")
                        .font(.headline).multilineTextAlignment(.center)
                        .padding(12).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                    Spacer()
                    ForEach(Side.allCases) { side in
                        HStack {
                            Text("\(side.shortTitle) thickness").foregroundStyle(.white)
                            Slider(value: $thickness[side.engineIndex], in: 6...30)
                        }
                        .padding(.horizontal, 12)
                        .background(.black.opacity(0.45), in: Capsule())
                    }
                    if failed {
                        Text("Those points couldn't be placed on your face. Adjust them and try again.")
                            .foregroundStyle(.white).padding(8).background(.red.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
                    }
                    HStack {
                        Button("Cancel") { controller.camera.endEditing(); done() }.buttonStyle(CameraControlStyle())
                        Button("Use these points") {
                            if controller.camera.fitManual(controls: handles, thickness: thickness) { done() } else { failed = true }
                        }
                        .buttonStyle(CameraControlStyle())
                    }
                }
                .padding(.horizontal, 16).padding(.top, 64).padding(.bottom, 32)
            }
            .onAppear { if handles.isEmpty { handles = Self.initial(geo.size) } }
        }
        // Same full-screen frame as the camera view, so handle points are in its view coordinates.
        .ignoresSafeArea()
    }

    /// Wearer-left appears on the screen's right in the mirrored selfie view.
    static func initial(_ size: CGSize) -> [[CGPoint]] {
        let y = size.height * 0.38, w = size.width
        return [[CGPoint(x: w * 0.57, y: y), CGPoint(x: w * 0.71, y: y - 14), CGPoint(x: w * 0.82, y: y + 4)],
                [CGPoint(x: w * 0.43, y: y), CGPoint(x: w * 0.29, y: y - 14), CGPoint(x: w * 0.18, y: y + 4)]]
    }

    private func label(side: Int, index: Int) -> String {
        let s = side == 0 ? String(localized: "Left brow") : String(localized: "Right brow")
        let part = [String(localized: "start"), String(localized: "arch"), String(localized: "tail")][index]
        return "\(s) \(part)"
    }
}
