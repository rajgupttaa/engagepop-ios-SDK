import Foundation

/// Small device/app info helpers. (Device registration itself now flows through
/// the serialized Outbox in EngagePop.swift, so there's no registrar object.)
enum DeviceInfo {
    static func appVersion() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
    }
}
