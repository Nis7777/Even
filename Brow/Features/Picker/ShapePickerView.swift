import BrowTracking
import SwiftUI

struct ShapePickerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var design = StyleDesign()
    @State private var editingSide: Side = .left
    @State private var tiles: [StyleID: UIImage] = [:]
    @State private var generating = false
    @State private var undoRight: (adjustment: SideAdjustment, shape: BrowShape?)?
    @State private var fillOn = false
    @State private var shade = ShadeSetting.fallback
    @State private var comparing = false
    @State private var fineTuning = false
    @State private var showSave = false
    @State private var staleEdit = false
    @State private var appliedLock = 0

    private var camera: CameraController { model.camera }
    private var premium: Bool { model.access.isPremium }

    var body: some View {
        LockGate(controller: camera) {
            ZStack {
                if fineTuning { HandleEditor(controller: camera, side: editingSide, onStale: { staleEdit = true; fineTuning = false }) }
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    panel
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if !camera.isLocked {
                CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }
                    .padding(.leading, 16).padding(.top, 8)
            }
        }
        .onAppear {
            design = model.prefs.design
            if !premium && !design.style.isFree { design.style = .natural }
            if let s = model.scan.flatMap({ StillAnalysis.browShade($0.frame.image, contours: $0.frame.contours) }) { shade = s }
        }
        .onChange(of: camera.lockGeneration) { _, g in onLock(g) }
        .onChange(of: camera.state) { _, state in
            if fineTuning && state != .locked { camera.camera.endEditing(); fineTuning = false; staleEdit = true }
        }
        .sheet(isPresented: $showSave) { SaveShapeSheet(design: design, shade: fillOn ? shade : nil) }
        .alert("Tracking was interrupted", isPresented: $staleEdit) {
            Button("OK", role: .cancel) {}
        } message: { Text("Your last handle change wasn't applied. Hold still to continue editing.") }
    }

    private func onLock(_ generation: Int) {
        guard camera.isLocked, generation > appliedLock else { return }
        appliedLock = generation
        if model.scan == nil, let frame = camera.freeze(), let s = StillAnalysis.browShade(frame.image, contours: frame.contours) {
            shade = s
        }
        apply()
        if tiles.isEmpty { generateTiles() }
    }

    private func apply() {
        camera.apply(design)
        camera.camera.fillColor = (premium && fillOn) ? shade.uiColor.withAlphaComponent(shade.intensity) : nil
    }

    // MARK: Top

    private var topBar: some View {
        HStack {
            CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }
            Spacer()
            Picker("Brow", selection: $editingSide) {
                ForEach(Side.allCases) { Text($0.shortTitle).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 160)
            .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            Spacer()
            CameraIconButton(title: String(localized: "Save shape"), symbol: "bookmark") {
                model.require(.saveShape) { showSave = true }
            }
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    // MARK: Panel

    private var panel: some View {
        VStack(spacing: 12) {
            tileStrip
            if premium {
                sliders
                HStack(spacing: 8) {
                    Button { mirror() } label: { Label("Copy left brow to right", systemImage: "rectangle.righthalf.inset.filled") }
                        .buttonStyle(CameraControlStyle())
                    if undoRight != nil {
                        Button { undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                            .buttonStyle(CameraControlStyle())
                    }
                }
                HStack(spacing: 8) {
                    Toggle(isOn: $fillOn) { Label("Fill", systemImage: "paintbrush") }
                        .toggleStyle(.button).buttonStyle(CameraControlStyle())
                        .onChange(of: fillOn) { _, _ in apply() }
                    if fillOn {
                        Slider(value: $shade.intensity, in: 0.2...1) { Text("Intensity") }
                            .onChange(of: shade.intensity) { _, _ in apply() }
                    }
                    Button { fineTuning.toggle(); toggleEditing() } label: {
                        Label(fineTuning ? "Done" : "Fine-tune", systemImage: "hand.draw")
                    }
                    .buttonStyle(CameraControlStyle())
                }
            } else {
                Text("Natural is free. Unlock all six styles and per-brow controls.")
                    .font(.footnote).foregroundStyle(.white)
            }
            HStack(spacing: 10) {
                compareButton
                Button { model.require(.mirror) { persistDesign(); model.go(.mirror) } } label: {
                    Label("Use in mirror", systemImage: "camera.viewfinder")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(14)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 10).padding(.bottom, 20)
    }

    private var compareButton: some View {
        Text(comparing ? "Original" : "Compare")
            .font(.headline).foregroundStyle(.white)
            .frame(minWidth: 96, minHeight: 50)
            .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: Theme.corner))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !comparing { comparing = true; camera.camera.useShape(nil) } }
                .onEnded { _ in comparing = false; apply() })
            .accessibilityElement()
            .accessibilityLabel("Compare with your original brows")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { comparing.toggle(); if comparing { camera.camera.useShape(nil) } else { apply() } }
    }

    private var tileStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(StyleID.allCases) { style in
                    Button { choose(style) } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                Group {
                                    if let tile = tiles[style] { Image(uiImage: tile).resizable().scaledToFill() }
                                    else { Color.white.opacity(0.12).overlay(generating ? ProgressView().tint(.white) : nil) }
                                }
                                .frame(width: 96, height: 56).clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(design.style == style ? Theme.rose : .clear, lineWidth: 3))
                                if !style.isFree && !premium { LockedBadge().padding(3) }
                            }
                            Text(style.title).font(.caption).foregroundStyle(.white).lineLimit(2)
                                .frame(width: 96)
                        }
                    }
                    .accessibilityLabel(style.title)
                    .accessibilityHint(style.summary)
                    .accessibilityAddTraits(design.style == style ? .isSelected : [])
                }
            }
        }
    }

    private var sliders: some View {
        let adj = design.adjustment(editingSide)
        return VStack(spacing: 6) {
            AdjustRow(title: String(localized: "Rise"), value: adj.lift, range: SideAdjustment.liftRange, step: 0.01) { v in update { $0.lift = v } }
            AdjustRow(title: String(localized: "Thickness"), value: adj.thickness, range: SideAdjustment.thicknessRange, step: 0.05) { v in update { $0.thickness = v } }
            AdjustRow(title: String(localized: "Tail"), value: adj.tail, range: SideAdjustment.tailRange, step: 0.05) { v in update { $0.tail = v } }
        }
    }

    // MARK: Actions

    private func choose(_ style: StyleID) {
        let switchingWithEdits = design.left != PresetTable.defaults(for: design.style) || design.right != PresetTable.defaults(for: design.style)
        let action = { [design] in
            var next = design
            next.style = style
            if !switchingWithEdits { next.left = PresetTable.defaults(for: style); next.right = PresetTable.defaults(for: style) }
            self.design = next
            model.store.updatePreferences { $0.styleChosenByUser = true }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { apply() }
        }
        if style.isFree { action() } else { model.require(.premiumStyle, perform: action) }
    }

    private func update(_ change: (inout SideAdjustment) -> Void) {
        var a = design.adjustment(editingSide)
        change(&a)
        design.set(editingSide, a)
        model.store.updatePreferences { $0.styleChosenByUser = true }
        apply()
    }

    /// Reflect left controls to the right in face-local space; Undo restores the previous right brow.
    private func mirror() {
        undoRight = (design.right, camera.result?.shape)
        design = design.copyingLeftToRight()
        apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { camera.camera.mirrorLeftToRight() }
    }

    private func undo() {
        guard let previous = undoRight else { return }
        design.right = previous.adjustment
        if let shape = previous.shape { camera.camera.useShape(shape) } else { apply() }
        undoRight = nil
    }

    private func toggleEditing() {
        if fineTuning {
            if !camera.camera.beginEditing() { fineTuning = false; staleEdit = true }
        } else {
            camera.camera.endEditing()
        }
    }

    private func persistDesign() {
        let d = design
        model.store.updatePreferences { $0.design = d }
    }

    /// All six thumbnails from the same accepted frame; only the preset differs.
    private func generateTiles() {
        guard !generating else { return }
        generating = true
        let original = design
        var queue = StyleID.allCases
        func step() {
            guard camera.isLocked, let style = queue.first else {
                design = original; apply(); generating = false; return
            }
            queue.removeFirst()
            camera.apply(StyleDesign(style: style, left: PresetTable.defaults(for: style), right: PresetTable.defaults(for: style)))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                if let tile = camera.browTile() { tiles[style] = tile }
                step()
            }
        }
        step()
    }
}

/// Slider plus explicit increment/decrement buttons for accessibility.
struct AdjustRow: View {
    let title: String
    let value: Float
    let range: ClosedRange<Float>
    let step: Float
    let set: (Float) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white).frame(width: 74, alignment: .leading)
            Button { set((value - step).clamped(to: range)) } label: { Image(systemName: "minus").frame(width: 44, height: 44) }
                .foregroundStyle(.white).accessibilityLabel("Decrease \(title)")
            Slider(value: Binding(get: { Double(value) }, set: { set(Float($0)) }),
                   in: Double(range.lowerBound)...Double(range.upperBound))
                .accessibilityLabel(title)
            Button { set((value + step).clamped(to: range)) } label: { Image(systemName: "plus").frame(width: 44, height: 44) }
                .foregroundStyle(.white).accessibilityLabel("Increase \(title)")
        }
    }
}

/// Start/apex/tail handles on the frozen editing packet, in view coordinates.
struct HandleEditor: View {
    let controller: CameraController
    let side: Side
    let onStale: () -> Void
    @State private var points: [CGPoint] = []

    var body: some View {
        GeometryReader { _ in
            ZStack {
                ForEach(keyIndices, id: \.self) { i in
                    if points.indices.contains(i) {
                        Circle().fill(.white).frame(width: 18, height: 18)
                            .overlay(Circle().stroke(Theme.rose, lineWidth: 3))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                            .position(points[i])
                            .gesture(DragGesture(coordinateSpace: .global).onChanged { g in
                                guard controller.isLocked else { onStale(); return }
                                controller.camera.moveHandle(side: side.engine, index: i, to: g.location)
                                points = controller.camera.handlePositions(side: side.engine)
                            })
                            .accessibilityLabel(label(i))
                    }
                }
            }
        }
        .ignoresSafeArea()
        .onAppear { points = controller.camera.handlePositions(side: side.engine) }
        .onChange(of: side) { _, s in points = controller.camera.handlePositions(side: s.engine) }
    }

    /// Medial start (0), apex near two-thirds along the upper edge, lateral tail.
    private var keyIndices: [Int] {
        let n = points.count / 2
        guard n > 2 else { return [] }
        return [0, n * 2 / 3, n - 1]
    }

    private func label(_ i: Int) -> String {
        let n = points.count / 2
        let part = i == 0 ? String(localized: "start") : (i == n - 1 ? String(localized: "tail") : String(localized: "arch"))
        return "\(side.title) \(part)"
    }
}
