import UIKit
import ComponentFlow
import GlassBackgroundComponent
import RayContracts
import RGCore

@MainActor
enum RGRayPanelTypography {
    static func font(_ style: UIFont.TextStyle, weight: UIFont.Weight = .regular) -> UIFont {
        let standard = UITraitCollection(preferredContentSizeCategory: .large)
        let base = UIFont.systemFont(ofSize: UIFont.preferredFont(forTextStyle: style, compatibleWith: standard).pointSize, weight: weight)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base)
    }

    static func label(_ style: UIFont.TextStyle, weight: UIFont.Weight = .regular, color: UIColor, lines: Int = 0) -> UILabel {
        let label = UILabel()
        label.font = self.font(style, weight: weight)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = lines
        label.lineBreakMode = .byWordWrapping
        return label
    }
}

/// A button backed by the project's Liquid Glass view with a solid fallback when Reduce
/// Transparency is enabled (GlassBackgroundView selects native iOS 26/27 glass or legacy glass).
@MainActor
final class RGRayGlassButton: UIView {
    let button = UIButton(type: .system)
    private let glass = GlassBackgroundView()
    private let glassTint: GlassBackgroundView.TintColor = .init(kind: .panel)

    enum Style {
        case glass
        case symbol
        case action(UIColor)
    }

    var style: Style = .glass {
        didSet { self.setNeedsLayout() }
    }
    private let disc = UIView()
    var isDark: Bool = false {
        didSet { self.setNeedsLayout() }
    }
    var fallbackColor: UIColor? {
        didSet { self.setNeedsLayout() }
    }

    init(title: String? = nil, image: UIImage? = nil, accessibilityLabel: String, identifier: String? = nil, target: Any? = nil, action: Selector? = nil) {
        super.init(frame: .zero)
        self.glass.isUserInteractionEnabled = false
        self.addSubview(self.glass)
        self.disc.isUserInteractionEnabled = false
        self.addSubview(self.disc)
        self.button.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(self.button)
        self.button.accessibilityLabel = accessibilityLabel
        self.button.accessibilityIdentifier = identifier
        if let title {
            self.button.setTitle(title, for: .normal)
            self.button.titleLabel?.font = RGRayPanelTypography.font(.subheadline, weight: .semibold)
            self.button.titleLabel?.adjustsFontForContentSizeCategory = true
            self.button.titleLabel?.numberOfLines = 0
            self.button.titleLabel?.textAlignment = .center
        }
        if let image {
            self.button.setImage(image, for: .normal)
        }
        if let target, let action {
            self.button.addTarget(target, action: action, for: .touchUpInside)
        }
        NSLayoutConstraint.activate([
            self.button.leadingAnchor.constraint(equalTo: self.leadingAnchor),
            self.button.trailingAnchor.constraint(equalTo: self.trailingAnchor),
            self.button.topAnchor.constraint(equalTo: self.topAnchor),
            self.button.bottomAnchor.constraint(equalTo: self.bottomAnchor)
        ])
        self.layer.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTitleColor(_ color: UIColor) {
        self.button.setTitleColor(color, for: .normal)
        self.button.setTitleColor(color.withAlphaComponent(0.45), for: .disabled)
    }

    func setEnabled(_ enabled: Bool) {
        if self.button.isEnabled != enabled {
            self.button.isEnabled = enabled
            self.setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        let radius = min(bounds.width, bounds.height) * 0.5
        self.layer.cornerRadius = radius
        self.backgroundColor = .clear
        self.disc.isHidden = true
        self.glass.isHidden = true
        switch self.style {
        case .symbol:
            return
        case let .action(color):
            let diameter = min(36, radius * 2)
            self.disc.isHidden = false
            self.disc.frame = CGRect(x: bounds.midX - diameter / 2, y: bounds.midY - diameter / 2, width: diameter, height: diameter)
            self.disc.layer.cornerRadius = diameter / 2
            self.disc.backgroundColor = color.withAlphaComponent(self.button.isEnabled ? 1 : 0.25)
            self.button.tintColor = .white
            return
        case .glass:
            break
        }
        self.backgroundColor = reduceTransparency ? (self.fallbackColor ?? .secondarySystemBackground) : .clear
        self.glass.isHidden = reduceTransparency
        self.glass.frame = self.bounds
        if !reduceTransparency && radius > 0 {
            self.glass.update(
                size: self.bounds.size,
                cornerRadius: radius,
                isDark: self.isDark,
                tintColor: self.glassTint,
                isInteractive: self.button.isEnabled,
                isVisible: !self.isHidden,
                transition: .immediate
            )
        }
    }
}

/// UIButton with a closure action; avoids UIAction's sendability annotation on older SDKs.
@MainActor final class RGRayClosureButton: UIButton {
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addTarget(self, action: #selector(self.rgTapped), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func rgTapped() {
        self.onTap?()
    }
}

/// Renders model answer text. Only links confirmed by a successful same-account tool result are
/// tappable; the state already converted every other `[[tg:...]]` marker to plain text. Taps are
/// resolved without the deprecated UITextView link delegate, so the same code works on iOS 15+.
@MainActor
final class RGRayAnswerTextView: UITextView {
    var onLinkTap: ((RGRayLinkTarget) -> Void)?
    private var linkRanges: [(range: NSRange, target: RGRayLinkTarget)] = []

    init() {
        super.init(frame: .zero, textContainer: nil)
        self.isEditable = false
        self.isSelectable = true
        self.isScrollEnabled = false
        self.backgroundColor = .clear
        self.textContainerInset = .zero
        self.textContainer.lineFragmentPadding = 0.0
        self.dataDetectorTypes = []
        self.adjustsFontForContentSizeCategory = true
        self.isAccessibilityElement = true
        let tap = UITapGestureRecognizer(target: self, action: #selector(self.handleTap(_:)))
        tap.cancelsTouchesInView = false
        self.addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var previousTokens: [RGRayRenderedToken]?
    private var previousFont: UIFont?
    private var previousColor: UIColor?
    private var previousTint: UIColor?
    private var previousFormat = true

    func apply(tokens: [RGRayRenderedToken], font: UIFont, textColor: UIColor, linkColor: UIColor, format: Bool = true) {
        guard previousTokens != tokens || previousFont != font || previousColor != textColor || previousTint != linkColor || previousFormat != format else { return }
        previousTokens = tokens
        previousFont = font
        previousColor = textColor
        previousTint = linkColor
        previousFormat = format
        let result = NSMutableAttributedString()
        var ranges: [(range: NSRange, target: RGRayLinkTarget)] = []
        var layout = RGRayAnswerLayout()
        let heading = RGRayPanelTypography.font(.title3, weight: .semibold)
        let strong = RGRayPanelTypography.font(.body, weight: .semibold)
        let code = UIFont.monospacedSystemFont(ofSize: font.pointSize * 0.9, weight: .regular)
        let citation = RGRayPanelTypography.font(.subheadline, weight: .semibold)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 3
        for token in tokens {
            switch token {
            case let .text(text):
                let runs: [RGRayAnswerLayout.Run] = format ? layout.runs(text) : [.init(text: text, style: .body)]
                for run in runs {
                    var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: textColor]
                    switch run.style {
                    case .body: attributes[.font] = font
                    case .strong: attributes[.font] = strong
                    case .heading: attributes[.font] = heading
                    case .code:
                        attributes[.font] = code
                        attributes[.backgroundColor] = textColor.withAlphaComponent(0.06)
                    }
                    result.append(NSAttributedString(string: run.text, attributes: attributes))
                }
            case let .link(ref, raw):
                layout.passedLink()
                let start = result.length
                let length = (raw as NSString).length
                result.append(NSAttributedString(string: raw, attributes: [
                    .font: citation,
                    .foregroundColor: linkColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ]))
                ranges.append((NSRange(location: start, length: length), .telegram(ref)))
            case let .archive(ref, raw):
                layout.passedLink()
                let start = result.length
                let length = (raw as NSString).length
                result.append(NSAttributedString(string: raw, attributes: [
                    .font: citation,
                    .foregroundColor: linkColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ]))
                ranges.append((NSRange(location: start, length: length), .archive(ref)))
            }
        }
        result.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: result.length))
        self.linkRanges = ranges
        self.attributedText = result
        self.accessibilityLabel = result.string
        self.accessibilityCustomActions = ranges.map { entry in
            let number = (result.string as NSString).substring(with: entry.range).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            let name = RGAppStrings.Ray.Panel.reference(number: number)
            return UIAccessibilityCustomAction(name: name) { [weak self] _ in
                guard let self, let onLinkTap = self.onLinkTap else { return false }
                onLinkTap(entry.target)
                return true
            }
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard !self.linkRanges.isEmpty else { return }
        let point = gesture.location(in: self)
        // A tap on whitespace must not open the closest citation.
        guard let range = self.characterRange(at: point) else { return }
        let index = self.offset(from: self.beginningOfDocument, to: range.start)
        for entry in self.linkRanges {
            if NSLocationInRange(index, entry.range), self.firstRect(for: range).insetBy(dx: -3, dy: -5).contains(point) {
                self.onLinkTap?(entry.target)
                return
            }
        }
    }
}
