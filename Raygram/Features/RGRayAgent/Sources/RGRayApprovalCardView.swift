import UIKit
import TelegramPresentationData
import Display
import RGCore
import RayContracts

/// Full confirmation card of one model mutation. It renders every verifiable field of the preview
/// (account, recipient, chat, topic, reply, full text, consequences, source), supports editing that
/// always requires a fresh preview/confirmation, locks repeated taps synchronously and shows
/// expiry/awaiting states. It never executes a Telegram action itself: all decisions go through
/// `RGRayChatConversation` to `RayApprovalResponding`.
@MainActor
final class RGRayApprovalCardView: UIView, UITextViewDelegate {
    let cardID: RayApprovalID

    var onApprove: (() -> Void)?
    var onDeny: (() -> Void)?
    var onSubmitEdit: ((String) -> Void)?
    var onCancelEdit: (() -> Void)?

    private let stack = UIStackView()
    private let titleLabel = RGRayPanelTypography.label(.headline, weight: .semibold, color: .label)
    private let subjectLabel = RGRayPanelTypography.label(.subheadline, weight: .medium, color: .label)
    private let accountLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let recipientLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let chatLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let threadLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let replyLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let targetLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let textTitleLabel = RGRayPanelTypography.label(.footnote, weight: .semibold, color: .secondaryLabel)
    private let textDisplayLabel = RGRayPanelTypography.label(.body, color: .label)
    private let editTextView = UITextView()
    private let consequencesLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let sourceLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let repeatLabel = RGRayPanelTypography.label(.footnote, weight: .medium, color: .systemOrange)
    private let editedNoteLabel = RGRayPanelTypography.label(.footnote, weight: .medium, color: .systemOrange)
    private let statusLabel = RGRayPanelTypography.label(.footnote, weight: .medium, color: .secondaryLabel)
    private let mainButtonsRow = UIStackView()
    private let editButtonsRow = UIStackView()
    private let approveButton: RGRayGlassButton
    private let denyButton: RGRayGlassButton
    private let editButton: RGRayGlassButton
    private let saveEditButton: RGRayGlassButton
    private let cancelEditButton: RGRayGlassButton

    private var currentState: RGRayApprovalCardState
    private var currentTheme: PresentationTheme?
    private var isComposingEdit = false
    private var pendingEditVersion: Int?
    private var showEditedNote = false

    init(cardID: RayApprovalID, state: RGRayApprovalCardState) {
        self.cardID = cardID
        self.currentState = state
        self.approveButton = RGRayGlassButton(
            title: RGAppStrings.Ray.Approval.approve,
            accessibilityLabel: RGAppStrings.Ray.Approval.approve,
            identifier: "ray.approval.approve",
            target: nil,
            action: nil
        )
        self.denyButton = RGRayGlassButton(
            title: RGAppStrings.Ray.Approval.deny,
            accessibilityLabel: RGAppStrings.Ray.Approval.deny,
            identifier: "ray.approval.deny",
            target: nil,
            action: nil
        )
        self.editButton = RGRayGlassButton(
            title: RGAppStrings.Ray.Approval.edit,
            accessibilityLabel: RGAppStrings.Ray.Approval.edit,
            identifier: "ray.approval.edit",
            target: nil,
            action: nil
        )
        self.saveEditButton = RGRayGlassButton(
            title: RGAppStrings.Ray.Approval.saveEdit,
            accessibilityLabel: RGAppStrings.Ray.Approval.saveEdit,
            identifier: "ray.approval.saveEdit",
            target: nil,
            action: nil
        )
        self.cancelEditButton = RGRayGlassButton(
            title: RGAppStrings.Ray.Approval.cancelEdit,
            accessibilityLabel: RGAppStrings.Ray.Approval.cancelEdit,
            identifier: "ray.approval.cancelEdit",
            target: nil,
            action: nil
        )
        super.init(frame: .zero)
        self.setup()
        self.update(state: state, theme: nil, isDark: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        self.layer.cornerRadius = 16.0
        self.layer.cornerCurve = .continuous
        self.layer.borderWidth = 1.0
        self.stack.axis = .vertical
        self.stack.spacing = 8.0
        self.stack.translatesAutoresizingMaskIntoConstraints = false
        self.addSubview(self.stack)
        NSLayoutConstraint.activate([
            self.stack.topAnchor.constraint(equalTo: self.topAnchor, constant: 14.0),
            self.stack.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: 14.0),
            self.stack.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -14.0),
            self.stack.bottomAnchor.constraint(equalTo: self.bottomAnchor, constant: -14.0)
        ])

        self.titleLabel.text = RGAppStrings.Ray.Approval.title
        self.titleLabel.accessibilityTraits = .header
        self.subtitleStyle(self.subjectLabel)
        self.stack.addArrangedSubview(self.titleLabel)
        self.stack.addArrangedSubview(self.subjectLabel)
        for label in [self.accountLabel, self.recipientLabel, self.chatLabel, self.threadLabel, self.replyLabel, self.targetLabel] {
            self.stack.addArrangedSubview(label)
        }
        self.stack.addArrangedSubview(self.textTitleLabel)
        self.stack.addArrangedSubview(self.textDisplayLabel)
        self.stack.addArrangedSubview(self.editTextView)

        self.editTextView.font = RGRayPanelTypography.font(.body)
        self.editTextView.adjustsFontForContentSizeCategory = true
        self.editTextView.isScrollEnabled = true
        self.editTextView.layer.cornerRadius = 10.0
        self.editTextView.layer.cornerCurve = .continuous
        self.editTextView.textContainerInset = UIEdgeInsets(top: 8.0, left: 8.0, bottom: 8.0, right: 8.0)
        self.editTextView.delegate = self
        self.editTextView.accessibilityLabel = RGAppStrings.Ray.Approval.text
        self.editTextView.accessibilityIdentifier = "ray.approval.textField"
        self.editTextView.heightAnchor.constraint(equalToConstant: 104.0).isActive = true
        self.editTextView.isHidden = true

        for label in [self.consequencesLabel, self.sourceLabel, self.repeatLabel, self.editedNoteLabel, self.statusLabel] {
            self.stack.addArrangedSubview(label)
        }

        self.mainButtonsRow.axis = .horizontal
        self.mainButtonsRow.spacing = 8.0
        self.mainButtonsRow.distribution = .fillEqually
        self.mainButtonsRow.addArrangedSubview(self.approveButton)
        self.mainButtonsRow.addArrangedSubview(self.denyButton)
        self.mainButtonsRow.addArrangedSubview(self.editButton)
        self.stack.addArrangedSubview(self.mainButtonsRow)

        self.editButtonsRow.axis = .horizontal
        self.editButtonsRow.spacing = 8.0
        self.editButtonsRow.distribution = .fillEqually
        self.editButtonsRow.addArrangedSubview(self.saveEditButton)
        self.editButtonsRow.addArrangedSubview(self.cancelEditButton)
        self.stack.addArrangedSubview(self.editButtonsRow)

        self.approveButton.button.addTarget(self, action: #selector(self.approveTapped), for: .touchUpInside)
        self.denyButton.button.addTarget(self, action: #selector(self.denyTapped), for: .touchUpInside)
        self.editButton.button.addTarget(self, action: #selector(self.editTapped), for: .touchUpInside)
        self.saveEditButton.button.addTarget(self, action: #selector(self.saveEditTapped), for: .touchUpInside)
        self.cancelEditButton.button.addTarget(self, action: #selector(self.cancelEditTapped), for: .touchUpInside)

        self.subtitleStyle(self.textTitleLabel)
        self.textTitleLabel.text = RGAppStrings.Ray.Approval.text
        for button in [self.approveButton, self.denyButton, self.editButton, self.saveEditButton, self.cancelEditButton] {
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44.0).isActive = true
        }
        self.stack.setCustomSpacing(14.0, after: self.mainButtonsRow)
        self.stack.setCustomSpacing(14.0, after: self.editButtonsRow)
    }

    private func subtitleStyle(_ label: UILabel) {
        label.accessibilityTraits = .header
    }

    func update(state: RGRayApprovalCardState, theme: PresentationTheme?, isDark: Bool) {
        let previousVersion = self.currentState.card.version
        self.currentState = state
        if state.card.version != previousVersion {
            // A fresh preview for another version always invalidates local text editing.
            self.isComposingEdit = false
        }
        if let theme {
            self.currentTheme = theme
        }
        let activeTheme = self.currentTheme
        let card = state.card
        let preview = card.preview

        let background = activeTheme?.list.itemBlocksBackgroundColor.withAlphaComponent(0.55) ?? UIColor.secondarySystemBackground.withAlphaComponent(0.55)
        self.backgroundColor = background
        self.layer.borderColor = (activeTheme?.list.itemBlocksSeparatorColor ?? UIColor.separator).cgColor
        let primary = activeTheme?.list.itemPrimaryTextColor ?? .label
        let secondary = activeTheme?.list.itemSecondaryTextColor ?? .secondaryLabel
        let accent = activeTheme?.list.itemAccentColor ?? .systemBlue
        let destructive = activeTheme?.list.itemDestructiveColor ?? .systemRed
        let fallback = activeTheme?.list.itemBlocksBackgroundColor ?? .secondarySystemBackground

        for label in [self.titleLabel, self.subjectLabel, self.textDisplayLabel] {
            label.textColor = primary
        }
        for label in [self.accountLabel, self.recipientLabel, self.chatLabel, self.threadLabel, self.replyLabel, self.targetLabel, self.textTitleLabel, self.consequencesLabel, self.sourceLabel, self.statusLabel] {
            label.textColor = secondary
        }
        self.repeatLabel.text = RGAppStrings.Ray.Approval.repeatWarning
        self.repeatLabel.textColor = .systemOrange
        self.editedNoteLabel.text = RGAppStrings.Ray.Approval.editedNote
        self.editedNoteLabel.textColor = .systemOrange
        self.editTextView.backgroundColor = activeTheme?.list.itemBlocksBackgroundColor.withAlphaComponent(0.7) ?? .secondarySystemBackground
        self.editTextView.textColor = primary
        self.editTextView.tintColor = accent
        self.editTextView.layer.borderColor = (activeTheme?.list.itemBlocksSeparatorColor ?? .separator).cgColor
        self.editTextView.layer.borderWidth = 0.5

        self.approveButton.isDark = isDark
        self.denyButton.isDark = isDark
        self.editButton.isDark = isDark
        self.saveEditButton.isDark = isDark
        self.cancelEditButton.isDark = isDark
        for button in [self.approveButton, self.denyButton, self.editButton, self.saveEditButton, self.cancelEditButton] {
            button.fallbackColor = fallback
        }
        self.approveButton.setTitleColor(accent)
        self.denyButton.setTitleColor(destructive)
        self.editButton.setTitleColor(accent)
        self.saveEditButton.setTitleColor(accent)
        self.cancelEditButton.setTitleColor(secondary)

        // A fresh preview after our edit: leave the editor, show the fresh fields and nullify the
        // old text's confirmation explicitly.
        if let pending = self.pendingEditVersion, card.version > pending {
            self.pendingEditVersion = nil
            self.isComposingEdit = false
            self.showEditedNote = true
            self.editTextView.text = preview?.fullText ?? ""
        }
        if state.isExpired || state.card.deadline <= Date() || state.resolvedOutcome != nil {
            self.isComposingEdit = false
            self.pendingEditVersion = nil
        }
        // A failed edit request leaves the card actionable on the same version.
        if let pending = self.pendingEditVersion, card.version == pending, !state.isEditing, !state.isAwaitingPreview, state.resolvedOutcome == nil, !state.isExpired {
            self.pendingEditVersion = nil
        }
        if state.isAwaitingPreview || state.isEditing {
            self.isComposingEdit = false
        }

        self.subjectLabel.text = RGAppStrings.Ray.Approval.subject(value: card.subject)
        let account = preview?.accountID ?? card.binding.accountID.rawValue
        self.accountLabel.text = RGAppStrings.Ray.Approval.account(value: account)
        let targetBinding = preview?.targetBinding ?? card.binding.targetBinding
        self.setOptional(label: self.targetLabel, text: targetBinding.isEmpty ? nil : RGAppStrings.Ray.Approval.target(value: targetBinding))

        if let preview {
            let recipient = [preview.recipientName, preview.recipientDescription]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " — ")
            self.setOptional(label: self.recipientLabel, text: recipient.isEmpty ? nil : RGAppStrings.Ray.Approval.recipient(value: recipient))
            self.setOptional(label: self.chatLabel, text: preview.chatTitle.flatMap { $0.isEmpty ? nil : RGAppStrings.Ray.Approval.chat(value: $0) })
            self.setOptional(label: self.threadLabel, text: preview.threadTitle.flatMap { $0.isEmpty ? nil : RGAppStrings.Ray.Approval.thread(value: $0) })
            self.setOptional(label: self.replyLabel, text: preview.replyToDescription.flatMap { $0.isEmpty ? nil : RGAppStrings.Ray.Approval.reply(value: $0) })
            self.setOptional(label: self.consequencesLabel, text: preview.consequences.isEmpty ? nil : RGAppStrings.Ray.Approval.consequences(value: preview.consequences))
            self.setOptional(label: self.sourceLabel, text: preview.sourceDescription.flatMap { $0.isEmpty ? nil : RGAppStrings.Ray.Approval.source(value: $0) })
            let fullText = preview.fullText
            let hasText = fullText != nil
            self.textTitleLabel.isHidden = !hasText
            self.textDisplayLabel.isHidden = !hasText || self.isComposingEdit
            self.textDisplayLabel.text = fullText
            self.textDisplayLabel.accessibilityLabel = fullText
            self.editTextView.isHidden = !self.isComposingEdit
            if !self.isComposingEdit && self.pendingEditVersion == nil && !state.isEditing && !state.isAwaitingPreview {
                self.editTextView.text = fullText ?? ""
            }
            self.repeatLabel.isHidden = !preview.isRepeatWarning
            self.repeatLabel.textColor = .systemOrange
        } else {
            for label in [self.recipientLabel, self.chatLabel, self.threadLabel, self.replyLabel, self.sourceLabel] {
                label.isHidden = true
            }
            self.textTitleLabel.isHidden = true
            self.textDisplayLabel.isHidden = true
            self.editTextView.isHidden = true
            self.consequencesLabel.text = RGAppStrings.Ray.Approval.noPreview
            self.consequencesLabel.isHidden = false
            self.repeatLabel.isHidden = true
        }
        self.editedNoteLabel.isHidden = !self.showEditedNote

        let now = Date()
        let locallyExpired = state.isExpired || card.deadline <= now
        let awaiting = state.isAwaitingPreview || state.isEditing
        let locked = state.inFlightDecision != nil
        if locallyExpired {
            self.statusLabel.text = RGAppStrings.Ray.Approval.expired
            self.statusLabel.isHidden = false
        } else if awaiting {
            self.statusLabel.text = RGAppStrings.Ray.Approval.awaitingPreview
            self.statusLabel.isHidden = false
        } else if locked {
            self.statusLabel.text = RGAppStrings.Ray.Approval.locked
            self.statusLabel.isHidden = false
        } else {
            self.statusLabel.isHidden = true
        }

        let editingVisible = self.isComposingEdit && !locallyExpired && !awaiting && !locked
        self.editButtonsRow.isHidden = !editingVisible
        self.mainButtonsRow.isHidden = editingVisible || locallyExpired || awaiting
        self.textDisplayLabel.isHidden = (preview?.fullText == nil) || editingVisible
        self.editTextView.isHidden = !editingVisible
        self.textTitleLabel.isHidden = (preview?.fullText == nil)

        let rejectLocked = locked || awaiting || locallyExpired || state.resolvedOutcome != nil || self.isComposingEdit
        self.approveButton.setEnabled(!rejectLocked && preview != nil && state.isActionable)
        self.denyButton.setEnabled(!rejectLocked && state.isActionable)
        self.editButton.setEnabled(!rejectLocked && state.canEdit && preview?.fullText != nil)
        let trimmed = self.editTextView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.saveEditButton.setEnabled(editingVisible && !trimmed.isEmpty)
        self.cancelEditButton.setEnabled(editingVisible)
        self.accessibilityIdentifier = "ray.approval.card.\(card.id.rawValue)"
        self.setNeedsLayout()
    }

    private func setOptional(label: UILabel, text: String?) {
        label.text = text
        label.isHidden = text == nil
    }

    // MARK: Actions

    @objc private func approveTapped() {
        // Lock the visual controls immediately; the conversation also locks the state synchronously
        // before its first await, so a second tap cannot send a second decision.
        self.approveButton.setEnabled(false)
        self.denyButton.setEnabled(false)
        self.editButton.setEnabled(false)
        self.statusLabel.text = RGAppStrings.Ray.Approval.locked
        self.statusLabel.isHidden = false
        self.onApprove?()
    }

    @objc private func denyTapped() {
        self.approveButton.setEnabled(false)
        self.denyButton.setEnabled(false)
        self.editButton.setEnabled(false)
        self.statusLabel.text = RGAppStrings.Ray.Approval.locked
        self.statusLabel.isHidden = false
        self.onDeny?()
    }

    @objc private func editTapped() {
        guard self.currentState.card.preview?.fullText != nil else { return }
        self.isComposingEdit = true
        self.showEditedNote = false
        self.editTextView.text = self.currentState.card.preview?.fullText ?? ""
        self.update(state: self.currentState, theme: self.currentTheme, isDark: self.approveButton.isDark)
        self.editTextView.becomeFirstResponder()
    }

    @objc private func saveEditTapped() {
        let text = self.editTextView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        self.pendingEditVersion = self.currentState.card.version
        self.isComposingEdit = false
        self.showEditedNote = false
        self.editTextView.resignFirstResponder()
        self.onSubmitEdit?(text)
        self.update(state: self.currentState, theme: self.currentTheme, isDark: self.approveButton.isDark)
    }

    @objc private func cancelEditTapped() {
        self.isComposingEdit = false
        self.showEditedNote = false
        self.editTextView.resignFirstResponder()
        self.update(state: self.currentState, theme: self.currentTheme, isDark: self.approveButton.isDark)
        self.onCancelEdit?()
    }

    func textViewDidChange(_ textView: UITextView) {
        let trimmed = textView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let editingVisible = self.isComposingEdit && !(self.currentState.isExpired || self.currentState.card.deadline <= now)
        self.saveEditButton.setEnabled(editingVisible && !trimmed.isEmpty)
    }
}
