import BrowTracking
import SwiftUI

/// Precise outline correction on the engine's frozen frame (call `beginEditing()` first).
/// Start, arch and tail handles move the whole brow column; top and bottom handles at the arch
/// move one edge for thickness. Moves spread smoothly to neighbouring points and are re-pinned
/// to the 3D face mesh by the engine. Arrow buttons nudge the selected handle by half a point.
struct OutlineEditor: View {
    let controller: CameraController
    let side: Side
    var onStale: () -> Void = {}
    var onEdit: () -> Void = {}

    enum Handle: Hashable {
        case start, arch, tail, top, bottom
        var title: String {
            switch self {
            case .start: String(localized: "start")
            case .arch: String(localized: "arch")
            case .tail: String(localized: "tail")
            case .top: String(localized: "top edge")
            case .bottom: String(localized: "bottom edge")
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

    private var n: Int { ring.count / 2 }

    var body: some View {
        ZStack {
            ForEach([Handle.start, .arch, .tail, .top, .bottom], id: \.self) { handle in
                if let p = position(handle) {
                    knob(handle)
                        .position(p)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { g in
                                selected = handle
                                if dragBase == nil { dragBase = ring }
                                apply(handle, translation: g.translation)
                            }
                            .onEnded { _ in dragBase = nil; refresh() })
                        .accessibilityElement()
                        .accessibilityLabel("\(side.title) \(handle.title)")
                        .accessibilityHint("Swipe up or down to move. Use the arrow buttons for other directions.")
                        .accessibilityAdjustableAction { d in
                            selected = handle
                            nudge(handle, CGSize(width: 0, height: d == .increment ? -1 : 1))
                        }
                }
            }
            VStack {
                Spacer()
                nudgePad
            }
            .padding(.bottom, 150)
        }
        .ignoresSafeArea()
        .onAppear(perform: refresh)
        .onChange(of: side) { _, _ in refresh() }
    }

    private func knob(_ handle: Handle) -> some View {
        let isEdge = handle == .top || handle == .bottom
        return ZStack {
            Circle().fill(.black.opacity(0.35)).frame(width: 20, height: 20)
            Circle().fill(selected == handle ? Theme.rose : .white).frame(width: isEdge ? 9 : 12, height: isEdge ? 9 : 12)
            Circle().stroke(.white, lineWidth: 1.5).frame(width: 20, height: 20)
        }
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }

    private var nudgePad: some View {
        HStack(spacing: 6) {
            Text("Move \(selected.title)").font(.caption.weight(.semibold)).foregroundStyle(.white)
            ForEach(Nudge.all) { nudgeItem in
                Button { nudge(selected, nudgeItem.delta) } label: {
                    Image(systemName: nudgeItem.symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.5), in: Circle())
                }
                .accessibilityLabel("Nudge \(selected.title) \(nudgeItem.name)")
            }
        }
        .padding(6)
        .background(.black.opacity(0.35), in: Capsule())
    }

    // MARK: Geometry

    /// Columns: upper edge index j (medial → lateral), lower edge index 2n−1−j.
    private func column(_ handle: Handle) -> Int? {
        guard n > 2 else { return nil }
        switch handle {
        case .start: return 0
        case .tail: return n - 1
        case .arch, .top, .bottom: return archColumn
        }
    }

    private func position(_ handle: Handle) -> CGPoint? {
        guard let j = column(handle) else { return nil }
        let up = ring[j], low = ring[2 * n - 1 - j]
        switch handle {
        case .top: return up
        case .bottom: return low
        default: return CGPoint(x: (up.x + low.x) / 2, y: (up.y + low.y) / 2)
        }
    }

    private func refresh() {
        ring = controller.camera.handlePositions(side: side.engine)
        guard n > 4 else { return }
        // Apex: the highest upper-edge point away from the ends (screen y grows downward).
        archColumn = (1..<(n - 1)).min { ring[$0].y < ring[$1].y } ?? n * 2 / 3
    }

    private func nudge(_ handle: Handle, _ delta: CGSize) {
        guard !ring.isEmpty else { return }
        dragBase = ring
        apply(handle, translation: CGSize(width: delta.width * 0.5, height: delta.height * 0.5))
        dragBase = nil
        refresh()
    }

    private func apply(_ handle: Handle, translation t: CGSize) {
        guard controller.hasFit, controller.camera.isEditing else { onStale(); return }
        guard let base = dragBase, base.count == ring.count, let k = column(handle) else { return }
        let count = base.count / 2
        var moves = [(Int, CGPoint)]()
        for j in 0..<count {
            let w = exp(-pow(CGFloat(j - k) / 1.6, 2))
            guard w > 0.04 else { continue }
            let d = CGPoint(x: t.width * w, y: t.height * w)
            let upper = j, lower = 2 * count - 1 - j
            switch handle {
            case .top: moves.append((upper, CGPoint(x: base[upper].x, y: base[upper].y + d.y)))
            case .bottom: moves.append((lower, CGPoint(x: base[lower].x, y: base[lower].y + d.y)))
            default:
                moves.append((upper, CGPoint(x: base[upper].x + d.x, y: base[upper].y + d.y)))
                moves.append((lower, CGPoint(x: base[lower].x + d.x, y: base[lower].y + d.y)))
            }
        }
        for (index, point) in moves { controller.camera.moveHandle(side: side.engine, index: index, to: point) }
        let updated = controller.camera.handlePositions(side: side.engine)
        if updated.count == ring.count { ring = updated }
        onEdit()
    }
}
