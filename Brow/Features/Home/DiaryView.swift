import SwiftUI

struct DiaryView: View {
    @Environment(AppModel.self) private var model
    @State private var profileID: UUID?
    @State private var from = Date.distantPast
    @State private var to = Date()
    @State private var excluded: Set<UUID> = []
    @State private var pendingDelete: ProgressEntry?

    private var entries: [ProgressEntry] {
        model.store.progress.filter { $0.profileID == (profileID ?? model.selectedProfile?.id) }
    }
    private var selected: [ProgressEntry] {
        let lower = Calendar.current.startOfDay(for: from)
        let upper = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: to)) ?? to
        return entries.filter { $0.date >= lower && $0.date < upper && !excluded.contains($0.id) }
    }

    var body: some View {
        CreamScreen {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button { model.back() } label: { Label("Back", systemImage: "chevron.left").frame(minHeight: 44) }
                    Spacer()
                    Button { capture() } label: { Label("Add photo", systemImage: "camera").frame(minHeight: 44) }
                }
                .padding(.horizontal, 20)
                Text("Progress").font(.largeTitle.weight(.bold)).padding(.horizontal, 20)
                    .accessibilityAddTraits(.isHeader)
                if model.store.profiles.count > 1 {
                    Picker("Shape", selection: Binding(get: { profileID ?? model.selectedProfile?.id }, set: { profileID = $0 })) {
                        ForEach(model.store.profiles) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .pickerStyle(.menu).padding(.horizontal, 20)
                }
                if entries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle").font(.largeTitle).foregroundStyle(Theme.roseText)
                            .accessibilityHidden(true)
                        Text("No progress photos yet. Take one from Grow-out to start your diary.")
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(40)
                    Spacer()
                } else {
                    List {
                        if entries.count >= 2 {
                            Section("Timelapse") {
                                DatePicker("From", selection: $from, in: ...to, displayedComponents: .date)
                                DatePicker("To", selection: $to, in: from..., displayedComponents: .date)
                                Button {
                                    model.require(.timelapse, from: .diary) { exportTimelapse() }
                                } label: { Label("Export timelapse (\(selected.count) photos)", systemImage: "film") }
                                .disabled(selected.count < 2)
                            }
                        }
                        Section("Photos") {
                            ForEach(entries) { entry in row(entry) }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
        }
        .onAppear {
            if let first = entries.first?.date { from = first }
            to = Date()
        }
        .confirmationDialog("Delete this photo?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete photo", role: .destructive) {
                if let e = pendingDelete { model.store.deleteProgress(e.id) }
                pendingDelete = nil
            }
        } message: { Text("The photo, its thumbnail and its date are removed from this iPhone.") }
    }

    private func row(_ entry: ProgressEntry) -> some View {
        let first = entries.first?.date ?? entry.date
        return HStack(spacing: 12) {
            if let thumb = model.store.image(entry.thumbFile) {
                Image(uiImage: thumb).resizable().scaledToFill().frame(width: 56, height: 72).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
            }
            VStack(alignment: .leading) {
                Text("Day \(ElapsedDays.day(of: entry.date, first: first))").font(.headline)
                Text(entry.date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
            }
            Spacer()
            Toggle("Include", isOn: Binding(get: { !excluded.contains(entry.id) },
                                             set: { if $0 { excluded.remove(entry.id) } else { excluded.insert(entry.id) } }))
                .labelsHidden()
                .accessibilityLabel("Include in timelapse")
        }
        .swipeActions {
            Button(role: .destructive) { pendingDelete = entry } label: { Label("Delete", systemImage: "trash") }
        }
        .contextMenu {
            Button(role: .destructive) { pendingDelete = entry } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func capture() {
        model.require(.progressCapture, from: .diary) {
            if model.selectedProfile == nil { model.alert = .message(String(localized: "Save a shape first, then add progress photos.")) }
            else { model.go(.growOut) }
        }
    }

    /// Elapsed day labels use the first selected capture as day 1.
    private func exportTimelapse() {
        let chosen = selected.sorted { $0.date < $1.date }
        guard let first = chosen.first?.date else { return }
        let frames = chosen.compactMap { e -> TimelapseFrame? in
            guard let image = model.store.image(e.photoFile), e.anchors.count == 3 else { return nil }
            return TimelapseFrame(image: image, anchors: e.anchors, day: ElapsedDays.day(of: e.date, first: first))
        }
        guard frames.count >= 2 else {
            model.alert = .message(String(localized: "At least two aligned photos are needed for a timelapse.")); return
        }
        model.exportRequest = .timelapse(frames)
    }
}
