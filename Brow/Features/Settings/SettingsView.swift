import StoreKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var deleteProfile: ShapeProfile?
    @State private var confirmErase = false
    @State private var restoreMessage: String?
    @State private var manageSubscriptions = false
    @State private var showPrivacy = false
    @State private var renaming: ShapeProfile?
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            Form {
                goalSection
                profilesSection
                remindersSection
                purchasesSection
                Section("Privacy and permissions") {
                    Button("How Even uses your data") { showPrivacy = true }
                    Button("Camera, microphone and notification settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    LabeledContent("Progress photos", value: "\(model.store.progress.count)")
                    Button("Erase all data", role: .destructive) { confirmErase = true }
                }
                #if DEBUG
                Section("Developer") {
                    Toggle("Tracking debug overlay", isOn: Binding(get: { model.camera.debugOverlay }, set: { model.camera.debugOverlay = $0 }))
                    Toggle("Force premium (debug only)", isOn: Binding(get: { model.commerce.debugForcePremium }, set: { model.commerce.debugForcePremium = $0 }))
                    LabeledContent("Score config", value: model.scoreConfig.version)
                    LabeledContent("Presets", value: PresetTable.version)
                }
                #endif
            }
            .scrollContentBackground(.hidden)
            .background(Theme.cream.ignoresSafeArea())
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showPrivacy) { PrivacyView() }
            .manageSubscriptionsSheet(isPresented: $manageSubscriptions)
            .confirmationDialog(deleteTitle, isPresented: Binding(get: { deleteProfile != nil }, set: { if !$0 { deleteProfile = nil } }),
                                titleVisibility: .visible) {
                Button("Delete shape and its photos", role: .destructive) {
                    if let p = deleteProfile {
                        model.reminders.cancel(profile: p.id)
                        model.exportRequest = nil
                        model.store.deleteProfile(p.id)
                    }
                    deleteProfile = nil
                }
            } message: {
                Text("This deletes the saved shape, its touch-up baseline, \(linkedCount) linked progress photos and any reminder for it.")
            }
            .confirmationDialog("Erase all data?", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("Erase everything", role: .destructive) {
                    model.exportRequest = nil
                    dismiss()
                    model.eraseEverything()
                }
            } message: {
                Text("Removes saved shapes, baselines, progress photos, preferences, temporary exports and reminders from this iPhone. Purchases stay with your Apple Account.")
            }
            .alert("Rename shape", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") { if let r = renaming { model.store.renameProfile(r.id, to: newName) }; renaming = nil }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
        }
    }

    private var deleteTitle: String {
        String(localized: "Delete \u{201C}\(deleteProfile?.name ?? "")\u{201D}?")
    }
    private var linkedCount: Int { model.store.progress.filter { $0.profileID == deleteProfile?.id }.count }

    private var goalSection: some View {
        Section {
            Picker("Current goal", selection: Binding(get: { model.prefs.goal }, set: { g in model.store.updatePreferences { $0.goalOverride = g } })) {
                Text("Not set").tag(BrowGoal?.none)
                ForEach(BrowGoal.allCases) { Text($0.title).tag(Optional($0)) }
            }
            Button("Retake the quiz") { dismiss(); model.go(.quiz(next: .home)) }
        } header: { Text("Your guide") } footer: {
            Text("Grow-out takes effect immediately everywhere: no removal steps, fill and progress only. Past progress stays available.")
        }
    }

    private var profilesSection: some View {
        Section("Saved shapes") {
            if model.store.profiles.isEmpty { Text("No saved shapes.").foregroundStyle(.secondary) }
            ForEach(model.store.profiles) { p in
                HStack {
                    VStack(alignment: .leading) {
                        Text(p.name)
                        Text("\(p.source == .salon ? String(localized: "Salon") : String(localized: "Designed")) · \(p.createdAt.formatted(date: .abbreviated, time: .omitted)) · \(p.revisions.count) version(s)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.prefs.selectedProfileID == p.id { Image(systemName: "checkmark").accessibilityLabel("Selected") }
                }
                .contentShape(Rectangle())
                .onTapGesture { model.store.updatePreferences { $0.selectedProfileID = p.id } }
                .swipeActions {
                    Button(role: .destructive) { deleteProfile = p } label: { Label("Delete", systemImage: "trash") }
                    Button { newName = p.name; renaming = p } label: { Label("Rename", systemImage: "pencil") }
                }
            }
        }
    }

    private var remindersSection: some View {
        Section {
            Picker("Touch-up reminder", selection: Binding(get: { model.prefs.reminder.days ?? 0 }, set: setReminder)) {
                Text("Off").tag(0)
                ForEach([14, 18, 21, 30, 45, 75], id: \.self) { Text("Every \($0) days").tag($0) }
            }
        } header: { Text("Reminders") } footer: {
            Text("A single local reminder after each session. Changing it replaces the scheduled one.")
        }
    }

    private func setReminder(_ days: Int) {
        Task {
            if days > 0, !(await model.reminders.requestPermission()) { return }
            model.store.updatePreferences { $0.reminder = days > 0 ? .everyDays(days) : .off; $0.reminderPrompted = true }
            for p in model.store.profiles {
                if days > 0 { await model.reminders.schedule(profile: p.id, name: p.name, days: days, growOut: model.prefs.isGrowOut) }
                else { model.reminders.cancel(profile: p.id) }
            }
        }
    }

    private var purchasesSection: some View {
        Section {
            LabeledContent("Access", value: accessText)
            Button("Restore purchases") {
                Task {
                    switch await model.commerce.restore() {
                    case .restored: restoreMessage = String(localized: "Purchases restored.")
                    case .nothingActive: restoreMessage = String(localized: "No active purchase found.")
                    case .failed(let m): restoreMessage = m
                    }
                }
            }
            if model.access.isPremium {
                Button("Manage subscription") { manageSubscriptions = true }
            } else {
                Button("See premium") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        model.paywall = PaywallContext(source: model.route, pending: nil, textLed: true)
                    }
                }
            }
            if let restoreMessage { Text(restoreMessage).font(.footnote) }
        } header: { Text("Purchases") } footer: {
            Text("If access ends, your saved shapes and photos stay on this iPhone and you can still view, export or delete them.")
        }
    }

    private var accessText: String {
        switch model.access {
        case .free: String(localized: "Free")
        case .premium(.lifetime): String(localized: "Lifetime")
        case .premium(.annual): String(localized: "Annual")
        case .premium(.monthly): String(localized: "Monthly")
        }
    }
}
