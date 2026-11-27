import SwiftUI
import UIKit

enum SaveError: LocalizedError {
    case notLocked
    var errorDescription: String? { String(localized: "Hold still until your brows are locked, then save again.") }
}

@MainActor
enum ProfileSaver {
    /// Saves the currently displayed (designed or salon) contour as a new profile, or as a new
    /// immutable revision of `existing`.
    static func save(model: AppModel, name: String, source: ProfileSource, design: StyleDesign,
                     shade: ShadeSetting?, baseline: Bool, existing: UUID? = nil) throws -> ShapeProfile {
        let camera = model.camera
        guard let engine = camera.camera.savedProfile(), let frame = camera.freeze() else { throw SaveError.notLocked }
        let revisionID = UUID()
        let touchUp = baseline ? camera.camera.touchUpReference(revision: revisionID) : nil
        var still: String?
        if let data = UIImage(cgImage: frame.image).jpegData(compressionQuality: 0.85) {
            still = try model.store.storeMedia(data, name: "ref-\(revisionID.uuidString).jpg")
        }
        let revision = ShapeRevision(id: revisionID, createdAt: Date(), engineProfile: engine, design: design,
                                     touchUp: touchUp, touchUpCapturedAt: touchUp == nil ? nil : Date(), referenceStill: still)
        if let existing, var profile = model.store.profile(existing) {
            try model.store.addRevision(revision, to: existing)
            profile.revisions.append(revision)
            return profile
        }
        let profile = ShapeProfile(id: UUID(), name: name, createdAt: Date(), source: source, revisions: [revision], shade: shade)
        try model.store.saveProfile(profile)
        return profile
    }
}

struct SaveShapeSheet: View {
    let design: StyleDesign
    let shade: ShadeSetting?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = String(localized: "My shape")
    @State private var baseline = true
    @State private var remind = false
    @State private var replace = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                } footer: { Text("Saved on this iPhone only.") }
                if let current = model.selectedProfile {
                    Section {
                        Toggle("Replace \u{201C}\(current.name)\u{201D}", isOn: $replace)
                    } footer: { Text("Replacing keeps your old progress photos with the earlier version of the shape.") }
                }
                Section {
                    Toggle("Save a touch-up baseline", isOn: $baseline)
                } footer: {
                    Text("Stores a small reference of the skin just outside your outline so later touch-ups can spot new hairs. You can delete it any time.")
                }
                if let days = model.prefs.quiz.reminderDays {
                    Section {
                        Toggle("Remind me every \(days) days", isOn: $remind)
                    }
                }
                Section {
                    Button("Capture my salon shape instead") {
                        dismiss()
                        model.go(.salonCapture)
                    }
                } footer: { Text("Just had your brows done? Save the shape you have now, measured fresh, before any styling.") }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Save shape")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
        }
    }

    private func save() {
        do {
            let existing = replace ? model.selectedProfile?.id : nil
            let profile = try ProfileSaver.save(model: model, name: name, source: .designed, design: design,
                                                shade: shade, baseline: baseline, existing: existing)
            model.store.updatePreferences { $0.design = design; $0.selectedProfileID = profile.id }
            if remind, let days = model.prefs.quiz.reminderDays {
                Task {
                    if await model.reminders.requestPermission() {
                        model.store.updatePreferences { $0.reminder = .everyDays(days); $0.reminderPrompted = true }
                        await model.reminders.schedule(profile: profile.id, name: profile.name, days: days, growOut: model.prefs.isGrowOut)
                    }
                }
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Fresh calibration of the unedited brows, saved as the salon shape before any style transformation.
/// The wearer checks each brow on the frozen, zoomed frame and can correct it before saving.
struct SalonCaptureView: View {
    @Environment(AppModel.self) private var model
    @State private var saved = false
    @State private var error: String?
    @State private var handled = 0
    @State private var reviewing: Side?

    private var camera: CameraController { model.camera }

    var body: some View {
        ZStack {
            LockGate(controller: camera) {
                if let side = reviewing {
                    ZStack {
                        OutlineEditor(controller: camera, side: side).id(side)
                        VStack(spacing: 12) {
                            Text(side == .left ? "Check your left brow" : "Check your right brow")
                                .font(.headline).foregroundStyle(.white)
                                .padding(12).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                                .padding(.top, 60)
                            Spacer()
                            Button(side == .left ? "Looks right · Next brow" : "Looks right · Save") {
                                if side == .left { focus(.right) } else { save() }
                            }
                            .buttonStyle(PrimaryButtonStyle()).padding(.horizontal, 24).padding(.bottom, 36)
                        }
                    }
                    .ignoresSafeArea()
                } else {
                    VStack(spacing: 12) {
                        HStack { CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }; Spacer() }
                            .padding(.horizontal, 16)
                        if camera.capturingStill {
                            Label(camera.stillRetry ? "Hold still a moment longer" : "Keep looking at the phone · taking a sharp photo",
                                  systemImage: "camera.aperture")
                                .font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
                                .padding(12).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                                .padding(.horizontal, 24)
                        }
                        Spacer()
                        Text(saved ? "Salon shape saved" : "This is your shape as it is now.")
                            .font(.headline).foregroundStyle(.white)
                            .padding(12).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                        if let error { Text(error).foregroundStyle(.white).padding(8).background(.red.opacity(0.7), in: RoundedRectangle(cornerRadius: 8)) }
                        if !saved {
                            Button("Check and save") { startReview() }.buttonStyle(PrimaryButtonStyle()).padding(.horizontal, 24)
                                .disabled(camera.capturingStill)
                        } else {
                            Button("Done") { model.resetTo(.home) }.buttonStyle(PrimaryButtonStyle()).padding(.horizontal, 24)
                        }
                    }
                    .padding(.bottom, 32)
                }
            }
            if !camera.hasFit {
                VStack { HStack { CameraIconButton(title: String(localized: "Close"), symbol: "xmark") { model.back() }; Spacer() }.padding(16); Spacer() }
            }
        }
        .onChange(of: camera.lockGeneration) { _, g in onLock(g) }
        .onAppear { if camera.isLocked { onLock(camera.lockGeneration) } }
    }

    /// Remeasure the actual boundary: show the measured shape with no style applied.
    private func onLock(_ g: Int) {
        if g > handled { handled = g; camera.camera.useShape(nil) }
    }

    /// Photo first (the wearer is still facing the phone), then freeze on it for the check.
    private func startReview() {
        error = nil
        camera.captureSteadyStill { _ in
            guard camera.camera.beginEditing(sharpest: true, upgrade: false) else {
                error = String(localized: "Hold still until your brows are locked."); return
            }
            focus(.left)
        }
    }

    private func focus(_ side: Side) {
        camera.camera.activeSide = side.engine
        camera.camera.zoom = 2.4
        reviewing = side
    }

    private func stopReview() {
        camera.camera.zoom = 1
        camera.camera.activeSide = nil
        camera.camera.endEditing()
        reviewing = nil
    }

    /// Saved while the verified frame is still frozen, so the stored contour is exactly what was checked.
    private func save() {
        camera.camera.zoom = 1
        camera.camera.activeSide = nil
        do {
            let profile = try ProfileSaver.save(model: model, name: String(localized: "Salon shape"), source: .salon,
                                                design: StyleDesign(), shade: nil, baseline: true)
            model.store.updatePreferences { $0.selectedProfileID = profile.id }
            saved = true
        } catch { self.error = error.localizedDescription }
        stopReview()
    }
}
