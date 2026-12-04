import Foundation
import ReWordKit
import UserNotifications

@MainActor
final class UserNotifier: UserNotifying {
    private var authorized = false

    init() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { [weak self] granted, _ in
            Task { @MainActor in self?.authorized = granted }
        }
    }

    func notify(_ body: String) {
        // Denied: fall back silently.
        let content = UNMutableNotificationContent()
        content.title = "ReWord"
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { _ in }
    }
}
