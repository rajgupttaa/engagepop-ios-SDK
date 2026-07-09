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
    private let api: APIClient
    private let config: EngagePopConfig
    /// The delegate that was installed before us (if any) — we forward to it.
    weak var previousDelegate: UNUserNotificationCenterDelegate?
    var onDeepLink: ((URL) -> Void)?

    init(api: APIClient, config: EngagePopConfig) {
        self.api = api
        self.config = config
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        // Let the app's prior delegate decide if it wants to; otherwise show it.
        if let prev = previousDelegate,
           prev.responds(to: #selector(UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:))) {
            prev.userNotificationCenter?(center, willPresent: notification, withCompletionHandler: completionHandler)
            return
        }
        if #available(iOS 14.0, macOS 11.0, tvOS 14.0, *) {
            completionHandler([.banner, .sound, .badge])
        } else {
            completionHandler([.alert, .sound, .badge])
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let payload = EngagePopPayload(userInfo: userInfo)

        if let nid = payload.notificationID {
            trackOpen(nid: nid)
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

    private func trackOpen(nid: Int64) {
        let body = MobileEventsRequest(
            siteKey: config.siteKey,
            appKey: config.appKey,
            events: [MobileEvent(type: "push_open", nid: nid)]
        )
        api.sendEvents(body)
    }
}
#endif
