import Foundation

/// A persisted, serialized outbox for the SDK's writes (register + events).
///
/// Two problems it solves at once:
///  1. **Reliability** — a single POST that fails (e.g. no network at launch,
///     exactly when `register` fires) is retried with exponential backoff and
///     survives app restarts, so a device still eventually registers instead of
///     silently never registering.
///  2. **Thread safety** — everything runs on one serial queue, so it's also the
///     data layer's concurrency boundary: callers hand work to `serial { }` and
///     never race on shared state.
final class Outbox {
    struct Item: Codable {
        let id: String
        let path: String // "/v1/mobile/register" | "/v1/mobile/events"
        let body: Data
        var attempts: Int
    }

    private let queue = DispatchQueue(label: "com.engagepop.outbox")
    private let config: EngagePopConfig
    private let session: URLSession
    private let defaults: UserDefaults
    private let storeKey = "engagepop.outbox"
    private var items: [Item] = []
    private var flushing = false

    private let maxItems = 500
    private let maxBackoff: TimeInterval = 300

    init(config: EngagePopConfig, session: URLSession = .shared, defaults: UserDefaults = .standard) {
        self.config = config
        self.session = session
        self.defaults = defaults
        self.items = Self.load(from: defaults, key: storeKey)
    }

    /// Run work on the outbox's serial queue — the SDK's single writer, so
    /// read-modify-write on shared state (e.g. the identify store) never races.
    func serial(_ block: @escaping () -> Void) { queue.async(execute: block) }

    /// Enqueue a POST. De-duplicated coalescing is the caller's job; this always
    /// appends and persists, then kicks the flush loop.
    func enqueue(path: String, body: Data) {
        queue.async {
            self.items.append(Item(id: UUID().uuidString, path: path, body: body, attempts: 0))
            self.trimAndPersist()
            self.flushLocked()
        }
    }

    /// Attempt to drain the outbox now (e.g. on launch / returning to foreground).
    func flush() { queue.async { self.flushLocked() } }

    /// Number of items still pending (test hook).
    var pendingCount: Int { queue.sync { items.count } }

    // MARK: - Internals (always on `queue`)

    private func flushLocked() {
        guard !flushing, let first = items.first else { return }
        flushing = true
        send(first) { success in
            self.queue.async {
                self.flushing = false
                guard let idx = self.items.firstIndex(where: { $0.id == first.id }) else {
                    self.flushLocked()
                    return
                }
                if success {
                    self.items.remove(at: idx)
                    self.trimAndPersist()
                    self.flushLocked() // process the next item immediately
                } else {
                    self.items[idx].attempts += 1
                    self.trimAndPersist()
                    let delay = min(pow(2.0, Double(self.items[idx].attempts)), self.maxBackoff)
                    self.queue.asyncAfter(deadline: .now() + delay) { self.flushLocked() }
                }
            }
        }
    }

    /// Returns true = "done with this item" (delivered, or permanently rejected).
    private func send(_ item: Item, completion: @escaping (Bool) -> Void) {
        let url = config.apiBaseURL.appendingPathComponent(item.path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = item.body

        session.dataTask(with: request) { _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if error == nil, (200..<300).contains(status) {
                EPLog.debug("outbox POST \(item.path) → \(status)")
                completion(true) // delivered
                return
            }
            // A 4xx (other than 429 rate-limit) is a permanent client error —
            // dropping it avoids an item poisoning the queue forever.
            if error == nil, (400..<500).contains(status), status != 429 {
                EPLog.error("outbox POST \(item.path) permanently rejected (\(status)) — dropping")
                completion(true)
                return
            }
            completion(false) // transient — retry with backoff
        }.resume()
    }

    private func trimAndPersist() {
        if items.count > maxItems { items = Array(items.suffix(maxItems)) }
        defaults.set(try? JSONEncoder().encode(items), forKey: storeKey)
    }

    private static func load(from defaults: UserDefaults, key: String) -> [Item] {
        guard let data = defaults.data(forKey: key),
              let items = try? JSONDecoder().decode([Item].self, from: data) else { return [] }
        return items
    }
}
