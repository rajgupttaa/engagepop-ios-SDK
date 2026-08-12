import Foundation

/// Immutable configuration for the SDK, set once via ``EngagePop/configure(_:)``.
public struct EngagePopConfig {
    /// Public site key from the EngagePop dashboard (e.g. `ep_…`).
    public let siteKey: String
    /// Per-app key shown on the dashboard's Mobile Apps screen (e.g. `epm_…`).
    public let appKey: String
    /// Delivery-plane base URL. Defaults to EngagePop's production edge.
    public let apiBaseURL: URL
    /// When true, the SDK logs its network calls to the console.
    public let debugLogging: Bool
    /// Optional App Group id shared with your Notification Service Extension, so
    /// the inbox also captures notifications delivered in the background.
    public let appGroupIdentifier: String?
    /// When true (default), the SDK shows an eligible in-app popup automatically
    /// on launch. Set false to control placement yourself — the popup then only
    /// appears when you call ``EngagePop/refreshInAppMessages()`` (e.g. on the
    /// screens where a popup is appropriate).
    public let autoShowInAppMessages: Bool

    public init(
        siteKey: String,
        appKey: String,
        apiBaseURL: URL = URL(string: "https://edge.engagepop.com")!,
        debugLogging: Bool = false,
        appGroupIdentifier: String? = nil,
        autoShowInAppMessages: Bool = true
    ) {
        self.siteKey = siteKey
        self.appKey = appKey
        self.apiBaseURL = apiBaseURL
        self.debugLogging = debugLogging
        self.appGroupIdentifier = appGroupIdentifier
        self.autoShowInAppMessages = autoShowInAppMessages
    }
}

enum EngagePopInfo {
    /// Sent as `sdk_version` on register so the dashboard can see SDK adoption.
    static let sdkVersion = "0.3.1"
    static let platform = "ios"
}
