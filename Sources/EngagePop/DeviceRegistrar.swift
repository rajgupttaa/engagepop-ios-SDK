import Foundation

/// Turns a captured APNs token into a register call, enriched with the device's
/// locale/timezone and the app + SDK versions (the dashboard's device stats).
final class DeviceRegistrar {
    private let config: EngagePopConfig
    private let api: APIClient
    private let storage: Storage

    init(config: EngagePopConfig, api: APIClient, storage: Storage) {
        self.config = config
        self.api = api
        self.storage = storage
    }

    func register(token: String) {
        let attrs = storage.attributes
        let body = RegisterRequest(
            siteKey: config.siteKey,
            appKey: config.appKey,
            platform: EngagePopInfo.platform,
            token: token,
            attributes: attrs.isEmpty ? nil : attrs, // carry identify() attrs so targeting works from first register
            locale: Locale.current.identifier,
            timezone: TimeZone.current.identifier,
            appVersion: DeviceRegistrar.appVersion(),
            sdkVersion: EngagePopInfo.sdkVersion
        )
        api.register(body) { [weak storage] result in
            if case .success = result {
                storage?.lastPushToken = token
            }
        }
    }

    static func appVersion() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    }
}
