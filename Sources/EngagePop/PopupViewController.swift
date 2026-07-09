#if canImport(UIKit)
import UIKit

/// Renders a parsed ``Popup`` as a native overlay. Supports the common block
/// subset (heading, text, image, button, email capture, divider, spacer);
/// unsupported blocks are skipped. Presented modally over the app's top view
/// controller by ``InAppCoordinator``.
final class PopupViewController: UIViewController {
    private let popup: Popup
    private let attributes: [String: String]

    /// Fired when the card is on screen (impression).
    var onImpression: (() -> Void)?
    /// Fired when a button is tapped; returns the action + optional url.
    var onButton: ((_ action: String, _ url: String?) -> Void)?
    /// Fired when the popup is dismissed by the user (X / backdrop).
    var onClose: (() -> Void)?
    /// Fired on email-capture submit; return value is ignored (fire-and-forget).
    var onSubmit: ((_ email: String) -> Void)?

    private let card = UIView()
    private var emailField: UITextField?
    private var didReportImpression = false

    init(popup: Popup, attributes: [String: String]) {
        self.popup = popup
        self.attributes = attributes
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

    // MARK: - Layout

    private func buildOverlay() {
        let s = popup.settings
        if s.overlayEnabled {
            view.backgroundColor = UIColor(hex: s.overlayColor)?.withAlphaComponent(CGFloat(s.overlayOpacity) / 100)
                ?? UIColor.black.withAlphaComponent(0.5)
        } else {
            view.backgroundColor = .clear
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(backdropTapped))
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

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        let pad = CGFloat(popup.root.padding)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: pad),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -pad),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: pad),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -pad),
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
            return label(merge(text), size: fontSize, color: color, align: align, weight: weight)
        case let .text(text, fontSize, color, align):
            return label(merge(text), size: fontSize, color: color, align: align, weight: 400)
        case let .image(src, maxWidth, radius):
            return imageView(src, maxWidth: maxWidth, radius: radius)
        case let .button(text, action, url, bgColor, textColor, radius, fullWidth):
            return button(merge(text), action: action, url: url, bg: bgColor, fg: textColor, radius: radius, fullWidth: fullWidth)
        case let .emailCapture(placeholder, buttonText, buttonColor, buttonTextColor, _):
            return emailCapture(placeholder: placeholder, buttonText: buttonText, buttonColor: buttonColor, buttonTextColor: buttonTextColor)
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

    private func merge(_ text: String) -> String {
        MergeTags.resolve(text, attributes: attributes)
    }

    private func label(_ text: String, size: Double, color: String, align: String, weight: Double) -> UILabel {
        let l = UILabel()
        l.text = text
        l.numberOfLines = 0
        l.font = .systemFont(ofSize: CGFloat(size), weight: uiWeight(weight))
        l.textColor = UIColor(hex: color) ?? .label
        l.textAlignment = textAlign(align)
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
        let b = UIButton(type: .system)
        b.setTitle(text, for: .normal)
        b.setTitleColor(UIColor(hex: fg) ?? .white, for: .normal)
        b.backgroundColor = UIColor(hex: bg) ?? .black
        b.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        b.layer.cornerRadius = CGFloat(radius)
        b.heightAnchor.constraint(equalToConstant: 48).isActive = true
        b.epAction = action
        b.epURL = url
        b.addTarget(self, action: #selector(buttonTapped(_:)), for: .touchUpInside)
        return b
    }

    private func emailCapture(placeholder: String, buttonText: String, buttonColor: String, buttonTextColor: String) -> UIView {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 8

        let field = UITextField()
        field.placeholder = placeholder
        field.borderStyle = .roundedRect
        field.keyboardType = .emailAddress
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.heightAnchor.constraint(equalToConstant: 44).isActive = true
        emailField = field

        let submit = UIButton(type: .system)
        submit.setTitle(buttonText, for: .normal)
        submit.setTitleColor(UIColor(hex: buttonTextColor) ?? .white, for: .normal)
        submit.backgroundColor = UIColor(hex: buttonColor) ?? .black
        submit.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        submit.layer.cornerRadius = 10
        submit.heightAnchor.constraint(equalToConstant: 48).isActive = true
        submit.addTarget(self, action: #selector(submitTapped), for: .touchUpInside)

        container.addArrangedSubview(field)
        container.addArrangedSubview(submit)
        return container
    }

    // MARK: - Actions

    @objc private func backdropTapped() {
        onClose?()
        dismiss(animated: true)
    }

    @objc private func closeTapped() {
        onClose?()
        dismiss(animated: true)
    }

    @objc private func buttonTapped(_ sender: UIButton) {
        onButton?(sender.epAction ?? "close", sender.epURL)
        // "close" and "url" actions dismiss the popup; step navigation is future work.
        if sender.epAction == "close" || sender.epAction == "url" || sender.epAction == "none" {
            dismiss(animated: true)
        }
    }

    @objc private func submitTapped() {
        let email = (emailField?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard email.contains("@") else { return }
        onSubmit?(email)
        dismiss(animated: true)
    }

    // MARK: - Helpers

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

// Associates a Button's action/url with the UIButton without subclassing.
private var epActionKey: UInt8 = 0
private var epURLKey: UInt8 = 0
private extension UIButton {
    var epAction: String? {
        get { objc_getAssociatedObject(self, &epActionKey) as? String }
        set { objc_setAssociatedObject(self, &epActionKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
    var epURL: String? {
        get { objc_getAssociatedObject(self, &epURLKey) as? String }
        set { objc_setAssociatedObject(self, &epURLKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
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
