import XCTest
@testable import EngagePop

final class EngagePopTests: XCTestCase {

    // MARK: - Token hex encoding

    func testHexEncode() {
        let data = Data([0x00, 0x1f, 0xab, 0xff])
        XCTAssertEqual(hexEncode(data), "001fabff")
    }

    func testHexEncodeEmpty() {
        XCTAssertEqual(hexEncode(Data()), "")
    }

    // MARK: - Payload parsing

    func testPayloadParsesNidUrlImage() {
        let userInfo: [AnyHashable: Any] = [
            "aps": ["alert": ["title": "Hi", "body": "There"]],
            "ep": ["nid": 42, "sk": "ep_x", "url": "myapp://deep/1", "image": "https://cdn.test/i.png"],
        ]
        let p = EngagePopPayload(userInfo: userInfo)
        XCTAssertTrue(p.isEngagePop)
        XCTAssertEqual(p.notificationID, 42)
        XCTAssertEqual(p.url?.absoluteString, "myapp://deep/1")
        XCTAssertEqual(p.imageURL?.absoluteString, "https://cdn.test/i.png")
    }

    func testPayloadHandlesNSNumberNid() {
        let userInfo: [AnyHashable: Any] = ["ep": ["nid": NSNumber(value: 7)]]
        XCTAssertEqual(EngagePopPayload(userInfo: userInfo).notificationID, 7)
    }

    func testPayloadWithoutEpIsNotEngagePop() {
        let p = EngagePopPayload(userInfo: ["aps": ["alert": "hi"]])
        XCTAssertFalse(p.isEngagePop)
        XCTAssertNil(p.notificationID)
        XCTAssertNil(p.url)
    }

    // MARK: - Request encoding (must match the Go edge's snake_case contract)

    func testRegisterRequestEncodesSnakeCase() throws {
        let req = RegisterRequest(
            siteKey: "ep_x", appKey: "epm_y", platform: "ios", token: "abc",
            attributes: nil, locale: "en_US", timezone: "UTC",
            appVersion: "1.2.3", sdkVersion: "0.1.0"
        )
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(req)) as! [String: Any]
        XCTAssertEqual(json["site_key"] as? String, "ep_x")
        XCTAssertEqual(json["app_key"] as? String, "epm_y")
        XCTAssertEqual(json["app_version"] as? String, "1.2.3")
        XCTAssertEqual(json["sdk_version"] as? String, "0.1.0")
        // A nil attributes must be omitted, not sent as null.
        XCTAssertNil(json["attributes"])
    }

    func testMobileEventsRequestEncodes() throws {
        let req = MobileEventsRequest(
            siteKey: "ep_x", appKey: "epm_y",
            events: [MobileEvent(type: "push_open", nid: 99)]
        )
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(req)) as! [String: Any]
        XCTAssertEqual(json["site_key"] as? String, "ep_x")
        let events = json["events"] as! [[String: Any]]
        XCTAssertEqual(events.first?["type"] as? String, "push_open")
        XCTAssertEqual(events.first?["nid"] as? Int, 99)
    }

    func testIdentifyEventEncodes() throws {
        let event = MobileEvent(type: "identify", attributes: ["plan": "pro", "name": "Sarah"])
        let req = MobileEventsRequest(siteKey: "ep_x", appKey: "epm_y", token: "abc", events: [event])
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(req)) as! [String: Any]
        XCTAssertEqual(json["token"] as? String, "abc")
        let events = json["events"] as! [[String: Any]]
        XCTAssertEqual(events.first?["type"] as? String, "identify")
        let attrs = events.first?["attributes"] as! [String: String]
        XCTAssertEqual(attrs["plan"], "pro")
    }

    func testConvertEventOmitsNilFields() throws {
        // value present, order/campaign_id nil → those keys omitted, not null.
        let event = MobileEvent(type: "convert", value: 49.99)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(event)) as! [String: Any]
        XCTAssertEqual(json["type"] as? String, "convert")
        XCTAssertEqual(json["value"] as? Double, 49.99)
        XCTAssertNil(json["order"])
        XCTAssertNil(json["campaign_id"])
        XCTAssertNil(json["nid"])
    }

    func testStorageAttributesRoundTrip() {
        let suite = UserDefaults(suiteName: "ep-test-\(UUID().uuidString)")!
        let storage = Storage(defaults: suite)
        XCTAssertEqual(storage.attributes, [:])
        storage.attributes = ["plan": "pro"]
        XCTAssertEqual(storage.attributes["plan"], "pro")
        storage.clearAttributes()
        XCTAssertEqual(storage.attributes, [:])
    }

    // MARK: - Config

    func testConfigDefaults() {
        let c = EngagePopConfig(siteKey: "ep_x", appKey: "epm_y")
        XCTAssertEqual(c.apiBaseURL.absoluteString, "https://edge.engagepop.com")
        XCTAssertFalse(c.debugLogging)
    }
}
