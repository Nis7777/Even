import SwiftUI

/// Hand-placed outline for the studio portrait (pixels of the 1122 × 1402 source). Image-left is the
/// sitter's right brow. Approved alignment must be checked on the actual crop before release.
enum StudioPortraitArt {
    static let size = CGSize(width: 1122, height: 1402)
    private static let raw: [[(CGFloat, CGFloat)]] = [
        [(512, 548), (470, 528), (420, 512), (370, 505), (320, 505), (275, 515), (240, 540),
         (248, 552), (300, 548), (360, 550), (420, 558), (470, 570), (512, 582)],
        [(628, 556), (680, 530), (735, 512), (790, 505), (840, 510), (878, 525), (900, 550),
         (885, 548), (840, 532), (790, 530), (740, 538), (690, 556), (632, 582)]
    ]
    static let brows: [[CGPoint]] = raw.map { ring in ring.map { CGPoint(x: $0.0, y: $0.1) } }
    static let browCenter = CGPoint(x: 570, y: 540)
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CreamScreen {
            VStack(spacing: 24) {
                Text("EVEN")
                    .font(.system(.subheadline, design: .serif).weight(.semibold))
                    .tracking(6)
                    .accessibilityLabel("Even")
                PortraitWipe(reduceMotion: reduceMotion)
                    .frame(maxWidth: .infinity)
                    .frame(height: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .shadow(color: Theme.ink.opacity(0.08), radius: 20, y: 8)
                    .padding(.horizontal, 20)
                    .accessibilityElement()
                    .accessibilityLabel("Example of a brow outline on a face.")
                VStack(spacing: 10) {
                    Text("Are your brows even?")
                        .font(Theme.display())
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)
                    Text("A free two-second check with your front camera. Everything stays on this iPhone.")
                        .font(.body)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.ink.opacity(0.75))
                }
                .padding(.horizontal, 24)
                Spacer(minLength: 0)
                Button("Check my brows") { model.beginCheck() }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.horizontal, 24)
                    .accessibilityIdentifier("checkMyBrows")
            }
            .padding(.vertical, 24)
        }
    }
}

/// 3.2 s loop: hold original 0.8 s, wipe 0.6 s ease-in-out, hold 1.2 s, return 0.6 s.
/// One still on both layers; the second layer adds a renderer-drawn fill and outline.
struct PortraitWipe: View {
    let reduceMotion: Bool

    var body: some View {
        if reduceMotion {
            canvas(reveal: 1)
        } else {
            TimelineView(.animation) { context in
                canvas(reveal: Self.reveal(at: context.date.timeIntervalSinceReferenceDate))
            }
        }
    }

    static func reveal(at time: TimeInterval) -> CGFloat {
        let t = time.truncatingRemainder(dividingBy: 3.2)
        func ease(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
        switch t {
        case ..<0.8: return 0
        case ..<1.4: return CGFloat(ease((t - 0.8) / 0.6))
        case ..<2.6: return 1
        default: return CGFloat(1 - ease((t - 2.6) / 0.6))
        }
    }

    private func canvas(reveal: CGFloat) -> some View {
        Canvas { ctx, size in
            let src = StudioPortraitArt.size
            let scale = max(size.width / src.width, size.height / src.height) * 1.15
            let drawn = CGSize(width: src.width * scale, height: src.height * scale)
            let origin = CGPoint(x: size.width / 2 - StudioPortraitArt.browCenter.x * scale,
                                 y: size.height * 0.45 - StudioPortraitArt.browCenter.y * scale)
            let clampedOrigin = CGPoint(x: min(0, max(size.width - drawn.width, origin.x)),
                                        y: min(0, max(size.height - drawn.height, origin.y)))
            let rect = CGRect(origin: clampedOrigin, size: drawn)
            let image = ctx.resolve(Image("StudioPortrait"))
            ctx.draw(image, in: rect)
            guard reveal > 0 else { return }
            var layer = ctx
            layer.clip(to: Path(CGRect(x: 0, y: 0, width: size.width * reveal, height: size.height)))
            for ring in StudioPortraitArt.brows {
                var path = Path()
                path.addLines(Spline.closed(ring.map { CGPoint(x: rect.minX + $0.x * scale, y: rect.minY + $0.y * scale) }))
                path.closeSubpath()
                layer.fill(path, with: .color(Color(red: 0.22, green: 0.15, blue: 0.12).opacity(0.18)))
                layer.stroke(path, with: .color(.black.opacity(0.6)), style: StrokeStyle(lineWidth: 2.4, lineJoin: .round))
                layer.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 1.1, lineJoin: .round))
            }
            if reveal < 1 {
                let x = size.width * reveal
                layer.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) },
                             with: .color(.white.opacity(0.9)), lineWidth: 2)
            }
        }
        .background(Theme.cream)
    }
}

struct PermissionDeniedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase

    var body: some View {
        CreamScreen {
            VStack(spacing: 20) {
                Image("ScanSetup").resizable().scaledToFit().frame(maxHeight: 200)
                    .accessibilityHidden(true)
                Text("Camera access is off")
                    .font(Theme.display(.title2))
                Text("Even measures your brows with the front camera. Images are processed on this iPhone and nothing is uploaded. Turn on Camera for Even in Settings to continue.")
                    .multilineTextAlignment(.center)
                Spacer()
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(PrimaryButtonStyle())
                Button("Not now") { model.back() }.buttonStyle(SecondaryButtonStyle())
            }
            .padding(24)
        }
        .onChange(of: phase) { _, phase in
            // Returning from Settings with access granted continues to the scan.
            if phase == .active, CameraController.permission == .authorized { model.go(.scan, replace: true) }
        }
    }
}

struct UnsupportedView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        CreamScreen {
            VStack(spacing: 18) {
                Spacer()
                Image(systemName: "faceid").font(.system(size: 56)).foregroundStyle(Theme.roseText)
                    .accessibilityHidden(true)
                Text("This iPhone can't run Even")
                    .font(Theme.display(.title2)).multilineTextAlignment(.center)
                Text("Even needs an iPhone with Face ID, because it uses the front TrueDepth camera to follow your brows.")
                    .multilineTextAlignment(.center)
                Spacer()
                Button("Back") { model.back() }.buttonStyle(SecondaryButtonStyle())
            }
            .padding(24)
        }
    }
}
