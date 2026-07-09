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

    public init(
        siteKey: String,
        appKey: String,
        apiBaseURL: URL = URL(string: "https://edge.engagepop.com")!,
        debugLogging: Bool = false
    ) {
        self.siteKey = siteKey
        self.appKey = appKey
        self.apiBaseURL = apiBaseURL
        self.debugLogging = debugLogging
    }
}

enum EngagePopInfo {
    /// Sent as `sdk_version` on register so the dashboard can see SDK adoption.
    static let sdkVersion = "0.1.0"
    static let platform = "ios"
}
