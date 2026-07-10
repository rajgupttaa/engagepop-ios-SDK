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

    /// Credentials for the `push_delivered` receipt. Normally you set nothing:
    /// the main app mirrors them into the App Group on `configure()` and the NSE
    /// reads them from there. Apps without an App Group can set these statics in
    /// the NSE subclass instead (they win over the App Group copies).
    public static var siteKey: String?
    public static var appKey: String?
    public static var apiBaseURL: URL?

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

        // The NSE runs for every push (mutable-content:1), so this is the one
        // place a "delivered" receipt can be reported even when the app never
        // opens. Fire-and-forget: delivery of the notification is never delayed.
        if payload.isEngagePop, let nid = payload.notificationID {
            postDeliveryReceipt(nid: nid)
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

    /// Best-effort `push_delivered` receipt to `/v1/mobile/events`. The NSE is a
    /// separate process: no Outbox, no retry — the extension may be killed within
    /// seconds, so a lost receipt is acceptable (delivered is a rate, not a ledger).
    private func postDeliveryReceipt(nid: Int64) {
        let shared = Self.appGroupIdentifier.flatMap { UserDefaults(suiteName: $0) }
        guard
            let siteKey = Self.siteKey ?? shared?.string(forKey: SharedKeys.siteKey),
            let appKey = Self.appKey ?? shared?.string(forKey: SharedKeys.appKey)
        else { return } // not configured for receipts — nothing to send
        let base = Self.apiBaseURL
            ?? shared?.string(forKey: SharedKeys.apiBaseURL).flatMap(URL.init(string:))
            ?? URL(string: "https://edge.engagepop.com")!

        let req = MobileEventsRequest(
            siteKey: siteKey, appKey: appKey,
            token: shared?.string(forKey: SharedKeys.pushToken),
            visitorId: shared?.string(forKey: SharedKeys.visitorID),
            events: [MobileEvent(type: "push_delivered", nid: nid)]
        )
        guard let body = try? JSONEncoder().encode(req) else { return }

        var urlRequest = URLRequest(url: base.appendingPathComponent("v1/mobile/events"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = body
        urlRequest.timeoutInterval = 10
        URLSession.shared.dataTask(with: urlRequest).resume()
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
