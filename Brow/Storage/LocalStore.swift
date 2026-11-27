import Foundation
import Observation
import UIKit
import BrowTracking

enum StoreError: LocalizedError {
    case lowStorage, unreadable, missingProfile
    var errorDescription: String? {
        switch self {
        case .lowStorage: String(localized: "There isn't enough free space on this iPhone to save this.")
        case .unreadable: String(localized: "This saved item couldn't be read.")
        case .missingProfile: String(localized: "That saved shape no longer exists.")
        }
    }
}

/// Protected, backup-excluded local storage. No account, no remote processing, no analytics.
@MainActor @Observable
final class LocalStore {
    private(set) var index = StoreIndex()
    private(set) var loadError: String?
    @ObservationIgnored let root: URL
    @ObservationIgnored private let fm = FileManager.default

    var preferences: Preferences { index.preferences }
    var profiles: [ShapeProfile] { index.profiles }
    var progress: [ProgressEntry] { index.progress.sorted { $0.date < $1.date } }

    init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EvenLocal", isDirectory: true)
        self.root = base
        prepare()
        load()
        cleanAbandoned()
    }

    var photosDir: URL { root.appendingPathComponent("media", isDirectory: true) }
    var stagingDir: URL { root.appendingPathComponent("staging", isDirectory: true) }
    private var indexURL: URL { root.appendingPathComponent("index.json") }

    private func prepare() {
        for dir in [root, photosDir, stagingDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.complete])
        }
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        var url = root
        try? url.setResourceValues(values)
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        do {
            var decoded = try JSONDecoder().decode(StoreIndex.self, from: data)
            // Keep compatible profiles; incompatible ones stay listed so the user can refit or delete.
            decoded.progress.removeAll { !fm.fileExists(atPath: photosDir.appendingPathComponent($0.photoFile).path) }
            index = decoded
        } catch {
            loadError = String(localized: "Some saved data couldn't be read and was left untouched.")
            try? fm.copyItem(at: indexURL, to: root.appendingPathComponent("index-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    /// Atomic metadata write. Files referenced by the new index must already be in place.
    private func persist() throws {
        let data = try JSONEncoder().encode(index)
        do { try data.write(to: indexURL, options: [.atomic, .completeFileProtection]) }
        catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError { throw StoreError.lowStorage }
    }

    /// Remove staged leftovers and media no record references.
    func cleanAbandoned() {
        for url in (try? fm.contentsOfDirectory(at: stagingDir, includingPropertiesForKeys: nil)) ?? [] { try? fm.removeItem(at: url) }
        var referenced = Set<String>()
        for e in index.progress { referenced.insert(e.photoFile); referenced.insert(e.thumbFile) }
        for p in index.profiles { for r in p.revisions { if let s = r.referenceStill { referenced.insert(s) } } }
        for url in (try? fm.contentsOfDirectory(at: photosDir, includingPropertiesForKeys: nil)) ?? []
            where !referenced.contains(url.lastPathComponent) { try? fm.removeItem(at: url) }
    }

    // MARK: Preferences

    func updatePreferences(_ change: (inout Preferences) -> Void) {
        change(&index.preferences)
        try? persist()
    }

    // MARK: Media

    /// Stage bytes, then move into protected media. Returns the stored filename.
    func storeMedia(_ data: Data, name: String) throws -> String {
        let staged = stagingDir.appendingPathComponent(name)
        do { try data.write(to: staged, options: [.atomic, .completeFileProtection]) }
        catch let e as NSError where e.code == NSFileWriteOutOfSpaceError { throw StoreError.lowStorage }
        let final = photosDir.appendingPathComponent(name)
        if fm.fileExists(atPath: final.path) { try fm.removeItem(at: final) }
        try fm.moveItem(at: staged, to: final)
        return name
    }

    func mediaURL(_ name: String) -> URL { photosDir.appendingPathComponent(name) }
    func image(_ name: String?) -> UIImage? {
        guard let name else { return nil }
        return UIImage(contentsOfFile: mediaURL(name).path)
    }

    // MARK: Profiles

    func profile(_ id: UUID?) -> ShapeProfile? { index.profiles.first { $0.id == id } }

    func saveProfile(_ profile: ShapeProfile, select: Bool = true) throws {
        if let i = index.profiles.firstIndex(where: { $0.id == profile.id }) { index.profiles[i] = profile }
        else { index.profiles.append(profile) }
        if select { index.preferences.selectedProfileID = profile.id }
        try persist()
    }

    /// Editing a contour creates a new immutable revision.
    func addRevision(_ revision: ShapeRevision, to id: UUID) throws {
        guard let i = index.profiles.firstIndex(where: { $0.id == id }) else { throw StoreError.missingProfile }
        guard !index.profiles[i].revisions.contains(where: { $0.id == revision.id }) else { return }
        index.profiles[i].revisions.append(revision)
        try persist()
    }

    func replaceTouchUpBaseline(_ reference: TouchUpReferenceBox, profile id: UUID) throws {
        guard let i = index.profiles.firstIndex(where: { $0.id == id }), !index.profiles[i].revisions.isEmpty else { throw StoreError.missingProfile }
        let last = index.profiles[i].revisions.count - 1
        index.profiles[i].revisions[last].touchUp = reference.value
        index.profiles[i].revisions[last].touchUpCapturedAt = Date()
        try persist()
    }

    func renameProfile(_ id: UUID, to name: String) {
        guard let i = index.profiles.firstIndex(where: { $0.id == id }) else { return }
        index.profiles[i].name = name; try? persist()
    }

    /// Deleting a profile also deletes its linked progress photos.
    func deleteProfile(_ id: UUID) {
        let linked = index.progress.filter { $0.profileID == id }
        index.progress.removeAll { $0.profileID == id }
        let stills = index.profiles.first { $0.id == id }?.revisions.compactMap(\.referenceStill) ?? []
        index.profiles.removeAll { $0.id == id }
        if index.preferences.selectedProfileID == id { index.preferences.selectedProfileID = index.profiles.first?.id }
        try? persist()
        for e in linked { removeMedia(e.photoFile); removeMedia(e.thumbFile) }
        stills.forEach(removeMedia)
    }

    // MARK: Progress

    /// Idempotent: a retry with the same entry ID cannot duplicate it.
    func addProgress(_ entry: ProgressEntry) throws {
        guard !index.progress.contains(where: { $0.id == entry.id }) else { return }
        index.progress.append(entry)
        try persist()
    }

    /// Photo, thumbnail and metadata are deleted together.
    func deleteProgress(_ id: UUID) {
        guard let entry = index.progress.first(where: { $0.id == id }) else { return }
        index.progress.removeAll { $0.id == id }
        try? persist()
        removeMedia(entry.photoFile); removeMedia(entry.thumbFile)
    }

    private func removeMedia(_ name: String) { try? fm.removeItem(at: photosDir.appendingPathComponent(name)) }

    // MARK: Erase

    func eraseAll() {
        try? fm.removeItem(at: root)
        index = StoreIndex()
        prepare()
        try? persist()
    }
}

/// Wrapper so the store API does not leak the engine type into call sites that do not need it.
struct TouchUpReferenceBox { let value: TouchUpReference }
