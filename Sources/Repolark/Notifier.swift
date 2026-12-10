import AppKit
import RepolarkCore
@preconcurrency import UserNotifications

/// One notification per new breakage; clicking it opens the page on GitHub.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = Notifier()

    // Without an app bundle (`swift run`), asking for the notification centre crashes.
    private var center: UNUserNotificationCenter? { Bundle.main.bundleIdentifier == nil ? nil : .current() }

    /// False when macOS will not show them.
    func allow() async -> Bool {
        guard let center else { return false }
        center.delegate = self
        return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(_ breakage: Breakage) {
        let content = UNMutableNotificationContent()
        content.title = breakage.repo
        content.body = breakage.message
        content.sound = .default
        content.userInfo = ["url": breakage.url.absoluteString]
        center?.add(UNNotificationRequest(identifier: "\(breakage.repo) \(breakage.message)", content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let text = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: text) else { return }
        _ = await MainActor.run { NSWorkspace.shared.open(url) }
    }
}
