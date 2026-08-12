#if canImport(UIKit)
import UIKit

/// Renders a parsed ``Popup`` as a native overlay. Supports the common block
/// subset (heading, text, dynamic text, image, button, email capture, form,
/// spin wheel, discount reveal, divider, spacer); unsupported blocks are
/// skipped. Presented modally over the app's top view controller by
/// ``InAppCoordinator``.
final class PopupViewController: UIViewController {
    private let popup: Popup
    private let attributes: [String: String]
    /// Prize stored by a previous once-per-visitor spin, or nil.
    private let storedPrize: String?

    /// Fired when the card is on screen (impression).
    var onImpression: (() -> Void)?
    /// Fired when a button is tapped; returns the action + optional url.
    var onButton: ((_ action: String, _ url: String?) -> Void)?
    /// Fired when the popup is dismissed by the user (X / backdrop).
    var onClose: (() -> Void)?
    /// Fired with captured data (email capture, form, spin prize, reveal).
    var onSubmitFields: ((_ fields: [String: String]) -> Void)?
    /// Fired on a tracked interaction that is not a Button (spin, reveal tap).
    var onInteract: ((_ label: String?) -> Void)?
    /// Persists the once-per-visitor spin prize.
    var onSpun: ((_ prize: String) -> Void)?

    private let card = UIView()
    private var didReportImpression = false

    // Runtime variables ({{prize}}, {{code}}, captured fields) layered over the
    // identify() attributes — mirrors the web loader's ctx.vars + applyVars.
    private var vars: [String: String]
    private var boundLabels: [(label: UILabel, raw: String)] = []

    init(popup: Popup, attributes: [String: String], storedPrize: String? = nil) {
        self.popup = popup
        self.attributes = attributes
        self.storedPrize = storedPrize
        self.vars = attributes
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        buildOverlay()
        buildCard()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !didReportImpression {
            didReportImpression = true
            onImpression?()
        }
    }

    // MARK: - Vars ({{prize}} / {{code}} re-resolution after spins & reveals)

    private func merge(_ text: String) -> String {
        MergeTags.resolve(text, attributes: vars)
    }

    private func bind(_ label: UILabel, raw: String) {
        label.text = merge(raw)
        if raw.contains("{{") { boundLabels.append((label, raw)) }
    }

    private func setVar(_ key: String, _ value: String) {
        vars[key] = value
        for entry in boundLabels { entry.label.text = merge(entry.raw) }
    }

    // MARK: - Layout

    private func buildOverlay() {
        let s = popup.settings
        if s.overlayEnabled {
            view.backgroundColor = UIColor(hex: s.overlayColor)?.withAlphaComponent(CGFloat(s.overlayOpacity) / 100)
                ?? UIColor.black.withAlphaComponent(0.5)
        } else {
            view.backgroundColor = .clear
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
    }

    private func buildCard() {
        card.backgroundColor = UIColor(hex: popup.root.bgColor) ?? .white
        card.layer.cornerRadius = CGFloat(popup.root.borderRadius)
        card.layer.masksToBounds = true
        if popup.root.borderWidth > 0 {
            card.layer.borderWidth = CGFloat(popup.root.borderWidth)
            card.layer.borderColor = (UIColor(hex: popup.root.borderColor) ?? .clear).cgColor
        }
        card.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(card)

        // Content scrolls when a tall block set (wheel + form) exceeds the
        // screen; the card still hugs short content (see the height dance below).
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = false
        card.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let pad = CGFloat(popup.root.padding)
        let fitContent = scroll.heightAnchor.constraint(equalTo: scroll.contentLayoutGuide.heightAnchor)
        fitContent.priority = .defaultHigh // yields when the screen is too short
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: card.topAnchor, constant: pad),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -pad),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: pad),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -pad),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            fitContent,
            card.heightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.heightAnchor, constant: -48),
        ])

        for block in popup.blocks {
            if let subview = makeView(for: block) { stack.addArrangedSubview(subview) }
        }

        if popup.settings.closeButton { addCloseButton() }
        positionCard()
    }

    private func positionCard() {
        let maxW = min(CGFloat(popup.root.maxWidth), UIScreen.main.bounds.width - 40)
        card.widthAnchor.constraint(equalToConstant: maxW).isActive = true
        card.centerXAnchor.constraint(equalTo: view.centerXAnchor).isActive = true

        switch popup.settings.position {
        case let p where p.hasPrefix("top"):
            card.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24).isActive = true
        case let p where p.hasPrefix("bottom"):
            card.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24).isActive = true
        default:
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor).isActive = true
        }
    }

    private func addCloseButton() {
        let button = UIButton(type: .system)
        button.setTitle("✕", for: .normal)
        button.setTitleColor(.gray, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 18, weight: .medium)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        card.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
            button.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
            button.widthAnchor.constraint(equalToConstant: 32),
            button.heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    // MARK: - Block views

    private func makeView(for block: PopupBlock) -> UIView? {
        switch block {
        case let .heading(text, fontSize, color, align, weight):
            return label(text, size: fontSize, color: color, align: align, weight: weight)
        case let .text(text, fontSize, color, align, weight):
            return label(text, size: fontSize, color: color, align: align, weight: weight)
        case let .image(src, maxWidth, radius):
            return imageView(src, maxWidth: maxWidth, radius: radius)
        case let .button(text, action, url, bgColor, textColor, radius, fullWidth):
            return button(text, action: action, url: url, bg: bgColor, fg: textColor, radius: radius, fullWidth: fullWidth)
        case let .emailCapture(placeholder, buttonText, buttonColor, buttonTextColor, success):
            return emailCapture(placeholder: placeholder, buttonText: buttonText, buttonColor: buttonColor, buttonTextColor: buttonTextColor, success: success)
        case let .form(spec):
            return form(spec)
        case let .spinWheel(spec):
            return spinWheel(spec)
        case let .discountReveal(spec):
            return discountReveal(spec)
        case let .divider(color):
            let v = UIView()
            v.backgroundColor = UIColor(hex: color) ?? .separator
            v.heightAnchor.constraint(equalToConstant: 1).isActive = true
            return v
        case let .spacer(height):
            let v = UIView()
            v.heightAnchor.constraint(equalToConstant: CGFloat(height)).isActive = true
            return v
        case let .unsupported(type):
            EPLog.debug("skipping unsupported block: \(type)")
            return nil
        }
    }

    private func label(_ text: String, size: Double, color: String, align: String, weight: Double) -> UILabel {
        let l = UILabel()
        l.numberOfLines = 0
        l.font = .systemFont(ofSize: CGFloat(size), weight: uiWeight(weight))
        l.textColor = UIColor(hex: color) ?? .label
        l.textAlignment = textAlign(align)
        bind(l, raw: text)
        return l
    }

    private func imageView(_ src: String, maxWidth: Double, radius: Double) -> UIView {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFit
        iv.layer.cornerRadius = CGFloat(radius)
        iv.layer.masksToBounds = true
        iv.heightAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
        if let url = URL(string: src) {
            URLSession.shared.dataTask(with: url) { data, _, _ in
                guard let data = data, let image = UIImage(data: data) else { return }
                DispatchQueue.main.async { iv.image = image }
            }.resume()
        }
        return iv
    }

    private func button(_ text: String, action: String, url: String?, bg: String, fg: String, radius: Double, fullWidth: Bool) -> UIButton {
        let b = ActionButton(type: .system)
        b.setTitle(merge(text), for: .normal)
        b.setTitleColor(UIColor(hex: fg) ?? .white, for: .normal)
        b.backgroundColor = UIColor(hex: bg) ?? .black
        b.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        b.layer.cornerRadius = CGFloat(radius)
        b.heightAnchor.constraint(equalToConstant: 48).isActive = true
        b.onTap = { [weak self] in
            self?.onButton?(action, url)
            // "close" and "url" actions dismiss the popup; step navigation is future work.
            if action == "close" || action == "url" || action == "none" {
                self?.dismiss(animated: true)
            }
        }
        return b
    }

    // MARK: - Email capture

    private func emailCapture(placeholder: String, buttonText: String, buttonColor: String, buttonTextColor: String, success: String) -> UIView {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 8

        let field = emailFieldView(placeholder: placeholder)

        let submit = ActionButton(type: .system)
        submit.setTitle(buttonText, for: .normal)
        submit.setTitleColor(UIColor(hex: buttonTextColor) ?? .white, for: .normal)
        submit.backgroundColor = UIColor(hex: buttonColor) ?? .black
        submit.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        submit.layer.cornerRadius = 10
        submit.heightAnchor.constraint(equalToConstant: 48).isActive = true
        submit.onTap = { [weak self, weak container, weak field] in
            guard let self = self, let container = container, let field = field else { return }
            let email = (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.looksLikeEmail(email) else { Self.flagInvalid(field); return }
            self.onSubmitFields?(["email": email])
            self.setVar("email", email)
            // Swap the form for the success message (matches the web widget) —
            // dismissing instantly read as "nothing happened".
            field.resignFirstResponder()
            for sub in container.arrangedSubviews { sub.removeFromSuperview() }
            container.addArrangedSubview(self.successLabel(success))
        }

        container.addArrangedSubview(field)
        container.addArrangedSubview(submit)
        return container
    }

    // MARK: - Form

    private func form(_ spec: FormBlock) -> UIView {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 10

        var inputs: [(field: FormFieldSpec, input: UITextField)] = []
        for field in spec.fields {
            let l = UILabel()
            l.text = field.required ? "\(field.label) *" : field.label
            l.font = .systemFont(ofSize: CGFloat(spec.labelFontSize), weight: .medium)
            l.textColor = UIColor(hex: spec.labelColor) ?? .label

            let input = UITextField()
            input.placeholder = field.placeholder
            input.borderStyle = .roundedRect
            input.autocapitalizationType = field.type == "email" ? .none : .sentences
            input.autocorrectionType = field.type == "email" ? .no : .default
            input.keyboardType = Self.keyboard(for: field.type)
            input.heightAnchor.constraint(equalToConstant: 44).isActive = true
            inputs.append((field, input))

            let group = UIStackView(arrangedSubviews: [l, input])
            group.axis = .vertical
            group.spacing = 4
            container.addArrangedSubview(group)
        }

        let submit = ActionButton(type: .system)
        submit.setTitle(spec.buttonText, for: .normal)
        submit.setTitleColor(UIColor(hex: spec.buttonTextColor) ?? .white, for: .normal)
        submit.backgroundColor = UIColor(hex: spec.buttonColor) ?? .black
        submit.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        submit.layer.cornerRadius = CGFloat(spec.buttonRadius)
        submit.heightAnchor.constraint(equalToConstant: 48).isActive = true
        submit.onTap = { [weak self, weak container] in
            guard let self = self, let container = container else { return }
            var fields: [String: String] = [:]
            for (field, input) in inputs {
                let value = (input.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if field.required && value.isEmpty { Self.flagInvalid(input); return }
                if field.type == "email" && !value.isEmpty && !Self.looksLikeEmail(value) { Self.flagInvalid(input); return }
                if !value.isEmpty { fields[field.name] = value }
            }
            guard !fields.isEmpty else { return }
            // Earlier in-popup data (e.g. the spin prize) rides along; the
            // form's own fields win on collision — mirrors the web widget.
            var payload: [String: String] = [:]
            if let prize = self.vars["prize"] { payload["prize"] = prize }
            if let code = self.vars["code"] { payload["code"] = code }
            payload.merge(fields) { _, new in new }
            self.onSubmitFields?(payload)
            for (key, value) in fields { self.setVar(key, value) }
            self.view.endEditing(true)
            for sub in container.arrangedSubviews { sub.removeFromSuperview() }
            container.addArrangedSubview(self.successLabel(spec.successMessage))
        }
        container.addArrangedSubview(submit)
        return container
    }

    // MARK: - Spin wheel

    private final class SpinState {
        var spinning = false
        var rotation: Double = 0
        var locked = false
    }

    private func spinWheel(_ spec: SpinWheelBlock) -> UIView {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 10
        container.alignment = .center

        var gateField: UITextField?
        if spec.emailGate == "before" {
            let f = emailFieldView(placeholder: spec.gatePlaceholder)
            gateField = f
            container.addArrangedSubview(f)
            f.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        }

        let pad = CGFloat(popup.root.padding)
        let maxW = min(CGFloat(popup.root.maxWidth), UIScreen.main.bounds.width - 40) - pad * 2
        let size = min(CGFloat(spec.size), maxW)

        let wheel = WheelFaceView(spec: spec)
        wheel.backgroundColor = .clear
        wheel.contentMode = .redraw
        wheel.translatesAutoresizingMaskIntoConstraints = false

        let pointer = PointerView(colorHex: spec.pointerColor)
        pointer.backgroundColor = .clear
        pointer.translatesAutoresizingMaskIntoConstraints = false

        let box = UIView()
        box.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(wheel)
        box.addSubview(pointer)
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(equalToConstant: size),
            box.heightAnchor.constraint(equalToConstant: size),
            wheel.topAnchor.constraint(equalTo: box.topAnchor),
            wheel.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            wheel.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            wheel.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            pointer.topAnchor.constraint(equalTo: box.topAnchor, constant: -2),
            pointer.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            pointer.widthAnchor.constraint(equalToConstant: 24),
            pointer.heightAnchor.constraint(equalToConstant: 18),
        ])
        container.addArrangedSubview(box)

        let result = UILabel()
        result.font = .systemFont(ofSize: 15, weight: .bold)
        result.textColor = UIColor(hex: spec.centerColor) ?? .label
        result.textAlignment = .center
        result.numberOfLines = 0
        result.isHidden = true
        container.addArrangedSubview(result)

        let spin = ActionButton(type: .system)
        spin.setTitle(spec.buttonText, for: .normal)
        spin.setTitleColor(UIColor(hex: spec.buttonTextColor) ?? .white, for: .normal)
        spin.backgroundColor = UIColor(hex: spec.buttonBgColor) ?? .black
        spin.titleLabel?.font = .systemFont(ofSize: 16, weight: .bold)
        spin.layer.cornerRadius = 10
        spin.heightAnchor.constraint(equalToConstant: 48).isActive = true
        container.addArrangedSubview(spin)
        spin.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        let state = SpinState()

        func showPrize(_ prize: String) {
            guard !prize.isEmpty else { return }
            setVar("prize", prize)
            result.text = "🎉 \(prize)"
            result.isHidden = false
        }
        func lock() {
            state.locked = true
            spin.isEnabled = false
            spin.alpha = 0.55
        }

        // Spun on a previous visit: keep the wheel locked, surface the prize.
        if spec.spinLimit == "once", let stored = storedPrize {
            lock()
            if stored != "1" { showPrize(stored) }
        }

        spin.onTap = { [weak self, weak wheel, weak gateField] in
            guard let self = self, let wheel = wheel, !state.spinning, !state.locked else { return }
            var email = ""
            if spec.emailGate == "before" {
                email = (gateField?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !Self.looksLikeEmail(email) {
                    if let f = gateField { Self.flagInvalid(f) }
                    return
                }
            } else if spec.emailGate == "auto" {
                email = self.attributes["email"]?.trimmingCharacters(in: .whitespaces) ?? ""
            }
            self.onInteract?(nil)
            state.spinning = true

            // Pick the winning segment FIRST, then rotate so the pointer lands
            // inside it — same math as the web widget (rotation accumulates).
            let count = spec.segments.count
            let seg = 360.0 / Double(count)
            let idx = Int.random(in: 0..<count)
            let within = (Double(idx) + 0.15 + Double.random(in: 0..<0.7)) * seg
            let targetMod = (360.0 - within).truncatingRemainder(dividingBy: 360)
            let delta = ((targetMod - state.rotation.truncatingRemainder(dividingBy: 360)) + 360)
                .truncatingRemainder(dividingBy: 360)
            let target = state.rotation + 5 * 360 + Double(Int.random(in: 0..<3)) * 360 + delta

            let fromRadians = state.rotation * .pi / 180
            let toRadians = target * .pi / 180
            state.rotation = target

            CATransaction.begin()
            CATransaction.setCompletionBlock {
                state.spinning = false
                let prize = spec.segments[idx].label
                showPrize(prize)
                if spec.spinLimit == "once" {
                    lock()
                    self.onSpun?(prize.isEmpty ? "1" : prize)
                }
                if spec.emailGate == "before" || spec.emailGate == "auto" {
                    var fields = ["prize": prize]
                    if !email.isEmpty { fields["email"] = email }
                    self.onSubmitFields?(fields)
                }
            }
            let anim = CABasicAnimation(keyPath: "transform.rotation.z")
            anim.fromValue = fromRadians
            anim.toValue = toRadians
            anim.duration = 4
            anim.timingFunction = CAMediaTimingFunction(controlPoints: 0.17, 0.67, 0.12, 0.99)
            wheel.layer.add(anim, forKey: "spin")
            wheel.layer.setAffineTransform(CGAffineTransform(rotationAngle: toRadians.truncatingRemainder(dividingBy: 2 * .pi)))
            CATransaction.commit()
        }
        return container
    }

    /// The rotating wheel face: pie segments, labels, rim, and center hub.
    private final class WheelFaceView: UIView {
        private let spec: SpinWheelBlock

        init(spec: SpinWheelBlock) {
            self.spec = spec
            super.init(frame: .zero)
            isOpaque = false
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            let r = min(rect.width, rect.height) / 2
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let count = spec.segments.count
            let seg = 2 * CGFloat.pi / CGFloat(count)

            // Segments (start at 12 o'clock, matching the pointer + web math).
            for (i, s) in spec.segments.enumerated() {
                let start = -CGFloat.pi / 2 + CGFloat(i) * seg
                ctx.setFillColor((UIColor(hex: s.color) ?? .magenta).cgColor)
                ctx.move(to: center)
                ctx.addArc(center: center, radius: r * 0.92, startAngle: start, endAngle: start + seg, clockwise: false)
                ctx.closePath()
                ctx.fillPath()
            }

            // Rim.
            ctx.setStrokeColor((UIColor(hex: spec.borderColor) ?? .darkGray).cgColor)
            ctx.setLineWidth(r * 0.06)
            ctx.strokeEllipse(in: CGRect(x: center.x - r * 0.92, y: center.y - r * 0.92, width: r * 1.84, height: r * 1.84))

            // Labels, drawn along each segment's mid-angle radius.
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: CGFloat(spec.fontSize), weight: .bold),
                .foregroundColor: UIColor(hex: spec.textColor) ?? .white,
            ]
            for (i, s) in spec.segments.enumerated() {
                let mid = -CGFloat.pi / 2 + (CGFloat(i) + 0.5) * seg
                let x = center.x + r * 0.60 * cos(mid)
                let y = center.y + r * 0.60 * sin(mid)
                let text = NSAttributedString(string: s.label, attributes: attrs)
                let bounds = text.size()
                ctx.saveGState()
                ctx.translateBy(x: x, y: y)
                ctx.rotate(by: mid + .pi / 2)
                text.draw(at: CGPoint(x: -bounds.width / 2, y: -bounds.height / 2))
                ctx.restoreGState()
            }

            // Center hub.
            ctx.setFillColor((UIColor(hex: spec.centerColor) ?? .darkGray).cgColor)
            ctx.fillEllipse(in: CGRect(x: center.x - r * 0.15, y: center.y - r * 0.15, width: r * 0.3, height: r * 0.3))
        }
    }

    /// The fixed pointer at 12 o'clock (does not rotate with the wheel).
    private final class PointerView: UIView {
        private let colorHex: String

        init(colorHex: String) {
            self.colorHex = colorHex
            super.init(frame: .zero)
            isOpaque = false
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            ctx.setFillColor((UIColor(hex: colorHex) ?? .red).cgColor)
            ctx.move(to: CGPoint(x: 0, y: 0))
            ctx.addLine(to: CGPoint(x: rect.width, y: 0))
            ctx.addLine(to: CGPoint(x: rect.width / 2, y: rect.height))
            ctx.closePath()
            ctx.fillPath()
        }
    }

    // MARK: - Discount reveal

    private func discountReveal(_ spec: DiscountRevealBlock) -> UIView {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 10

        var gateField: UITextField?
        if spec.gate == "before" {
            let f = emailFieldView(placeholder: spec.gatePlaceholder)
            gateField = f
            container.addArrangedSubview(f)
        }

        let radius = CGFloat(spec.borderRadius)
        let fontSize = CGFloat(spec.fontSize)

        let revealLabel = UILabel()
        revealLabel.text = spec.revealLabel
        revealLabel.font = .systemFont(ofSize: fontSize * 0.7)
        revealLabel.textColor = (UIColor(hex: spec.revealTextColor) ?? .gray).withAlphaComponent(0.7)
        revealLabel.textAlignment = .center

        let codeLabel = UILabel()
        codeLabel.text = spec.revealCode
        codeLabel.font = .monospacedSystemFont(ofSize: fontSize * 1.5, weight: .bold)
        codeLabel.textColor = UIColor(hex: spec.revealTextColor) ?? .label
        codeLabel.textAlignment = .center

        let revealContent = UIStackView(arrangedSubviews: [revealLabel, codeLabel])
        revealContent.axis = .vertical
        revealContent.spacing = 4
        revealContent.isLayoutMarginsRelativeArrangement = true
        revealContent.layoutMargins = UIEdgeInsets(top: fontSize * 1.2, left: fontSize, bottom: fontSize * 1.2, right: fontSize)

        let frame = ActionControl()
        frame.layer.cornerRadius = radius
        frame.layer.masksToBounds = true
        frame.backgroundColor = UIColor(hex: spec.revealBgColor) ?? .white

        revealContent.translatesAutoresizingMaskIntoConstraints = false
        frame.addSubview(revealContent)

        let cover = UIView()
        cover.backgroundColor = UIColor(hex: spec.coverBgColor) ?? .purple
        cover.isUserInteractionEnabled = false
        cover.translatesAutoresizingMaskIntoConstraints = false
        let coverLabel = UILabel()
        coverLabel.text = spec.coverText
        coverLabel.font = .systemFont(ofSize: fontSize, weight: .semibold)
        coverLabel.textColor = UIColor(hex: spec.coverTextColor) ?? .white
        coverLabel.textAlignment = .center
        coverLabel.numberOfLines = 0
        coverLabel.translatesAutoresizingMaskIntoConstraints = false
        cover.addSubview(coverLabel)
        frame.addSubview(cover)

        NSLayoutConstraint.activate([
            revealContent.topAnchor.constraint(equalTo: frame.topAnchor),
            revealContent.bottomAnchor.constraint(equalTo: frame.bottomAnchor),
            revealContent.leadingAnchor.constraint(equalTo: frame.leadingAnchor),
            revealContent.trailingAnchor.constraint(equalTo: frame.trailingAnchor),
            cover.topAnchor.constraint(equalTo: frame.topAnchor),
            cover.bottomAnchor.constraint(equalTo: frame.bottomAnchor),
            cover.leadingAnchor.constraint(equalTo: frame.leadingAnchor),
            cover.trailingAnchor.constraint(equalTo: frame.trailingAnchor),
            coverLabel.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            coverLabel.centerYAnchor.constraint(equalTo: cover.centerYAnchor),
            coverLabel.leadingAnchor.constraint(greaterThanOrEqualTo: cover.leadingAnchor, constant: 12),
            coverLabel.trailingAnchor.constraint(lessThanOrEqualTo: cover.trailingAnchor, constant: -12),
        ])

        var revealed = false
        frame.onTap = { [weak self, weak cover, weak gateField] in
            guard let self = self, let cover = cover, !revealed else { return }
            var email = ""
            if spec.gate == "before" {
                email = (gateField?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !Self.looksLikeEmail(email) {
                    if let f = gateField { Self.flagInvalid(f) }
                    return
                }
            } else if spec.gate == "auto" {
                email = self.attributes["email"]?.trimmingCharacters(in: .whitespaces) ?? ""
            }
            revealed = true
            self.onInteract?(nil)
            if !spec.revealCode.isEmpty { self.setVar("code", spec.revealCode) }
            UIView.animate(withDuration: 0.45, animations: {
                cover.alpha = 0
                cover.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
            }, completion: { _ in cover.isHidden = true })
            if spec.gate == "before" || spec.gate == "auto" {
                var fields = ["revealed": spec.revealCode.isEmpty ? "1" : spec.revealCode]
                if !email.isEmpty { fields["email"] = email }
                self.onSubmitFields?(fields)
            }
        }

        container.addArrangedSubview(frame)
        return container
    }

    // MARK: - Actions

    @objc private func backdropTapped(_ recognizer: UITapGestureRecognizer) {
        // Only the backdrop itself — taps inside the card must not dismiss.
        guard !card.frame.contains(recognizer.location(in: view)) else { return }
        onClose?()
        dismiss(animated: true)
    }

    @objc private func closeTapped() {
        onClose?()
        dismiss(animated: true)
    }

    // MARK: - Helpers

    private func emailFieldView(placeholder: String) -> UITextField {
        let field = UITextField()
        field.placeholder = placeholder
        field.borderStyle = .roundedRect
        field.keyboardType = .emailAddress
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return field
    }

    private func successLabel(_ message: String) -> UILabel {
        let l = UILabel()
        l.text = message
        l.font = .systemFont(ofSize: 15, weight: .semibold)
        l.textColor = UIColor(hex: "#059669") ?? .systemGreen
        l.textAlignment = .center
        l.numberOfLines = 0
        return l
    }

    private static func looksLikeEmail(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 254, let at = s.firstIndex(of: "@") else { return false }
        return at > s.startIndex && s.contains(".")
    }

    private static func flagInvalid(_ field: UITextField) {
        field.layer.borderColor = UIColor.systemRed.cgColor
        field.layer.borderWidth = 1.5
        field.layer.cornerRadius = 6
        field.becomeFirstResponder()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak field] in
            field?.layer.borderWidth = 0
        }
    }

    private static func keyboard(for type: String) -> UIKeyboardType {
        switch type {
        case "email": return .emailAddress
        case "tel": return .phonePad
        case "number": return .numberPad
        case "url": return .URL
        default: return .default
        }
    }

    private func uiWeight(_ w: Double) -> UIFont.Weight {
        switch w {
        case ..<400: return .light
        case 400..<500: return .regular
        case 500..<600: return .medium
        case 600..<700: return .semibold
        case 700..<800: return .bold
        default: return .heavy
        }
    }

    private func textAlign(_ a: String) -> NSTextAlignment {
        switch a {
        case "left": return .left
        case "right": return .right
        default: return .center
        }
    }
}

/// UIButton with a closure target — avoids threading selector context through
/// associated objects for the many per-block buttons.
private final class ActionButton: UIButton {
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addTarget(self, action: #selector(fire), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { onTap?() }
}

/// UIControl with a closure tap handler (reveal cards).
private final class ActionControl: UIControl {
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addTarget(self, action: #selector(fire), for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { onTap?() }
}

extension UIColor {
    /// Parses `#rgb`, `#rrggbb`, or `#rrggbbaa`. Returns nil for non-hex (named
    /// colors / gradients are not supported by the native renderer).
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("#") else { return nil }
        s.removeFirst()
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let value = UInt64(s, radix: 16) else { return nil }
        let r, g, b, a: CGFloat
        if s.count == 8 {
            r = CGFloat((value >> 24) & 0xff) / 255
            g = CGFloat((value >> 16) & 0xff) / 255
            b = CGFloat((value >> 8) & 0xff) / 255
            a = CGFloat(value & 0xff) / 255
        } else {
            r = CGFloat((value >> 16) & 0xff) / 255
            g = CGFloat((value >> 8) & 0xff) / 255
            b = CGFloat(value & 0xff) / 255
            a = 1
        }
        self.init(red: r, green: g, blue: b, alpha: a)
    }
}
#endif
