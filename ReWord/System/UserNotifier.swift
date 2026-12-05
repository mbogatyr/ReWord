import Foundation
import ReWordKit
import UserNotifications

@MainActor
final class UserNotifier: NSObject, UserNotifying, UNUserNotificationCenterDelegate {
    override init() {
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self // weak; AppModel keeps the notifier alive
        center.requestAuthorization(options: [.alert]) { _, _ in }
    }

    func notify(_ body: String, title: String?) {
        // Denied: the system drops it silently.
        let content = UNMutableNotificationContent()
        content.title = title ?? "ReWord"
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    /// Without this, banners are suppressed while ReWord is the active app (e.g. Settings open).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
