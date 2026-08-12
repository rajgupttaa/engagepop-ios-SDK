import Foundation

/// Small persistence layer for the device token the SDK last registered. Backed
/// by UserDefaults; the token is not a secret (Apple issues it to the app), so
/// Keychain isn't required — noted as a possible hardening in the README.
final class Storage {
    private let defaults: UserDefaults
    private enum Keys {
        static let lastToken = "engagepop.lastPushToken"
        static let attributes = "engagepop.attributes"
        static let visitorID = "engagepop.visitorID"
        static let subscribed = "engagepop.subscribed"
    }

    /// Set once the device submits an email — used by the `subscribed` audience
    /// condition (mirrors the web `ep_subscribed` flag).
    var subscribed: Bool {
        get { defaults.bool(forKey: Keys.subscribed) }
        set { defaults.set(newValue, forKey: Keys.subscribed) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var lastPushToken: String? {
        get { defaults.string(forKey: Keys.lastToken) }
        set { defaults.set(newValue, forKey: Keys.lastToken) }
    }

    /// The identify() attribute store, persisted so it survives launches and can
    /// be included on the next register.
    var attributes: [String: String] {
        get { (defaults.dictionary(forKey: Keys.attributes) as? [String: String]) ?? [:] }
        set { defaults.set(newValue, forKey: Keys.attributes) }
    }

    /// A stable per-install id used for deterministic A/B bucketing (so a device
    /// always sees the same variant). Generated once, then persisted.
    var visitorID: String {
        if let existing = defaults.string(forKey: Keys.visitorID) { return existing }
        let id = "v_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        defaults.set(id, forKey: Keys.visitorID)
        return id
    }

    /// Generic renderer persistence (countdown deadlines, "ep." namespaced).
    func rendererGet(_ key: String) -> String? {
        defaults.string(forKey: "engagepop.ep.\(key)")
    }

    func rendererPut(_ key: String, _ value: String) {
        defaults.set(value, forKey: "engagepop.ep.\(key)")
    }

    /// Prize won by a once-per-visitor spin wheel ("1" = spun, no label).
    func spunPrize(campaignID: Int64) -> String? {
        defaults.string(forKey: "engagepop.spun.\(campaignID)")
    }

    func recordSpin(campaignID: Int64, prize: String) {
        defaults.set(prize, forKey: "engagepop.spun.\(campaignID)")
    }

    /// Clears identify attributes (reset), keeping the push token — the device is
    /// still registered, it's just no longer identified as a known user.
    func clearAttributes() {
        defaults.removeObject(forKey: Keys.attributes)
    }

    func clear() {
        defaults.removeObject(forKey: Keys.lastToken)
        defaults.removeObject(forKey: Keys.attributes)
    }
}

/// Converts a raw APNs device-token `Data` into the lowercase hex string the
/// register endpoint expects. Pulled out as a free function so it's unit-testable
/// without any Apple push machinery.
func hexEncode(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

/// Keys the main app mirrors into the App Group defaults so the Notification
/// Service Extension — a separate process that can't see the app's config or
/// `.standard` defaults — can send delivery receipts (`push_delivered`).
enum SharedKeys {
    static let siteKey = "engagepop.shared.siteKey"
    static let appKey = "engagepop.shared.appKey"
    static let apiBaseURL = "engagepop.shared.apiBaseURL"
    static let pushToken = "engagepop.shared.pushToken"
    static let visitorID = "engagepop.shared.visitorID"
}
