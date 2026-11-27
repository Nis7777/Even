import BrowTracking
import SwiftUI

/// Precise outline correction on the engine's frozen frame (call `beginEditing()` first).
///
/// Six points sit on the outline and each moves only itself (the tail moves its two end points):
/// top and bottom of the start, the middle of the top edge, the arch (highest point of the top edge),
/// the point under the arch, and the tail. The engine re-pins every moved point to the 3D face mesh and
/// draws a smooth curve through all points. Pinch anywhere to zoom the frozen image and outline
/// together; tap a dot to select it; arrows nudge the selected point by half a point; drags are
/// relative, so you can drag from beside a dot without covering it.
struct OutlineEditor: View {
    let controller: CameraController
    let side: Side
    var onEdit: () -> Void = {}

    enum Handle: CaseIterable, Hashable {
        case startTop, startBottom, midTop, arch, underArch, tail
        var title: String {
            switch self {
            case .startTop: String(localized: "Start · top")
            case .startBottom: String(localized: "Start · bottom")
            case .midTop: String(localized: "Top middle")
            case .arch: String(localized: "Arch")
            case .underArch: String(localized: "Under arch")
            case .tail: String(localized: "Tail")
            }
        }
    }

    struct Nudge: Identifiable {
        let symbol: String
        let delta: CGSize
        let name: String
        var id: String { symbol }
        static let all = [Nudge(symbol: "arrow.left", delta: CGSize(width: -1, height: 0), name: String(localized: "left")),
                          Nudge(symbol: "arrow.up", delta: CGSize(width: 0, height: -1), name: String(localized: "up")),
                          Nudge(symbol: "arrow.down", delta: CGSize(width: 0, height: 1), name: String(localized: "down")),
                          Nudge(symbol: "arrow.right", delta: CGSize(width: 1, height: 0), name: String(localized: "right"))]
    }

    @State private var ring: [CGPoint] = []
    @State private var dragBase: [CGPoint]?
    @State private var selected: Handle = .arch
    @State private var archColumn = 0
    @State private var zoom: CGFloat = 2.4
    @State private var pinchStart: CGFloat?

    private var n: Int { ring.count / 2 }

    var body: some View {
        ZStack {
            // Pinch anywhere on the image to zoom; dots sit above and keep their own drags.
            Color.clear
                .contentShape(Rectangle())
                .gesture(MagnifyGesture()
                    .onChanged { g in
                        if pinchStart == nil { pinchStart = zoom }
                        setZoom((pinchStart ?? zoom) * g.magnification)
                    }
                    .onEnded { _ in pinchStart = nil })
                .accessibilityHidden(true)
            ForEach(Handle.allCases, id: \.self) { handle in
                if let p = position(handle) {
                    dot(handle)
                        .position(p)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { g in
                                selected = handle
                                if dragBase == nil { dragBase = ring }
                                move(handle, by: g.translation)
                            }
                            .onEnded { _ in dragBase = nil; refresh(recomputeArch: false) })
                        .accessibilityElement()
                        .accessibilityLabel("\(side.title), \(handle.title)")
                        .accessibilityHint("Swipe up or down to move it. The arrow buttons move it in any direction.")
                        .accessibilityAddTraits(selected == handle ? .isSelected : [])
                        .accessibilityAdjustableAction { d in
                            selected = handle
                            nudge(CGSize(width: 0, height: d == .increment ? -1 : 1))
                        }
                }
            }
            if let p = position(selected) {
                Text(selected.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.roseText, in: Capsule())
                    .position(x: p.x, y: p.y - 26)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack {
                Spacer()
                controls
            }
            .padding(.bottom, 112)
        }
        .ignoresSafeArea()
        .onAppear {
            zoom = controller.camera.zoom > 1 ? controller.camera.zoom : 2.4
            refresh(recomputeArch: true)
        }
        .onChange(of: side) { _, _ in refresh(recomputeArch: true) }
        .onChange(of: controller.frozenFrameVersion) { _, _ in refresh(recomputeArch: dragBase == nil) }
    }

    // MARK: Views

    /// Small dot exactly on the outline point; the 44 pt frame is the touch target.
    private func dot(_ handle: Handle) -> some View {
        let active = selected == handle
        return ZStack {
            Circle().fill(active ? Theme.rose : .white)
                .frame(width: active ? 13 : 10, height: active ? 13 : 10)
            Circle().stroke(active ? .white : .black.opacity(0.55), lineWidth: 1.5)
                .frame(width: active ? 13 : 10, height: active ? 13 : 10)
        }
        .shadow(color: .black.opacity(0.4), radius: 1.5)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }

    private var controls: some View {
        VStack(spacing: 8) {
            Text("Pinch to zoom · tap a dot to select it")
                .font(.caption).foregroundStyle(.white.opacity(0.85))
            HStack(spacing: 6) {
                Text(selected.title)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .frame(minWidth: 96, alignment: .leading)
                ForEach(Nudge.all) { item in
                    Button { nudge(item.delta) } label: {
                        Image(systemName: item.symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                    .accessibilityLabel("Move \(selected.title) \(item.name)")
                }
            }
            HStack(spacing: 8) {
                thicknessButton("Thinner", "minus") { thickness(-1) }
                thicknessButton("Thicker", "plus") { thickness(1) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func thicknessButton(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(minWidth: 120, minHeight: 44)
                .background(.black.opacity(0.5), in: Capsule())
        }
    }

    // MARK: Geometry (upper edge index j runs start → tail; lower edge index for column j is 2n−1−j)

    private func indices(_ handle: Handle) -> [Int] {
        guard n > 4 else { return [] }
        let lower = { (j: Int) in 2 * n - 1 - j }
        let arch = min(max(archColumn, 2), n - 2)
        switch handle {
        case .startTop: return [0]
        case .startBottom: return [lower(0)]
        case .midTop: return [max(1, min(arch - 1, arch / 2))]
        case .arch: return [arch]
        case .underArch: return [lower(arch)]
        case .tail: return [n - 1, lower(n - 1)]
        }
    }

    private func position(_ handle: Handle) -> CGPoint? {
        let idx = indices(handle)
        guard !idx.isEmpty, idx.allSatisfy(ring.indices.contains) else { return nil }
        let pts = idx.map { ring[$0] }
        return CGPoint(x: pts.map(\.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.y).reduce(0, +) / CGFloat(pts.count))
    }

    /// The arch column is chosen once per brow so dots never jump to another point while editing.
    private func refresh(recomputeArch: Bool) {
        ring = controller.camera.handlePositions(side: side.engine)
        guard recomputeArch, n > 4 else { return }
        // Highest point of the top edge away from the ends (screen y grows downward).
        archColumn = (2..<(n - 2)).min { ring[$0].y < ring[$1].y } ?? n * 2 / 3
    }

    private func setZoom(_ value: CGFloat) {
        zoom = min(3, max(1, value))
        controller.camera.zoom = zoom
        refresh(recomputeArch: false)
    }

    private func nudge(_ delta: CGSize) {
        guard !ring.isEmpty else { return }
        dragBase = ring
        move(selected, by: CGSize(width: delta.width * 0.5, height: delta.height * 0.5))
        dragBase = nil
        refresh(recomputeArch: false)
    }

    /// Moves only this handle's own point(s); every other point stays where it is.
    private func move(_ handle: Handle, by t: CGSize) {
        guard controller.camera.isEditing, let base = dragBase, base.count == ring.count else { return }
        let moves = indices(handle).filter { base.indices.contains($0) }.map { i in
            (i, CGPoint(x: base[i].x + t.width, y: base[i].y + t.height))
        }
        apply(moves)
    }

    /// Changes the band evenly about its centre line, tapering toward start and tail.
    private func thickness(_ direction: CGFloat) {
        guard controller.camera.isEditing, n > 2 else { return }
        let base = ring, count = n
        var moves = [(Int, CGPoint)]()
        for j in 0..<count {
            let profile = 0.35 + 0.65 * sin(.pi * CGFloat(j) / CGFloat(count - 1))
            let d = direction * profile
            let upper = j, lower = 2 * count - 1 - j
            moves.append((upper, CGPoint(x: base[upper].x, y: base[upper].y - d)))
            moves.append((lower, CGPoint(x: base[lower].x, y: base[lower].y + d)))
        }
        apply(moves)
        refresh(recomputeArch: false)
    }

    private func apply(_ moves: [(Int, CGPoint)]) {
        for (index, point) in moves { controller.camera.moveHandle(side: side.engine, index: index, to: point) }
        let updated = controller.camera.handlePositions(side: side.engine)
        if updated.count == ring.count { ring = updated }
        onEdit()
    }
}
