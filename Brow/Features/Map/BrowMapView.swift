import SwiftUI

struct BrowMapView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var divider: CGFloat = 0.5
    @State private var drawn: CGFloat = 0
    @State private var working = false
    @State private var failed = false
    @State private var handledLock = 0

    var body: some View {
        ZStack {
            if let map = model.map {
                mapView(map)
            } else {
                LockGate(controller: model.camera) {
                    VStack {
                        Spacer()
                        if failed { failure } else { ProgressView("Drawing your map…").tint(.white).foregroundStyle(.white) }
                        Spacer()
                    }
                }
                VStack {
                    HStack { CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }; Spacer() }
                        .padding(.horizontal, 16)
                    Spacer()
                }
            }
        }
        .onAppear {
            #if DEBUG
            if model.camera.fixtureMode, model.map == nil { model.map = Self.fixtureMap() }
            #endif
            tryCompute()
        }
        .onChange(of: model.camera.lockGeneration) { _, _ in tryCompute() }
        .onChange(of: model.camera.isLocked) { _, locked in if locked { tryCompute() } }
    }

    private var failure: some View {
        VStack(spacing: 12) {
            Text("Your guide lines couldn't be placed automatically. Look straight at the phone with your eyes open, in even light.")
                .multilineTextAlignment(.center).foregroundStyle(.white)
            Button { failed = false; handledLock = 0; tryCompute() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                .buttonStyle(CameraControlStyle())
            Button("Skip the map") { continueToPicker() }.buttonStyle(CameraControlStyle())
        }
        .padding(16).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
        .padding(24)
    }

    /// On a neutral locked frame: snapshot, compute lines once (installs the proposed shape), snapshot again.
    /// Retries on the next frames before reporting failure, since a single frame may lack a clear pupil.
    private func tryCompute(attempt: Int = 0) {
        let camera = model.camera
        guard model.map == nil, !failed else { return }
        if attempt == 0 {
            guard !working, camera.hasFit, camera.lockGeneration > handledLock else { return }
            handledLock = camera.lockGeneration
            working = true
            // Map from the wearer-verified outline when one exists.
            if model.adoptVerifiedIfNeeded() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { tryCompute(attempt: 1) }
                return
            }
        }
        guard camera.isLocked, let before = camera.camera.snapshot(), let lines = camera.camera.mappingLines(apply: true) else {
            if attempt < 12 && camera.hasFit {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { tryCompute(attempt: attempt + 1) }
            } else {
                working = false; failed = true
            }
            return
        }
        let pixelLines = lines.map { side in side.compactMap { a, b -> (CGPoint, CGPoint)? in
            guard let pa = camera.pixel(fromView: a), let pb = camera.pixel(fromView: b) else { return nil }
            return (pa, pb)
        } }
        let size = camera.camera.bounds.size
        let frame = camera.freeze()
        // Wait for the engine to publish the proposed shape before the second snapshot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            working = false
            let after = camera.camera.snapshot() ?? before
            model.map = BrowMapSnapshot(before: before, after: after, viewSize: size, viewLines: lines,
                                        pixelLines: pixelLines, frame: camera.freeze() ?? frame)
        }
    }

    private func mapView(_ map: BrowMapSnapshot) -> some View {
        GeometryReader { geo in
            ZStack {
                Image(uiImage: map.before).resizable().frame(width: geo.size.width, height: geo.size.height)
                Image(uiImage: map.after).resizable().frame(width: geo.size.width, height: geo.size.height)
                    .mask(alignment: .leading) { Rectangle().frame(width: geo.size.width * divider) }
                MapLines(lines: map.viewLines, progress: drawn,
                         scale: CGSize(width: geo.size.width / max(1, map.viewSize.width), height: geo.size.height / max(1, map.viewSize.height)))
                    .allowsHitTesting(false)
                Rectangle().fill(.white).frame(width: 2).position(x: geo.size.width * divider, y: geo.size.height / 2)
                    .accessibilityHidden(true)
                Circle().fill(.white).frame(width: 36, height: 36)
                    .overlay(Image(systemName: "arrow.left.and.right").foregroundStyle(.black))
                    .position(x: geo.size.width * divider, y: geo.size.height * 0.62)
                    .accessibilityElement()
                    .accessibilityLabel("Before and after divider")
                    .accessibilityValue("\(Int(divider * 100)) percent proposed shape")
                    .accessibilityAdjustableAction { d in divider = (divider + (d == .increment ? 0.1 : -0.1)).clamped(to: 0...1) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { divider = ($0.location.x / geo.size.width).clamped(to: 0...1) })
            .overlay(alignment: .top) { header }
            .overlay(alignment: .bottom) { actions(map) }
        }
        .ignoresSafeArea()
        .onAppear {
            if reduceMotion { drawn = 1 } else { withAnimation(.easeOut(duration: 0.35)) { drawn = 1 } }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack {
                CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.map = nil; model.resetTo(.home) }
                Spacer()
            }
            Text("Your Brow Map").font(.title2.weight(.bold)).foregroundStyle(.white)
            Text("Lines from the side of your nose through the outer iris and eye corner mark the start, arch and tail. Drag to compare.")
                .font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.white)
        }
        .padding(.horizontal, 16).padding(.top, 56).padding(.bottom, 12)
        .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom))
    }

    private func actions(_ map: BrowMapSnapshot) -> some View {
        VStack(spacing: 10) {
            Button("Continue") { continueToPicker() }
                .buttonStyle(PrimaryButtonStyle())
                .accessibilityIdentifier("mapContinue")
            HStack(spacing: 10) {
                Button { exportArtist(map) } label: { Label("For my artist", systemImage: "square.and.arrow.up") }
                    .buttonStyle(CameraControlStyle())
                Button { model.go(.picker) } label: { Label("Try my free style", systemImage: "wand.and.stars") }
                    .buttonStyle(CameraControlStyle())
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 36)
    }

    private func continueToPicker() {
        model.require(.premiumStyle, from: .map) { model.go(.picker) }
    }

    private func exportArtist(_ map: BrowMapSnapshot) {
        guard let frame = map.frame else { return }
        model.exportRequest = .artist(ShareLayout(kind: .artist, frame: frame, outputSize: ShareLayout.artistSize,
                                                  styleName: String(localized: "Brow Map"), guideLines: map.pixelLines, date: frame.date))
    }

    #if DEBUG
    static func fixtureMap() -> BrowMapSnapshot? {
        guard let frame = Fixtures.frozenFrame() else { return nil }
        let still = ShareLayout(kind: .artist, frame: frame, outputSize: CGSize(width: 390, height: 844)).renderStill()
        return BrowMapSnapshot(before: still, after: still, viewSize: CGSize(width: 390, height: 844), viewLines: [], pixelLines: [], frame: frame)
    }
    #endif
}

struct MapLines: View, Animatable {
    let lines: [[(CGPoint, CGPoint)]]
    var progress: CGFloat
    let scale: CGSize
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { ctx, _ in
            for side in lines {
                for (a, b) in side {
                    let start = CGPoint(x: a.x * scale.width, y: a.y * scale.height)
                    let end = CGPoint(x: b.x * scale.width, y: b.y * scale.height)
                    let p = CGPoint(x: start.x + (end.x - start.x) * progress, y: start.y + (end.y - start.y) * progress)
                    var path = Path(); path.move(to: start); path.addLine(to: p)
                    ctx.stroke(path, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    ctx.stroke(path, with: .color(Theme.rose), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 5]))
                }
            }
        }
    }
}
