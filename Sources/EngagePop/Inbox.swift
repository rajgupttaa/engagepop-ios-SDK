import Foundation

/// One notification the SDK captured, for the in-app inbox / bell.
public struct EngagePopMessage: Codable, Identifiable, Equatable {
    /// The EngagePop notification id (or a generated id if none).
    public let id: String
    public let title: String
    public let body: String
    /// Deep-link URL attached to the notification, if any.
    public let url: String?
    public let receivedAt: Date
    public var read: Bool
}

/// A local notification history — the "bell/inbox" the SDK keeps for you.
///
/// The SDK captures notifications it **shows in the foreground** and ones the
/// user **taps**. To also capture notifications delivered while the app is in the
/// background (before any tap), set `appGroupIdentifier` on the config and route
/// them from your Notification Service Extension (see the README).
///
/// Observe `Inbox.didChangeNotification` to refresh a badge when the list changes.
public final class Inbox {
    public static let didChangeNotification = Notification.Name("EngagePopInboxDidChange")

    private let defaults: UserDefaults
    private let key = "engagepop.inbox"
    private let lock = NSLock()
    private let maxMessages = 200

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// All captured messages, newest first.
    public var messages: [EngagePopMessage] {
        lock.lock(); defer { lock.unlock() }
        return load().sorted { $0.receivedAt > $1.receivedAt }
    }

    /// Count of unread messages — bind this to your bell badge.
    public var unreadCount: Int {
        lock.lock(); defer { lock.unlock() }
        return load().reduce(0) { $0 + ($1.read ? 0 : 1) }
    }

    public func markRead(_ id: String) { mutate { if $0.id == id { $0.read = true } } }
    public func markAllRead() { mutate { $0.read = true } }

    public func remove(_ id: String) {
        lock.lock(); defer { lock.unlock() }
        save(load().filter { $0.id != id })
        notifyChanged()
    }

    public func clear() {
        lock.lock(); defer { lock.unlock() }
        save([])
        notifyChanged()
    }

    // MARK: - Internal (writers)

    /// Add a message, de-duplicated by id (a notification shown then tapped won't
    /// appear twice).
    func add(_ message: EngagePopMessage) {
        lock.lock(); defer { lock.unlock() }
        var all = load()
        if all.contains(where: { $0.id == message.id }) { return }
        all.append(message)
        if all.count > maxMessages { all = Array(all.suffix(maxMessages)) }
        save(all)
        notifyChanged()
    }

    // MARK: - Storage

    private func mutate(_ transform: (inout EngagePopMessage) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var all = load()
        for i in all.indices { transform(&all[i]) }
        save(all)
        notifyChanged()
    }

    private func load() -> [EngagePopMessage] {
        guard let data = defaults.data(forKey: key),
              let messages = try? JSONDecoder().decode([EngagePopMessage].self, from: data) else { return [] }
        return messages
    }

    private func save(_ messages: [EngagePopMessage]) {
        defaults.set(try? JSONEncoder().encode(messages), forKey: key)
    }

    private func notifyChanged() {
        NotificationCenter.default.post(name: Inbox.didChangeNotification, object: nil)
    }
}

extension EngagePopMessage {
    /// Builds a message from a received notification's content + EngagePop payload.
    static func from(payload: EngagePopPayload, title: String, body: String) -> EngagePopMessage {
        let id = payload.notificationID.map(String.init) ?? UUID().uuidString
        return EngagePopMessage(id: id, title: title, body: body, url: payload.url?.absoluteString, receivedAt: Date(), read: false)
    }
}
