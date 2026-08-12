#if canImport(UIKit)
import UIKit
import WebKit

/// Small persistence hooks the renderer needs (countdown deadlines).
protocol PopupPersistence {
    func get(_ key: String) -> String?
    func put(_ key: String, _ value: String)
}

/// Renders a parsed ``Popup`` as a native overlay covering the full web block
/// set: heading, text, dynamic text, image, image slider, video, button, email
/// capture, form, spin wheel, discount reveal, survey, product card, product
/// carousel, countdown, coupon code, close button, container, columns, divider,
/// spacer — plus multi-step navigation. Presented modally over the app's top
/// view controller by ``InAppCoordinator``.
final class PopupViewController: UIViewController {
    private let popup: Popup
    private let attributes: [String: String]
    /// Prize stored by a previous once-per-visitor spin, or nil.
    private let storedPrize: String?
    private let persistence: PopupPersistence?

    /// Fired when the card is on screen (impression).
    var onImpression: (() -> Void)?
    /// Fired when a button is tapped; returns the action + optional url + label.
    var onButton: ((_ action: String, _ url: String?, _ label: String?) -> Void)?
    /// Fired when the popup is dismissed by the user (X / backdrop).
    var onClose: (() -> Void)?
    /// Fired with captured data (email capture, form, spin prize, reveal, survey).
    var onSubmitFields: ((_ fields: [String: String]) -> Void)?
    /// Fired on a tracked interaction that is not a Button (spin, reveal, copy, answer).
    var onInteract: ((_ label: String?) -> Void)?
    /// Persists the once-per-visitor spin prize.
    var onSpun: ((_ prize: String) -> Void)?

    private let card = UIView()
    private var didReportImpression = false

    // Runtime variables ({{prize}}, {{code}}, captured fields) layered over the
    // identify() attributes — mirrors the web loader's ctx.vars + applyVars.
    private var vars: [String: String]
    private var boundLabels: [(label: UILabel, raw: String)] = []

    // Multi-step state (web: [data-ep-step] visibility flips).
    private var stepStacks: [UIStackView] = []
    private var currentStep = 0

    // Timers/webviews to tear down on dismiss.
    private var cleanupActions: [() -> Void] = []

    init(popup: Popup, attributes: [String: String], storedPrize: String? = nil, persistence: PopupPersistence? = nil) {
        self.popup = popup
        self.attributes = attributes
        self.storedPrize = storedPrize
        self.persistence = persistence
        self.vars = attributes
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    deinit { runCleanup() }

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

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        runCleanup()
    }

    private func runCleanup() {
        for action in cleanupActions { action() }
        cleanupActions.removeAll()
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

    // MARK: - Multi-step

    func goStep(_ index: Int) {
        let next = min(max(index, 0), stepStacks.count - 1)
        guard next != currentStep else { return }
        currentStep = next
        for (i, stack) in stepStacks.enumerated() { stack.isHidden = i != next }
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

        // Background layers (image, then muted looping video) under the content.
        if !popup.root.bgImage.isEmpty {
            let bg = UIImageView()
            bg.contentMode = .scaleAspectFill
            bg.clipsToBounds = true
            bg.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(bg)
            pinToEdges(bg, of: card)
            loadImage(popup.root.bgImage, into: bg)
        }
        if !popup.root.bgVideo.isEmpty {
            let web = backgroundVideoView(url: popup.root.bgVideo, muted: popup.root.bgVideoMuted)
            card.addSubview(web)
            pinToEdges(web, of: card)
        }

        // Content scrolls when a tall block set exceeds the screen; the card
        // still hugs short content (see the height dance below).
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = false
        card.addSubview(scroll)

        // Steps live in one vertical stack; hidden steps collapse to zero height.
        let stepsHost = UIStackView()
        stepsHost.axis = .vertical
        stepsHost.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stepsHost)

        for (i, step) in popup.steps.enumerated() {
            let stack = UIStackView()
            stack.axis = .vertical
            stack.spacing = 12
            stack.alignment = .fill
            for block in step.blocks {
                if let subview = makeView(for: block) { stack.addArrangedSubview(subview) }
            }
            stack.isHidden = i != 0
            stepStacks.append(stack)
            stepsHost.addArrangedSubview(stack)
        }

        let pad = CGFloat(popup.root.padding)
        let fitContent = scroll.heightAnchor.constraint(equalTo: scroll.contentLayoutGuide.heightAnchor)
        fitContent.priority = .defaultHigh // yields when the screen is too short
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: card.topAnchor, constant: pad),
            scroll.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -pad),
            scroll.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: pad),
            scroll.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -pad),
            stepsHost.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stepsHost.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stepsHost.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stepsHost.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stepsHost.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            fitContent,
            card.heightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.heightAnchor, constant: -48),
        ])

        if popup.settings.closeButton { addCloseButton() }
        positionCard()
    }

    private func pinToEdges(_ child: UIView, of parent: UIView) {
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: parent.topAnchor),
            child.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
            child.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
        ])
    }

    private func positionCard() {
        let fullscreen = popup.settings.displayMode == "fullscreen"
        let bar = popup.settings.displayMode == "bar"
        if fullscreen {
            NSLayoutConstraint.activate([
                card.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                card.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                card.topAnchor.constraint(equalTo: view.topAnchor),
                card.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            return
        }
        if bar {
            card.leadingAnchor.constraint(equalTo: view.leadingAnchor).isActive = true
            card.trailingAnchor.constraint(equalTo: view.trailingAnchor).isActive = true
            if popup.settings.position.hasPrefix("bottom") {
                card.bottomAnchor.constraint(equalTo: view.bottomAnchor).isActive = true
            } else {
                card.topAnchor.constraint(equalTo: view.topAnchor).isActive = true
            }
            return
        }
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
        case let .emailCapture(placeholder, buttonText, buttonColor, buttonTextColor, success, afterSubmit):
            return emailCapture(placeholder: placeholder, buttonText: buttonText, buttonColor: buttonColor, buttonTextColor: buttonTextColor, success: success, afterSubmit: afterSubmit)
        case let .form(spec):
            return form(spec)
        case let .spinWheel(spec):
            return spinWheel(spec)
        case let .discountReveal(spec):
            return discountReveal(spec)
        case let .video(spec):
            return video(spec)
        case let .imageSlider(spec):
            return imageSlider(spec)
        case let .countdown(spec):
            return countdown(spec)
        case let .couponCode(spec):
            return couponCode(spec)
        case let .closeButton(spec):
            return closeButtonBlock(spec)
        case let .survey(spec):
            return survey(spec)
        case let .productCard(spec):
            return productWrap(productView(spec.item, style: spec.style, palette: spec.palette), align: spec.align, style: spec.style)
        case let .productCarousel(spec):
            return productCarousel(spec)
        case let .container(spec):
            return containerView(spec)
        case let .columns(spec):
            return columnsView(spec)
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
        loadImage(src, into: iv)
        return iv
    }

    private func loadImage(_ src: String, into iv: UIImageView) {
        guard let url = URL(string: src) else { return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            guard let data = data, let image = UIImage(data: data) else { return }
            DispatchQueue.main.async { [weak iv] in iv?.image = image }
        }.resume()
    }

    private func button(_ text: String, action: String, url: String?, bg: String, fg: String, radius: Double, fullWidth: Bool) -> UIButton {
        let b = ActionButton(type: .system)
        b.setTitle(merge(text), for: .normal)
        b.setTitleColor(UIColor(hex: fg) ?? .white, for: .normal)
        b.backgroundColor = UIColor(hex: bg) ?? .black
        b.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        b.layer.cornerRadius = CGFloat(radius)
        b.heightAnchor.constraint(equalToConstant: 48).isActive = true
        b.onTap = { [weak self, weak b] in
            guard let self = self else { return }
            self.onButton?(action, url, b?.title(for: .normal))
            switch action {
            case "next": self.goStep(self.currentStep + 1)
            case "prev": self.goStep(self.currentStep - 1)
            case "scroll": break // web-only
            default: self.dismiss(animated: true) // close | url | none
            }
        }
        return b
    }

    // MARK: - Email capture

    private func emailCapture(placeholder: String, buttonText: String, buttonColor: String, buttonTextColor: String, success: String, afterSubmit: String) -> UIView {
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
            field.resignFirstResponder()
            if afterSubmit == "next" && self.stepStacks.count > 1 {
                self.goStep(self.currentStep + 1)
            } else {
                // Swap the form for the success message (matches the web widget).
                for sub in container.arrangedSubviews { sub.removeFromSuperview() }
                container.addArrangedSubview(self.successLabel(success))
            }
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
            for key in ["prize", "code", "answer"] {
                if let v = self.vars[key] { payload[key] = v }
            }
            payload.merge(fields) { _, new in new }
            self.onSubmitFields?(payload)
            for (key, value) in fields { self.setVar(key, value) }
            self.view.endEditing(true)
            if spec.afterSubmit == "next" && self.stepStacks.count > 1 {
                self.goStep(self.currentStep + 1)
            } else {
                for sub in container.arrangedSubviews { sub.removeFromSuperview() }
                container.addArrangedSubview(self.successLabel(spec.successMessage))
            }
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
                if spec.afterSpin == "next" && self.stepStacks.count > 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
                        self?.goStep((self?.currentStep ?? 0) + 1)
                    }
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

            for (i, s) in spec.segments.enumerated() {
                let start = -CGFloat.pi / 2 + CGFloat(i) * seg
                ctx.setFillColor((UIColor(hex: s.color) ?? .magenta).cgColor)
                ctx.move(to: center)
                ctx.addArc(center: center, radius: r * 0.92, startAngle: start, endAngle: start + seg, clockwise: false)
                ctx.closePath()
                ctx.fillPath()
            }

            ctx.setStrokeColor((UIColor(hex: spec.borderColor) ?? .darkGray).cgColor)
            ctx.setLineWidth(r * 0.06)
            ctx.strokeEllipse(in: CGRect(x: center.x - r * 0.92, y: center.y - r * 0.92, width: r * 1.84, height: r * 1.84))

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

    // MARK: - Video (WKWebView: youtube/vimeo iframes + direct mp4/webm)

    private func video(_ spec: VideoBlock) -> UIView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.translatesAutoresizingMaskIntoConstraints = false

        let html: String
        if spec.isEmbed {
            html = "<html><body style=\"margin:0;background:transparent\"><iframe src=\"\(spec.url)\" style=\"border:none;width:100vw;height:100vh\" allow=\"accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture\" allowfullscreen></iframe></body></html>"
        } else {
            let escaped = spec.url.replacingOccurrences(of: "\"", with: "%22")
            html = "<html><body style=\"margin:0;background:transparent\"><video src=\"\(escaped)\" style=\"width:100vw;height:100vh;object-fit:contain\" muted controls autoplay loop playsinline></video></body></html>"
        }
        // Base URL on the allowed origin so YT/Vimeo embed checks pass.
        web.loadHTMLString(html, baseURL: URL(string: "https://engagepop.com"))

        let box = UIView()
        box.layer.cornerRadius = CGFloat(spec.radius)
        box.layer.masksToBounds = true
        box.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: box.topAnchor),
            web.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            box.heightAnchor.constraint(equalTo: box.widthAnchor, multiplier: CGFloat(spec.aspectRatio)),
        ])
        cleanupActions.append { [weak web] in web?.stopLoading() }
        return box
    }

    /// Muted looping background video layer (root bgVideo / container bgVideo).
    private func backgroundVideoView(url: String, muted: Bool) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.isUserInteractionEnabled = false
        web.translatesAutoresizingMaskIntoConstraints = false
        let escaped = url.replacingOccurrences(of: "\"", with: "%22")
        let mutedAttr = muted ? " muted" : ""
        web.loadHTMLString(
            "<html><body style=\"margin:0;background:transparent\"><video src=\"\(escaped)\" style=\"position:absolute;inset:0;width:100vw;height:100vh;object-fit:cover\" autoplay loop playsinline\(mutedAttr)></video></body></html>",
            baseURL: URL(string: "https://engagepop.com")
        )
        cleanupActions.append { [weak web] in web?.stopLoading() }
        return web
    }

    // MARK: - Image slider

    private func imageSlider(_ spec: ImageSliderBlock) -> UIView {
        guard !spec.slides.isEmpty else { return UIView() }
        let frame = SliderFrameView()
        frame.layer.cornerRadius = CGFloat(spec.radius)
        frame.layer.masksToBounds = true
        frame.heightAnchor.constraint(equalToConstant: CGFloat(spec.height)).isActive = true

        var slideViews: [UIImageView] = []
        for (i, slide) in spec.slides.enumerated() {
            let iv = UIImageView()
            iv.contentMode = .scaleAspectFill
            iv.clipsToBounds = true
            iv.alpha = i == 0 ? 1 : 0
            iv.translatesAutoresizingMaskIntoConstraints = false
            loadImage(slide.src, into: iv)
            frame.addSubview(iv)
            pinToEdges(iv, of: frame)
            slideViews.append(iv)
        }

        var dots: [UIView] = []
        if spec.showDots && spec.slides.count > 1 {
            let dotsRow = UIStackView()
            dotsRow.axis = .horizontal
            dotsRow.spacing = 6
            dotsRow.translatesAutoresizingMaskIntoConstraints = false
            for _ in spec.slides {
                let dot = UIView()
                dot.layer.cornerRadius = 4
                dot.widthAnchor.constraint(equalToConstant: 8).isActive = true
                dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
                dots.append(dot)
                dotsRow.addArrangedSubview(dot)
            }
            frame.addSubview(dotsRow)
            NSLayoutConstraint.activate([
                dotsRow.centerXAnchor.constraint(equalTo: frame.centerXAnchor),
                dotsRow.bottomAnchor.constraint(equalTo: frame.bottomAnchor, constant: -12),
            ])
        }

        let state = SliderState()
        func paintDots() {
            for (i, dot) in dots.enumerated() {
                dot.backgroundColor = UIColor(hex: i == state.current ? spec.dotActiveColor : spec.dotColor) ?? .white
                dot.alpha = i == state.current ? 1 : 0.6
            }
        }
        func go(_ i: Int) {
            let count = spec.slides.count
            let next = ((i % count) + count) % count
            guard next != state.current else { return }
            // Fade for both modes — a translate-in slider needs paging
            // machinery that buys little inside a popup card.
            UIView.animate(withDuration: 0.4) {
                slideViews[state.current].alpha = 0
                slideViews[next].alpha = 1
            }
            state.current = next
            paintDots()
        }
        paintDots()

        // Tap sides to navigate (mobile-native stand-in for hover arrows);
        // center tap opens the slide's link when it has one.
        frame.onTap = { [weak self, weak frame] location in
            guard let self = self, let frame = frame else { return }
            let third = frame.bounds.width / 3
            if spec.slides.count > 1 && location.x < third {
                go(state.current - 1)
            } else if spec.slides.count > 1 && location.x > 2 * third {
                go(state.current + 1)
            } else {
                let slide = spec.slides[state.current]
                if let link = slide.link {
                    self.onButton?("url", link, slide.alt)
                }
            }
        }

        if spec.autoplay && spec.slides.count > 1 {
            let timer = Timer.scheduledTimer(withTimeInterval: spec.speedMs / 1000, repeats: true) { _ in
                go(state.current + 1)
            }
            cleanupActions.append { timer.invalidate() }
        }
        return frame
    }

    private final class SliderState { var current = 0 }

    /// Slider container reporting the tap location (left/center/right zones).
    private final class SliderFrameView: UIView {
        var onTap: ((CGPoint) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = true
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
            onTap?(recognizer.location(in: self))
        }
    }

    // MARK: - Countdown

    private func countdown(_ spec: CountdownBlock) -> UIView {
        // Resolve the absolute end time exactly like the web widget.
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let endMs: Int64
        if spec.endTs > 0 {
            endMs = spec.endTs * 1000
        } else if spec.persist, let persistence = persistence {
            let key = "cd_\(popup.campaignID)_\(spec.totalSeconds)"
            let stored = persistence.get(key).flatMap { Int64($0) } ?? 0
            if stored > nowMs {
                endMs = stored
            } else {
                endMs = nowMs + spec.totalSeconds * 1000
                persistence.put(key, String(endMs))
            }
        } else {
            endMs = nowMs + spec.totalSeconds * 1000
        }

        let wrap = UIStackView()
        wrap.axis = .vertical
        wrap.spacing = CGFloat(spec.gap / 2)
        wrap.alignment = stackAlign(spec.align)

        final class UnitCell {
            let key: String
            let number = UILabel()
            var ring: RingView?
            var bar: BarView?
            init(key: String) { self.key = key }
        }
        var cells: [UnitCell] = []
        var pillLabel: UILabel?

        switch spec.style {
        case "pill":
            let pill = UILabel()
            pill.font = .monospacedSystemFont(ofSize: CGFloat(spec.fontSize), weight: .bold)
            pill.textColor = UIColor(hex: spec.color) ?? .label
            pill.textAlignment = .center
            let holder = UIView()
            holder.backgroundColor = UIColor(hex: spec.bgColor) ?? .white
            holder.layer.cornerRadius = CGFloat(spec.fontSize * 1.2)
            holder.layer.borderWidth = 2
            holder.layer.borderColor = (UIColor(hex: spec.borderColor.isEmpty ? spec.separatorColor : spec.borderColor) ?? .lightGray).cgColor
            pill.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(pill)
            NSLayoutConstraint.activate([
                pill.topAnchor.constraint(equalTo: holder.topAnchor, constant: CGFloat(spec.fontSize * 0.5)),
                pill.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -CGFloat(spec.fontSize * 0.5)),
                pill.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: CGFloat(spec.fontSize * 0.9)),
                pill.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -CGFloat(spec.fontSize * 0.9)),
            ])
            wrap.addArrangedSubview(holder)
            pillLabel = pill
        case "ring":
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = CGFloat(spec.gap)
            row.alignment = .center
            let ringSize = CGFloat(spec.fontSize * 3.2)
            for unit in spec.units {
                let cell = UnitCell(key: unit)
                let ring = RingView(spec: spec)
                ring.backgroundColor = .clear
                ring.translatesAutoresizingMaskIntoConstraints = false
                ring.widthAnchor.constraint(equalToConstant: ringSize).isActive = true
                ring.heightAnchor.constraint(equalToConstant: ringSize).isActive = true
                cell.ring = ring
                cell.number.font = .systemFont(ofSize: CGFloat(spec.fontSize * 0.9), weight: .bold)
                cell.number.textColor = UIColor(hex: spec.color) ?? .label
                cell.number.textAlignment = .center
                cell.number.translatesAutoresizingMaskIntoConstraints = false
                let holder = UIView()
                holder.translatesAutoresizingMaskIntoConstraints = false
                holder.addSubview(ring)
                holder.addSubview(cell.number)
                NSLayoutConstraint.activate([
                    holder.widthAnchor.constraint(equalToConstant: ringSize),
                    holder.heightAnchor.constraint(equalToConstant: ringSize),
                    ring.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
                    ring.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
                    cell.number.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
                    cell.number.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
                ])
                let col = UIStackView(arrangedSubviews: [holder])
                col.axis = .vertical
                col.alignment = .center
                col.spacing = 4
                if spec.showLabels { col.addArrangedSubview(unitLabel(unit, spec)) }
                row.addArrangedSubview(col)
                cells.append(cell)
            }
            wrap.addArrangedSubview(row)
        case "progress":
            for unit in spec.units {
                let cell = UnitCell(key: unit)
                let row = UIStackView()
                row.axis = .horizontal
                row.spacing = 6
                row.alignment = .center
                if spec.showLabels {
                    let l = unitLabel(unit, spec)
                    l.widthAnchor.constraint(equalToConstant: CGFloat(spec.labelSize * 3.5)).isActive = true
                    row.addArrangedSubview(l)
                }
                let bar = BarView(spec: spec)
                bar.backgroundColor = .clear
                bar.heightAnchor.constraint(equalToConstant: CGFloat(max(6, spec.fontSize * 0.3))).isActive = true
                cell.bar = bar
                row.addArrangedSubview(bar)
                cell.number.font = .systemFont(ofSize: CGFloat(spec.fontSize * 0.7), weight: .bold)
                cell.number.textColor = UIColor(hex: spec.color) ?? .label
                cell.number.widthAnchor.constraint(equalToConstant: CGFloat(spec.fontSize * 1.8)).isActive = true
                row.addArrangedSubview(cell.number)
                wrap.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: wrap.widthAnchor).isActive = true
                cells.append(cell)
            }
        default: // boxes + flip approximation
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = CGFloat(spec.gap)
            row.alignment = .top
            for unit in spec.units {
                let cell = UnitCell(key: unit)
                cell.number.font = .systemFont(ofSize: CGFloat(spec.fontSize), weight: .bold)
                cell.number.textColor = UIColor(hex: spec.color) ?? .label
                cell.number.textAlignment = .center
                let col = UIStackView(arrangedSubviews: [cell.number])
                col.axis = .vertical
                col.alignment = .center
                col.spacing = 2
                col.isLayoutMarginsRelativeArrangement = true
                col.layoutMargins = UIEdgeInsets(
                    top: CGFloat(spec.fontSize * 0.5), left: CGFloat(spec.fontSize * 0.6),
                    bottom: CGFloat(spec.fontSize * 0.5), right: CGFloat(spec.fontSize * 0.6)
                )
                let holder = UIView()
                holder.backgroundColor = UIColor(hex: spec.bgColor) ?? .white
                holder.layer.cornerRadius = CGFloat(spec.radius)
                if spec.borderWidth > 0 {
                    holder.layer.borderWidth = CGFloat(spec.borderWidth)
                    holder.layer.borderColor = (UIColor(hex: spec.borderColor) ?? .lightGray).cgColor
                }
                if spec.style == "flip" {
                    // Hinge line through the middle of the card (flip look).
                    let hinge = UIView()
                    hinge.backgroundColor = UIColor(hex: spec.separatorColor) ?? .lightGray
                    hinge.heightAnchor.constraint(equalToConstant: 1).isActive = true
                    col.addArrangedSubview(hinge)
                    hinge.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
                }
                if spec.showLabels { col.addArrangedSubview(unitLabel(unit, spec)) }
                col.translatesAutoresizingMaskIntoConstraints = false
                holder.addSubview(col)
                pinToEdges(col, of: holder)
                holder.widthAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(spec.fontSize * 2.4)).isActive = true
                row.addArrangedSubview(holder)
                cells.append(cell)
            }
            wrap.addArrangedSubview(row)
        }

        let shorts = ["days": "d", "hours": "h", "minutes": "m", "seconds": "s"]
        let maxes: [String: Int64] = ["days": 99, "hours": 23, "minutes": 59, "seconds": 59]
        var expired = false
        let units = spec.units
        func tick() {
            let remain = max(0, (endMs - Int64(Date().timeIntervalSince1970 * 1000)) / 1000)
            let parts: [String: Int64] = [
                "days": remain / 86400,
                "hours": (remain % 86400) / 3600,
                "minutes": (remain % 3600) / 60,
                "seconds": remain % 60,
            ]
            if let pill = pillLabel {
                pill.text = units.map { u in Self.pad2(parts[u] ?? 0) + (shorts[u] ?? "") }.joined(separator: " ")
            }
            for cell in cells {
                let value = parts[cell.key] ?? 0
                cell.number.text = Self.pad2(value)
                let fraction = CGFloat(value) / CGFloat(maxes[cell.key] ?? 59)
                if let ring = cell.ring { ring.fraction = min(1, max(0, fraction)); ring.setNeedsDisplay() }
                if let bar = cell.bar { bar.fraction = min(1, max(0, fraction)); bar.setNeedsDisplay() }
            }
            if remain <= 0 && !expired {
                expired = true
                switch spec.expire {
                case "close":
                    onClose?()
                    dismiss(animated: true)
                case "next":
                    if stepStacks.count > 1 { goStep(currentStep + 1) }
                default: break
                }
            }
        }
        tick()
        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard self != nil, !expired else { t.invalidate(); return }
            tick()
        }
        cleanupActions.append { timer.invalidate() }
        return wrap
    }

    private func unitLabel(_ unit: String, _ spec: CountdownBlock) -> UILabel {
        let l = UILabel()
        switch unit {
        case "days": l.text = "DAYS"
        case "hours": l.text = "HRS"
        case "minutes": l.text = "MIN"
        default: l.text = "SEC"
        }
        l.font = .systemFont(ofSize: CGFloat(spec.labelSize), weight: .medium)
        l.textColor = UIColor(hex: spec.labelColor) ?? .gray
        l.textAlignment = .center
        return l
    }

    private final class RingView: UIView {
        var fraction: CGFloat = 1
        private let spec: CountdownBlock

        init(spec: CountdownBlock) {
            self.spec = spec
            super.init(frame: .zero)
            isOpaque = false
            contentMode = .redraw
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            let sw = max(3, rect.width * 0.09)
            let r = (min(rect.width, rect.height) - sw) / 2
            let center = CGPoint(x: rect.midX, y: rect.midY)
            ctx.setLineWidth(sw)
            ctx.setLineCap(.round)
            ctx.setStrokeColor((UIColor(hex: spec.separatorColor) ?? .lightGray).cgColor)
            ctx.addArc(center: center, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            ctx.strokePath()
            ctx.setStrokeColor((UIColor(hex: spec.accentColor) ?? .magenta).cgColor)
            ctx.addArc(center: center, radius: r, startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi * fraction, clockwise: false)
            ctx.strokePath()
        }
    }

    private final class BarView: UIView {
        var fraction: CGFloat = 1
        private let spec: CountdownBlock

        init(spec: CountdownBlock) {
            self.spec = spec
            super.init(frame: .zero)
            isOpaque = false
            contentMode = .redraw
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func draw(_ rect: CGRect) {
            guard let ctx = UIGraphicsGetCurrentContext() else { return }
            let r = rect.height / 2
            ctx.setFillColor((UIColor(hex: spec.separatorColor) ?? .lightGray).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: r).cgPath)
            ctx.fillPath()
            ctx.setFillColor((UIColor(hex: spec.accentColor) ?? .magenta).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: rect.width * fraction, height: rect.height), cornerRadius: r).cgPath)
            ctx.fillPath()
        }
    }

    // MARK: - Coupon code

    private func couponCode(_ spec: CouponCodeBlock) -> UIView {
        let isGradient = spec.style == "gradient"
        let isOutline = spec.style == "outline"
        let isStamp = spec.style == "stamp"
        let isTicket = spec.style == "ticket"
        let horizontal = isTicket || isOutline

        let box = UIStackView()
        box.axis = horizontal ? .horizontal : .vertical
        box.alignment = .center
        box.spacing = horizontal ? 10 : 8
        box.isLayoutMarginsRelativeArrangement = true
        box.layoutMargins = UIEdgeInsets(
            top: CGFloat(spec.fontSize * 0.7), left: CGFloat(spec.fontSize),
            bottom: CGFloat(spec.fontSize * 0.7), right: CGFloat(spec.fontSize)
        )

        let holder = UIView()
        holder.layer.cornerRadius = CGFloat(spec.radius)
        holder.layer.masksToBounds = true
        if isGradient {
            let gradient = CAGradientLayer()
            gradient.colors = [
                (UIColor(hex: spec.accentColor) ?? .magenta).cgColor,
                (UIColor(hex: spec.bgColor) ?? .white).cgColor,
            ]
            gradient.startPoint = CGPoint(x: 0, y: 0)
            gradient.endPoint = CGPoint(x: 1, y: 1)
            holder.layer.insertSublayer(gradient, at: 0)
            // Keep the gradient sized with the view.
            holder.layer.masksToBounds = true
            DispatchQueue.main.async { [weak holder] in gradient.frame = holder?.bounds ?? .zero }
            let observer = GradientResizer(gradient: gradient)
            holder.addSubview(observer)
            observer.translatesAutoresizingMaskIntoConstraints = false
            pinToEdges(observer, of: holder)
        } else if isOutline {
            holder.backgroundColor = .clear
            holder.layer.borderWidth = 2
            holder.layer.borderColor = (UIColor(hex: spec.borderColor) ?? .lightGray).cgColor
        } else if isStamp {
            holder.backgroundColor = UIColor(hex: spec.bgColor) ?? .white
            holder.layer.borderWidth = 3
            holder.layer.borderColor = (UIColor(hex: spec.accentColor) ?? .magenta).cgColor
            holder.transform = CGAffineTransform(rotationAngle: -2 * .pi / 180)
        } else {
            holder.backgroundColor = UIColor(hex: spec.bgColor) ?? .white
            holder.layer.borderWidth = 2
            holder.layer.borderColor = (UIColor(hex: isTicket ? spec.accentColor : spec.borderColor) ?? .lightGray).cgColor
            // A dashed CALayer border needs a shape layer; a solid border is a
            // faithful-enough native stand-in for the dashed coupon look.
        }

        let textCol = UIStackView()
        textCol.axis = .vertical
        textCol.alignment = .center
        textCol.spacing = 4
        if !spec.label.isEmpty {
            let l = UILabel()
            l.text = spec.label
            l.font = .systemFont(ofSize: CGFloat(spec.labelSize))
            l.textColor = UIColor(hex: isGradient ? "#ffffff" : spec.accentColor) ?? .gray
            l.textAlignment = .center
            textCol.addArrangedSubview(l)
        }
        let codeLabel = UILabel()
        let codeScale: CGFloat = isGradient ? 1.2 : (isStamp ? 1.3 : 1)
        codeLabel.font = .monospacedSystemFont(ofSize: CGFloat(spec.fontSize) * codeScale, weight: .bold)
        codeLabel.textColor = UIColor(hex: isGradient ? "#ffffff" : (isStamp ? spec.accentColor : spec.textColor)) ?? .label
        codeLabel.textAlignment = .center
        bind(codeLabel, raw: spec.code)
        textCol.addArrangedSubview(codeLabel)
        box.addArrangedSubview(textCol)

        let copy = ActionButton(type: .system)
        copy.setTitle(spec.buttonText, for: .normal)
        copy.titleLabel?.font = .systemFont(ofSize: CGFloat(max(11, spec.fontSize * 0.6)), weight: .semibold)
        copy.setTitleColor(UIColor(hex: spec.buttonTextColor) ?? .white, for: .normal)
        copy.backgroundColor = UIColor(hex: spec.buttonBgColor) ?? .black
        copy.layer.cornerRadius = CGFloat(max(4, spec.radius - 2))
        copy.contentEdgeInsets = UIEdgeInsets(
            top: CGFloat(max(4, spec.fontSize * 0.3)), left: CGFloat(max(10, spec.fontSize * 0.65)),
            bottom: CGFloat(max(4, spec.fontSize * 0.3)), right: CGFloat(max(10, spec.fontSize * 0.65))
        )
        copy.onTap = { [weak self, weak copy] in
            guard let self = self else { return }
            let resolved = self.merge(spec.code)
            self.onInteract?("copy: \(resolved)")
            UIPasteboard.general.string = resolved
            let prev = copy?.title(for: .normal)
            copy?.setTitle("Copied!", for: .normal)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak copy] in
                copy?.setTitle(prev, for: .normal)
            }
        }
        box.addArrangedSubview(copy)

        box.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(box)
        pinToEdges(box, of: holder)

        return alignWrap(holder, align: spec.align)
    }

    /// Keeps a CAGradientLayer sized to its host view (no KVO plumbing).
    private final class GradientResizer: UIView {
        private let gradient: CAGradientLayer

        init(gradient: CAGradientLayer) {
            self.gradient = gradient
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            gradient.frame = bounds
            CATransaction.commit()
        }
    }

    // MARK: - Close button block

    private func closeButtonBlock(_ spec: CloseButtonBlockSpec) -> UIView {
        let v: UIView
        switch spec.style {
        case "text":
            let b = ActionButton(type: .system)
            let title = NSAttributedString(string: spec.text, attributes: [
                .font: UIFont.systemFont(ofSize: CGFloat(spec.fontSize), weight: .medium),
                .foregroundColor: UIColor(hex: spec.iconColor) ?? .gray,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ])
            b.setAttributedTitle(title, for: .normal)
            b.onTap = { [weak self] in self?.onClose?(); self?.dismiss(animated: true) }
            v = b
        case "pill":
            let b = ActionButton(type: .system)
            b.setTitle("✕  \(spec.text)", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: CGFloat(spec.fontSize), weight: .medium)
            b.setTitleColor(UIColor(hex: spec.iconColor) ?? .gray, for: .normal)
            b.backgroundColor = UIColor(hex: spec.bgColor)
            b.layer.cornerRadius = CGFloat(spec.size / 2)
            b.contentEdgeInsets = UIEdgeInsets(
                top: CGFloat(spec.fontSize * 0.35), left: CGFloat(spec.fontSize * 0.8),
                bottom: CGFloat(spec.fontSize * 0.35), right: CGFloat(spec.fontSize * 0.8)
            )
            b.onTap = { [weak self] in self?.onClose?(); self?.dismiss(animated: true) }
            v = b
        case "line":
            let control = ActionControl()
            control.backgroundColor = UIColor(hex: spec.iconColor) ?? .gray
            control.layer.cornerRadius = 2
            control.widthAnchor.constraint(equalToConstant: CGFloat(spec.size)).isActive = true
            control.heightAnchor.constraint(equalToConstant: 4).isActive = true
            control.onTap = { [weak self] in self?.onClose?(); self?.dismiss(animated: true) }
            v = control
        default: // x + circle-x
            let b = ActionButton(type: .system)
            b.setTitle("✕", for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: CGFloat(spec.size * 0.4), weight: .medium)
            b.setTitleColor(UIColor(hex: spec.iconColor) ?? .gray, for: .normal)
            b.backgroundColor = UIColor(hex: spec.bgColor)
            b.layer.cornerRadius = CGFloat(spec.size / 2)
            if spec.style == "circle-x" {
                b.layer.borderWidth = 1.5
                b.layer.borderColor = (UIColor(hex: spec.iconColor) ?? .gray).cgColor
            }
            b.widthAnchor.constraint(equalToConstant: CGFloat(spec.size)).isActive = true
            b.heightAnchor.constraint(equalToConstant: CGFloat(spec.size)).isActive = true
            b.onTap = { [weak self] in self?.onClose?(); self?.dismiss(animated: true) }
            v = b
        }
        v.alpha = CGFloat(spec.opacity)
        return alignWrap(v, align: spec.align)
    }

    // MARK: - Survey

    private func survey(_ spec: SurveyBlock) -> UIView {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 12
        container.alignment = stackAlign(spec.align)

        let q = UILabel()
        q.text = spec.question
        q.font = .systemFont(ofSize: CGFloat(spec.questionSize), weight: .semibold)
        q.textColor = UIColor(hex: spec.questionColor) ?? .label
        q.textAlignment = textAlign(spec.align)
        q.numberOfLines = 0
        container.addArrangedSubview(q)
        q.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        let active = UIColor(hex: spec.activeColor) ?? .magenta
        let inactive = UIColor(hex: spec.inactiveColor) ?? .lightGray

        final class SurveyState {
            var picked: String?
            var options: [(value: String, button: ActionButton)] = []
            var pending: DispatchWorkItem?
            var ack: UILabel?
        }
        let state = SurveyState()

        func paint() {
            for (value, b) in state.options {
                let on = value == state.picked
                switch spec.mode {
                case "nps":
                    b.backgroundColor = on ? active : inactive
                    b.setTitleColor(on ? .white : (UIColor(hex: "#64748b") ?? .gray), for: .normal)
                case "stars":
                    let fill = state.picked != nil && (Int(value) ?? 0) <= (Int(state.picked ?? "") ?? 0)
                    b.setTitle(fill ? "★" : "☆", for: .normal)
                    b.setTitleColor(fill ? active : inactive, for: .normal)
                default: // emoji + thumbs
                    b.alpha = (state.picked == nil || on) ? 1 : 0.5
                    b.transform = on ? CGAffineTransform(scaleX: 1.12, y: 1.12) : .identity
                }
            }
        }

        var emailInput: UITextField?

        func choose(_ value: String) {
            state.picked = value
            setVar("answer", value)
            onInteract?("answer: \(value)")
            paint()
            // Debounce: changing the answer within 1.5s replaces the pending
            // submission, so one row carries the final choice.
            state.pending?.cancel()
            let work = DispatchWorkItem { [weak self, weak container] in
                guard let self = self, let container = container, let answer = state.picked else { return }
                var fields: [String: String] = [
                    "survey": spec.question.isEmpty ? "Survey" : spec.question,
                    "answer": answer,
                ]
                var email = ""
                if spec.identity == "ask" { email = (emailInput?.text ?? "").trimmingCharacters(in: .whitespaces) }
                else if spec.identity == "auto" { email = self.attributes["email"]?.trimmingCharacters(in: .whitespaces) ?? "" }
                if !email.isEmpty, email.firstIndex(of: "@").map({ $0 > email.startIndex }) == true {
                    fields["email"] = email
                }
                self.onSubmitFields?(fields)
                if spec.afterNext && self.stepStacks.count > 1 {
                    self.goStep(self.currentStep + 1)
                } else if state.ack == nil {
                    // Silent success reads as "broken" — acknowledge the response.
                    let ack = UILabel()
                    ack.text = "Thanks for your feedback!"
                    ack.font = .systemFont(ofSize: 13, weight: .semibold)
                    ack.textColor = UIColor(hex: "#059669") ?? .systemGreen
                    ack.textAlignment = self.textAlign(spec.align)
                    state.ack = ack
                    container.addArrangedSubview(ack)
                    ack.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
                }
            }
            state.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        }
        cleanupActions.append { state.pending?.cancel() }

        func optionButton(_ value: String, title: String, fontSize: CGFloat) -> ActionButton {
            let b = ActionButton(type: .system)
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: fontSize, weight: .bold)
            b.onTap = { choose(value) }
            return b
        }

        switch spec.mode {
        case "nps":
            // Two rows (0-5 / 6-10) — the popup card is too narrow for 11 chips.
            for range in [0...5, 6...10] {
                let row = UIStackView()
                row.axis = .horizontal
                row.spacing = 4
                row.distribution = .fillEqually
                for n in range {
                    let b = optionButton("\(n)", title: "\(n)", fontSize: CGFloat(spec.size * 0.38))
                    b.layer.cornerRadius = 6
                    b.heightAnchor.constraint(equalToConstant: CGFloat(spec.size)).isActive = true
                    state.options.append(("\(n)", b))
                    row.addArrangedSubview(b)
                }
                container.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
            }
            let labels = UIStackView()
            labels.axis = .horizontal
            let low = UILabel(); low.text = spec.lowLabel; low.font = .systemFont(ofSize: 11); low.textColor = UIColor(hex: "#94a3b8") ?? .gray
            let high = UILabel(); high.text = spec.highLabel; high.font = .systemFont(ofSize: 11); high.textColor = UIColor(hex: "#94a3b8") ?? .gray; high.textAlignment = .right
            labels.addArrangedSubview(low)
            labels.addArrangedSubview(high)
            labels.distribution = .fillEqually
            container.addArrangedSubview(labels)
            labels.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        case "stars":
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = CGFloat(spec.size * 0.15)
            for n in 1...5 {
                let b = optionButton("\(n)", title: "☆", fontSize: CGFloat(spec.size * 0.85))
                b.setTitleColor(inactive, for: .normal)
                state.options.append(("\(n)", b))
                row.addArrangedSubview(b)
            }
            container.addArrangedSubview(row)
        case "emoji":
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = CGFloat(spec.size * 0.3)
            for (i, face) in ["😡", "😞", "😐", "😊", "😍"].enumerated() {
                let b = optionButton("\(i + 1)", title: face, fontSize: CGFloat(spec.size * 0.8))
                state.options.append(("\(i + 1)", b))
                row.addArrangedSubview(b)
            }
            container.addArrangedSubview(row)
        default: // thumbs
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = CGFloat(spec.size * 0.5)
            for (value, face, bg) in [("up", "👍", "#dcfce7"), ("down", "👎", "#fee2e2")] {
                let b = optionButton(value, title: face, fontSize: CGFloat(spec.size * 0.7))
                b.backgroundColor = UIColor(hex: bg)
                b.layer.cornerRadius = CGFloat(spec.size * 0.8)
                b.widthAnchor.constraint(equalToConstant: CGFloat(spec.size * 1.6)).isActive = true
                b.heightAnchor.constraint(equalToConstant: CGFloat(spec.size * 1.6)).isActive = true
                state.options.append((value, b))
                row.addArrangedSubview(b)
            }
            container.addArrangedSubview(row)
        }

        if spec.identity == "ask" {
            let f = emailFieldView(placeholder: spec.emailPlaceholder)
            emailInput = f
            container.addArrangedSubview(f)
            f.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        }
        paint()
        return container
    }

    // MARK: - Products

    private func productWrap(_ view: UIView, align: String, style: String) -> UIView {
        guard style == "card" else { return view }
        view.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true
        return alignWrap(view, align: align)
    }

    private func productView(_ item: ProductItemSpec, style: String, palette: ProductPaletteSpec) -> UIView {
        let minimal = style == "minimal"
        let horizontal = style == "horizontal" || minimal

        let card = UIStackView()
        card.axis = horizontal ? .horizontal : .vertical
        card.alignment = minimal ? .center : .fill
        card.spacing = minimal ? 10 : 0

        let holder = UIView()
        holder.backgroundColor = UIColor(hex: palette.bgColor) ?? .white
        holder.layer.cornerRadius = minimal ? 0 : CGFloat(palette.radius)
        holder.layer.masksToBounds = true

        // Image (+ badge overlay).
        let imgBox = UIView()
        imgBox.translatesAutoresizingMaskIntoConstraints = false
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.translatesAutoresizingMaskIntoConstraints = false
        if !item.image.isEmpty { loadImage(item.image, into: iv) }
        imgBox.addSubview(iv)
        pinToEdges(iv, of: imgBox)
        if minimal {
            imgBox.widthAnchor.constraint(equalToConstant: 48).isActive = true
            imgBox.heightAnchor.constraint(equalToConstant: 48).isActive = true
            iv.layer.cornerRadius = 8
        } else if horizontal {
            imgBox.widthAnchor.constraint(equalToConstant: 100).isActive = true
            imgBox.heightAnchor.constraint(greaterThanOrEqualToConstant: 100).isActive = true
        } else {
            imgBox.heightAnchor.constraint(equalToConstant: 160).isActive = true
        }
        if !item.badge.isEmpty && !minimal {
            let badge = UILabel()
            badge.text = item.badge.uppercased()
            badge.font = .systemFont(ofSize: 10, weight: .bold)
            badge.textColor = .white
            badge.backgroundColor = UIColor(hex: palette.badgeColor) ?? .red
            badge.layer.cornerRadius = 4
            badge.layer.masksToBounds = true
            badge.textAlignment = .center
            badge.translatesAutoresizingMaskIntoConstraints = false
            imgBox.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.topAnchor.constraint(equalTo: imgBox.topAnchor, constant: 8),
                badge.leadingAnchor.constraint(equalTo: imgBox.leadingAnchor, constant: 8),
                badge.heightAnchor.constraint(equalToConstant: 18),
                badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 36),
            ])
        }
        card.addArrangedSubview(imgBox)

        // Text + button body.
        let body = UIStackView()
        body.axis = .vertical
        body.spacing = 6
        body.isLayoutMarginsRelativeArrangement = true
        let bp: CGFloat = minimal ? 4 : 14
        body.layoutMargins = UIEdgeInsets(top: bp, left: bp, bottom: bp, right: bp)

        let title = UILabel()
        title.text = item.title
        title.font = .systemFont(ofSize: minimal ? 14 : 15, weight: .semibold)
        title.textColor = UIColor(hex: palette.textColor) ?? .label
        title.numberOfLines = 2
        body.addArrangedSubview(title)

        let priceRow = UIStackView()
        priceRow.axis = .horizontal
        priceRow.spacing = 6
        priceRow.alignment = .center
        let price = UILabel()
        price.text = item.price
        price.font = .systemFont(ofSize: minimal ? 14 : 18, weight: .bold)
        price.textColor = UIColor(hex: palette.priceColor) ?? .magenta
        priceRow.addArrangedSubview(price)
        if !item.originalPrice.isEmpty {
            let orig = UILabel()
            orig.attributedText = NSAttributedString(string: item.originalPrice, attributes: [
                .font: UIFont.systemFont(ofSize: minimal ? 12 : 13),
                .foregroundColor: UIColor(hex: "#94a3b8") ?? .gray,
                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
            ])
            priceRow.addArrangedSubview(orig)
        }
        let priceSpacer = UIView()
        priceSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        priceRow.addArrangedSubview(priceSpacer)
        body.addArrangedSubview(priceRow)

        let buy = ActionButton(type: .system)
        buy.setTitle(item.buttonText, for: .normal)
        buy.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        buy.setTitleColor(UIColor(hex: palette.buttonTextColor) ?? .white, for: .normal)
        buy.backgroundColor = UIColor(hex: palette.buttonBgColor) ?? .black
        buy.layer.cornerRadius = 6
        buy.heightAnchor.constraint(equalToConstant: 32).isActive = true
        buy.onTap = { [weak self] in
            let label = String(item.title.prefix(120))
            if let link = item.link {
                self?.onButton?("url", link, label)
            } else {
                self?.onInteract?(label)
            }
        }
        body.addArrangedSubview(buy)
        card.addArrangedSubview(body)

        card.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(card)
        pinToEdges(card, of: holder)
        return holder
    }

    private func productCarousel(_ spec: ProductCarouselBlock) -> UIView {
        guard !spec.items.isEmpty else { return UIView() }
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = CGFloat(spec.gap)
        row.alignment = .top
        row.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)

        let pad = CGFloat(popup.root.padding)
        let cardWidth = min(CGFloat(popup.root.maxWidth), UIScreen.main.bounds.width - 40)
        let innerW = cardWidth - pad * 2
        let itemW = max(120, (innerW - CGFloat(spec.gap) * CGFloat(spec.perView - 1)) / CGFloat(spec.perView))
        for item in spec.items {
            let v = productView(item, style: "card", palette: spec.palette)
            v.widthAnchor.constraint(equalToConstant: itemW).isActive = true
            row.addArrangedSubview(v)
        }
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            scroll.heightAnchor.constraint(equalTo: row.heightAnchor),
        ])
        return scroll
    }

    // MARK: - Layout blocks

    private func containerView(_ spec: ContainerBlock) -> UIView {
        let holder = UIView()
        holder.backgroundColor = UIColor(hex: spec.bgColor) ?? .clear
        holder.layer.cornerRadius = CGFloat(spec.radius)
        holder.layer.masksToBounds = true
        if spec.borderWidth > 0 {
            holder.layer.borderWidth = CGFloat(spec.borderWidth)
            holder.layer.borderColor = (UIColor(hex: spec.borderColor) ?? .lightGray).cgColor
        }
        if !spec.bgImage.isEmpty {
            let bg = UIImageView()
            bg.contentMode = .scaleAspectFill
            bg.clipsToBounds = true
            bg.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(bg)
            pinToEdges(bg, of: holder)
            loadImage(spec.bgImage, into: bg)
        }

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = CGFloat(spec.gap)
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(
            top: CGFloat(spec.padTop), left: CGFloat(spec.padLeft),
            bottom: CGFloat(spec.padBottom), right: CGFloat(spec.padRight)
        )
        for child in spec.children {
            if let v = makeView(for: child) { stack.addArrangedSubview(v) }
        }
        stack.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(stack)
        pinToEdges(stack, of: holder)
        if spec.minHeight > 0 {
            holder.heightAnchor.constraint(greaterThanOrEqualToConstant: CGFloat(spec.minHeight)).isActive = true
        }
        return holder
    }

    private func columnsView(_ spec: ColumnsBlock) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = CGFloat(spec.gap)
        row.alignment = .top
        if spec.padding > 0 {
            row.isLayoutMarginsRelativeArrangement = true
            let p = CGFloat(spec.padding)
            row.layoutMargins = UIEdgeInsets(top: p, left: p, bottom: p, right: p)
        }

        var columnStacks: [UIStackView] = []
        for column in spec.columns {
            let col = UIStackView()
            col.axis = .vertical
            col.spacing = CGFloat(spec.rowGap)
            for child in column {
                if let v = makeView(for: child) { col.addArrangedSubview(v) }
            }
            columnStacks.append(col)
            row.addArrangedSubview(col)
        }
        // Weighted widths relative to the first column (2fr → 2×).
        if let first = columnStacks.first, spec.weights.count == columnStacks.count {
            let w0 = spec.weights[0]
            for (i, col) in columnStacks.enumerated() where i > 0 {
                col.widthAnchor.constraint(equalTo: first.widthAnchor, multiplier: CGFloat(spec.weights[i] / w0)).isActive = true
            }
        }

        if spec.bgColor != "transparent" || spec.borderWidth > 0 {
            let holder = UIView()
            if spec.bgColor != "transparent" {
                holder.backgroundColor = UIColor(hex: spec.bgColor)
            }
            holder.layer.cornerRadius = CGFloat(spec.radius)
            if spec.borderWidth > 0 {
                holder.layer.borderWidth = CGFloat(spec.borderWidth)
                holder.layer.borderColor = (UIColor(hex: spec.borderColor) ?? .lightGray).cgColor
            }
            row.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(row)
            pinToEdges(row, of: holder)
            return holder
        }
        return row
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

    private func alignWrap(_ view: UIView, align: String) -> UIView {
        let wrap = UIView()
        view.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: wrap.topAnchor),
            view.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
        ])
        switch align {
        case "left":
            view.leadingAnchor.constraint(equalTo: wrap.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(lessThanOrEqualTo: wrap.trailingAnchor).isActive = true
        case "right":
            view.trailingAnchor.constraint(equalTo: wrap.trailingAnchor).isActive = true
            view.leadingAnchor.constraint(greaterThanOrEqualTo: wrap.leadingAnchor).isActive = true
        default:
            view.centerXAnchor.constraint(equalTo: wrap.centerXAnchor).isActive = true
            view.leadingAnchor.constraint(greaterThanOrEqualTo: wrap.leadingAnchor).isActive = true
        }
        return wrap
    }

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

    private static func pad2(_ v: Int64) -> String {
        v < 10 ? "0\(v)" : "\(v)"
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

    private func stackAlign(_ a: String) -> UIStackView.Alignment {
        switch a {
        case "left": return .leading
        case "right": return .trailing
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

/// UIControl with a closure tap handler (reveal cards, line-style close).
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
    /// Parses `#rgb`, `#rrggbb`, `#rrggbbaa`, or `rgba(r,g,b,a)`. Returns nil
    /// for other formats (named colors / gradients are not supported natively).
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("rgba(") || s.hasPrefix("rgb(") {
            guard let open = s.firstIndex(of: "("), let close = s.firstIndex(of: ")") else { return nil }
            let parts = s[s.index(after: open)..<close].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 3,
                  let r = Double(parts[0]), let g = Double(parts[1]), let b = Double(parts[2]) else { return nil }
            let a = parts.count >= 4 ? (Double(parts[3]) ?? 1) : 1
            self.init(red: CGFloat(r / 255), green: CGFloat(g / 255), blue: CGFloat(b / 255), alpha: CGFloat(a))
            return
        }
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
