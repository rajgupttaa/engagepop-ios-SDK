import Foundation

#if canImport(UserNotifications)
import UserNotifications
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// EngagePop iOS SDK — native push for your app.
///
/// Minimal setup (in your `AppDelegate` / `App`):
/// ```swift
/// EngagePop.configure(siteKey: "ep_…", appKey: "epm_…")
/// EngagePop.requestPushAuthorization()
/// ```
/// Then forward the two APNs callbacks from your `UIApplicationDelegate`:
/// ```swift
/// func application(_ app: UIApplication,
///                  didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
///     EngagePop.setDeviceToken(token)
/// }
/// func application(_ app: UIApplication,
///                  didFailToRegisterForRemoteNotificationsWithError error: Error) {
///     EngagePop.handleRegistrationError(error)
/// }
/// ```
public final class EngagePop {
    /// Shared instance. Most callers use the static convenience methods instead.
    public static let shared = EngagePop()

    private var config: EngagePopConfig?
    private var api: APIClient?
    private var outbox: Outbox?
    private let storage = Storage()
    #if canImport(UserNotifications)
    private var coordinator: PushCoordinator?
    #endif
    #if canImport(UIKit)
    private var inApp: InAppCoordinator?
    #endif

    /// The in-app notification history (bell / inbox). Available after `configure`.
    public private(set) var inbox: Inbox?

    /// Called with the deep-link URL when the user taps an EngagePop push that
    /// carries one. Set this to route the user to the right screen.
    public var deepLinkHandler: ((URL) -> Void)?

    private init() {}

    // MARK: - Configuration

    /// Configure the SDK. Call once, as early as possible in app launch.
    public static func configure(_ config: EngagePopConfig) {
        shared.applyConfig(config)
    }

    /// Convenience for the common case (production edge, no debug logging).
    public static func configure(siteKey: String, appKey: String) {
        configure(EngagePopConfig(siteKey: siteKey, appKey: appKey))
    }

    private func applyConfig(_ config: EngagePopConfig) {
        self.config = config
        EPLog.enabled = config.debugLogging
        self.api = APIClient(config: config)

        let outbox = Outbox(config: config)
        // Device attestation (App Attest): the outbox attaches a session token to
        // register/events when the server's per-app attestation mode wants one.
        outbox.attestation = Attestation(config: config)
        self.outbox = outbox

        let inboxDefaults = config.appGroupIdentifier.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        self.inbox = Inbox(defaults: inboxDefaults)

        // Mirror the credentials into the App Group so the Notification Service
        // Extension (a separate process) can send push_delivered receipts.
        if let group = config.appGroupIdentifier, let shared = UserDefaults(suiteName: group) {
            shared.set(config.siteKey, forKey: SharedKeys.siteKey)
            shared.set(config.appKey, forKey: SharedKeys.appKey)
            shared.set(config.apiBaseURL.absoluteString, forKey: SharedKeys.apiBaseURL)
            shared.set(storage.visitorID, forKey: SharedKeys.visitorID)
        }

        #if canImport(UserNotifications)
        let coord = PushCoordinator(config: config)
        coord.onDeepLink = { [weak self] url in self?.deepLinkHandler?(url) }
        // Preserve any delegate the app already installed so we don't clobber it.
        let center = UNUserNotificationCenter.current()
        coord.previousDelegate = center.delegate
        center.delegate = coord
        self.coordinator = coord
        #endif

        #if canImport(UIKit)
        let inApp = InAppCoordinator(config: config, api: api!, storage: storage)
        self.inApp = inApp
        // Auto-show a popup on launch only if the app opted in (default). Apps
        // that want to control placement call refreshInAppMessages() themselves.
        if config.autoShowInAppMessages { inApp.refresh() }
        observeForeground()
        #endif

        // Drain anything a previous launch couldn't deliver (offline at launch).
        outbox.flush()

        EPLog.debug("configured for site \(config.siteKey)")
    }

    /// Flush the outbox when the app returns to the foreground (retries anything
    /// that failed while offline / backgrounded).
    private func observeForeground() {
        #if canImport(UIKit)
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.outbox?.flush() }
        #endif
    }

    // MARK: - Event plumbing (serialized through the outbox)

    /// Build + enqueue an events request, injecting the device token + stable
    /// visitor id. Runs on the outbox's serial queue so token/attribute reads
    /// never race with writes.
    private func enqueueEvents(_ events: [MobileEvent]) {
        guard let config = config, let outbox = outbox else {
            EPLog.error("event before configure()")
            return
        }
        outbox.serial {
            let req = MobileEventsRequest(
                siteKey: config.siteKey, appKey: config.appKey,
                token: self.storage.lastPushToken, visitorId: self.storage.visitorID, events: events
            )
            if let body = try? JSONEncoder().encode(req) {
                outbox.enqueue(path: "/v1/mobile/events", body: body)
            }
        }
    }

    /// Internal entry point coordinators use to report events (push opens,
    /// in-app funnel), so token/visitor injection + serialization live in one place.
    static func reportEvents(_ events: [MobileEvent]) { shared.enqueueEvents(events) }

    /// Re-check for in-app popups to show (e.g. after a screen change or on
    /// returning to the foreground). Safe to call often; frequency rules apply.
    public static func refreshInAppMessages() {
        #if canImport(UIKit)
        shared.inApp?.refresh()
        #endif
    }

    // MARK: - Push permission + token

    /// Ask the user for notification permission; on grant, registers with APNs.
    /// The completion is always called on the main thread.
    public static func requestPushAuthorization(completion: ((Bool) -> Void)? = nil) {
        shared.requestPushAuthorization(completion: completion)
    }

    private func requestPushAuthorization(completion: ((Bool) -> Void)?) {
        #if canImport(UserNotifications)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { granted, error in
            if let error = error { EPLog.error("authorization failed: \(error.localizedDescription)") }
            if granted { EngagePop.registerForRemoteNotifications() }
            DispatchQueue.main.async { completion?(granted) }
        }
        #else
        completion?(false)
        #endif
    }

    private static func registerForRemoteNotifications() {
        #if canImport(UIKit) && !os(watchOS)
        DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
        #elseif canImport(AppKit)
        DispatchQueue.main.async { NSApplication.shared.registerForRemoteNotifications() }
        #endif
    }

    /// Forward the raw APNs token from
    /// `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`.
    public static func setDeviceToken(_ deviceToken: Data) {
        shared.setDeviceToken(deviceToken)
    }

    private func setDeviceToken(_ deviceToken: Data) {
        guard let config = config, let outbox = outbox else {
            EPLog.error("setDeviceToken called before configure()")
            return
        }
        let token = hexEncode(deviceToken)
        outbox.serial {
            // Skip a redundant re-register when the token hasn't changed (iOS
            // calls this every launch). The outbox guarantees the first register
            // eventually lands, so an optimistic save here is safe.
            guard token != self.storage.lastPushToken else {
                EPLog.debug("apns token unchanged — skipping re-register")
                return
            }
            EPLog.debug("apns token \(token.prefix(12))…")
            let attrs = self.storage.attributes
            let body = RegisterRequest(
                siteKey: config.siteKey, appKey: config.appKey, platform: EngagePopInfo.platform,
                token: token, attributes: attrs.isEmpty ? nil : attrs,
                locale: Locale.current.identifier, timezone: TimeZone.current.identifier,
                appVersion: DeviceInfo.appVersion(), sdkVersion: EngagePopInfo.sdkVersion
            )
            if let data = try? JSONEncoder().encode(body) {
                outbox.enqueue(path: "/v1/mobile/register", body: data)
                self.storage.lastPushToken = token
                // Keep the NSE's copy current so delivery receipts carry the token.
                if let group = config.appGroupIdentifier, let shared = UserDefaults(suiteName: group) {
                    shared.set(token, forKey: SharedKeys.pushToken)
                }
            }
        }
    }

    /// Forward errors from
    /// `application(_:didFailToRegisterForRemoteNotificationsWithError:)`.
    public static func handleRegistrationError(_ error: Error) {
        EPLog.error("apns registration failed: \(error.localizedDescription)")
    }

    // MARK: - Data layer

    /// Tell EngagePop who the current user is. Attributes are merged, persisted,
    /// and used for push + in-app targeting and `{{merge tag}}` substitution.
    public static func identify(_ attributes: [String: String]) {
        shared.identify(attributes)
    }

    private func identify(_ attributes: [String: String]) {
        guard let outbox = outbox else {
            EPLog.error("identify called before configure()")
            return
        }
        // Serialize the read-modify-write so concurrent identify() calls can't
        // lose updates.
        outbox.serial {
            var merged = self.storage.attributes
            for (k, v) in attributes { merged[k] = v }
            self.storage.attributes = merged
            self.enqueueEvents([MobileEvent(type: "identify", attributes: merged)])
        }
    }

    /// Record a custom event (e.g. a purchase or signup) — can drive EngagePop's
    /// social proof. `properties` may include product / name / location / url.
    public static func track(_ event: String, properties: [String: String]? = nil) {
        shared.track(event, properties: properties)
    }

    private func track(_ event: String, properties: [String: String]?) {
        let p = properties ?? [:]
        enqueueEvents([MobileEvent(
            type: "track", event: event,
            product: p["product"], name: p["name"], location: p["location"], url: p["url"]
        )])
    }

    /// Record a purchase. `value` is revenue; `order` an optional reference; pass
    /// the `campaignID` to attribute it to a specific in-app campaign.
    public static func convert(value: Double, order: String? = nil, campaignID: Int64? = nil) {
        shared.convert(value: value, order: order, campaignID: campaignID)
    }

    private func convert(value: Double, order: String?, campaignID: Int64?) {
        enqueueEvents([MobileEvent(type: "convert", value: value, order: order, campaignID: campaignID)])
        // Stop-after-convert frequency capping for the attributed campaign.
        #if canImport(UIKit)
        if let id = campaignID { inApp?.recordConvert(campaignID: id) }
        #endif
    }

    /// Forget the current user's identify attributes (e.g. on logout). The device
    /// stays registered for push, but is de-associated on the server too so a
    /// shared device doesn't inherit the previous user's targeting.
    public static func reset() {
        shared.reset()
    }

    private func reset() {
        guard let outbox = outbox else { return }
        outbox.serial {
            self.storage.clearAttributes()
            self.enqueueEvents([MobileEvent(type: "reset")])
        }
    }
}
