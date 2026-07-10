import XCTest
@testable import EngagePop

/// A stub URLProtocol that answers every request with a configurable status.
final class MockURLProtocol: URLProtocol {
    static var status: Int = 200
    static var failWith: Error?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        if let err = MockURLProtocol.failWith {
            client?.urlProtocol(self, didFailWithError: err)
            return
        }
        let resp = HTTPURLResponse(url: request.url!, statusCode: MockURLProtocol.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class OutboxTests: XCTestCase {
    private func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "ep-outbox-\(UUID().uuidString)")!
    }

    private func config() -> EngagePopConfig {
        EngagePopConfig(siteKey: "ep_x", appKey: "epm_y", apiBaseURL: URL(string: "https://edge.test")!)
    }

    private func waitUntil(_ predicate: @escaping () -> Bool, timeout: TimeInterval = 2) {
        let exp = expectation(description: "condition")
        let timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { t in
            if predicate() { t.invalidate(); exp.fulfill() }
        }
        RunLoop.current.add(timer, forMode: .common)
        wait(for: [exp], timeout: timeout)
    }

    func testDelivered2xxDrainsTheItem() {
        MockURLProtocol.status = 201
        MockURLProtocol.failWith = nil
        let outbox = Outbox(config: config(), session: makeSession(), defaults: freshDefaults())
        outbox.enqueue(path: "/v1/mobile/register", body: Data("{}".utf8))
        waitUntil { outbox.pendingCount == 0 }
        XCTAssertEqual(outbox.pendingCount, 0)
    }

    func testPermanent4xxIsDropped() {
        MockURLProtocol.status = 400 // client error → drop, don't retry forever
        MockURLProtocol.failWith = nil
        let outbox = Outbox(config: config(), session: makeSession(), defaults: freshDefaults())
        outbox.enqueue(path: "/v1/mobile/events", body: Data("{}".utf8))
        waitUntil { outbox.pendingCount == 0 }
        XCTAssertEqual(outbox.pendingCount, 0)
    }

    func testFailedRequestPersistsForRetry() {
        MockURLProtocol.status = 500 // transient → stays queued
        MockURLProtocol.failWith = nil
        let defaults = freshDefaults()
        let outbox = Outbox(config: config(), session: makeSession(), defaults: defaults)
        outbox.enqueue(path: "/v1/mobile/register", body: Data("{}".utf8))
        // It should NOT drain (kept for backoff), and it should be persisted so a
        // fresh instance (next app launch) still has it.
        waitUntil { outbox.pendingCount == 1 }
        let reloaded = Outbox(config: config(), session: makeSession(), defaults: defaults)
        XCTAssertEqual(reloaded.pendingCount, 1)
    }
}

final class InboxTests: XCTestCase {
    private func makeInbox() -> Inbox {
        Inbox(defaults: UserDefaults(suiteName: "ep-inbox-\(UUID().uuidString)")!)
    }

    private func msg(_ id: String, read: Bool = false) -> EngagePopMessage {
        EngagePopMessage(id: id, title: "T\(id)", body: "B", url: nil, receivedAt: Date(), read: read)
    }

    func testAddDedupAndUnread() {
        let inbox = makeInbox()
        inbox.add(msg("1"))
        inbox.add(msg("1")) // same id → de-duped
        inbox.add(msg("2"))
        XCTAssertEqual(inbox.messages.count, 2)
        XCTAssertEqual(inbox.unreadCount, 2)
    }

    func testMarkReadAndAllRead() {
        let inbox = makeInbox()
        inbox.add(msg("1"))
        inbox.add(msg("2"))
        inbox.markRead("1")
        XCTAssertEqual(inbox.unreadCount, 1)
        inbox.markAllRead()
        XCTAssertEqual(inbox.unreadCount, 0)
    }

    func testRemoveAndClear() {
        let inbox = makeInbox()
        inbox.add(msg("1"))
        inbox.add(msg("2"))
        inbox.remove("1")
        XCTAssertEqual(inbox.messages.count, 1)
        inbox.clear()
        XCTAssertTrue(inbox.messages.isEmpty)
    }

    func testNewestFirst() {
        let inbox = makeInbox()
        let older = EngagePopMessage(id: "old", title: "o", body: "b", url: nil, receivedAt: Date(timeIntervalSince1970: 1000), read: false)
        let newer = EngagePopMessage(id: "new", title: "n", body: "b", url: nil, receivedAt: Date(timeIntervalSince1970: 2000), read: false)
        inbox.add(older)
        inbox.add(newer)
        XCTAssertEqual(inbox.messages.first?.id, "new")
    }

    func testMessageFromPayload() {
        let userInfo: [AnyHashable: Any] = ["ep": ["nid": 42, "url": "myapp://x"]]
        let payload = EngagePopPayload(userInfo: userInfo)
        let m = EngagePopMessage.from(payload: payload, title: "Hi", body: "There")
        XCTAssertEqual(m.id, "42")
        XCTAssertEqual(m.url, "myapp://x")
        XCTAssertFalse(m.read)
    }
}
