import Foundation

#if canImport(UserNotifications)
import UserNotifications

/// The SDK's `UNUserNotificationCenterDelegate`. It:
///   - shows EngagePop notifications while the app is foregrounded,
///   - reports a `push_open` when the user taps one,
///   - hands the notification's deep-link URL to the host app.
///
/// It chains to any delegate the app had already set, so installing the SDK
/// never silently breaks the app's own notification handling.
final class PushCoordinator: NSObject, UNUserNotificationCenterDelegate {
    private let config: EngagePopConfig
    /// The delegate that was installed before us (if any) — we forward to it.
    weak var previousDelegate: UNUserNotificationCenterDelegate?
    var onDeepLink: ((URL) -> Void)?

    init(config: EngagePopConfig) {
        self.config = config
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let payload = EngagePopPayload(userInfo: notification.request.content.userInfo)

        // Decide per-notification (consistent with didReceive): if it's OUR push,
        // capture it + show the foreground banner ourselves. If it's the app's
        // own notification, defer to the delegate the app had installed.
        if payload.isEngagePop {
            capture(notification, payload: payload)
            if #available(iOS 14.0, macOS 11.0, tvOS 14.0, *) {
                completionHandler([.banner, .sound, .badge])
            } else {
                completionHandler([.alert, .sound, .badge])
            }
            return
        }
        if let prev = previousDelegate,
           prev.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:))) {
            prev.userNotificationCenter?(center, willPresent: notification, withCompletionHandler: completionHandler)
        } else {
            completionHandler([])
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let content = response.notification.request.content
        let payload = EngagePopPayload(userInfo: content.userInfo)

        if let nid = payload.notificationID {
            capture(response.notification, payload: payload)
            EngagePop.reportEvents([MobileEvent(type: "push_open", nid: nid)])
            if let url = payload.url {
                // Route on the main thread — the host app typically navigates UI.
                DispatchQueue.main.async { [weak self] in self?.onDeepLink?(url) }
            }
        }

        // Forward to the app's prior delegate, then finish.
        if let prev = previousDelegate,
           prev.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:))) {
            prev.userNotificationCenter?(center, didReceive: response, withCompletionHandler: completionHandler)
        } else {
            completionHandler()
        }
    }

    /// Record an EngagePop notification into the local inbox (de-duped by id).
    private func capture(_ notification: UNNotification, payload: EngagePopPayload) {
        let content = notification.request.content
        EngagePop.shared.inbox?.add(
            EngagePopMessage.from(payload: payload, title: content.title, body: content.body)
        )
    }
}
#endif
