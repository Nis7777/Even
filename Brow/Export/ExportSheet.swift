import AVKit
import SwiftUI
import UIKit

struct TimelapseFrame {
    let image: UIImage
    let anchors: [CGPoint]
    let day: Int
}

enum ExportRequest: Identifiable {
    case scoreStill(ShareLayout)
    case scoreVideo(ShareLayout)
    case artist(ShareLayout)
    case timelapse([TimelapseFrame])

    var id: String {
        switch self {
        case .scoreStill: "still"
        case .scoreVideo: "video"
        case .artist: "artist"
        case .timelapse: "timelapse"
        }
    }
    var title: String {
        switch self {
        case .scoreStill: String(localized: "Score card")
        case .scoreVideo: String(localized: "Your video")
        case .artist: String(localized: "For your artist")
        case .timelapse: String(localized: "Grow-out timelapse")
        }
    }
}

/// Render → preview → system share sheet. Temporary files are removed after sharing or cancellation.
struct ExportSheet: View {
    let request: ExportRequest
    let onDone: () -> Void

    @State private var fileURL: URL?
    @State private var still: UIImage?
    @State private var progress: Double = 0
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var sharing = false
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    Button { render() } label: { Label("Try again", systemImage: "arrow.clockwise") }
                        .buttonStyle(SecondaryButtonStyle())
                } else if fileURL == nil {
                    VStack(spacing: 8) {
                        ProgressView(value: progress)
                        Text("Rendering \(Int(progress * 100))%").font(.footnote.monospacedDigit())
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    Button { sharing = true } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        .buttonStyle(PrimaryButtonStyle())
                }
            }
            .padding()
            .background(Theme.cream.ignoresSafeArea())
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { finish() }
                }
            }
        }
        .onAppear { if fileURL == nil && task == nil { render() } }
        .onDisappear { task?.cancel(); player?.pause() }
        .sheet(isPresented: $sharing) {
            if let fileURL {
                ShareSheet(items: [fileURL]) { _ in finish() }
                    .presentationDetents([.medium, .large])
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if let player {
            VideoPlayer(player: player).onAppear { player.play() }
                .accessibilityLabel("Video preview")
        } else if let still {
            Image(uiImage: still).resizable().scaledToFit()
                .accessibilityLabel(request.title)
        } else {
            Color.black.opacity(0.08)
        }
    }

    private func finish() {
        task?.cancel()
        player?.pause()
        TempFiles.remove(fileURL)
        fileURL = nil
        onDone()
    }

    private func render() {
        error = nil; progress = 0
        let request = request
        task?.cancel()
        task = Task {
            do {
                let url = try await Self.produce(request) { p in Task { @MainActor in progress = p } }
                guard !Task.isCancelled else { TempFiles.remove(url); return }
                fileURL = url
                if url.pathExtension == "mp4" {
                    player = AVPlayer(url: url)
                } else {
                    still = UIImage(contentsOfFile: url.path)
                }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    nonisolated static func produce(_ request: ExportRequest, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            switch request {
            case .scoreStill(let layout), .artist(let layout):
                let url = TempFiles.newURL("jpg")
                guard let data = layout.renderStill().jpegData(compressionQuality: 0.92) else { throw VideoExportError.setup }
                try data.write(to: url, options: .atomic)
                progress(1)
                return url
            case .scoreVideo(let layout):
                let url = TempFiles.newURL("mp4")
                try VideoWriter().write(duration: 5, to: url, progress: progress) { t, rect in
                    layout.draw(in: rect, time: t)
                }
                return url
            case .timelapse(let frames):
                let url = TempFiles.newURL("mp4")
                let renderer = TimelapseRenderer(frames: frames, size: ShareLayout.videoSize)
                try VideoWriter().write(duration: renderer.duration, to: url, progress: progress) { t, rect in
                    renderer.draw(at: t, in: rect)
                }
                return url
            }
        }.value
    }
}

/// Aligns eyes and nose to the first frame with a similarity transform, then applies one constant crop.
struct TimelapseRenderer {
    let frames: [TimelapseFrame]
    let size: CGSize
    let secondsPerFrame = 0.8
    var duration: Double { max(1, Double(frames.count) * secondsPerFrame + 0.6) }

    func transform(for frame: TimelapseFrame) -> CGAffineTransform? {
        guard let reference = frames.first, frame.anchors.count == 3, reference.anchors.count == 3,
              let s = Similarity.fit(from: frame.anchors, to: reference.anchors) else { return nil }
        return s.affine.concatenating(outputCrop)
    }

    /// Constant crop around the reference eye line.
    var outputCrop: CGAffineTransform {
        guard let r = frames.first, r.anchors.count == 3 else { return .identity }
        let eyes = r.anchors[0...1]
        let eyeDistance = hypot(eyes.last!.x - eyes.first!.x, eyes.last!.y - eyes.first!.y)
        let center = CGPoint(x: (eyes.first!.x + eyes.last!.x) / 2, y: (eyes.first!.y + eyes.last!.y) / 2)
        let scale = size.width / max(1, eyeDistance * 2.6)
        return CGAffineTransform(translationX: -center.x, y: -center.y)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: size.width / 2, y: size.height * 0.42))
    }

    func draw(at time: Double, in rect: CGRect) {
        UIColor.black.setFill(); UIRectFill(rect)
        guard !frames.isEmpty else { return }
        let index = min(frames.count - 1, Int(time / secondsPerFrame))
        let frame = frames[index]
        if let ctx = UIGraphicsGetCurrentContext(), let t = transform(for: frame) {
            ctx.saveGState()
            ctx.concatenate(t)
            frame.image.draw(at: .zero)
            ctx.restoreGState()
        }
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let s = size.width / 1080
        let label = String(localized: "Day \(frame.day)")
        UIColor.black.withAlphaComponent(0.45).setFill()
        UIRectFill(CGRect(x: 0, y: size.height * 0.66, width: size.width, height: 120 * s))
        (label as NSString).draw(in: CGRect(x: size.width * 0.1, y: size.height * 0.66 + 20 * s, width: size.width * 0.8, height: 90 * s),
                                 withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 64 * s, weight: .semibold),
                                                  .foregroundColor: UIColor.white, .paragraphStyle: para])
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let completion: (Bool) -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.completionWithItemsHandler = { _, completed, _, _ in completion(completed) }
        return vc
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
