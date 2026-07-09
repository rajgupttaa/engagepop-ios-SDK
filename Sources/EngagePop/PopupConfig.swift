import Foundation

/// `GET /v1/mobile/config/{site_key}` response.
struct MobileConfigResponse: Decodable {
    let siteKey: String
    let campaigns: [MobileCampaign]

    enum CodingKeys: String, CodingKey {
        case siteKey = "site_key"
        case campaigns
    }
}

/// One campaign as delivered to the SDK: the structured Puck `config` plus
/// targeting + triggers (the web HTML snapshot is intentionally not sent).
struct MobileCampaign: Decodable {
    let id: String
    let type: String
    let config: JSONValue
    let targeting: JSONValue?
    let triggers: JSONValue?

    var campaignID: Int64 { Int64(id) ?? 0 }
}

// MARK: - Parsed popup

/// The card container styling (`puckData.root.props`).
struct RootProps {
    var bgColor: String
    var maxWidth: Double
    var borderRadius: Double
    var padding: Double
    var borderWidth: Double
    var borderColor: String

    static func parse(_ props: JSONValue?) -> RootProps {
        let p = props ?? .null
        return RootProps(
            bgColor: p.string("bgColor", "#ffffff"),
            maxWidth: p.double("maxWidth", 420),
            borderRadius: p.double("borderRadius", 16),
            padding: p.double("padding", 28),
            borderWidth: p.double("borderWidth", 0),
            borderColor: p.string("borderColor", "#e5e7eb")
        )
    }
}

/// The overlay chrome (`popupSettings`).
struct PopupSettings {
    var displayMode: String       // modal | fullscreen | slide-in | bar
    var position: String
    var overlayEnabled: Bool
    var overlayColor: String
    var overlayOpacity: Double     // 0–100
    var closeButton: Bool
    var animationDurationMs: Double

    static func parse(_ v: JSONValue?) -> PopupSettings {
        let p = v ?? .null
        let mode = p.string("displayMode", "modal")
        // Backdrop defaults off for slide-in/bar, matching the web loader.
        let overlayDefault = !(mode == "slide-in" || mode == "bar")
        return PopupSettings(
            displayMode: mode,
            position: p.string("position", "center"),
            overlayEnabled: p.bool("overlayEnabled", overlayDefault),
            overlayColor: p.string("overlayColor", "#000000"),
            overlayOpacity: p.double("overlayOpacity", 50),
            closeButton: p.bool("closeButton", true),
            animationDurationMs: p.double("animationDuration", 250)
        )
    }
}

/// A renderable block. The renderer supports a pragmatic subset of the 21 web
/// component types; unknown blocks are skipped (logged), never crash.
enum PopupBlock {
    case heading(text: String, fontSize: Double, color: String, align: String, weight: Double)
    case text(text: String, fontSize: Double, color: String, align: String)
    case image(src: String, maxWidth: Double, radius: Double)
    case button(text: String, action: String, url: String?, bgColor: String, textColor: String, radius: Double, fullWidth: Bool)
    case emailCapture(placeholder: String, buttonText: String, buttonColor: String, buttonTextColor: String, success: String)
    case divider(color: String)
    case spacer(height: Double)
    case unsupported(type: String)

    static func parse(type: String, props: JSONValue) -> PopupBlock {
        switch type {
        case "Heading":
            return .heading(
                text: props.string("text", ""),
                fontSize: props.double("fontSize", 28),
                color: props.string("color", "#111111"),
                align: props.string("align", "center"),
                weight: props.double("fontWeight", 700)
            )
        case "Text", "DynamicText":
            return .text(
                text: props.string("text", ""),
                fontSize: props.double("fontSize", 16),
                color: props.string("color", "#333333"),
                align: props.string("align", "center")
            )
        case "Image":
            return .image(
                src: props.string("src", ""),
                maxWidth: props.double("maxWidth", 320),
                radius: props.double("borderRadius", 0)
            )
        case "Button":
            return .button(
                text: props.string("text", "Continue"),
                action: props.string("action", "close"),
                url: props["url"]?.stringValue,
                bgColor: props.string("bgColor", "#111111"),
                textColor: props.string("textColor", "#ffffff"),
                radius: props.double("borderRadius", 10),
                fullWidth: props.bool("fullWidth", true)
            )
        case "EmailCapture":
            return .emailCapture(
                placeholder: props.string("placeholder", "Your email"),
                buttonText: props.string("buttonText", "Subscribe"),
                buttonColor: props.string("buttonColor", "#111111"),
                buttonTextColor: props.string("buttonTextColor", "#ffffff"),
                success: props.string("successMessage", "Thanks!")
            )
        case "Divider":
            return .divider(color: props.string("color", "#e5e7eb"))
        case "Spacer":
            return .spacer(height: props.double("height", 16))
        default:
            return .unsupported(type: type)
        }
    }
}

/// A fully parsed popup ready to render.
struct Popup {
    let campaignID: Int64
    let variant: String?
    let root: RootProps
    let settings: PopupSettings
    let blocks: [PopupBlock]

    /// Builds a Popup from a campaign's resolved config (base or A/B variant).
    static func parse(campaignID: Int64, variant: String?, config: JSONValue) -> Popup? {
        guard let puck = config["puckData"] else { return nil }
        let root = RootProps.parse(puck["root"]?["props"])
        let settings = PopupSettings.parse(config["popupSettings"])
        let content = puck["content"]?.arrayValue ?? []
        let blocks: [PopupBlock] = content.compactMap { item in
            guard let type = item["type"]?.stringValue else { return nil }
            return PopupBlock.parse(type: type, props: item["props"] ?? .null)
        }
        guard !blocks.isEmpty else { return nil }
        return Popup(campaignID: campaignID, variant: variant, root: root, settings: settings, blocks: blocks)
    }
}
