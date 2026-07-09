import Foundation

/// Request body for `POST /v1/mobile/register`. Field names match the Go edge's
/// `registerRequest`.
struct RegisterRequest: Encodable {
    let siteKey: String
    let appKey: String
    let platform: String
    let token: String
    let attributes: [String: String]?
    let locale: String
    let timezone: String
    let appVersion: String
    let sdkVersion: String

    enum CodingKeys: String, CodingKey {
        case siteKey = "site_key"
        case appKey = "app_key"
        case platform
        case token
        case attributes
        case locale
        case timezone
        case appVersion = "app_version"
        case sdkVersion = "sdk_version"
    }
}

/// A single native analytics event (Phase 1: push opens only).
struct MobileEvent: Encodable {
    let type: String
    let nid: Int64
}

/// Request body for `POST /v1/mobile/events`.
struct MobileEventsRequest: Encodable {
    let siteKey: String
    let appKey: String
    let events: [MobileEvent]

    enum CodingKeys: String, CodingKey {
        case siteKey = "site_key"
        case appKey = "app_key"
        case events
    }
}

/// The `ep` dictionary the dispatcher embeds in every push payload
/// (`{"aps": …, "ep": {"nid": …, "sk": …, "url": …}}`). Parsed from the
/// notification's userInfo so the SDK can track opens + route deep links.
struct EngagePopPayload {
    let notificationID: Int64?
    let url: URL?
    /// Rich-media image the Notification Service Extension attaches.
    let imageURL: URL?

    /// Extracts the EngagePop metadata from a notification's userInfo.
    init(userInfo: [AnyHashable: Any]) {
        guard let ep = userInfo["ep"] as? [String: Any] else {
            notificationID = nil
            url = nil
            imageURL = nil
            return
        }
        // nid may arrive as an Int, Int64, or NSNumber depending on the JSON path.
        if let n = ep["nid"] as? Int64 {
            notificationID = n
        } else if let n = ep["nid"] as? Int {
            notificationID = Int64(n)
        } else if let n = ep["nid"] as? NSNumber {
            notificationID = n.int64Value
        } else {
            notificationID = nil
        }
        if let s = ep["url"] as? String, !s.isEmpty {
            url = URL(string: s)
        } else {
            url = nil
        }
        if let s = ep["image"] as? String, !s.isEmpty {
            imageURL = URL(string: s)
        } else {
            imageURL = nil
        }
    }

    var isEngagePop: Bool { notificationID != nil }
}
