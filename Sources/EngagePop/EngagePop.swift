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
    private var registrar: DeviceRegistrar?
    private let storage = Storage()
    #if canImport(UserNotifications)
    private var coordinator: PushCoordinator?
    #endif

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
        let api = APIClient(config: config)
        self.api = api
        self.registrar = DeviceRegistrar(config: config, api: api, storage: storage)

        #if canImport(UserNotifications)
        let coord = PushCoordinator(api: api, config: config)
        coord.onDeepLink = { [weak self] url in self?.deepLinkHandler?(url) }
        // Preserve any delegate the app already installed so we don't clobber it.
        let center = UNUserNotificationCenter.current()
        coord.previousDelegate = center.delegate
        center.delegate = coord
        self.coordinator = coord
        #endif

        EPLog.debug("configured for site \(config.siteKey)")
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
        guard let registrar = registrar else {
            EPLog.error("setDeviceToken called before configure()")
            return
        }
        let token = hexEncode(deviceToken)
        EPLog.debug("apns token \(token.prefix(12))…")
        registrar.register(token: token)
    }

    /// Forward errors from
    /// `application(_:didFailToRegisterForRemoteNotificationsWithError:)`.
    public static func handleRegistrationError(_ error: Error) {
        EPLog.error("apns registration failed: \(error.localizedDescription)")
    }
}
