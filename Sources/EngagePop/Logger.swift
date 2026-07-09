import Foundation

/// Minimal console logger, gated by ``EngagePopConfig/debugLogging``. Kept
/// dependency-free (no os.log import) so the package builds everywhere.
enum EPLog {
    static var enabled = false

    static func debug(_ message: @autoclosure () -> String) {
        guard enabled else { return }
        print("[EngagePop] \(message())")
    }

    static func error(_ message: @autoclosure () -> String) {
        // Errors are always surfaced — a failed register is worth seeing.
        print("[EngagePop] ⚠️ \(message())")
    }
}
