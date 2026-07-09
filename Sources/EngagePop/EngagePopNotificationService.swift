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

    open override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        let mutable = request.content.mutableCopy() as? UNMutableNotificationContent
        bestAttempt = mutable

        let payload = EngagePopPayload(userInfo: request.content.userInfo)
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
