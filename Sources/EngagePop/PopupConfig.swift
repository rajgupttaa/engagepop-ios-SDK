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
    var bgImage: String
    var bgVideo: String
    var bgVideoMuted: Bool
    var maxWidth: Double
    var borderRadius: Double
    var padding: Double
    var borderWidth: Double
    var borderColor: String

    static func parse(_ props: JSONValue?) -> RootProps {
        let p = props ?? .null
        return RootProps(
            bgColor: p.string("bgColor", "#ffffff"),
            bgImage: p.string("bgImage", ""),
            bgVideo: safeVideoFileUrl(p.string("bgVideo", "")) ?? "",
            bgVideoMuted: p.string("bgVideoSound", "muted") != "sound",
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
    let afterSpin: String     // none | next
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
    let afterSubmit: String
}

struct SlideSpec {
    let src: String
    let alt: String
    let link: String?
}

struct ImageSliderBlock {
    let slides: [SlideSpec]
    let height: Double
    let radius: Double
    let fade: Bool
    let showDots: Bool
    let autoplay: Bool
    let speedMs: Double
    let dotColor: String
    let dotActiveColor: String
}

struct VideoBlock {
    let url: String
    let isEmbed: Bool         // true = youtube/vimeo iframe, false = direct mp4/webm
    let aspectRatio: Double   // height / width
    let radius: Double
}

struct CountdownBlock {
    let style: String         // boxes | ring | flip | pill | progress
    let totalSeconds: Int64
    let endTs: Int64          // unix seconds, 0 = duration mode
    let persist: Bool
    let expire: String        // stay | close | next
    let units: [String]
    let showLabels: Bool
    let fontSize: Double
    let labelSize: Double
    let color: String
    let labelColor: String
    let bgColor: String
    let accentColor: String
    let separatorColor: String
    let borderWidth: Double
    let borderColor: String
    let radius: Double
    let gap: Double
    let align: String
}

struct CouponCodeBlock {
    let code: String
    let label: String
    let style: String         // dashed | ticket | gradient | outline | stamp
    let fontSize: Double
    let labelSize: Double
    let bgColor: String
    let textColor: String
    let accentColor: String
    let borderColor: String
    let buttonText: String
    let buttonBgColor: String
    let buttonTextColor: String
    let radius: Double
    let align: String
}

struct CloseButtonBlockSpec {
    let style: String         // x | circle-x | text | pill | line
    let size: Double
    let iconColor: String
    let bgColor: String
    let text: String
    let fontSize: Double
    let opacity: Double       // 0..1
    let align: String
}

struct SurveyBlock {
    let mode: String          // nps | stars | emoji | thumbs
    let question: String
    let identity: String      // anonymous | ask | auto
    let emailPlaceholder: String
    let afterNext: Bool
    let questionColor: String
    let questionSize: Double
    let activeColor: String
    let inactiveColor: String
    let size: Double
    let lowLabel: String
    let highLabel: String
    let align: String
}

struct ProductItemSpec {
    let image: String
    let title: String
    let price: String
    let originalPrice: String
    let badge: String
    let buttonText: String
    let link: String?
}

struct ProductPaletteSpec {
    let bgColor: String
    let textColor: String
    let priceColor: String
    let badgeColor: String
    let buttonBgColor: String
    let buttonTextColor: String
    let radius: Double
}

struct ProductCardBlock {
    let item: ProductItemSpec
    let style: String         // card | horizontal | minimal
    let palette: ProductPaletteSpec
    let align: String
}

struct ProductCarouselBlock {
    let items: [ProductItemSpec]
    let perView: Int
    let gap: Double
    let palette: ProductPaletteSpec
}

struct ContainerBlock {
    let children: [PopupBlock]
    let bgColor: String
    let bgImage: String
    let radius: Double
    let borderWidth: Double
    let borderColor: String
    let padTop: Double
    let padRight: Double
    let padBottom: Double
    let padLeft: Double
    let gap: Double
    let minHeight: Double
}

struct ColumnsBlock {
    let columns: [[PopupBlock]]
    let weights: [Double]
    let gap: Double
    let rowGap: Double
    let bgColor: String       // "transparent" = none
    let padding: Double
    let radius: Double
    let borderWidth: Double
    let borderColor: String
}

/// A renderable block covering the full web component set.
indirect enum PopupBlock {
    case heading(text: String, fontSize: Double, color: String, align: String, weight: Double)
    case text(text: String, fontSize: Double, color: String, align: String, weight: Double)
    case image(src: String, maxWidth: Double, radius: Double)
    case button(text: String, action: String, url: String?, bgColor: String, textColor: String, radius: Double, fullWidth: Bool)
    case emailCapture(placeholder: String, buttonText: String, buttonColor: String, buttonTextColor: String, success: String, afterSubmit: String)
    case form(FormBlock)
    case spinWheel(SpinWheelBlock)
    case discountReveal(DiscountRevealBlock)
    case video(VideoBlock)
    case imageSlider(ImageSliderBlock)
    case countdown(CountdownBlock)
    case couponCode(CouponCodeBlock)
    case closeButton(CloseButtonBlockSpec)
    case survey(SurveyBlock)
    case productCard(ProductCardBlock)
    case productCarousel(ProductCarouselBlock)
    case container(ContainerBlock)
    case columns(ColumnsBlock)
    case divider(color: String)
    case spacer(height: Double)
    case unsupported(type: String)

    static func parse(type: String, props: JSONValue, zones: JSONValue?) -> PopupBlock {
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
                success: props.string("successMessage", "Thanks for subscribing!"),
                afterSubmit: props.string("afterSubmit", "message")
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
                successMessage: props.string("successMessage", "Thanks! Your response has been received."),
                afterSubmit: props.string("afterSubmit", "message")
            ))
        case "SpinWheel":
            return .spinWheel(SpinWheelBlock(
                segments: parseWheelSegments(props["wheelSegments"]),
                spinLimit: props.string("spinLimit", "once"),
                afterSpin: props.string("afterSpin", "none"),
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
        case "Video":
            return parseVideo(props)
        case "ImageSlider":
            return .imageSlider(ImageSliderBlock(
                slides: parseSlides(props["slides"]),
                height: props.double("height", 240),
                radius: props.double("borderRadius", 12),
                fade: props.string("transition", "slide") == "fade",
                showDots: props.string("showDots", "true") == "true",
                autoplay: props.string("autoplay", "true") == "true",
                speedMs: max(1000, props.double("autoplaySpeed", 4000)),
                dotColor: props.string("dotColor", "rgba(255,255,255,0.5)"),
                dotActiveColor: props.string("dotActiveColor", "#ffffff")
            ))
        case "Countdown":
            return parseCountdown(props)
        case "CouponCode":
            return .couponCode(CouponCodeBlock(
                code: props.string("code", "SAVE20"),
                label: props.string("label", "Use code at checkout"),
                style: props.string("style", "dashed"),
                fontSize: props.double("fontSize", 18),
                labelSize: props.double("labelSize", 12),
                bgColor: props.string("bgColor", "#f5f3ff"),
                textColor: props.string("textColor", "#0f172a"),
                accentColor: props.string("accentColor", "#7c3aed"),
                borderColor: props.string("borderColor", "#ddd6fe"),
                buttonText: props.string("buttonText", "Copy"),
                buttonBgColor: props.string("buttonBgColor", "#0f172a"),
                buttonTextColor: props.string("buttonTextColor", "#ffffff"),
                radius: props.double("borderRadius", 8),
                align: props.string("align", "center")
            ))
        case "CloseButton":
            return .closeButton(CloseButtonBlockSpec(
                style: props.string("style", "x"),
                size: props.double("size", 30),
                iconColor: props.string("iconColor", "#9ca3af"),
                bgColor: props.string("bgColor", "transparent"),
                text: props.string("text", "Close"),
                fontSize: props.double("fontSize", 12),
                opacity: min(1, max(0.2, props.double("opacity", 100) / 100)),
                align: props.string("align", "right")
            ))
        case "SurveyNps":
            return .survey(SurveyBlock(
                mode: props.string("style", "nps"),
                question: props.string("question", "How likely are you to recommend us?"),
                identity: props.string("identity", "anonymous"),
                emailPlaceholder: props.string("emailPlaceholder", "Your email (optional)"),
                afterNext: props.string("afterSelect", "stay") == "next",
                questionColor: props.string("questionColor", "#0f172a"),
                questionSize: props.double("questionSize", 15),
                activeColor: props.string("activeColor", "#7c3aed"),
                inactiveColor: props.string("inactiveColor", "#e2e8f0"),
                size: props.double("size", 36),
                lowLabel: props.string("npsLowLabel", "Not likely"),
                highLabel: props.string("npsHighLabel", "Very likely"),
                align: props.string("align", "center")
            ))
        case "ProductCard":
            return .productCard(ProductCardBlock(
                item: ProductItemSpec(
                    image: props.string("image", ""),
                    title: props.string("title", ""),
                    price: props.string("price", ""),
                    originalPrice: props.string("originalPrice", ""),
                    badge: props.string("badge", ""),
                    buttonText: props.string("buttonText", "Add to Cart"),
                    link: safeLinkUrl(props.string("link", ""))
                ),
                style: props.string("style", "card"),
                palette: parsePalette(props),
                align: props.string("align", "center")
            ))
        case "ProductCarousel":
            return .productCarousel(ProductCarouselBlock(
                items: parseProducts(props["products"], buttonText: props.string("buttonText", "Shop Now")),
                perView: min(3, max(1, Int(props.string("itemsPerView", "2")) ?? 2)),
                gap: props.double("gap", 12),
                palette: parsePalette(props)
            ))
        case "Container":
            return .container(ContainerBlock(
                children: parseZone(zones, parentID: props.string("id", ""), zone: "container-content"),
                bgColor: props.string("bgColor", "#ffffff"),
                bgImage: props.string("bgImage", ""),
                radius: props.double("borderRadius", 0),
                borderWidth: props.string("borderStyle", "solid") == "none" ? 0 : props.double("borderWidth", 0),
                borderColor: props.string("borderColor", "#e2e8f0"),
                padTop: props.double("paddingTop", 20),
                padRight: props.double("paddingRight", 20),
                padBottom: props.double("paddingBottom", 20),
                padLeft: props.double("paddingLeft", 20),
                gap: props.double("gap", 12),
                minHeight: props.double("minHeight", 0)
            ))
        case "Columns":
            return parseColumns(props, zones: zones)
        case "Divider":
            return .divider(color: props.string("color", "#e5e7eb"))
        case "Spacer":
            return .spacer(height: props.double("height", 16))
        default:
            return .unsupported(type: type)
        }
    }

    private static func parsePalette(_ props: JSONValue) -> ProductPaletteSpec {
        ProductPaletteSpec(
            bgColor: props.string("bgColor", "#ffffff"),
            textColor: props.string("textColor", "#0f172a"),
            priceColor: props.string("priceColor", "#7c3aed"),
            badgeColor: props.string("badgeColor", "#ef4444"),
            buttonBgColor: props.string("buttonBgColor", "#0f172a"),
            buttonTextColor: props.string("buttonTextColor", "#ffffff"),
            radius: props.double("borderRadius", 12)
        )
    }

    private static func parseVideo(_ props: JSONValue) -> PopupBlock {
        let raw = props.string("url", "")
        let embed = safeVideoEmbedUrl(raw)
        let file = embed == nil ? safeVideoFileUrl(raw) : nil
        guard let url = embed ?? file else { return .unsupported(type: "Video(invalid-url)") }
        let ratio: Double
        switch props.string("aspectRatio", "16:9") {
        case "4:3": ratio = 0.75
        case "1:1": ratio = 1
        case "9:16": ratio = 16.0 / 9.0
        default: ratio = 9.0 / 16.0
        }
        return .video(VideoBlock(
            url: url,
            isEmbed: embed != nil,
            aspectRatio: ratio,
            radius: props.double("borderRadius", 8)
        ))
    }

    private static func parseCountdown(_ props: JSONValue) -> PopupBlock {
        let mode = props.string("mode", "duration")
        let total = Int64(props.double("days", 0)) * 86400 + Int64(props.double("hours", 12)) * 3600 +
            Int64(props.double("minutes", 45)) * 60 + Int64(props.double("seconds", 30))
        let endTs = mode == "deadline" ? parseDeadline(props.string("endDate", "")) : 0
        var units: [String] = []
        if props.string("showDays", "true") == "true" { units.append("days") }
        units.append("hours"); units.append("minutes")
        if props.string("showSeconds", "true") == "true" { units.append("seconds") }
        return .countdown(CountdownBlock(
            style: props.string("style", "boxes"),
            totalSeconds: total,
            endTs: endTs,
            persist: mode != "deadline" && props.string("persist", "true") == "true",
            expire: props.string("onExpire", "stay"),
            units: units,
            showLabels: props.string("showLabels", "true") == "true",
            fontSize: props.double("fontSize", 22),
            labelSize: props.double("labelSize", 10),
            color: props.string("color", "#0f172a"),
            labelColor: props.string("labelColor", "#94a3b8"),
            bgColor: props.string("bgColor", "#f5f3ff"),
            accentColor: props.string("accentColor", "#7c3aed"),
            separatorColor: props.string("separatorColor", "#e2e8f0"),
            borderWidth: props.double("borderWidth", 0),
            borderColor: props.string("borderColor", "#e2e8f0"),
            radius: props.double("borderRadius", 8),
            gap: props.double("gap", 8),
            align: props.string("align", "center")
        ))
    }

    /// `Date.parse`-ish for the builder's free-text deadline field.
    static func parseDeadline(_ s: String) -> Int64 {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return 0 }
        let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd"]
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone.current
        for pattern in formats {
            fmt.dateFormat = pattern
            if let d = fmt.date(from: t) {
                return Int64(d.timeIntervalSince1970)
            }
        }
        return 0
    }

    private static func parseColumns(_ props: JSONValue, zones: JSONValue?) -> PopupBlock {
        let id = props.string("id", "")
        let count = min(4, max(2, Int(props.string("columns", "2")) ?? 2))
        let layout = props.string("layout", "equal")
        var cols: [[PopupBlock]] = []
        for i in 0..<count {
            cols.append(parseZone(zones, parentID: id, zone: "column-\(i)"))
        }
        return .columns(ColumnsBlock(
            columns: cols,
            weights: columnWeights(count: count, layout: layout),
            gap: props.double("gap", 16),
            rowGap: props.double("rowGap", 16),
            bgColor: props.string("bgColor", "transparent"),
            padding: props.double("padding", 0),
            radius: props.double("borderRadius", 0),
            borderWidth: props.double("borderWidth", 0),
            borderColor: props.string("borderColor", "#e2e8f0")
        ))
    }

    /// Mirrors the web grid templates (2fr → weight 2, etc.).
    static func columnWeights(count: Int, layout: String) -> [Double] {
        switch layout {
        case "wide-left": return [2] + Array(repeating: 1, count: count - 1)
        case "wide-right": return Array(repeating: 1, count: count - 1) + [2]
        case "wide-center":
            if count == 3 { return [1, 2, 1] }
            if count == 4 { return [1, 1.5, 1.5, 1] }
            return Array(repeating: 1, count: count)
        default: return Array(repeating: 1, count: count)
        }
    }

    /// Children of a nested DropZone: `zones["<parentId>:<zoneName>"]`.
    static func parseZone(_ zones: JSONValue?, parentID: String, zone: String) -> [PopupBlock] {
        guard let items = zones?["\(parentID):\(zone)"]?.arrayValue else { return [] }
        return parseItems(items, zones: zones)
    }

    static func parseItems(_ items: [JSONValue], zones: JSONValue?) -> [PopupBlock] {
        items.compactMap { item in
            guard let type = item["type"]?.stringValue else { return nil }
            return PopupBlock.parse(type: type, props: item["props"] ?? .null, zones: zones)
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

    private static func parseSlides(_ value: JSONValue?) -> [SlideSpec] {
        var out: [SlideSpec] = []
        for (i, item) in (value?.arrayValue ?? []).enumerated() {
            let src = item.string("src", "")
            if src.isEmpty { continue }
            out.append(SlideSpec(
                src: src,
                alt: item.string("alt", "Slide \(i + 1)"),
                link: safeLinkUrl(item.string("link", ""))
            ))
        }
        return out
    }

    private static func parseProducts(_ value: JSONValue?, buttonText: String) -> [ProductItemSpec] {
        var out: [ProductItemSpec] = []
        for item in value?.arrayValue ?? [] {
            out.append(ProductItemSpec(
                image: item.string("image", ""),
                title: item.string("title", ""),
                price: item.string("price", ""),
                originalPrice: item.string("originalPrice", ""),
                badge: item.string("badge", ""),
                buttonText: buttonText,
                link: safeLinkUrl(item.string("link", ""))
            ))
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

/// One step of a (possibly multi-step) popup. Step 0 is `puckData`.
struct PopupStepSpec {
    let root: RootProps
    let blocks: [PopupBlock]
}

/// A fully parsed popup ready to render.
struct Popup {
    let campaignID: Int64
    let variant: String?
    let root: RootProps
    let settings: PopupSettings
    let steps: [PopupStepSpec]

    var blocks: [PopupBlock] { steps[0].blocks }

    /// Builds a Popup from a campaign's resolved config (base or A/B variant).
    static func parse(campaignID: Int64, variant: String?, config: JSONValue) -> Popup? {
        guard let puck = config["puckData"] else { return nil }
        let settings = PopupSettings.parse(config["popupSettings"])

        var steps: [PopupStepSpec] = []
        if let first = parseStep(puck) { steps.append(first) }
        // Multi-step popups: extra Puck documents in `moreSteps`.
        for doc in config["moreSteps"]?.arrayValue ?? [] {
            if let step = parseStep(doc) { steps.append(step) }
        }
        guard let first = steps.first, !first.blocks.isEmpty else { return nil }
        return Popup(campaignID: campaignID, variant: variant, root: first.root, settings: settings, steps: steps)
    }

    private static func parseStep(_ doc: JSONValue) -> PopupStepSpec? {
        guard let content = doc["content"]?.arrayValue else { return nil }
        let blocks = PopupBlock.parseItems(content, zones: doc["zones"])
        guard !blocks.isEmpty else { return nil }
        return PopupStepSpec(root: RootProps.parse(doc["root"]?["props"]), blocks: blocks)
    }
}

// MARK: - URL safety (mirrors src/lib/puck/safe.ts + the web widget's defuse)

private let embedRegex = try? NSRegularExpression(
    pattern: "^https://(www\\.)?(youtube\\.com|youtube-nocookie\\.com)/embed/[\\w-]+([?#][\\w&=.%-]*)?$"
)
private let vimeoRegex = try? NSRegularExpression(
    pattern: "^https://player\\.vimeo\\.com/video/\\d+([?#][\\w&=.%-]*)?$"
)
private let videoFileRegex = try? NSRegularExpression(
    pattern: "^https://[^\\s\"'<>\\\\]+\\.(mp4|webm)([?#][\\w&=.%-]*)?$",
    options: [.caseInsensitive]
)

private func fullMatch(_ regex: NSRegularExpression?, _ s: String) -> Bool {
    guard let regex = regex else { return false }
    let range = NSRange(location: 0, length: (s as NSString).length)
    return regex.firstMatch(in: s, range: range) != nil
}

/// YouTube/Vimeo embed URLs only — same allowlist as the web widget.
func safeVideoEmbedUrl(_ u: String) -> String? {
    (fullMatch(embedRegex, u) || fullMatch(vimeoRegex, u)) ? u : nil
}

/// Direct https .mp4/.webm URLs.
func safeVideoFileUrl(_ u: String) -> String? {
    (!u.isEmpty && fullMatch(videoFileRegex, u)) ? u : nil
}

/// http(s) links only (product/slide links).
func safeLinkUrl(_ u: String) -> String? {
    let t = u.trimmingCharacters(in: .whitespaces)
    if t.isEmpty { return nil }
    return (t.hasPrefix("https://") || t.hasPrefix("http://")) ? t : nil
}
