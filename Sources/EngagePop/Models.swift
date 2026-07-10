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

/// A single native data-layer / analytics event. Fields are per-type; unset
/// optionals are omitted from the JSON (Swift's synthesized `encodeIfPresent`).
struct MobileEvent: Encodable {
    let type: String
    var nid: Int64? = nil
    var attributes: [String: String]? = nil
    var event: String? = nil
    var product: String? = nil
    var name: String? = nil
    var location: String? = nil
    var url: String? = nil
    var value: Double? = nil
    var order: String? = nil
    var campaignID: Int64? = nil
    // In-app popup analytics + lead capture.
    var variant: String? = nil
    var label: String? = nil
    var email: String? = nil
    var fields: [String: String]? = nil

    enum CodingKeys: String, CodingKey {
        case type, nid, attributes, event, product, name, location, url, value, order
        case campaignID = "campaign_id"
        case variant, label, email, fields
    }
}

/// Request body for `POST /v1/mobile/events`. `token` lets the server apply an
/// identify to the right device.
struct MobileEventsRequest: Encodable {
    let siteKey: String
    let appKey: String
    var token: String? = nil
    var visitorId: String? = nil
    let events: [MobileEvent]

    enum CodingKeys: String, CodingKey {
        case siteKey = "site_key"
        case appKey = "app_key"
        case token
        case visitorId = "visitor_id"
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
