import SwiftUI

/// Frozen accepted frame with its exact contours, unmirrored, cropped by the shared layout.
struct FrozenStillView: View, Animatable {
    let frame: FrozenFrame
    var trace: CGFloat = 1
    var animatableData: CGFloat {
        get { trace }
        set { trace = newValue }
    }
    var labels = true
    var contours: [[CGPoint]]? = nil

    var body: some View {
        Canvas { ctx, size in
            let layout = ShareLayout(kind: .artist, frame: frame, outputSize: size)
            let t = layout.pixelToOutput
            ctx.draw(Image(decorative: frame.image, scale: 1), in: CGRect(origin: .zero, size: frame.size).applying(t))
            for ring in (contours ?? frame.contours) where ring.count > 2 {
                let mapped = ring.map { $0.applying(t) }
                let path = ContourRenderer.path(mapped, fraction: trace)
                ctx.stroke(Path(path.cgPath), with: .color(.black.opacity(0.85)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
                ctx.stroke(Path(path.cgPath), with: .color(.white), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
            guard labels, trace >= 1 else { return }
            for (side, point) in layout.sideLabelPositions() {
                let text = ctx.resolve(Text(side.shortTitle).font(.caption.weight(.semibold)).foregroundColor(.white))
                let s = text.measure(in: size)
                let box = CGRect(x: point.x - s.width / 2 - 8, y: point.y - s.height / 2 - 4, width: s.width + 16, height: s.height + 8)
                ctx.fill(Path(roundedRect: box, cornerRadius: box.height / 2), with: .color(.black.opacity(0.55)))
                ctx.draw(text, at: CGPoint(x: box.midX, y: box.midY))
            }
        }
        .background(.black)
    }
}

struct ScoreView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var trace: CGFloat = 0
    @State private var shownScore = 0
    @State private var announced = false

    var body: some View {
        CreamScreen {
            if let scan = model.scan {
                content(scan)
            } else {
                VStack(spacing: 16) {
                    Text("No scan yet").font(.title2.weight(.semibold))
                    Button("Check my brows") { model.beginCheck() }.buttonStyle(PrimaryButtonStyle())
                }
                .padding(24)
            }
        }
    }

    private func content(_ scan: ScanSession) -> some View {
        let record = scan.record
        let insights = ScorePresentation.insights(record.metrics, config: model.scoreConfig)
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Button { model.resetTo(model.prefs.completedFirstCheck ? .home : .welcome) } label: {
                        Label("Close", systemImage: "xmark").labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Close")
                    Spacer()
                    Button { model.beginCheck() } label: { Label("Scan again", systemImage: "arrow.clockwise") }
                        .frame(minHeight: 44)
                }
                FrozenStillView(frame: scan.frame, trace: trace)
                    .aspectRatio(4 / 5, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityLabel("Your brows with their measured outlines")

                VStack(alignment: .leading, spacing: 6) {
                    Eyebrow(text: String(localized: "Your brow check"))
                    if let score = record.score {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            CountingText(value: Double(shownScore))
                                .font(.system(size: 72, weight: .semibold, design: .serif).monospacedDigit())
                                .accessibilityLabel("Symmetry score \(score.value) out of 100")
                            Text("/ 100").font(.title3).foregroundStyle(Theme.ink.opacity(0.6))
                                .accessibilityHidden(true)
                        }
                    } else {
                        Text("Score unavailable").font(Theme.display(.title))
                        Text("Not enough reliable measurements this time. Try again in even light.")
                    }
                    Text(ScorePresentation.headline(for: insights)).font(Theme.display(.title3))
                    ForEach(insights) { insight in
                        Label(insight.sentence, systemImage: "ruler")
                            .labelStyle(InsightLabelStyle())
                    }
                    Text("Approximate measurements from one scan. This symmetry index is made by Even; it doesn't measure beauty or clinical accuracy.")
                        .font(.footnote).foregroundStyle(Theme.ink.opacity(0.65))
                    #if DEBUG
                    Text("score \(record.score?.configVersion ?? "–") · confidence \(record.confidence, specifier: "%.2f")")
                        .font(.caption2.monospaced()).foregroundStyle(.secondary)
                    #endif
                }

                VStack(alignment: .leading, spacing: 6) {
                    Eyebrow(text: String(localized: "Style suggestion"))
                    Text("Face shape: \(record.faceShape.title) (approximate — the camera may miss your hairline)")
                        .font(.subheadline)
                    Text("Try \(record.suggestedStyle.title): \(record.suggestedStyle.summary.lowercased()). You can pick a different starting style later.")
                        .font(.subheadline)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))

                VStack(spacing: 12) {
                    Button { model.continueToMap() } label: { Text("See my map") }
                        .buttonStyle(PrimaryButtonStyle())
                        .accessibilityIdentifier("seeMyMap")
                    HStack(spacing: 12) {
                        Button { model.exportRequest = .scoreVideo(layout(scan, video: true, insights)) } label: {
                            Label("Make my video", systemImage: "film")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        Button { model.exportRequest = .scoreStill(layout(scan, video: false, insights)) } label: {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
            .padding(20)
        }
        .onAppear { animate(record.score?.value ?? 0) }
    }

    private func layout(_ scan: ScanSession, video: Bool, _ insights: [DifferenceInsight]) -> ShareLayout {
        ShareLayout(kind: .score, frame: scan.frame, outputSize: ShareLayout.videoSize, record: scan.record, insights: insights)
    }

    /// Trace contours 450 ms ease-out, then count to the final score over 650 ms. Announce once.
    private func animate(_ value: Int) {
        if reduceMotion {
            trace = 1; shownScore = value
        } else {
            withAnimation(.easeOut(duration: 0.45)) { trace = 1 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                withAnimation(.easeOut(duration: 0.65)) { shownScore = value }
            }
        }
        guard !announced else { return }
        announced = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.2 : 1.2)) {
            UIAccessibility.post(notification: .announcement, argument: String(localized: "Symmetry score \(value)"))
        }
    }
}

struct InsightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon.foregroundStyle(Theme.roseText)
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
        .font(.body)
    }
}

/// Counts through integer values while its value animates.
struct CountingText: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { Text("\(Int(value.rounded()))") }
}
