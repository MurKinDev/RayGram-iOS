import UIKit
import AppBundle
import RGCore

struct RGRayStarter: Equatable {
    let symbol: String
    let title: String
    let prompt: String

    static func choices(selection: Int?, settings: RGRayAccessSettings) -> [Self] {
        let enabled = RGRayAccessSettings.decodeToolNames(settings.enabledToolsText)
        func permits(_ name: String) -> Bool { enabled.isEmpty || enabled.contains(name) }
        guard settings.allowContextTransfer else { return [] }
        var choices: [Self] = []
        if let selection {
            guard settings.allowCurrentChat else { return [] }
            if selection > 0 {
                guard permits("tg_read_messages") else { return [] }
                choices.append(Self(symbol: "text.alignleft", title: RGAppStrings.Ray.Skills.summary, prompt: RGAppStrings.Ray.Panel.selectionPrompt))
                if (2...4).contains(selection) {
                    choices.append(Self(symbol: "rectangle.split.2x1", title: RGAppStrings.Ray.Media.analyze, prompt: RGAppStrings.Ray.Panel.comparePrompt))
                } else {
                    choices.append(Self(symbol: "arrowshape.turn.up.left", title: RGAppStrings.Ray.Skills.reply, prompt: RGAppStrings.Ray.Panel.replyPrompt))
                }
                if selection <= 4 {
                    choices.append(Self(symbol: "paperclip", title: RGAppStrings.Ray.Media.extract, prompt: RGAppStrings.Ray.Panel.extractPrompt))
                }
            } else {
                if permits("tg_history") {
                    choices.append(Self(symbol: "text.alignleft", title: RGAppStrings.Ray.Skills.summary, prompt: RGAppStrings.Ray.Panel.summaryPrompt))
                    choices.append(Self(symbol: "arrowshape.turn.up.left", title: RGAppStrings.Ray.Skills.reply, prompt: RGAppStrings.Ray.Panel.replyPrompt))
                }
                if permits("tg_search") {
                    choices.append(Self(symbol: "checklist", title: RGAppStrings.Ray.Skills.agreements, prompt: RGAppStrings.Ray.Panel.agreementsPrompt))
                }
            }
        } else if settings.allowSearchOutsideCurrentChat {
            if permits("tg_unread") {
                choices.append(Self(symbol: "tray", title: RGAppStrings.Ray.Panel.unread, prompt: RGAppStrings.Ray.Panel.unreadPrompt))
            }
            if permits("tg_history") && permits("tg_search") {
                choices.append(Self(symbol: "arrowshape.turn.up.left", title: RGAppStrings.Ray.Panel.pending, prompt: RGAppStrings.Ray.Panel.pendingPrompt))
                choices.append(Self(symbol: "calendar", title: RGAppStrings.Ray.Panel.today, prompt: RGAppStrings.Ray.Panel.todayPrompt))
            }
        }
        return choices
    }
}

/// Part of the scroll content so large type and the keyboard can never put
/// shortcuts on top of a permission request or a conversation.
@MainActor
final class RGRayWelcomeView: UIView {
    private let mark = UIImageView()
    private let heading = RGRayPanelTypography.label(.title2, weight: .semibold, color: .label)
    private let rows = UIStackView()
    private let body = UIStackView()
    private var choices: [RGRayStarter] = []
    private var top: NSLayoutConstraint!
    var onChoose: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "ray.start"
        mark.image = (UIImage(bundleImageName: "Item List/Icons/Raygram") ?? UIImage(systemName: "paperplane.fill"))?.withRenderingMode(.alwaysTemplate)
        mark.contentMode = .scaleAspectFit
        mark.isAccessibilityElement = false
        heading.textAlignment = .center
        heading.accessibilityTraits = .header
        rows.axis = .vertical
        rows.spacing = 2
        body.axis = .vertical
        body.spacing = 12
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)
        body.addArrangedSubview(mark)
        body.addArrangedSubview(heading)
        body.setCustomSpacing(22, after: heading)
        body.addArrangedSubview(rows)
        top = body.topAnchor.constraint(equalTo: topAnchor)
        let width = body.widthAnchor.constraint(equalTo: widthAnchor)
        width.priority = .defaultHigh
        let bottom = body.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottom.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            top, bottom, width,
            body.widthAnchor.constraint(lessThanOrEqualToConstant: 342),
            body.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            body.centerXAnchor.constraint(equalTo: centerXAnchor),
            mark.heightAnchor.constraint(equalToConstant: 52)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func fit(viewport: CGFloat) {
        guard !isHidden, body.bounds.height > 0 else { return }
        let inset = max(0, floor((viewport - body.bounds.height) * 0.41) - 16)
        if abs(top.constant - inset) > 0.5 { top.constant = inset }
    }

    func setComposing(_ composing: Bool) {
        let show = !composing && !choices.isEmpty
        if show && rows.superview == nil {
            body.addArrangedSubview(rows)
        } else if !show && rows.superview != nil {
            rows.removeFromSuperview()
        }
    }

    func update(choices: [RGRayStarter], selected: Bool, primary: UIColor, secondary: UIColor, accent: UIColor) {
        mark.tintColor = accent
        heading.textColor = primary
        heading.text = selected ? RGAppStrings.Ray.Panel.selection : RGAppStrings.Ray.Entry.welcome
        if self.choices != choices {
            self.choices = choices
            for view in rows.arrangedSubviews { view.removeFromSuperview() }
            for choice in choices {
                let row = StarterRow(choice)
                row.addAction(UIAction { [weak self] _ in self?.onChoose?(choice.prompt) }, for: .touchUpInside)
                rows.addArrangedSubview(row)
            }
        }
        for case let row as StarterRow in rows.arrangedSubviews {
            row.title.textColor = primary
            row.icon.tintColor = accent
            row.arrow.tintColor = secondary
        }
    }

    private final class StarterRow: UIControl {
        let icon = UIImageView()
        let title = RGRayPanelTypography.label(.body, color: .label)
        let arrow = UIImageView(image: UIImage(systemName: "arrow.up.left", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote))?.imageFlippedForRightToLeftLayoutDirection())

        init(_ choice: RGRayStarter) {
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityLabel = choice.title
            accessibilityHint = choice.prompt
            accessibilityTraits = .button
            icon.image = UIImage(systemName: choice.symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .body))
            title.text = choice.title
            icon.contentMode = .scaleAspectFit
            arrow.contentMode = .scaleAspectFit
            let line = UIStackView(arrangedSubviews: [icon, title, arrow])
            line.alignment = .center
            line.spacing = 14
            line.isUserInteractionEnabled = false
            line.translatesAutoresizingMaskIntoConstraints = false
            addSubview(line)
            NSLayoutConstraint.activate([
                heightAnchor.constraint(greaterThanOrEqualToConstant: 50),
                line.topAnchor.constraint(equalTo: topAnchor, constant: 10),
                line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
                line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
                line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                icon.widthAnchor.constraint(equalToConstant: 24),
                arrow.widthAnchor.constraint(equalToConstant: 16)
            ])
        }

        override var isHighlighted: Bool {
            didSet { alpha = isHighlighted ? 0.52 : 1 }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }
}
