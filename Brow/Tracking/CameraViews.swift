import BrowTracking
import SwiftUI

/// Hosts the single BrowCamera. Mounted once at the root so the view is never re-parented.
struct CameraSurface: UIViewRepresentable {
    let camera: BrowCamera
    func makeUIView(context: Context) -> BrowCamera { camera }
    func updateUIView(_ view: BrowCamera, context: Context) {}
}

/// Face guide, hold ring, turn indicator and one instruction at a time.
struct ScanOverlay: View {
    let controller: CameraController
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let cue = controller.cue
        GeometryReader { geo in
            let w = min(geo.size.width * 0.72, 320)
            ZStack {
                if !compact && cue.kind != .locked {
                    FaceGuide()
                        .stroke(.white.opacity(0.75), style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
                        .frame(width: w, height: w * 1.3)
                        .position(x: geo.size.width / 2, y: geo.size.height * 0.42)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 14) {
                    instruction(cue)
                    if cue.kind == .holding || cue.kind == .turning {
                        HoldRing(progress: cue.kind == .turning ? 1 : Double(controller.progress), turning: cue.kind == .turning, reduceMotion: reduceMotion)
                            .frame(width: 64, height: 64)
                    }
                    Spacer()
                }
                .padding(.top, geo.safeAreaInsets.top + 12)
                .padding(.horizontal, 20)
            }
        }
    }

    private func instruction(_ cue: ScanCue) -> some View {
        VStack(spacing: 4) {
            Label(cue.title, systemImage: cue.symbol)
                .font(.headline)
            if let detail = cue.detail {
                Text(detail).font(.subheadline).multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: cue.title)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

struct FaceGuide: Shape {
    func path(in rect: CGRect) -> Path { Path(ellipseIn: rect) }
}

/// Advances linearly by accepted samples; pauses immediately on interruption.
struct HoldRing: View {
    let progress: Double
    let turning: Bool
    let reduceMotion: Bool
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.25), lineWidth: 6)
            if reduceMotion {
                Text("\(Int(progress * 100))%").font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(.white)
            } else {
                Circle().trim(from: 0, to: max(0.001, progress))
                    .stroke(Theme.rose, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.1), value: progress)
                if turning {
                    Image(systemName: "arrow.left.and.right").foregroundStyle(.white).font(.title3)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(turning ? String(localized: "Turn check") : String(localized: "Hold progress"))
        .accessibilityValue("\(Int(progress * 100))%")
    }
}

/// Debug overlay: state, timestamps, per-side residual and confidence reason.
struct TrackingDebugOverlay: View {
    let controller: CameraController
    var body: some View {
        let r = controller.result
        VStack(alignment: .leading, spacing: 2) {
            Text("state \(String(describing: controller.state))")
            Text("progress \(Int(controller.progress * 100))%  updates/s \(controller.updatesPerSecond, specifier: "%.1f")")
            Text("residual px L \(fmt(r?.residualPixels.first ?? nil))  R \(fmt(r?.residualPixels.last ?? nil))")
            Text("visible \(r?.visibleSides.map { $0 == .left ? "L" : "R" }.joined() ?? "–")  hint \(controller.hint ?? "–")")
            if let m = r?.measurements, m.left.count == 5 {
                Text("L mm " + m.left.map { String(format: "%.1f", $0) }.joined(separator: " "))
                Text("R mm " + m.right.map { String(format: "%.1f", $0) }.joined(separator: " "))
            }
            Text("since \(controller.stateSince.formatted(date: .omitted, time: .standard))")
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(.green)
        .padding(6)
        .background(.black.opacity(0.6))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    private func fmt(_ v: Float?) -> String { v.map { String(format: "%.1f", $0) } ?? "–" }
}

/// Shows the scan overlay until the face is locked, then the content. Never leaves a stale outline:
/// the engine hides contours itself on loss, and content is removed as soon as the lock drops.
struct LockGate<Content: View>: View {
    let controller: CameraController
    var lostMessage: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            if controller.isLocked || controller.state == .obscured && controller.lockGeneration > 0 {
                content()
            } else {
                ScanOverlay(controller: controller)
            }
            if controller.debugOverlay {
                VStack { Spacer(); HStack { TrackingDebugOverlay(controller: controller); Spacer() } }
                    .padding(.bottom, 140)
            }
        }
    }
}
