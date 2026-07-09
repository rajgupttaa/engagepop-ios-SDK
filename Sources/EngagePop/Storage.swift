import Foundation

/// Small persistence layer for the device token the SDK last registered. Backed
/// by UserDefaults; the token is not a secret (Apple issues it to the app), so
/// Keychain isn't required — noted as a possible hardening in the README.
final class Storage {
    private let defaults: UserDefaults
    private enum Keys {
        static let lastToken = "engagepop.lastPushToken"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var lastPushToken: String? {
        get { defaults.string(forKey: Keys.lastToken) }
        set { defaults.set(newValue, forKey: Keys.lastToken) }
    }

    func clear() {
        defaults.removeObject(forKey: Keys.lastToken)
    }
}

/// Converts a raw APNs device-token `Data` into the lowercase hex string the
/// register endpoint expects. Pulled out as a free function so it's unit-testable
/// without any Apple push machinery.
func hexEncode(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}
