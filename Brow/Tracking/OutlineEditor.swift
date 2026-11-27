import BrowTracking
import SwiftUI

/// Precise outline correction on the engine's frozen frame (call `beginEditing()` first).
///
/// Three labelled points sit on the outline: **Start** (inner end), **Arch** (highest point of the top
/// edge) and **Tail** (outer end). Dragging one moves that part of the brow and blends smoothly into
/// its neighbours; the engine re-pins every point to the 3D face mesh. **Thinner / Thicker** changes
/// the band evenly, tapering at the ends. Drags are relative, so you can drag from beside a point
/// without covering it, and the arrows nudge the selected point by half a point. Zoom applies to the
/// frozen image and the outline together.
struct OutlineEditor: View {
    let controller: CameraController
    let side: Side
    var onEdit: () -> Void = {}

    enum Handle: CaseIterable, Hashable {
        case start, arch, tail
        var title: String {
            switch self {
            case .start: String(localized: "Start")
            case .arch: String(localized: "Arch")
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

    private var n: Int { ring.count / 2 }

    var body: some View {
        ZStack {
            ForEach(Handle.allCases, id: \.self) { handle in
                if let p = position(handle) {
                    marker(handle)
                        .position(x: p.x, y: p.y - 18)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { g in
                                selected = handle
                                if dragBase == nil { dragBase = ring }
                                move(handle, by: g.translation)
                            }
                            .onEnded { _ in dragBase = nil; refresh() })
                        .accessibilityElement()
                        .accessibilityLabel("\(side.title) \(handle.title)")
                        .accessibilityHint("Swipe up or down to move it. The arrow buttons move it in any direction.")
                        .accessibilityAddTraits(selected == handle ? .isSelected : [])
                        .accessibilityAdjustableAction { d in
                            selected = handle
                            nudge(CGSize(width: 0, height: d == .increment ? -1 : 1))
                        }
                }
            }
            VStack {
                Spacer()
                controls
            }
            .padding(.bottom, 116)
        }
        .ignoresSafeArea()
        .onAppear {
            zoom = controller.camera.zoom > 1 ? controller.camera.zoom : 2.4
            refresh()
        }
        .onChange(of: side) { _, _ in refresh() }
    }

    // MARK: Views

    /// Name tag above a dot that sits exactly on the outline point. The 60 pt frame is the touch
    /// target; its bottom edge carries the dot, so `.position(y: point − 18)` puts the dot on the point.
    private func marker(_ handle: Handle) -> some View {
        let active = selected == handle
        return VStack(spacing: 3) {
            Text(handle.title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(active ? .white : .black)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(active ? Theme.roseText : .white.opacity(0.9), in: Capsule())
            ZStack {
                Circle().fill(.black.opacity(0.35)).frame(width: 18, height: 18)
                Circle().fill(active ? Theme.rose : .white).frame(width: 8, height: 8)
                Circle().stroke(.white, lineWidth: 1.5).frame(width: 18, height: 18)
            }
        }
        .frame(width: 64, height: 54, alignment: .bottom)
        .contentShape(Rectangle())
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Handle.allCases, id: \.self) { h in
                    Button { selected = h } label: {
                        Text(h.title).font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected == h ? .white : .white.opacity(0.75))
                            .frame(minWidth: 64, minHeight: 40)
                            .background(selected == h ? Theme.roseText : .black.opacity(0.45), in: Capsule())
                    }
                    .accessibilityLabel("Select \(h.title)")
                }
            }
            HStack(spacing: 6) {
                Text("Move \(selected.title)").font(.caption.weight(.semibold)).foregroundStyle(.white)
                ForEach(Nudge.all) { item in
                    Button { nudge(item.delta) } label: {
                        Image(systemName: item.symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.black.opacity(0.5), in: Circle())
                    }
                    .accessibilityLabel("Move \(selected.title) \(item.name)")
                }
            }
            HStack(spacing: 8) {
                labelled("Thinner", "minus") { thickness(-1) }
                labelled("Thicker", "plus") { thickness(1) }
                labelled("Zoom out", "minus.magnifyingglass") { setZoom(zoom - 0.3) }
                labelled("Zoom in", "plus.magnifyingglass") { setZoom(zoom + 0.3) }
            }
        }
        .padding(10)
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func labelled(_ title: LocalizedStringKey, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                Text(title).font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(width: 70, height: 48)
            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    // MARK: Geometry (upper edge index j runs inner → outer; lower edge index is 2n−1−j)

    private func position(_ handle: Handle) -> CGPoint? {
        guard n > 2, ring.count == 2 * n else { return nil }
        switch handle {
        case .start: return mid(0)
        case .tail: return mid(n - 1)
        case .arch: return archColumn < n ? ring[archColumn] : nil
        }
    }

    private func mid(_ j: Int) -> CGPoint {
        let up = ring[j], low = ring[2 * n - 1 - j]
        return CGPoint(x: (up.x + low.x) / 2, y: (up.y + low.y) / 2)
    }

    private func refresh() {
        ring = controller.camera.handlePositions(side: side.engine)
        guard n > 4 else { return }
        // Arch: highest point of the top edge away from the ends (screen y grows downward).
        archColumn = (1..<(n - 1)).min { ring[$0].y < ring[$1].y } ?? n * 2 / 3
    }

    private func setZoom(_ value: CGFloat) {
        zoom = min(3, max(1.2, value))
        controller.camera.zoom = zoom
        refresh()
    }

    private func nudge(_ delta: CGSize) {
        guard !ring.isEmpty else { return }
        dragBase = ring
        move(selected, by: CGSize(width: delta.width * 0.5, height: delta.height * 0.5))
        dragBase = nil
        refresh()
    }

    private func move(_ handle: Handle, by t: CGSize) {
        guard controller.camera.isEditing, let base = dragBase, base.count == ring.count, n > 2 else { return }
        let count = base.count / 2
        let k: Int
        switch handle {
        case .start: k = 0
        case .tail: k = count - 1
        case .arch: k = archColumn
        }
        var moves = [(Int, CGPoint)]()
        for j in 0..<count {
            let w = exp(-pow(CGFloat(j - k) / 1.6, 2))
            guard w > 0.04 else { continue }
            let upper = j, lower = 2 * count - 1 - j
            // The arch moves the top edge most; the brow body follows at half strength vertically.
            let lowerYWeight: CGFloat = handle == .arch ? 0.5 : 1
            moves.append((upper, CGPoint(x: base[upper].x + t.width * w, y: base[upper].y + t.height * w)))
            moves.append((lower, CGPoint(x: base[lower].x + t.width * w, y: base[lower].y + t.height * w * lowerYWeight)))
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
        refresh()
    }

    private func apply(_ moves: [(Int, CGPoint)]) {
        for (index, point) in moves { controller.camera.moveHandle(side: side.engine, index: index, to: point) }
        let updated = controller.camera.handlePositions(side: side.engine)
        if updated.count == ring.count { ring = updated }
        onEdit()
    }
}
