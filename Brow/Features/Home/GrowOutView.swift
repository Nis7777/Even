import SwiftUI
import UIKit

/// Fill-only comparison with the desired contour plus a dated, registered progress capture.
struct GrowOutView: View {
    @Environment(AppModel.self) private var model
    @State private var handled = 0
    @State private var fitted = false
    @State private var capture: PendingCapture?
    @State private var error: String?

    struct PendingCapture: Identifiable {
        let id = UUID()
        let image: UIImage
        let anchors: [CGPoint]
    }

    private var camera: CameraController { model.camera }

    var body: some View {
        ZStack {
            LockGate(controller: camera) {
                VStack(spacing: 12) {
                    HStack { CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }; Spacer() }
                        .padding(.horizontal, 16)
                    Text(fitted ? "Fill inside the outline while your brows grow. No removal." : "Your saved shape couldn't be fitted. Try again in even light.")
                        .multilineTextAlignment(.center).foregroundStyle(.white)
                        .padding(12).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 16)
                    Spacer()
                    if let error { Text(error).foregroundStyle(.white).padding(8).background(.red.opacity(0.7), in: RoundedRectangle(cornerRadius: 8)) }
                    HStack {
                        Button { camera.recalibrate() } label: { Label("Refit", systemImage: "arrow.clockwise") }
                            .buttonStyle(CameraControlStyle())
                        Button { takePhoto() } label: { Label("Progress photo", systemImage: "camera") }
                            .buttonStyle(CameraControlStyle())
                            .disabled(!fitted)
                    }
                    .padding(.bottom, 28)
                }
            }
            if !camera.hasFit {
                VStack { HStack { CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }; Spacer() }.padding(16); Spacer() }
            }
        }
        .onChange(of: camera.lockGeneration) { _, g in onLock(g) }
        .onAppear { if camera.isLocked { onLock(camera.lockGeneration) } }
        .sheet(item: $capture) { c in
            CapturePreview(image: c.image, save: { save(c) }, discard: { capture = nil })
        }
    }

    private func onLock(_ g: Int) {
        guard g > handled else { return }
        handled = g
        guard let profile = model.selectedProfile, let revision = profile.current, profile.isCompatible else { fitted = false; return }
        fitted = camera.camera.restore(revision.engineProfile)
        let shade = profile.shade ?? .fallback
        camera.camera.fillColor = shade.uiColor.withAlphaComponent(shade.intensity)
    }

    /// Never infer regrowth from an unregistered image: require stable eye/nose anchors.
    private func takePhoto() {
        guard let frame = camera.freeze() else { error = String(localized: "Hold still until your brows are locked."); return }
        guard let lm = StillAnalysis.landmarks(frame.image) else {
            error = String(localized: "Your eyes and nose need to be clearly visible for an aligned photo."); return
        }
        error = nil
        capture = PendingCapture(image: UIImage(cgImage: frame.image), anchors: lm.anchors)
    }

    private func save(_ c: PendingCapture) {
        guard let profile = model.selectedProfile, let revision = profile.current else { return }
        do {
            guard let photo = c.image.jpegData(compressionQuality: 0.88),
                  let thumb = c.image.preparingThumbnail(of: CGSize(width: 240, height: 320))?.jpegData(compressionQuality: 0.8)
            else { return }
            let id = c.id
            let photoName = try model.store.storeMedia(photo, name: "p-\(id.uuidString).jpg")
            let thumbName = try model.store.storeMedia(thumb, name: "t-\(id.uuidString).jpg")
            try model.store.addProgress(ProgressEntry(id: id, date: Date(), profileID: profile.id, revisionID: revision.id,
                                                      photoFile: photoName, thumbFile: thumbName, anchors: c.anchors,
                                                      imageSize: c.image.size))
            capture = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct CapturePreview: View {
    let image: UIImage
    let save: () -> Void
    let discard: () -> Void
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Progress photo preview")
                Text("Saved only on this iPhone, excluded from backups.").font(.footnote)
                Button("Save to diary", action: save).buttonStyle(PrimaryButtonStyle())
                Button("Discard", role: .destructive, action: discard).buttonStyle(SecondaryButtonStyle())
            }
            .padding()
            .navigationTitle(Date().formatted(date: .abbreviated, time: .omitted))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
