#if os(iOS)
import Foundation
import UserNotifications

/// Optional base class for a **Notification Service Extension**. Subclass it in
/// your NSE target to get rich-media (image) notifications for free:
///
/// ```swift
/// import EngagePop
/// class NotificationService: EngagePopNotificationService {}
/// ```
///
/// It downloads the image EngagePop attaches (`ep.image`) and shows it below the
/// alert. Override `didReceive` and call `super` if you need custom handling too.
open class EngagePopNotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttempt: UNMutableNotificationContent?

    /// Set this (in your NSE subclass) to the App Group your app shares, so
    /// notifications delivered in the background are also captured into the inbox:
    /// `override init() { super.init(); EngagePopNotificationService.appGroupIdentifier = "group.com.you.app" }`
    public static var appGroupIdentifier: String?

    open override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        let mutable = request.content.mutableCopy() as? UNMutableNotificationContent
        bestAttempt = mutable

        let payload = EngagePopPayload(userInfo: request.content.userInfo)

        // Capture into the shared inbox (the app reads the same App Group store).
        if payload.isEngagePop, let group = Self.appGroupIdentifier, let shared = UserDefaults(suiteName: group) {
            Inbox(defaults: shared).add(
                EngagePopMessage.from(payload: payload, title: request.content.title, body: request.content.body)
            )
        }

        guard let mutable = mutable, let imageURL = payload.imageURL else {
            contentHandler(request.content)
            return
        }

        downloadAttachment(url: imageURL) { attachment in
            if let attachment = attachment {
                mutable.attachments = [attachment]
            }
            contentHandler(mutable)
        }
    }

    open override func serviceExtensionTimeWillExpire() {
        // The system is about to kill us — deliver whatever we have.
        if let handler = contentHandler, let content = bestAttempt {
            handler(content)
        }
    }

    private func downloadAttachment(
        url: URL,
        completion: @escaping (UNNotificationAttachment?) -> Void
    ) {
        URLSession.shared.downloadTask(with: url) { location, _, _ in
            guard let location = location else {
                completion(nil)
                return
            }
            let ext = url.pathExtension.isEmpty ? "img" : url.pathExtension
            let dest = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent(UUID().uuidString + "." + ext)
            do {
                try FileManager.default.moveItem(at: location, to: dest)
                let attachment = try UNNotificationAttachment(identifier: "ep-image", url: dest, options: nil)
                completion(attachment)
            } catch {
                completion(nil)
            }
        }.resume()
    }
}
#endif
