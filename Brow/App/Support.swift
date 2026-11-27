import Foundation
import UserNotifications

/// Temporary exports live here and are removed after sharing, cancellation and on next launch.
enum TempFiles {
    static var directory: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("EvenExports", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func newURL(_ ext: String) -> URL {
        directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    }
    static func remove(_ url: URL?) { if let url { try? FileManager.default.removeItem(at: url) } }
    static func cleanOnLaunch() { cleanAll() }
    static func cleanAll() { try? FileManager.default.removeItem(at: directory) }
}

/// Optional local reminders. Permission is requested only when the user turns one on.
@MainActor
final class ReminderScheduler {
    private let center = UNUserNotificationCenter.current()
    static func identifier(_ profile: UUID) -> String { "touchup-\(profile.uuidString)" }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces any existing request for this profile.
    func schedule(profile: UUID, name: String, days: Int, growOut: Bool) async {
        cancel(profile: profile)
        guard days > 0 else { return }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = growOut ? String(localized: "Grow-out check-in") : String(localized: "Time for a touch-up")
        content.body = growOut
            ? String(localized: "Take a progress photo to see how \(name) is coming along.")
            : String(localized: "Open Even to compare your brows with \(name).")
        content.userInfo = ["profileID": profile.uuidString]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(days * 86_400), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: Self.identifier(profile), content: content, trigger: trigger))
    }

    func cancel(profile: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier(profile)])
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier(profile)])
    }

    func cancelAll() {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
}
