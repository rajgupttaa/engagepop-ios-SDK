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

        guard case let .emailCapture(_, _, _, _, success, _) = popup.blocks[4] else { return XCTFail("expected capture") }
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

    func testPopupParsesStepsAndZones() throws {
        let json = """
        {"puckData":{"root":{"props":{}},"content":[
            {"type":"Columns","props":{"id":"Columns-abc","columns":"2","layout":"wide-left"}},
            {"type":"Container","props":{"id":"Container-xyz"}}
          ],"zones":{
            "Columns-abc:column-0":[{"type":"Heading","props":{"text":"Left"}}],
            "Columns-abc:column-1":[{"type":"Text","props":{"text":"Right"}}],
            "Container-xyz:container-content":[{"type":"CouponCode","props":{"code":"SAVE5"}}]
          }},
         "moreSteps":[
           {"root":{"props":{}},"content":[{"type":"Heading","props":{"text":"Step 2"}}],"zones":{}}
         ]}
        """
        let config = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let popup = try XCTUnwrap(Popup.parse(campaignID: 1, variant: nil, config: config))
        XCTAssertEqual(popup.steps.count, 2)

        guard case let .columns(columns) = popup.steps[0].blocks[0] else { return XCTFail("expected columns") }
        XCTAssertEqual(columns.weights, [2, 1])
        guard case let .heading(left, _, _, _, _) = columns.columns[0][0] else { return XCTFail("expected heading") }
        XCTAssertEqual(left, "Left")
        guard case let .text(right, _, _, _, _) = columns.columns[1][0] else { return XCTFail("expected text") }
        XCTAssertEqual(right, "Right")

        guard case let .container(container) = popup.steps[0].blocks[1] else { return XCTFail("expected container") }
        guard case let .couponCode(coupon) = container.children[0] else { return XCTFail("expected coupon") }
        XCTAssertEqual(coupon.code, "SAVE5")

        guard case let .heading(step2, _, _, _, _) = popup.steps[1].blocks[0] else { return XCTFail("expected heading") }
        XCTAssertEqual(step2, "Step 2")
    }

    func testVideoUrlSafety() {
        // Same allowlist as the web widget: https embeds from youtube/vimeo only.
        XCTAssertEqual(safeVideoEmbedUrl("https://www.youtube.com/embed/abc_-123"), "https://www.youtube.com/embed/abc_-123")
        XCTAssertEqual(safeVideoEmbedUrl("https://player.vimeo.com/video/12345"), "https://player.vimeo.com/video/12345")
        XCTAssertNil(safeVideoEmbedUrl("https://www.youtube.com/watch?v=abc"))
        XCTAssertNil(safeVideoEmbedUrl("http://www.youtube.com/embed/abc"))
        XCTAssertNil(safeVideoEmbedUrl("https://evil.com/embed/abc"))
        XCTAssertEqual(safeVideoFileUrl("https://cdn.example.com/v.mp4"), "https://cdn.example.com/v.mp4")
        XCTAssertEqual(safeVideoFileUrl("https://cdn.example.com/v.WEBM?x=1"), "https://cdn.example.com/v.WEBM?x=1")
        XCTAssertNil(safeVideoFileUrl("http://cdn.example.com/v.mp4"))
        XCTAssertNil(safeVideoFileUrl("https://cdn.example.com/v.mov"))
    }

    func testCountdownAndVideoParse() throws {
        let json = """
        {"puckData":{"root":{"props":{}},"content":[
          {"type":"Countdown","props":{"style":"boxes","mode":"duration","days":1,"hours":2,"minutes":3,"seconds":4,"showDays":"false","showSeconds":"true","onExpire":"close","persist":"true"}},
          {"type":"Video","props":{"url":"https://www.youtube.com/embed/xyz","aspectRatio":"1:1"}},
          {"type":"Video","props":{"url":"not-a-url"}}
        ]}}
        """
        let config = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let popup = try XCTUnwrap(Popup.parse(campaignID: 9, variant: nil, config: config))

        guard case let .countdown(cd) = popup.blocks[0] else { return XCTFail("expected countdown") }
        let expectedTotal: Int64 = 93784 // 1d 2h 3m 4s
        XCTAssertEqual(cd.totalSeconds, expectedTotal)
        XCTAssertEqual(cd.units, ["hours", "minutes", "seconds"])
        XCTAssertTrue(cd.persist)
        XCTAssertEqual(cd.expire, "close")

        guard case let .video(video) = popup.blocks[1] else { return XCTFail("expected video") }
        XCTAssertTrue(video.isEmbed)
        XCTAssertEqual(video.aspectRatio, 1)

        guard case .unsupported = popup.blocks[2] else { return XCTFail("expected unsupported") }
    }

    func testColumnWeightsMatchWebGrid() {
        let equal2: [Double] = [1, 1]
        let wideLeft3: [Double] = [2, 1, 1]
        let wideRight3: [Double] = [1, 1, 2]
        let wideCenter3: [Double] = [1, 2, 1]
        let wideCenter4: [Double] = [1, 1.5, 1.5, 1]
        XCTAssertEqual(PopupBlock.columnWeights(count: 2, layout: "equal"), equal2)
        XCTAssertEqual(PopupBlock.columnWeights(count: 3, layout: "wide-left"), wideLeft3)
        XCTAssertEqual(PopupBlock.columnWeights(count: 3, layout: "wide-right"), wideRight3)
        XCTAssertEqual(PopupBlock.columnWeights(count: 3, layout: "wide-center"), wideCenter3)
        XCTAssertEqual(PopupBlock.columnWeights(count: 4, layout: "wide-center"), wideCenter4)
        XCTAssertEqual(PopupBlock.columnWeights(count: 2, layout: "wide-center"), equal2)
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
