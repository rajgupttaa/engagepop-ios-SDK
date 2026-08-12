import XCTest
@testable import EngagePop

final class RendererTests: XCTestCase {

    // MARK: - Merge tags

    func testMergeTagsResolvesAndFallsBack() {
        let attrs = ["name": "Sarah", "empty": ""]
        XCTAssertEqual(MergeTags.resolve("Hi {{name}}!", attributes: attrs), "Hi Sarah!")
        // Missing key uses the fallback after the pipe.
        XCTAssertEqual(MergeTags.resolve("Hi {{first|there}}!", attributes: attrs), "Hi there!")
        // Empty value uses the fallback too.
        XCTAssertEqual(MergeTags.resolve("Hi {{empty|guest}}!", attributes: attrs), "Hi guest!")
        // No fallback + missing → empty.
        XCTAssertEqual(MergeTags.resolve("Hi {{missing}}!", attributes: attrs), "Hi !")
        // No tags → unchanged.
        XCTAssertEqual(MergeTags.resolve("plain text", attributes: attrs), "plain text")
    }

    // MARK: - Variant bucketing (must be deterministic + stable)

    func testVariantPickIsDeterministic() {
        let variants = [
            ABTest.Variant(key: "a", split: 50, config: nil),
            ABTest.Variant(key: "b", split: 50, config: nil),
        ]
        let first = VariantPicker.pick(visitorID: "v_abc123", campaignID: 7, variants: variants)
        // Same inputs → same variant, every time.
        for _ in 0..<20 {
            XCTAssertEqual(VariantPicker.pick(visitorID: "v_abc123", campaignID: 7, variants: variants)?.key, first?.key)
        }
        XCTAssertNotNil(first)
    }

    func testVariantPickRespectsZeroSplit() {
        // A variant with 100% split always wins.
        let variants = [
            ABTest.Variant(key: "a", split: 100, config: nil),
            ABTest.Variant(key: "b", split: 0, config: nil),
        ]
        for id in ["v_1", "v_2", "v_xyz"] {
            XCTAssertEqual(VariantPicker.pick(visitorID: id, campaignID: 1, variants: variants)?.key, "a")
        }
    }

    // MARK: - Frequency gate

    func testFrequencySession() {
        let suite = UserDefaults(suiteName: "ep-freq-\(UUID().uuidString)")!
        let gate = FrequencyGate(defaults: suite)
        let freq = Targeting.Frequency(mode: "session", max: 0, stopOnConvert: true)
        XCTAssertTrue(gate.allows(campaignID: 1, frequency: freq))
        gate.recordShow(campaignID: 1)
        XCTAssertFalse(gate.allows(campaignID: 1, frequency: freq)) // once per session
    }

    func testFrequencyStopOnConvert() {
        let suite = UserDefaults(suiteName: "ep-freq-\(UUID().uuidString)")!
        let gate = FrequencyGate(defaults: suite)
        let freq = Targeting.Frequency(mode: "every", max: 0, stopOnConvert: true)
        XCTAssertTrue(gate.allows(campaignID: 2, frequency: freq))
        gate.recordConvert(campaignID: 2)
        XCTAssertFalse(gate.allows(campaignID: 2, frequency: freq))
    }

    func testFrequencyDayWindow() {
        let suite = UserDefaults(suiteName: "ep-freq-\(UUID().uuidString)")!
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let gate = FrequencyGate(defaults: suite, now: { clock })
        let freq = Targeting.Frequency(mode: "day", max: 0, stopOnConvert: false)
        XCTAssertTrue(gate.allows(campaignID: 3, frequency: freq)) // never shown
        gate.recordShow(campaignID: 3)
        XCTAssertFalse(gate.allows(campaignID: 3, frequency: freq)) // same day
        clock = clock.addingTimeInterval(25 * 3600)
        XCTAssertTrue(gate.allows(campaignID: 3, frequency: freq)) // next day
    }

    func testFrequencyMax() {
        let suite = UserDefaults(suiteName: "ep-freq-\(UUID().uuidString)")!
        let gate = FrequencyGate(defaults: suite)
        let freq = Targeting.Frequency(mode: "max", max: 2, stopOnConvert: false)
        XCTAssertTrue(gate.allows(campaignID: 4, frequency: freq))
        gate.recordShow(campaignID: 4)
        XCTAssertTrue(gate.allows(campaignID: 4, frequency: freq))
        gate.recordShow(campaignID: 4)
        XCTAssertFalse(gate.allows(campaignID: 4, frequency: freq)) // hit the cap
    }

    // MARK: - Audience conditions

    func testAudienceMatch() {
        let t = Targeting(
            frequency: .init(mode: "every", max: 0, stopOnConvert: false),
            matchAll: true,
            conditions: [
                .init(field: "device", op: "is", value: "mobile"),
                .init(field: "subscribed", op: "is", value: "no"),
            ]
        )
        XCTAssertTrue(Audience.matches(t, RuleContext(device: "mobile", country: nil, subscribed: false)))
        XCTAssertFalse(Audience.matches(t, RuleContext(device: "tablet", country: nil, subscribed: false)))
        XCTAssertFalse(Audience.matches(t, RuleContext(device: "mobile", country: nil, subscribed: true)))
    }

    func testAudienceAttributeConditions() {
        // "attr:<key>" matches the identify() store; a missing key is "".
        let t = Targeting(
            frequency: .init(mode: "every", max: 0, stopOnConvert: false),
            matchAll: true,
            conditions: [.init(field: "attr:plan", op: "is", value: "pro")]
        )
        XCTAssertTrue(Audience.matches(t, RuleContext(
            device: "mobile", country: nil, subscribed: false, attributes: ["plan": "pro"]
        )))
        XCTAssertFalse(Audience.matches(t, RuleContext(
            device: "mobile", country: nil, subscribed: false, attributes: ["plan": "free"]
        )))
        XCTAssertFalse(Audience.matches(t, RuleContext(
            device: "mobile", country: nil, subscribed: false
        )))
        // is_not against a missing attribute matches ("" != "pro").
        let tNot = Targeting(
            frequency: .init(mode: "every", max: 0, stopOnConvert: false),
            matchAll: true,
            conditions: [.init(field: "attr:plan", op: "is_not", value: "pro")]
        )
        XCTAssertTrue(Audience.matches(tNot, RuleContext(device: "mobile", country: nil, subscribed: false)))
    }

    func testAudienceIgnoresUnsupportedFields() {
        // A page/utm condition a native app can't evaluate must not block.
        let t = Targeting(
            frequency: .init(mode: "every", max: 0, stopOnConvert: false),
            matchAll: true,
            conditions: [.init(field: "page", op: "contains", value: "/checkout")]
        )
        XCTAssertTrue(Audience.matches(t, RuleContext(device: "mobile", country: nil, subscribed: false)))
    }

    // MARK: - Config parsing

    func testPopupParsesFromConfig() throws {
        let jsonString = """
        {
          "puckData": {
            "root": { "props": { "bgColor": "#ffffff", "maxWidth": 400 } },
            "content": [
              { "type": "Heading", "props": { "text": "Welcome {{name|friend}}", "fontSize": 30 } },
              { "type": "Button", "props": { "text": "Shop now", "action": "url", "url": "myapp://shop" } }
            ]
          },
          "popupSettings": { "displayMode": "modal", "position": "center" }
        }
        """
        let config = try JSONDecoder().decode(JSONValue.self, from: Data(jsonString.utf8))
        let popup = Popup.parse(campaignID: 5, variant: "a", config: config)
        XCTAssertNotNil(popup)
        XCTAssertEqual(popup?.blocks.count, 2)
        XCTAssertEqual(popup?.root.maxWidth, 400)
        if case let .heading(text, _, _, _, _)? = popup?.blocks.first {
            XCTAssertEqual(text, "Welcome {{name|friend}}") // raw; merge happens at render
        } else {
            XCTFail("first block should be a heading")
        }
    }

    func testPopupParsesNewBlocks() throws {
        let jsonString = """
        {
          "puckData": {
            "root": { "props": {} },
            "content": [
              { "type": "DynamicText", "props": { "template": "Hey {{name}}, {{plan|Free}} plan", "fallbackName": "Sarah", "fontWeight": "500" } },
              { "type": "Form", "props": { "fields": [
                  { "label": "Full Name", "type": "text", "required": true },
                  { "label": "Email", "type": "email", "required": true }
                ], "buttonText": "Go" } },
              { "type": "SpinWheel", "props": { "wheelSegments": [
                  { "label": "10% Off", "color": "#7c3aed" }, { "label": "Try Again", "color": "#ef4444" }
                ], "spinLimit": "once", "emailGate": "before" } },
              { "type": "DiscountReveal", "props": { "revealCode": "SAVE30", "gate": "off" } },
              { "type": "EmailCapture", "props": { "successMessage": "Done!" } }
            ]
          }
        }
        """
        let config = try JSONDecoder().decode(JSONValue.self, from: Data(jsonString.utf8))
        let popup = try XCTUnwrap(Popup.parse(campaignID: 1, variant: nil, config: config))
        XCTAssertEqual(popup.blocks.count, 5)

        // DynamicText reads `template` and bakes legacy fallbacks into pipe form.
        guard case let .text(text, _, _, _, weight) = popup.blocks[0] else { return XCTFail("expected text") }
        XCTAssertEqual(text, "Hey {{name|Sarah}}, {{plan|Free}} plan")
        XCTAssertEqual(weight, 500)
        XCTAssertEqual(MergeTags.resolve(text, attributes: [:]), "Hey Sarah, Free plan")
        XCTAssertEqual(MergeTags.resolve(text, attributes: ["name": "Ana", "plan": "Pro"]), "Hey Ana, Pro plan")

        guard case let .form(form) = popup.blocks[1] else { return XCTFail("expected form") }
        XCTAssertEqual(form.fields.map(\.name), ["full_name", "email"])
        XCTAssertTrue(form.fields.allSatisfy(\.required))
        XCTAssertEqual(form.buttonText, "Go")

        guard case let .spinWheel(wheel) = popup.blocks[2] else { return XCTFail("expected wheel") }
        XCTAssertEqual(wheel.segments.map(\.label), ["10% Off", "Try Again"])
        XCTAssertEqual(wheel.spinLimit, "once")
        XCTAssertEqual(wheel.emailGate, "before")

        guard case let .discountReveal(reveal) = popup.blocks[3] else { return XCTFail("expected reveal") }
        XCTAssertEqual(reveal.revealCode, "SAVE30")

        guard case let .emailCapture(_, _, _, _, success) = popup.blocks[4] else { return XCTFail("expected capture") }
        XCTAssertEqual(success, "Done!")
    }

    func testWheelSegmentsFallBackBelowTwo() throws {
        let json = """
        {"puckData":{"root":{"props":{}},"content":[
          {"type":"SpinWheel","props":{"wheelSegments":[{"label":"Solo","color":"#000"}]}}
        ]}}
        """
        let config = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let popup = try XCTUnwrap(Popup.parse(campaignID: 1, variant: nil, config: config))
        guard case let .spinWheel(wheel) = popup.blocks[0] else { return XCTFail("expected wheel") }
        XCTAssertEqual(wheel.segments.count, 2)
    }

    func testFormFieldNamesMatchWebBuilder() {
        XCTAssertEqual(FormFieldSpec.fieldName(label: "Work Email", type: "email"), "email")
        XCTAssertEqual(FormFieldSpec.fieldName(label: "Full Name", type: "text"), "full_name")
        XCTAssertEqual(FormFieldSpec.fieldName(label: "Phone", type: "tel"), "phone")
        XCTAssertEqual(FormFieldSpec.fieldName(label: "!!!", type: "text"), "field")
    }

    func testTriggersAndConfigResponseDecode() throws {
        let json = """
        { "site_key": "ep_x", "campaigns": [
            { "id": "5", "type": "popup", "config": {"puckData":{"content":[{"type":"Text","props":{"text":"hi"}}]}},
              "targeting": {"frequency":{"mode":"day"}}, "triggers": [{"type":"delay","value":3}] }
        ]}
        """
        let resp = try JSONDecoder().decode(MobileConfigResponse.self, from: Data(json.utf8))
        XCTAssertEqual(resp.siteKey, "ep_x")
        XCTAssertEqual(resp.campaigns.first?.campaignID, 5)
        XCTAssertEqual(resp.campaigns.first?.triggers?.arrayValue?.first?.string("type", ""), "delay")
    }
}
