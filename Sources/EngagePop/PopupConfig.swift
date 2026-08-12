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

/// One input in a native ``PopupBlock/form(_:)`` block.
struct FormFieldSpec {
    let name: String
    let label: String
    let type: String
    let required: Bool
    let placeholder: String

    /// Matches the web builder's field naming: the edge identifies contacts by
    /// a field literally named "email", other names derive from the label.
    static func fieldName(label: String, type: String) -> String {
        if type == "email" { return "email" }
        var slug = ""
        var lastWasSep = true
        for ch in label.lowercased() {
            if ch.isLetter || ch.isNumber, ch.isASCII {
                slug.append(ch)
                lastWasSep = false
            } else if !lastWasSep {
                slug.append("_")
                lastWasSep = true
            }
        }
        while slug.hasSuffix("_") { slug.removeLast() }
        return slug.isEmpty ? "field" : slug
    }
}

struct WheelSegmentSpec {
    let label: String
    let color: String
}

/// Props for the native spin-wheel renderer (mirrors the web block).
struct SpinWheelBlock {
    let segments: [WheelSegmentSpec]
    let spinLimit: String     // once | unlimited
    let emailGate: String     // off | before | auto
    let gatePlaceholder: String
    let textColor: String
    let borderColor: String
    let centerColor: String
    let pointerColor: String
    let size: Double
    let fontSize: Double
    let buttonText: String
    let buttonBgColor: String
    let buttonTextColor: String
}

/// Props for the native discount-reveal renderer (mirrors the web block).
struct DiscountRevealBlock {
    let gate: String          // off | before | auto
    let gatePlaceholder: String
    let coverText: String
    let coverBgColor: String
    let coverTextColor: String
    let revealCode: String
    let revealLabel: String
    let revealBgColor: String
    let revealTextColor: String
    let fontSize: Double
    let borderRadius: Double
}

/// Props for the native multi-field form renderer (mirrors the web block).
struct FormBlock {
    let fields: [FormFieldSpec]
    let buttonText: String
    let buttonColor: String
    let buttonTextColor: String
    let buttonRadius: Double
    let labelColor: String
    let labelFontSize: Double
    let successMessage: String
}

/// A renderable block. The renderer supports a pragmatic subset of the 21 web
/// component types; unknown blocks are skipped (logged), never crash.
enum PopupBlock {
    case heading(text: String, fontSize: Double, color: String, align: String, weight: Double)
    case text(text: String, fontSize: Double, color: String, align: String, weight: Double)
    case image(src: String, maxWidth: Double, radius: Double)
    case button(text: String, action: String, url: String?, bgColor: String, textColor: String, radius: Double, fullWidth: Bool)
    case emailCapture(placeholder: String, buttonText: String, buttonColor: String, buttonTextColor: String, success: String)
    case form(FormBlock)
    case spinWheel(SpinWheelBlock)
    case discountReveal(DiscountRevealBlock)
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
        case "Text":
            return .text(
                text: props.string("text", ""),
                fontSize: props.double("fontSize", 16),
                color: props.string("color", "#333333"),
                align: props.string("align", "center"),
                weight: 400
            )
        case "DynamicText":
            // The web block keeps its content in `template` (not `text`), with
            // per-variable fallback fields shown until the visitor is identified.
            return .text(
                text: bakeDynamicTemplate(props),
                fontSize: props.double("fontSize", 16),
                color: props.string("color", "#0f172a"),
                align: props.string("align", "center"),
                weight: props.double("fontWeight", 500)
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
                success: props.string("successMessage", "Thanks for subscribing!")
            )
        case "Form":
            return .form(FormBlock(
                fields: parseFormFields(props["fields"]),
                buttonText: props.string("buttonText", "Submit"),
                buttonColor: props.string("buttonColor", "#0f172a"),
                buttonTextColor: props.string("buttonTextColor", "#ffffff"),
                buttonRadius: props.double("buttonBorderRadius", 8),
                labelColor: props.string("labelColor", "#0f172a"),
                labelFontSize: props.double("labelFontSize", 12),
                successMessage: props.string("successMessage", "Thanks! Your response has been received.")
            ))
        case "SpinWheel":
            return .spinWheel(SpinWheelBlock(
                segments: parseWheelSegments(props["wheelSegments"]),
                spinLimit: props.string("spinLimit", "once"),
                emailGate: props.string("emailGate", "off"),
                gatePlaceholder: props.string("gatePlaceholder", "Enter your email to spin"),
                textColor: props.string("textColor", "#ffffff"),
                borderColor: props.string("borderColor", "#1e1b4b"),
                centerColor: props.string("centerColor", "#1e1b4b"),
                pointerColor: props.string("pointerColor", "#ef4444"),
                size: props.double("size", 280),
                fontSize: props.double("fontSize", 11),
                buttonText: props.string("buttonText", "SPIN TO WIN!"),
                buttonBgColor: props.string("buttonBgColor", "#7c3aed"),
                buttonTextColor: props.string("buttonTextColor", "#ffffff")
            ))
        case "DiscountReveal":
            return .discountReveal(DiscountRevealBlock(
                gate: props.string("gate", "off"),
                gatePlaceholder: props.string("gatePlaceholder", "Enter your email to reveal"),
                coverText: props.string("coverText", "Scratch to reveal your discount!"),
                coverBgColor: props.string("coverBgColor", "#7c3aed"),
                coverTextColor: props.string("coverTextColor", "#ffffff"),
                revealCode: props.string("revealCode", ""),
                revealLabel: props.string("revealLabel", "Your discount code:"),
                revealBgColor: props.string("revealBgColor", "#f5f3ff"),
                revealTextColor: props.string("revealTextColor", "#7c3aed"),
                fontSize: props.double("fontSize", 16),
                borderRadius: props.double("borderRadius", 12)
            ))
        case "Divider":
            return .divider(color: props.string("color", "#e5e7eb"))
        case "Spacer":
            return .spacer(height: props.double("height", 16))
        default:
            return .unsupported(type: type)
        }
    }

    private static func parseFormFields(_ value: JSONValue?) -> [FormFieldSpec] {
        var out: [FormFieldSpec] = []
        for item in value?.arrayValue ?? [] {
            let label = item.string("label", "Field")
            let type = item.string("type", "text")
            let placeholder = item.string("placeholder", "")
            out.append(FormFieldSpec(
                name: FormFieldSpec.fieldName(label: label, type: type),
                label: label,
                type: type,
                required: item.bool("required", false),
                placeholder: placeholder.isEmpty ? label : placeholder
            ))
        }
        if out.isEmpty {
            out.append(FormFieldSpec(name: "field", label: "Field", type: "text", required: false, placeholder: "Field"))
        }
        return out
    }

    private static func parseWheelSegments(_ value: JSONValue?) -> [WheelSegmentSpec] {
        var out: [WheelSegmentSpec] = []
        for item in value?.arrayValue ?? [] {
            out.append(WheelSegmentSpec(label: item.string("label", ""), color: item.string("color", "#7c3aed")))
        }
        // Same floor as the web renderer: fewer than 2 segments falls back.
        if out.count < 2 {
            return [WheelSegmentSpec(label: "Win", color: "#7c3aed"), WheelSegmentSpec(label: "Lose", color: "#ef4444")]
        }
        return out
    }

    /// DynamicText renders `template`, showing per-variable fallback text until
    /// identify() supplies a value. A pipe fallback ({{plan|Free}}) already
    /// carries its own default; the legacy fallback fields cover the four
    /// built-in names. Baking them into pipe form lets MergeTags do the rest.
    static func bakeDynamicTemplate(_ props: JSONValue) -> String {
        let template = props.string("template", props.string("text", ""))
        let legacy: [String: String] = [
            "name": props.string("fallbackName", ""),
            "email": props.string("fallbackEmail", ""),
            "cart": props.string("fallbackCart", ""),
            "count": props.string("fallbackCount", ""),
        ]
        guard let regex = try? NSRegularExpression(pattern: "\\{\\{\\s*([a-zA-Z][\\w-]*)\\s*(?:\\|([^}]*))?\\}\\}") else {
            return template
        }
        let ns = template as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: template, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let whole = ns.substring(with: match.range)
            let key = ns.substring(with: match.range(at: 1))
            let hasPipe = match.range(at: 2).location != NSNotFound
            if !hasPipe, let fallback = legacy[key], !fallback.isEmpty {
                result += "{{\(key)|\(fallback)}}"
            } else {
                result += whole
            }
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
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
