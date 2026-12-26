import Foundation
import UIKit
import AccountContext
import Display
import TelegramPresentationData
import TelegramCore
import Postbox
import ComponentFlow
import GlassBackgroundComponent
import RGCore
import RGHooks
import RGSettingsMenu
import RayContracts
import RayProviders
import RaySkills

/// Each presentation owns its views. Only the conversation crosses the overlay / navigation boundary.
@MainActor
public final class RGRayPanelController: ViewController, UITextViewDelegate {
    private let context: AccountContext
    private var initialScope: RGRayPanelScope
    private var conversation: RGRayChatConversation
    private let compact: Bool
    private weak var hostNavigation: NavigationController?
    private weak var quickHost: RGChatHeaderHost?
    private var quickStartFrame: CGRect?
    private var quickVisible = false
    private var quickClosing = false
    private var quickLayoutScheduled = false
    private var quickLayoutTransition: ContainedViewLayoutTransition?
    private var quickHasWallpaper = false
    private let composerGlass = GlassBackgroundView()
    private let speech = RGRaySpeech()
    private weak var mediaPrompt: UIAlertController?
    private let contextRow = UIStackView()
    private var presentedOutsideNavigation = false
    private var restoring = false
    private var showDetails = false
    private let memoryNote = UILabel()
    private let receiptButton = UIButton(type: .system)
    private let skillButton = RGRayGlassButton(title: RGAppStrings.Ray.Skills.suggest,
        accessibilityLabel: RGAppStrings.Ray.Skills.suggest, identifier: "ray.skills.suggest")
    private let receiptDetails = UILabel()
    private var receiptExpanded = false
    private let transcriptStack = UIStackView()
    private var transcriptCount = -1
    private var navigationInset: NSLayoutConstraint?
    private var shortHeight: NSLayoutConstraint!
    private var quickTop: NSLayoutConstraint?
    private var titleBottom: CGFloat = 44
    private var quickStatusHeight: CGFloat = 0
    private var quickInputHeight: CGFloat = 0
    private let quickCloseButton = RGRayGlassButton(image: UIImage(systemName: "xmark"), accessibilityLabel: RGAppStrings.Ray.Panel.close, identifier: "ray.quick.close")
    private let expandButton = RGRayGlassButton(image: UIImage(systemName: "arrow.up.left.and.arrow.down.right"), accessibilityLabel: RGAppStrings.Ray.Entry.expand, identifier: "ray.quick.expand")
    private let menuButton = RGRayGlassButton(image: UIImage(systemName: "sparkles"), accessibilityLabel: RGAppStrings.Ray.Panel.actions, identifier: "ray.dialog.menu")
    private let intro = RGRayWelcomeView(frame: .zero)
    private var starters: [RGRayStarter] = []
    private var transferConfirmed = false
    private let dictateButton = RGRayGlassButton(image: UIImage(systemName: "mic"), accessibilityLabel: RGAppStrings.Ray.Media.dictate, identifier: "ray.panel.dictate")
    private let latestButton = RGRayGlassButton(image: UIImage(systemName: "arrow.down"), accessibilityLabel: RGAppStrings.Ray.Panel.latest, identifier: "ray.panel.latest")
    private var renderTask: Task<Void, Never>?
    private let initialPrompt: String?
    private var rememberFlow: RGRayRememberFlow?

    private var observerToken: UUID?

    private let dimView = UIView()
    private let panelContainer = UIView()
    private let solidBackground = UIView()
    private let glassBackground = GlassBackgroundView()
    private let contentView = UIView()

    private let contextLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let scopeNoteLabel = RGRayPanelTypography.label(.footnote, weight: .medium, color: .systemOrange)

    private let scrollView = UIScrollView()
    private var previousViewportHeight: CGFloat = 0
    private let contentStack = UIStackView()
    private let consentStack = UIStackView()
    private let consentGateLabel = RGRayPanelTypography.label(.subheadline, weight: .semibold, color: .label)
    private let consentMessageLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let consentInvalidLabel = RGRayPanelTypography.label(.footnote, color: .systemOrange)
    private let consentAllowButton: RGRayGlassButton
    private let consentCancelButton: RGRayGlassButton

    private let userContainer = UIView()
    private let userLabel = RGRayPanelTypography.label(.body, weight: .medium, color: .label)
    private let archiveStack = UIStackView()
    private let answerTextView = RGRayAnswerTextView()
    private let progressRow = UIStackView()
    private let progressIndicator = UIActivityIndicatorView(style: .medium)
    private let statusLabel = RGRayPanelTypography.label(.footnote, weight: .medium, color: .secondaryLabel)
    private let activityLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let toolsStack = UIStackView()
    private let compactionLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let usageLabel = RGRayPanelTypography.label(.footnote, color: .secondaryLabel)
    private let errorLabel = RGRayPanelTypography.label(.footnote, weight: .medium, color: .systemRed)
    private let cardsStack = UIStackView()
    private let answerActions = UIStackView()
    private let sourcesButton = UIButton(type: .system)
    private let copyButton = UIButton(type: .system)
    private let speakButton = UIButton(type: .system)
    private let editButton = UIButton(type: .system)
    private let installPluginButton = UIButton(type: .system)
    private var sourcesExpanded = false
    private let sourcesStack = UIStackView()

    private let inputBar = UIView()
    private let inputContainer = UIView()
    private let inputTextView = UITextView()
    private let placeholderLabel = RGRayPanelTypography.label(.body, color: .secondaryLabel)
    private let sendButton: RGRayGlassButton
    private let stopButton: RGRayGlassButton
    private var inputHeightConstraint: NSLayoutConstraint!

    private var currentState: RGRayTurnState
    private var appliedTheme: PresentationTheme?
    private var cardViews: [RayApprovalID: RGRayApprovalCardView] = [:]
    private var archiveSignature: [String] = []
    private var toolsSignature: [RGRayToolActivity] = []
    private var sourcesSignature: [RayTelegramMessageRef] = []
    private var archiveSourcesSignature: [RayArchiveReference] = []
    private var sourcesTitleSignature: String?
    private var lastVisibleApprovalIDs: [RayApprovalID] = []
    private var didSetup = false

    private var consentOffer: RGRayConsentOffer?
    private var consentGateVisible = false
    private var consentDismissed = false
    private var consentTask: Task<Void, Never>?
    private var verifyTask: Task<Void, Never>?
    private var runtimeObserverToken: UUID?

    public convenience init(context: AccountContext, scope: RGRayPanelScope, initialPrompt: String? = nil) {
        let dialog = RGRayChatSessionManager.shared.conversation(scope: scope, accountID: context.account.id.rg)
        self.init(context: context, dialog: dialog, compact: scope.chatScope != nil, initialPrompt: initialPrompt)
    }

    private init(context: AccountContext, dialog: RGRayChatConversation, compact: Bool, initialPrompt: String? = nil) {
        self.context = context
        self.initialScope = dialog.scope
        self.compact = compact
        self.conversation = dialog
        self.initialPrompt = initialPrompt
        self.currentState = self.conversation.state
        let sendImage = UIImage(systemName: "arrow.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16.0, weight: .semibold))
        let stopImage = UIImage(systemName: "stop.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14.0, weight: .semibold))
        self.sendButton = RGRayGlassButton(image: sendImage, accessibilityLabel: RGAppStrings.Ray.Panel.send, identifier: "ray.panel.send")
        self.stopButton = RGRayGlassButton(image: stopImage, accessibilityLabel: RGAppStrings.Ray.Panel.stop, identifier: "ray.panel.stop")
        self.consentAllowButton = RGRayGlassButton(
            title: RGAppStrings.Ray.Access.consentAllow,
            accessibilityLabel: RGAppStrings.Ray.Access.consentAllow,
            identifier: "ray.consent.allow"
        )
        self.consentCancelButton = RGRayGlassButton(
            title: RGAppStrings.Ray.Access.consentCancel,
            accessibilityLabel: RGAppStrings.Ray.Access.consentCancel,
            identifier: "ray.consent.cancel"
        )
        super.init(navigationBarPresentationData: compact ? nil : NavigationBarPresentationData(presentationData: context.sharedContext.currentPresentationData.with { $0 }))
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    public static func present(context: AccountContext, scope: RGRayPanelScope, from: ViewController? = nil, initialPrompt: String? = nil, titleBottom: CGFloat = 44, quickStartFrame: CGRect? = nil) {
        guard RGRaySettings.isEnabled.value(for: context.account.id.rg) else { return }
        RGRayRuntime.shared.activate(context: context)
        let panel = RGRayPanelController(context: context, scope: scope, initialPrompt: initialPrompt)
        let presenter: ViewController?
        if let from {
            presenter = from
        } else if let root = context.sharedContext.mainWindow?.viewController {
            if let navigationController = root as? NavigationController {
                presenter = navigationController.viewControllers.reversed().compactMap { $0 as? ViewController }.first ?? (root as? ViewController)
            } else {
                presenter = root as? ViewController
            }
        } else {
            presenter = nil
        }
        guard let presenter else { return }
        let navigation = (presenter.navigationController as? NavigationController) ?? (context.sharedContext.mainWindow?.viewController as? NavigationController)
        if panel.compact {
            panel.titleBottom = max(28, min(80, titleBottom))
            panel.hostNavigation = navigation
            panel.quickStartFrame = quickStartFrame
            let host = (presenter as? RGChatHeaderHost) ?? navigation?.viewControllers.reversed().compactMap { $0 as? RGChatHeaderHost }.first
            if let host, let chat = scope.chatScope, host.chatLocation.peerId?.toInt64() == chat.peerID,
               host.chatLocation.threadId == chat.threadID {
                panel.quickHost = host
            }
            panel.acceptsFocusWhenInOverlay = true
            panel.blocksBackgroundWhenInOverlay = true
            panel.preservesBackgroundInputHeight = true
            // NavigationOverlayContainer reaches displayNode and lays it out before
            // attaching the controller. Load through UIKit before the overlay takes focus.
            panel.loadViewIfNeeded()
            presenter.present(panel, in: .window(.root))
        } else if let navigation {
            navigation.pushViewController(panel)
        } else {
            panel.presentedOutsideNavigation = true
            presenter.present(panel, in: .window(.root))
        }
    }

    // MARK: Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        self.preparePanelIfNeeded()
    }

    private func preparePanelIfNeeded() {
        guard self.isViewLoaded, !self.didSetup else { return }
        self.view.backgroundColor = .clear
        self.setup()
        if let navigationBar = self.navigationBar {
            self.view.bringSubviewToFront(navigationBar.view)
        }
        self.inputTextView.text = self.conversation.questionDraft
        self.refreshMode()
        self.restoreDialog()
        self.attachObserver()
        NotificationCenter.default.addObserver(self, selector: #selector(self.reduceTransparencyChanged), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.pauseSpeech), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.textSizeChanged), name: UIContentSizeCategory.didChangeNotification, object: nil)
        if let prompt = self.initialPrompt, !prompt.isEmpty {
            self.inputTextView.text = prompt
            self.conversation.questionDraft = prompt
        }
        self.updateInputState()
        self.runVerification()
        self.refreshConsentGate()
        self.render(self.currentState)
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if self.compact {
            // Telegram invokes viewDidAppear inside its overlay insertion loop. Let that
            // finish before changing keyboard focus or dismissing an unusable overlay.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.viewIfLoaded?.window != nil, !self.quickClosing else { return }
                self.view.layoutIfNeeded()
                self.updateQuickHeight(transition: .immediate)
                guard !self.quickClosing else { return }
                self.view.layoutIfNeeded()
                self.layoutGlass()
                let closeFrame = self.quickCloseButton.convert(self.quickCloseButton.bounds, to: self.view)
                guard !self.inputTextView.bounds.isEmpty, !closeFrame.isEmpty,
                      self.view.bounds.contains(closeFrame) else {
                    self.closeTapped()
                    return
                }
                self.showQuickPanel()
                if !self.consentGateVisible && !self.currentState.hasPendingApproval {
                    self.inputTextView.becomeFirstResponder()
                }
            }
        }
        if self.intro.isHidden && !self.consentGateVisible { self.scrollToBottom(animated: false) }
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.preparePanelIfNeeded()
        self.attachObserver()
        self.updateThemeIfNeeded()
        self.conversation.expireDueCards()
        self.runVerification()
        self.refreshConsentGate()
        self.render(self.currentState)
    }

    deinit {
        if let token = self.runtimeObserverToken { RGRayRuntime.shared.removeInvalidationObserver(token) }
        if let token = self.observerToken {
            let item = self.conversation
            Task { @MainActor in item.removeObserver(token) }
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if self.compact {
            self.quickVisible = false
            self.quickHost?.rgUpdateHeaderOverlay(self.panelContainer, visible: false, transition: .immediate)
        }
        self.speech.stop()
        self.renderTask?.cancel()
        self.renderTask = nil
        // A pushed settings screen can revoke the grant. Clear the underlying views
        // immediately, including during an interactive swipe back.
        if self.conversation.memoryAccess == nil { self.detachObserver() }
        self.verifyTask?.cancel()
        self.verifyTask = nil
        self.consentTask?.cancel()
        self.consentTask = nil
    }

    public override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        // Display.ViewController may call loadView() directly instead of UIKit's
        // loadViewIfNeeded(). A loaded display node alone doesn't install our controls.
        self.preparePanelIfNeeded()
        self.navigationInset?.constant = self.cleanNavigationHeight
        if self.compact {
            self.quickStatusHeight = layout.statusBarHeight ?? 0
            self.quickInputHeight = layout.inputHeight ?? 0
            self.scheduleQuickLayout(transition: transition)
        }
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let viewport = self.scrollView.bounds.height
        if !self.compact, self.intro.isHidden, !self.consentGateVisible, viewport < self.previousViewportHeight, !self.scrollView.isDragging,
           self.scrollView.contentOffset.y + self.previousViewportHeight >= self.scrollView.contentSize.height - 44 {
            let bottom = max(0, self.scrollView.contentSize.height - viewport)
            self.scrollView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        }
        self.previousViewportHeight = viewport
        self.intro.fit(viewport: viewport - (self.contextRow.isHidden ? 0 : self.contextRow.bounds.height + self.contentStack.spacing))
        self.updateLatestButton()
        self.layoutGlass()
        self.updateInputHeightIfNeeded()
        self.scheduleQuickLayout()
    }

    @objc private func reduceTransparencyChanged() {
        self.view.setNeedsLayout()
        self.applyTheme()
    }

    @objc private func pauseSpeech() {
        self.speech.stop()
        self.mediaPrompt?.dismiss(animated: false)
    }

    @objc private func textSizeChanged() {
        self.contextLabel.numberOfLines = self.traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 2
        self.transcriptCount = -1
        self.render(self.currentState)
    }

    // MARK: Setup

    private func setup() {
        self.speech.changed = { [weak self] in
            self?.updateInputState()
            self?.rebuildMenu()
        }
        guard !self.didSetup else { return }
        self.didSetup = true
        self.view.accessibilityIdentifier = "ray.panel"

        self.dimView.translatesAutoresizingMaskIntoConstraints = false
        self.panelContainer.translatesAutoresizingMaskIntoConstraints = false
        self.contentView.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.panelContainer)
        if self.compact {
            self.setupQuickSurface()
        } else {
            self.setupChatScreen()
        }
        self.panelContainer.addSubview(self.contentView)
        NSLayoutConstraint.activate([
            self.contentView.topAnchor.constraint(equalTo: self.panelContainer.topAnchor),
            self.contentView.leadingAnchor.constraint(equalTo: self.panelContainer.leadingAnchor),
            self.contentView.trailingAnchor.constraint(equalTo: self.panelContainer.trailingAnchor),
            self.contentView.bottomAnchor.constraint(equalTo: self.panelContainer.bottomAnchor)
        ])
        self.setupHeader()
        self.setupScrollContent()
        self.setupInputBar()
    }

    private func setupQuickSurface() {
        self.view.accessibilityViewIsModal = true
        self.panelContainer.alpha = 0
        self.view.insertSubview(self.dimView, belowSubview: self.panelContainer)
        self.dimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.closeTapped)))
        for target in [self.dimView, self.inputBar] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(self.closeTapped))
            swipe.direction = .up
            target.addGestureRecognizer(swipe)
        }
        for direction in [UISwipeGestureRecognizer.Direction.down, .left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(self.closeTapped))
            swipe.direction = direction
            self.dimView.addGestureRecognizer(swipe)
        }
        self.panelContainer.layer.cornerRadius = 28
        self.panelContainer.layer.cornerCurve = .continuous
        self.panelContainer.clipsToBounds = true
        self.panelContainer.addSubview(self.solidBackground)
        self.panelContainer.addSubview(self.glassBackground)
        self.shortHeight = self.panelContainer.heightAnchor.constraint(equalToConstant: 56)
        let top = self.panelContainer.topAnchor.constraint(equalTo: self.view.topAnchor, constant: self.titleBottom + 14)
        self.quickTop = top
        let safe = self.view.safeAreaLayoutGuide
        let inset = RGRayQuickLayout.sideInset
        let width = self.panelContainer.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -2 * inset)
        width.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            self.dimView.topAnchor.constraint(equalTo: self.view.topAnchor),
            self.dimView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            self.dimView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            self.dimView.bottomAnchor.constraint(equalTo: self.view.bottomAnchor),
            top,
            self.panelContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 56),
            self.panelContainer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            self.panelContainer.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: inset),
            self.panelContainer.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -inset),
            self.panelContainer.widthAnchor.constraint(lessThanOrEqualToConstant: RGRayQuickLayout.maxWidth),
            width, self.shortHeight
        ])
    }

    private func setupChatScreen() {
        self.panelContainer.bottomAnchor.constraint(equalTo: self.view.keyboardLayoutGuide.topAnchor, constant: -8).isActive = true
        self.navigationItem.title = RGAppStrings.Ray.title
        let newChat = UIBarButtonItem(image: UIImage(systemName: "square.and.pencil"), style: .plain, target: self, action: #selector(self.newChatTapped))
        newChat.accessibilityLabel = RGAppStrings.Ray.Chat.newDialog
        self.navigationItem.rightBarButtonItem = newChat
        if self.presentedOutsideNavigation {
            self.navigationItem.leftBarButtonItem = UIBarButtonItem(title: RGAppStrings.Ray.Panel.close, style: .plain, target: self, action: #selector(self.closeTapped))
        }
        let inset = self.panelContainer.topAnchor.constraint(equalTo: self.view.topAnchor, constant: self.cleanNavigationHeight)
        self.navigationInset = inset
        let safe = self.view.safeAreaLayoutGuide
        let width = self.panelContainer.widthAnchor.constraint(equalTo: safe.widthAnchor)
        width.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            inset, width,
            self.panelContainer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            self.panelContainer.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor),
            self.panelContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 720)
        ])
    }

    @objc private func newChatTapped() {
        self.openDialog(RGRayChatSessionManager.shared.fresh(scope: .global, accountID: self.conversation.accountID))
    }

    private func setupHeader() {
        self.contextLabel.accessibilityIdentifier = "ray.panel.context"
        self.contextLabel.numberOfLines = self.traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : 2
        self.contextLabel.lineBreakMode = .byTruncatingTail
        self.scopeNoteLabel.accessibilityIdentifier = "ray.panel.scopeNote"
        self.menuButton.style = .symbol
        self.menuButton.button.showsMenuAsPrimaryAction = true
        self.menuButton.button.accessibilityHint = self.compact ? RGAppStrings.Ray.Panel.backgroundNote : nil
        self.contextRow.alignment = .center
        self.contextRow.isHidden = true
        self.contextRow.spacing = 6
        self.contextRow.addArrangedSubview(self.contextLabel)
        if self.compact {
            self.expandButton.style = .symbol
            self.expandButton.button.addTarget(self, action: #selector(self.expandTapped), for: .touchUpInside)
            self.contextRow.addArrangedSubview(self.expandButton)
            self.expandButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
            let height = self.expandButton.heightAnchor.constraint(equalToConstant: 44)
            height.priority = UILayoutPriority(999)
            height.isActive = true
        }
        self.contentStack.addArrangedSubview(self.contextRow)
        self.contentStack.addArrangedSubview(self.scopeNoteLabel)
    }

    private func setupScrollContent() {
        self.scrollView.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.scrollView.alwaysBounceVertical = !self.compact
        self.scrollView.heightAnchor.constraint(greaterThanOrEqualToConstant: 0).isActive = true
        self.scrollView.keyboardDismissMode = .interactive
        self.scrollView.delegate = self
        self.scrollView.showsVerticalScrollIndicator = true
        self.scrollView.clipsToBounds = true
        self.contentView.addSubview(self.scrollView)

        self.contentStack.axis = .vertical
        self.contentStack.spacing = self.compact ? 6 : 14
        self.contentStack.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView.addSubview(self.contentStack)
        NSLayoutConstraint.activate([
            self.scrollView.topAnchor.constraint(equalTo: self.contentView.topAnchor),
            self.scrollView.leadingAnchor.constraint(equalTo: self.contentView.leadingAnchor),
            self.scrollView.trailingAnchor.constraint(equalTo: self.contentView.trailingAnchor),
            self.contentStack.topAnchor.constraint(equalTo: self.scrollView.contentLayoutGuide.topAnchor, constant: 12.0),
            self.contentStack.leadingAnchor.constraint(equalTo: self.scrollView.contentLayoutGuide.leadingAnchor, constant: 16.0),
            self.contentStack.trailingAnchor.constraint(equalTo: self.scrollView.contentLayoutGuide.trailingAnchor, constant: -16.0),
            self.contentStack.bottomAnchor.constraint(equalTo: self.scrollView.contentLayoutGuide.bottomAnchor, constant: -16.0),
            self.contentStack.widthAnchor.constraint(equalTo: self.scrollView.frameLayoutGuide.widthAnchor, constant: -32.0)
        ])

        self.intro.isHidden = true
        if !self.compact {
            self.intro.onChoose = { [weak self] prompt in self?.chooseStarter(prompt) }
            self.contentStack.addArrangedSubview(self.intro)
        }
        self.transcriptStack.axis = .vertical
        self.transcriptStack.spacing = 14
        for label in [self.memoryNote, self.receiptDetails] {
            label.font = .preferredFont(forTextStyle: .footnote)
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 0
            label.isHidden = true
        }
        self.contentStack.addArrangedSubview(self.memoryNote)
        self.contentStack.addArrangedSubview(self.transcriptStack)
        self.setupConsentSection()
        self.contentStack.addArrangedSubview(self.consentStack)
        self.consentStack.isHidden = true

        self.userContainer.translatesAutoresizingMaskIntoConstraints = false
        self.userContainer.layer.cornerRadius = 19
        self.userContainer.layer.cornerCurve = .continuous
        self.userLabel.translatesAutoresizingMaskIntoConstraints = false
        self.userLabel.accessibilityIdentifier = "ray.panel.userText"
        self.userContainer.addSubview(self.userLabel)
        NSLayoutConstraint.activate([
            self.userLabel.topAnchor.constraint(equalTo: self.userContainer.topAnchor, constant: 10.0),
            self.userLabel.leadingAnchor.constraint(equalTo: self.userContainer.leadingAnchor, constant: 12.0),
            self.userLabel.trailingAnchor.constraint(equalTo: self.userContainer.trailingAnchor, constant: -12.0),
            self.userLabel.bottomAnchor.constraint(equalTo: self.userContainer.bottomAnchor, constant: -10.0)
        ])
        let currentRow = UIStackView(arrangedSubviews: [UIView(), self.userContainer])
        currentRow.axis = .horizontal
        self.userContainer.widthAnchor.constraint(lessThanOrEqualTo: currentRow.widthAnchor, multiplier: 0.88).isActive = true
        self.userLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        self.contentStack.addArrangedSubview(currentRow)
        currentRow.isHidden = true

        self.archiveStack.axis = .vertical
        self.archiveStack.spacing = 8.0
        self.contentStack.addArrangedSubview(self.archiveStack)
        self.archiveStack.isHidden = true

        self.answerTextView.accessibilityIdentifier = "ray.panel.answer"
        self.answerTextView.onLinkTap = { [weak self] target in
            self?.linkTapped(target)
        }
        self.contentStack.addArrangedSubview(self.answerTextView)
        self.answerTextView.isHidden = true

        self.statusLabel.accessibilityIdentifier = "ray.panel.status"
        self.activityLabel.accessibilityIdentifier = "ray.panel.activity"
        self.progressRow.alignment = .center
        self.progressRow.spacing = 8
        self.progressIndicator.isAccessibilityElement = false
        self.progressIndicator.setContentHuggingPriority(.required, for: .horizontal)
        self.progressRow.addArrangedSubview(self.progressIndicator)
        let progressText = UIStackView(arrangedSubviews: [self.statusLabel, self.activityLabel])
        progressText.axis = .vertical
        progressText.spacing = 4
        self.progressRow.addArrangedSubview(progressText)
        self.contentStack.addArrangedSubview(self.progressRow)
        self.progressRow.isHidden = true
        self.statusLabel.isHidden = true
        self.activityLabel.isHidden = true

        self.toolsStack.axis = .vertical
        self.toolsStack.spacing = 4.0
        self.toolsStack.accessibilityIdentifier = "ray.panel.tools"
        self.contentStack.addArrangedSubview(self.toolsStack)

        self.compactionLabel.accessibilityIdentifier = "ray.panel.compaction"
        self.usageLabel.accessibilityIdentifier = "ray.panel.usage"
        self.errorLabel.accessibilityIdentifier = "ray.panel.error"
        self.errorLabel.accessibilityTraits = .staticText
        self.contentStack.addArrangedSubview(self.compactionLabel)
        self.contentStack.addArrangedSubview(self.usageLabel)
        self.receiptButton.contentHorizontalAlignment = .leading
        self.receiptButton.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
        self.receiptButton.titleLabel?.adjustsFontForContentSizeCategory = true
        self.receiptButton.titleLabel?.numberOfLines = 0
        self.receiptButton.isHidden = true
        let hitHeight = self.receiptButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        hitHeight.priority = .defaultHigh
        hitHeight.isActive = true
        self.receiptButton.addTarget(self, action: #selector(self.toggleReceipt), for: .touchUpInside)
        self.contentStack.addArrangedSubview(self.receiptButton)
        self.contentStack.addArrangedSubview(self.receiptDetails)
        if !self.compact {
            self.skillButton.isHidden = true
            let height = self.skillButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
            height.priority = .defaultHigh
            height.isActive = true
            self.skillButton.button.addTarget(self, action: #selector(self.saveSuggestedSkill), for: .touchUpInside)
            self.contentStack.addArrangedSubview(self.skillButton)
        }
        self.contentStack.addArrangedSubview(self.errorLabel)
        self.compactionLabel.isHidden = true
        self.usageLabel.isHidden = true
        self.errorLabel.isHidden = true

        self.cardsStack.axis = .vertical
        self.cardsStack.spacing = 12.0
        self.cardsStack.accessibilityIdentifier = "ray.panel.cards"
        self.contentStack.addArrangedSubview(self.cardsStack)

        self.setupAnswerActions()
        self.sourcesStack.axis = .vertical
        self.sourcesStack.spacing = 4.0
        self.sourcesStack.accessibilityIdentifier = "ray.panel.sources"
        self.contentStack.addArrangedSubview(self.sourcesStack)
        self.sourcesStack.isHidden = true
    }

    private func setupAnswerActions() {
        self.answerActions.alignment = .center
        self.answerActions.isHidden = true
        self.answerActions.accessibilityIdentifier = "ray.panel.answerActions"
        self.sourcesButton.accessibilityIdentifier = "ray.panel.toggleSources"
        self.sourcesButton.contentHorizontalAlignment = .leading
        self.sourcesButton.titleLabel?.font = RGRayPanelTypography.font(.footnote, weight: .semibold)
        self.sourcesButton.titleLabel?.adjustsFontForContentSizeCategory = true
        self.sourcesButton.titleLabel?.numberOfLines = 0
        self.sourcesButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        self.sourcesButton.addTarget(self, action: #selector(self.toggleSources), for: .touchUpInside)
        let height = self.sourcesButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        height.priority = UILayoutPriority(999)
        height.isActive = true
        self.answerActions.addArrangedSubview(self.sourcesButton)
        self.answerActions.setCustomSpacing(8, after: self.sourcesButton)
        let buttons = UIStackView()
        for (button, symbol, label, action) in [
            (self.copyButton, "doc.on.doc", RGAppStrings.Ray.Panel.copy, #selector(self.copyAnswer)),
            (self.speakButton, "speaker.wave.2", RGAppStrings.Ray.Media.speak, #selector(self.speakTapped)),
            (self.editButton, "pencil", RGAppStrings.Ray.Panel.editQuestion, #selector(self.editQuestion)),
            (self.installPluginButton, "square.and.arrow.down", RGRayPluginRewriteText.install, #selector(self.installPluginFromAnswer))
        ] {
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.accessibilityLabel = label
            button.accessibilityIdentifier = "ray.answer.\(symbol)"
            button.addTarget(self, action: action, for: .touchUpInside)
            for constraint in [button.widthAnchor.constraint(equalToConstant: 44), button.heightAnchor.constraint(equalToConstant: 44)] {
                constraint.priority = UILayoutPriority(999)
                constraint.isActive = true
            }
            buttons.addArrangedSubview(button)
        }
        self.answerActions.addArrangedSubview(buttons)
        self.answerActions.addArrangedSubview(UIView())
        self.contentStack.addArrangedSubview(self.answerActions)
        self.contentStack.setCustomSpacing(4, after: self.answerTextView)
        self.contentStack.setCustomSpacing(0, after: self.answerActions)
    }

    @objc private func copyAnswer() {
        guard self.conversation.canDisplay, !self.currentState.status.isInvalidated, !self.currentState.turnActive,
              !self.currentState.displayText.isEmpty else { return }
        let text = self.answerTextView.attributedText.string
        UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        self.copyButton.setImage(UIImage(systemName: "checkmark"), for: .normal)
        UIAccessibility.post(notification: .announcement, argument: RGAppStrings.Ray.Panel.copied)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            self?.copyButton.setImage(UIImage(systemName: "doc.on.doc"), for: .normal)
        }
    }

    @objc private func installPluginFromAnswer() {
        guard self.conversation.canDisplay, !self.conversation.isPluginRewrite, self.currentState.status == .done,
              let source = RGRayPluginAnswer.extractPluginSource(from: self.currentState.displayText) else { return }
        let request = RGRayPluginInstallRequest(context: self.context, presenter: self, source: source, fileName: nil)
        if !RGRayPluginRewriteHooks.installPlugin(request) {
            UIAccessibility.post(notification: .announcement, argument: RGRayPluginRewriteText.unavailable)
        }
    }

    @objc private func editQuestion() {
        guard let text = self.currentState.userText, self.conversation.canDisplay, self.inputTextView.text.isEmpty,
              !self.currentState.status.isInvalidated, !self.conversation.hasActiveWork, !self.speech.active else { return }
        self.insertDraft(text)
    }

    @objc private func toggleSources() {
        self.sourcesExpanded.toggle()
        self.updateAnswerActions(self.currentState, accent: RGRayUISupport.theme(self.context).list.itemAccentColor)
        self.view.layoutIfNeeded()
        self.updateQuickHeight(transition: .animated(duration: 0.24, curve: .easeInOut))
        if self.sourcesExpanded, let first = self.sourcesStack.arrangedSubviews.first {
            self.scrollView.scrollRectToVisible(first.convert(first.bounds, to: self.scrollView), animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    private func setupConsentSection() {
        self.consentStack.axis = .vertical
        self.consentStack.spacing = 8.0
        self.consentStack.isLayoutMarginsRelativeArrangement = true
        self.consentStack.layoutMargins = UIEdgeInsets(top: 10.0, left: 12.0, bottom: 12.0, right: 12.0)
        self.consentStack.layer.cornerRadius = 16.0
        self.consentStack.layer.cornerCurve = .continuous
        self.consentStack.layer.borderWidth = 1.0
        self.consentStack.accessibilityIdentifier = "ray.panel.consentGate"
        self.consentGateLabel.text = RGAppStrings.Ray.Panel.consentGate
        self.consentGateLabel.accessibilityTraits = .header
        self.consentStack.addArrangedSubview(self.consentGateLabel)
        self.consentStack.addArrangedSubview(self.consentMessageLabel)
        self.consentStack.addArrangedSubview(self.consentInvalidLabel)
        self.consentInvalidLabel.text = RGAppStrings.Ray.Access.consentInvalidUrl
        let row = UIStackView(arrangedSubviews: [self.consentAllowButton, self.consentCancelButton])
        row.axis = .horizontal
        row.spacing = 8.0
        row.distribution = .fillEqually
        self.consentStack.addArrangedSubview(row)
        self.consentAllowButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44.0).isActive = true
        self.consentCancelButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44.0).isActive = true
        self.consentAllowButton.button.addTarget(self, action: #selector(self.consentAllowTapped), for: .touchUpInside)
        self.consentCancelButton.button.addTarget(self, action: #selector(self.consentCancelTapped), for: .touchUpInside)
    }

    private func setupInputBar() {
        self.inputBar.translatesAutoresizingMaskIntoConstraints = false
        self.contentView.addSubview(self.inputBar)
        if !self.compact {
            self.composerGlass.isUserInteractionEnabled = false
            self.inputBar.addSubview(self.composerGlass)
            self.inputBar.layer.cornerCurve = .continuous
            self.inputBar.layer.cornerRadius = 28
        }
        self.inputContainer.translatesAutoresizingMaskIntoConstraints = false
        self.inputTextView.translatesAutoresizingMaskIntoConstraints = false
        self.inputTextView.font = RGRayPanelTypography.font(.body)
        self.inputTextView.adjustsFontForContentSizeCategory = true
        self.inputTextView.backgroundColor = .clear
        self.inputTextView.isScrollEnabled = false
        self.inputTextView.textContainerInset = UIEdgeInsets(top: 11, left: 4, bottom: 11, right: 4)
        self.inputTextView.textContainer.lineFragmentPadding = 0.0
        self.inputTextView.delegate = self
        self.inputTextView.accessibilityLabel = RGAppStrings.Ray.Panel.placeholder
        self.inputTextView.accessibilityIdentifier = "ray.panel.input"
        self.inputContainer.addSubview(self.inputTextView)

        self.placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        self.placeholderLabel.text = RGAppStrings.Ray.Panel.placeholder
        self.placeholderLabel.numberOfLines = 1
        self.placeholderLabel.isUserInteractionEnabled = false
        self.placeholderLabel.accessibilityElementsHidden = true
        self.inputContainer.addSubview(self.placeholderLabel)

        self.inputHeightConstraint = self.inputTextView.heightAnchor.constraint(equalToConstant: 44.0)
        self.inputHeightConstraint.priority = UILayoutPriority(999)
        self.inputHeightConstraint.isActive = true
        NSLayoutConstraint.activate([
            self.inputTextView.topAnchor.constraint(equalTo: self.inputContainer.topAnchor),
            self.inputTextView.leadingAnchor.constraint(equalTo: self.inputContainer.leadingAnchor),
            self.inputTextView.trailingAnchor.constraint(equalTo: self.inputContainer.trailingAnchor),
            self.inputTextView.bottomAnchor.constraint(equalTo: self.inputContainer.bottomAnchor),
            self.placeholderLabel.topAnchor.constraint(equalTo: self.inputTextView.topAnchor, constant: 11.0),
            self.placeholderLabel.leadingAnchor.constraint(equalTo: self.inputContainer.leadingAnchor, constant: 4.0),
            self.placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: self.inputContainer.trailingAnchor, constant: -12.0)
        ])

        self.dictateButton.style = .symbol
        self.dictateButton.button.addTarget(self, action: #selector(self.dictateTapped), for: .touchUpInside)
        var controls = [self.menuButton, self.dictateButton, self.sendButton, self.stopButton]
        if self.compact {
            self.quickCloseButton.style = .symbol
            self.quickCloseButton.button.addTarget(self, action: #selector(self.closeTapped), for: .touchUpInside)
            controls.append(self.quickCloseButton)
        }
        for control in controls {
            control.translatesAutoresizingMaskIntoConstraints = false
            let width = control.widthAnchor.constraint(equalToConstant: 44)
            width.priority = UILayoutPriority(999)
            width.isActive = true
            control.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
        self.sendButton.button.addTarget(self, action: #selector(self.sendTapped), for: .touchUpInside)
        self.stopButton.button.addTarget(self, action: #selector(self.stopTapped), for: .touchUpInside)

        let row = UIStackView(arrangedSubviews: [self.menuButton, self.inputContainer, self.dictateButton, self.stopButton, self.sendButton])
        if self.compact { row.addArrangedSubview(self.quickCloseButton) }
        row.axis = .horizontal
        row.alignment = .bottom
        row.spacing = 0
        row.translatesAutoresizingMaskIntoConstraints = false
        self.inputBar.addSubview(row)
        self.latestButton.translatesAutoresizingMaskIntoConstraints = false
        self.latestButton.isHidden = true
        self.latestButton.button.addTarget(self, action: #selector(self.jumpToLatest), for: .touchUpInside)
        self.contentView.addSubview(self.latestButton)
        let inset: CGFloat = self.compact ? 0 : 10
        NSLayoutConstraint.activate([
            self.latestButton.widthAnchor.constraint(equalToConstant: 44),
            self.latestButton.heightAnchor.constraint(equalToConstant: 44),
            self.latestButton.bottomAnchor.constraint(equalTo: self.inputBar.topAnchor, constant: -8),
            self.latestButton.centerXAnchor.constraint(equalTo: self.contentView.centerXAnchor),
            self.inputBar.leadingAnchor.constraint(equalTo: self.contentView.leadingAnchor, constant: inset),
            self.inputBar.trailingAnchor.constraint(equalTo: self.contentView.trailingAnchor, constant: -inset),
            self.inputBar.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor),
            row.topAnchor.constraint(equalTo: self.inputBar.topAnchor, constant: 6),
            row.leadingAnchor.constraint(equalTo: self.inputBar.leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: self.inputBar.trailingAnchor, constant: -6),
            row.bottomAnchor.constraint(equalTo: self.inputBar.bottomAnchor, constant: -6),
            self.scrollView.bottomAnchor.constraint(equalTo: self.inputBar.topAnchor)
        ])
    }

    // MARK: Theme

    private func updateThemeIfNeeded() {
        let theme = RGRayUISupport.theme(self.context)
        if self.appliedTheme !== theme {
            self.appliedTheme = theme
            self.applyTheme()
        }
    }

    private func applyTheme() {
        let theme = RGRayUISupport.theme(self.context)
        self.appliedTheme = theme
        let isDark = theme.overallDarkAppearance
        let primary = theme.list.itemPrimaryTextColor
        let secondary = theme.list.itemSecondaryTextColor
        let accent = theme.list.itemAccentColor
        let destructive = theme.list.itemDestructiveColor
        if !self.compact {
            self.view.backgroundColor = theme.list.plainBackgroundColor
            self.navigationBar?.updatePresentationData(NavigationBarPresentationData(presentationData: self.context.sharedContext.currentPresentationData.with { $0 }), transition: .immediate)
        }
        let fallback = theme.list.itemBlocksBackgroundColor

        self.solidBackground.backgroundColor = theme.list.plainBackgroundColor
        self.dimView.backgroundColor = .clear
        self.dictateButton.button.tintColor = primary
        self.latestButton.button.tintColor = primary
        self.menuButton.button.tintColor = accent
        self.quickCloseButton.button.tintColor = primary
        self.expandButton.button.tintColor = accent
        self.transcriptCount = -1
        self.contextLabel.textColor = secondary
        self.scopeNoteLabel.textColor = .systemOrange
        self.userContainer.backgroundColor = accent.withAlphaComponent(isDark ? 0.24 : 0.12)
        self.userLabel.textColor = primary
        self.inputTextView.textColor = primary
        self.inputTextView.tintColor = accent
        self.placeholderLabel.textColor = secondary
        self.scrollView.indicatorStyle = isDark ? .white : .black
        self.statusLabel.textColor = secondary
        self.progressIndicator.color = accent
        self.activityLabel.textColor = secondary
        self.compactionLabel.textColor = secondary
        self.usageLabel.textColor = secondary
        self.sourcesButton.tintColor = primary
        for button in [self.copyButton, self.editButton, self.speakButton, self.installPluginButton] { button.tintColor = primary }
        for case let button as UIButton in self.sourcesStack.arrangedSubviews { button.setTitleColor(accent, for: .normal) }
        self.errorLabel.textColor = destructive
        self.consentStack.backgroundColor = fallback.withAlphaComponent(0.45)
        self.consentStack.layer.borderColor = theme.list.itemBlocksSeparatorColor.cgColor
        self.consentGateLabel.textColor = primary
        self.consentMessageLabel.textColor = secondary
        self.consentInvalidLabel.textColor = .systemOrange

        for button in [self.menuButton, self.expandButton, self.quickCloseButton, self.sendButton, self.stopButton, self.consentAllowButton, self.consentCancelButton, self.latestButton] {
            button.isDark = isDark
            button.fallbackColor = fallback
        }
        self.sendButton.style = .action(accent)
        self.stopButton.style = .action(destructive)
        self.consentAllowButton.setTitleColor(accent)
        self.skillButton.setTitleColor(accent)
        self.skillButton.isDark = isDark
        self.skillButton.fallbackColor = fallback
        self.consentCancelButton.setTitleColor(secondary)
        self.applyThemeToCards(theme: theme, isDark: isDark)
        self.view.setNeedsLayout()
    }

    private func applyThemeToCards(theme: PresentationTheme, isDark: Bool) {
        for view in self.cardViews.values {
            if let state = self.currentState.approval(cardID: view.cardID) {
                view.update(state: state, theme: theme, isDark: isDark)
            }
        }
    }

    private func layoutGlass() {
        guard self.panelContainer.bounds.width > 0.0, self.panelContainer.bounds.height > 0.0 else { return }
        let reduce = UIAccessibility.isReduceTransparencyEnabled
        let glass = self.compact ? self.glassBackground : self.composerGlass
        let surface = self.compact ? self.panelContainer : self.inputBar
        self.solidBackground.frame = self.panelContainer.bounds
        self.solidBackground.isHidden = !self.compact
        // Embedded histories may not have a wallpaper edge. Keep a themed
        // backing there, and an opaque surface for Reduce Transparency.
        self.solidBackground.alpha = reduce ? 1 : (self.quickHasWallpaper ? 0 : 0.55)
        if !self.compact {
            self.inputBar.backgroundColor = reduce ? RGRayUISupport.theme(self.context).list.itemBlocksBackgroundColor : .clear
        }
        glass.frame = surface.bounds
        glass.isHidden = reduce
        if !reduce && !surface.bounds.isEmpty {
            glass.update(size: surface.bounds.size, cornerRadius: 28,
                isDark: RGRayUISupport.theme(self.context).overallDarkAppearance,
                tintColor: .init(kind: .panel), isInteractive: false, isVisible: true, transition: .immediate)
        }
    }

    // MARK: Observation

    private func attachObserver() {
        guard self.observerToken == nil else { return }
        self.observerToken = self.conversation.addObserver { [weak self] state in
            self?.stateUpdated(state)
        }
        self.runtimeObserverToken = RGRayRuntime.shared.addInvalidationObserver { [weak self] key in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.runtimeInvalidated(accountKey: key)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.runtimeInvalidated(accountKey: key)
                }
            }
        }
    }

    private func detachObserver() {
        if let token = self.observerToken {
            self.conversation.removeObserver(token)
            self.observerToken = nil
        }
        if let token = self.runtimeObserverToken {
            RGRayRuntime.shared.removeInvalidationObserver(token)
            self.runtimeObserverToken = nil
        }
    }

    /// An access invalidation may simply reset a content-less conversation to idle (for example
    /// after changing profile or address), so the panel refreshes its consent offer and scope
    /// independently of the state transition.
    private func runtimeInvalidated(accountKey: String) {
        guard self.isViewLoaded, self.didSetup else { return }
        let key = self.context.account.id.rg.stringValue
        guard accountKey.isEmpty || accountKey == key else { return }
        self.speech.stop()
        self.mediaPrompt?.dismiss(animated: false)
        // A new profile or address needs a fresh explicit decision, even after a prior Cancel.
        self.consentDismissed = false
        self.refreshConsentGate()
        self.runVerification()
        self.render(self.currentState)
    }

    private func stateUpdated(_ state: RGRayTurnState) {
        let finished = self.currentState.turnActive && !state.turnActive
        let isDelta = state.turnActive && !state.hasPendingApproval && self.currentState.displayText != state.displayText
        self.currentState = state
        if isDelta {
            if self.renderTask == nil {
                self.renderTask = Task { @MainActor [weak self] in
                    do { try await Task.sleep(nanoseconds: 40_000_000) } catch { return }
                    guard let self else { return }
                    self.renderTask = nil
                    self.render(self.currentState)
                }
            }
            return
        }
        self.renderTask?.cancel()
        self.renderTask = nil
        guard self.isViewLoaded, self.didSetup else { return }
        if finished { self.rebuildMenu() }
        self.updateThemeIfNeeded()
        if case .invalidated = state.status {
            self.inputTextView.text = ""
            self.rebuildMenu()
            // Access changed: refresh the consent gate to reflect the new grants.
            self.consentDismissed = false
            self.refreshConsentGate()
        }
        self.render(state)
    }

    private func runVerification() {
        self.verifyTask?.cancel()
        self.verifyTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.conversation.verifyScope(context: self.context)
        }
    }

    // MARK: Consent gate

    private func refreshConsentGate() {
        self.consentTask?.cancel()
        self.transferConfirmed = false
        self.consentTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let accountID = self.context.account.id.rg
            guard self.conversation.memoryAccess == nil,
                  RGRaySettings.isEnabled.value(for: accountID),
                  RGRayRuntime.shared.accessState(accountID: accountID) != nil else {
                self.applyConsentGate(visible: false, offer: nil, invalid: false)
                return
            }
            let settings = RGRaySettings.accessSettings(for: accountID)
            guard self.initialScope.chatScope.map({ !settings.excludedPeerIDs.contains($0.peerID) }) ?? true else {
                self.applyConsentGate(visible: false, offer: nil, invalid: false)
                return
            }
            if self.consentDismissed {
                self.applyConsentGate(visible: false, offer: nil, invalid: false)
                return
            }
            if let offer = await RGRayChatConversation.loadConsentOffer(context: self.context) {
                guard !Task.isCancelled else { return }
                self.applyConsentGate(visible: true, offer: offer, invalid: false)
                return
            }
            let valid = await self.hasValidTransferConsent(settings: settings)
            guard !Task.isCancelled else { return }
            if valid {
                self.transferConfirmed = true
                self.applyConsentGate(visible: false, offer: nil, invalid: false)
            } else {
                self.applyConsentGate(visible: true, offer: nil, invalid: true)
            }
        }
    }

    private func hasValidTransferConsent(settings: RGRayAccessSettings) async -> Bool {
        guard let profile = try? await RGRayRuntime.shared.activeProfile(accountID: self.context.account.id.rg, basePath: self.context.account.basePath) else {
            return false
        }
        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty, case .success = RayAPIURL.normalizeBaseURL(profile.baseURL) else {
            return false
        }
        let key = settings.consentKey(profileID: profile.id, baseURL: profile.baseURL)
        return settings.allowContextTransfer && settings.hasConsent(for: key)
    }

    private func applyConsentGate(visible: Bool, offer: RGRayConsentOffer?, invalid: Bool) {
        if visible && !self.consentGateVisible { self.inputTextView.resignFirstResponder() }
        self.consentGateVisible = visible
        self.consentOffer = offer
        self.consentStack.isHidden = !visible
        self.updateContextVisibility()
        if let offer {
            self.consentGateLabel.text = RGAppStrings.Ray.Panel.consentGate
            self.consentMessageLabel.text = RGAppStrings.Ray.Access.consentMessage(model: offer.model, address: offer.normalizedAddress)
            self.consentInvalidLabel.isHidden = true
            self.consentAllowButton.isHidden = false
            self.consentAllowButton.setEnabled(true)
        } else if invalid {
            self.consentGateLabel.text = RGAppStrings.Ray.Panel.consentGate
            self.consentMessageLabel.text = RGAppStrings.Ray.Access.consentInvalidUrl
            self.consentInvalidLabel.isHidden = true
            self.consentAllowButton.isHidden = true
            self.consentAllowButton.setEnabled(false)
        } else {
            self.consentMessageLabel.text = nil
            self.consentInvalidLabel.isHidden = true
            self.consentAllowButton.setEnabled(false)
        }
        self.consentCancelButton.setTitleColor(self.appliedTheme?.list.itemSecondaryTextColor ?? .secondaryLabel)
        if self.isViewLoaded {
            self.updateStarters()
            self.updateInputState()
            if visible {
                self.view.layoutIfNeeded()
                let rect = self.consentStack.convert(self.consentStack.bounds, to: self.scrollView)
                self.scrollView.scrollRectToVisible(rect, animated: false)
            }
        }
    }

    @objc private func consentAllowTapped() {
        guard let offer = self.consentOffer else { return }
        self.consentAllowButton.setEnabled(false)
        self.conversation.grantTransferConsent(offer)
        self.consentOffer = nil
        self.consentGateVisible = false
        self.consentStack.isHidden = true
        self.consentDismissed = false
        self.updateInputState()
        Task { @MainActor [weak self] in
            guard let self else { return }
            await Task.yield()
            await self.conversation.verifyScope(context: self.context)
            self.refreshConsentGate()
        }
    }

    @objc private func consentCancelTapped() {
        self.consentDismissed = true
        self.consentOffer = nil
        self.consentGateVisible = false
        self.consentStack.isHidden = true
        self.updateInputState()
        self.render(self.currentState)
    }

    // MARK: Actions

    public override func accessibilityPerformEscape() -> Bool {
        self.closeTapped()
        return true
    }

    @objc private func closeTapped() {
        if self.compact {
            self.dismissQuickPanel()
            return
        }
        self.view.endEditing(true)
        self.dismiss(animated: true)
    }

    @objc private func sendTapped() {
        self.submit(mediaApproval: nil)
    }

    private func submit(mediaApproval: RGRayValidityToken?) {
        let text = self.inputTextView.text ?? ""
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard self.rememberFlow == nil, !self.restoring, !self.conversation.hasActiveWork else { return }
        if let teaching = RaySkillCatalog.teaching(text) {
            if self.compact { self.expandTapped(); return }
            self.showSkills(teaching: teaching)
            return
        }
        if self.compact && RaySkillCatalog.explicit(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            self.expandTapped()
            return
        }
        if self.initialScope.chatScope != nil, let author = RGRayRecipientCommand.agreementAuthor(text) {
            if self.compact { self.expandTapped(); return }
            self.showPeople(author: author)
            return
        }
        if let draft = RGRayRememberCommand.parse(text) {
            if self.compact { self.expandTapped(); return }
            self.beginRemember(draft)
            return
        }
        guard !self.consentGateVisible, !self.restoring else { return }
        if let command = RGRaySourceCommand.parse(text) {
            if self.compact { self.expandTapped(); return }
            if command.sharesFile && mediaApproval == nil {
                self.confirmMedia(text: text)
                return
            }
        }
        if !self.compact, self.initialScope.chatScope == nil, self.conversation.memoryAccess == nil,
           let recipient = RGRayRecipientCommand.recipient(text) {
            self.choosePerson(recipient: recipient)
            return
        }
        if let busy = RGRayChatSessionManager.shared.history(account: self.conversation.accountID).first(where: { $0 !== self.conversation && $0.hasActiveWork }) {
            let alert = UIAlertController(title: RGAppStrings.Ray.Entry.busy, message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Entry.resume, style: .default) { [weak self] _ in
                self?.openDialog(busy)
            })
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Chat.stop, style: .destructive) { _ in busy.stop() })
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
            self.view.window?.rootViewController?.present(alert, animated: true)
            return
        }
        if RGRayRuntime.shared.isBusy(accountID: self.conversation.accountID) {
            self.intro.isHidden = true
            self.errorLabel.text = RGAppStrings.Ray.Entry.busy
            self.errorLabel.isHidden = false
            self.scheduleQuickLayout()
            return
        }
        guard self.conversation.send(text: text, scope: self.initialScope, context: self.context, allowArchive: !self.compact, mediaApproval: mediaApproval) else {
            return
        }
        self.inputTextView.text = ""
        self.rebuildMenu()
        if self.compact { self.inputTextView.resignFirstResponder() }
        self.updateInputHeightIfNeeded()
        self.updateInputState()
        self.scrollToBottom(animated: true)
    }

    @objc private func stopTapped() {
        if self.speech.active { self.speech.stop(); return }
        self.conversation.stop()
    }

    @objc private func dictateTapped() {
        guard self.conversation.memoryAccess == nil, !self.conversation.hasActiveWork, !self.restoring,
              !self.currentState.status.isInvalidated, !self.speech.active, !self.consentGateVisible,
              self.rememberFlow == nil else { return }
        self.inputTextView.resignFirstResponder()
        let original = self.inputTextView.text ?? ""
        self.speech.dictate { [weak self] result in
            guard let self else { return }
            guard let result else {
                self.showMediaPrompt(UIAlertController(title: RGAppStrings.Ray.Media.dictate, message: RGAppStrings.Ray.Media.speechError, preferredStyle: .alert))
                return
            }
            self.inputTextView.text = original.isEmpty ? result : original + " " + result
            self.textViewDidChange(self.inputTextView)
        }
    }

    @objc private func speakTapped() {
        guard self.conversation.memoryAccess == nil, self.conversation.canDisplay,
              !self.currentState.turnActive, !self.currentState.status.isInvalidated,
              !self.speech.active, !self.currentState.displayText.isEmpty else { return }
        self.speech.speak(self.answerTextView.attributedText.string)
    }

    private func showMediaPrompt(_ alert: UIAlertController) {
        guard var top = self.viewIfLoaded?.window?.rootViewController else { return }
        while let next = top.presentedViewController {
            guard !(next is UIAlertController) else { return }
            top = next
        }
        alert.addAction(UIAlertAction(title: alert.actions.isEmpty ? RGAppStrings.Ray.Panel.close : RGAppStrings.Ray.Action.cancel, style: .cancel))
        self.mediaPrompt = alert
        top.present(alert, animated: true)
    }

    private func confirmMedia(text: String) {
        let dialog = self.conversation
        let scope = self.initialScope
        Task { @MainActor [weak self] in
            guard let self else { return }
            let runtime = RGRayRuntime.shared
            let account = dialog.accountID
            let profile = try? await runtime.activeProfile(accountID: account, basePath: self.context.account.basePath)
            guard self.conversation === dialog, self.initialScope == scope, self.inputTextView.text == text else { return }
            guard scope.chatScope?.selectedMessages.count == 1, let profile,
                  let token = runtime.validityToken(accountID: account, profile: profile, accessSettings: RGRaySettings.accessSettings(for: account)),
                  runtime.isValidAccess(token) else {
                self.showMediaPrompt(UIAlertController(title: RGAppStrings.Ray.Media.share, message: RGAppStrings.Ray.Media.unavailable, preferredStyle: .alert))
                return
            }
            let info = [profile.model, profile.baseURL, RGAppStrings.Ray.Media.notice].joined(separator: "\n\n")
            let alert = UIAlertController(title: RGAppStrings.Ray.Media.share, message: info, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Media.share, style: .default) { [weak self] _ in
                guard let self, self.viewIfLoaded?.window != nil, self.conversation === dialog, self.initialScope == scope,
                      self.inputTextView.text == text, runtime.isValidAccess(token) else { return }
                self.submit(mediaApproval: token)
            })
            self.showMediaPrompt(alert)
        }
    }

    private func offerCommand(title: String, hint: String, draft: String) {
        let dialog = self.conversation
        let original = self.inputTextView.text
        let alert = UIAlertController(title: title, message: hint, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Media.insert, style: .default) { [weak self] _ in
            guard let self, self.viewIfLoaded?.window != nil, self.conversation === dialog,
                  dialog.canDisplay, !dialog.hasActiveWork, self.inputTextView.text == original,
                  !self.speech.active, !self.currentState.status.isInvalidated else { return }
            self.insertDraft(draft)
            if self.compact { self.expandTapped() }
        })
        self.showMediaPrompt(alert)
    }

    private func sourceMenu() -> UIMenu {
        var choices: [UIMenuElement] = []
        if speech.active {
            choices.append(UIAction(title: RGAppStrings.Ray.Media.stop, image: UIImage(systemName: "stop.fill")) { [weak self] _ in self?.speech.stop() })
        } else if !currentState.turnActive && !restoring && !currentState.status.isInvalidated {
            choices.append(UIAction(title: RGAppStrings.Ray.Media.dictate, image: UIImage(systemName: "mic")) { [weak self] _ in self?.dictateTapped() })
            func option(_ title: String, _ command: RGRaySourceCommand, _ hint: String) {
                choices.append(UIAction(title: title) { [weak self] _ in
                    guard let self, !self.conversation.hasActiveWork else { return }
                    self.offerCommand(title: title, hint: hint, draft: command.rawValue + " " + (self.inputTextView.text ?? ""))
                })
            }
            option(RGAppStrings.Ray.Media.analyze, .analyze, RGAppStrings.Ray.Media.analysisHint)
            option(RGAppStrings.Ray.Media.extract, .media, RGAppStrings.Ray.Media.extractHint)
            if initialScope.chatScope?.selectedMessages.count == 1 {
                option(RGAppStrings.Ray.Media.image, .image, RGAppStrings.Ray.Media.notice)
                option(RGAppStrings.Ray.Media.audio, .audio, RGAppStrings.Ray.Media.notice)
            }
        }
        return UIMenu(title: RGAppStrings.Ray.Media.menu, image: UIImage(systemName: "waveform"), children: choices)
    }

    private func linkTapped(_ target: RGRayLinkTarget) {
        switch target {
        case let .telegram(ref):
            self.telegramLinkTapped(ref)
        case let .archive(ref):
            self.archiveLinkTapped(ref)
        }
    }

    private func archiveLinkTapped(_ ref: RayArchiveReference) {
        guard self.currentState.confirmsArchive(ref) else { return }
        let conversation = self.conversation
        let context = self.context
        Task { @MainActor [weak self] in
            guard let item = await conversation.restoreDialog(for: ref, context: context) else { return }
            self?.openDialog(item)
        }
    }

    private func telegramLinkTapped(_ ref: RayTelegramMessageRef) {
        guard self.currentState.confirms(ref) else { return }
        let context = self.context
        let conversation = self.conversation
        // Display's ViewController.dismiss ignores the completion argument, so navigate after the
        // close animation ourselves. Closing the panel does not cancel the turn or touch cards.
        if self.compact {
            self.dismissQuickPanel { conversation.openLink(ref, context: context) }
        } else if self.navigationController != nil || self.presentingViewController != nil {
            self.dismiss(animated: true)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                conversation.openLink(ref, context: context)
            }
        } else {
            conversation.openLink(ref, context: context)
        }
    }

    // MARK: Quick input and long conversations

    private func restoreDialog() {
        guard !self.compact else { return }
        self.restoring = true
        let item = self.conversation
        Task { @MainActor [weak self] in
            guard let context = self?.context else { return }
            await item.restoreIfNeeded(context: context)
            guard let self, self.conversation === item else { return }
            self.restoring = false
            self.render(item.state)
            self.scrollToBottom(animated: false)
        }
    }

    private func showQuickPanel() {
        guard !self.quickVisible else { return }
        self.quickVisible = true
        let reduced = UIAccessibility.isReduceMotionEnabled
        let transition: ContainedViewLayoutTransition = reduced ? .immediate : .animated(duration: 0.26, curve: .easeInOut)
        self.quickHasWallpaper = self.quickHost?.rgUpdateHeaderOverlay(self.panelContainer, visible: true, transition: transition) ?? false
        self.layoutGlass()
        let panel = self.panelContainer
        if !reduced {
            let frame = panel.frame
            let start = self.quickStartFrame.map { self.view.convert($0, from: self.view.window) }
            let scaleX = start.map { max(0.25, min(1, $0.width / max(1, frame.width))) } ?? 0.95
            let scaleY = start.map { min(1, $0.height / max(1, frame.height)) } ?? 0.95
            let dx = (start?.midX ?? frame.midX) - frame.midX
            let dy = (start?.midY ?? (frame.midY - 5)) - frame.midY
            panel.transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scaleX, y: scaleY)
        }
        self.quickStartFrame = nil
        UIView.animate(withDuration: reduced ? 0.12 : 0.18, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]) {
            panel.alpha = 1
        }
        if !reduced {
            UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0.3,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                panel.transform = .identity
            }
        }
    }

    private func dismissQuickPanel(completion: (() -> Void)? = nil) {
        guard !self.quickClosing else { return }
        self.quickClosing = true
        self.view.endEditing(true)
        self.speech.stop()
        self.panelContainer.isUserInteractionEnabled = false
        let reduced = UIAccessibility.isReduceMotionEnabled
        let duration = reduced ? 0.12 : 0.2
        self.quickHost?.rgUpdateHeaderOverlay(self.panelContainer, visible: false,
            transition: reduced ? .immediate : .animated(duration: duration, curve: .easeInOut))
        UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) {
            self.panelContainer.alpha = 0
            if !reduced {
                self.panelContainer.transform = CGAffineTransform(translationX: 0, y: -6).scaledBy(x: 0.96, y: 0.96)
            }
        } completion: { _ in
            self.dismiss(animated: false)
            completion?()
        }
    }

    // Measure after UIKit has resolved the text and stack sizes. An answer
    // can stream many deltas per line; only changed geometry starts a tween.
    private func scheduleQuickLayout(transition: ContainedViewLayoutTransition? = nil) {
        guard self.compact, self.quickVisible, !self.quickClosing else { return }
        if let transition { self.quickLayoutTransition = transition }
        guard !self.quickLayoutScheduled else { return }
        self.quickLayoutScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer {
                self.quickLayoutScheduled = false
                self.quickLayoutTransition = nil
            }
            guard self.quickVisible, !self.quickClosing, self.viewIfLoaded?.window != nil else { return }
            self.view.layoutIfNeeded()
            let transition = self.quickLayoutTransition ?? .animated(duration: 0.22, curve: .easeInOut)
            self.updateQuickHeight(transition: transition)
        }
    }

    private func updateQuickHeight(transition: ContainedViewLayoutTransition) {
        guard self.compact, let top = self.quickTop, self.shortHeight != nil, self.inputHeightConstraint != nil else { return }
        let needsSpace = self.consentGateVisible || self.currentState.hasPendingApproval
        let hasContent = self.contentStack.arrangedSubviews.contains { !$0.isHidden }
        let input = self.inputHeightConstraint.constant + 12
        // The Telegram overlay may already exclude the keyboard. Convert its height once
        // from window coordinates, and never let a missing layout guide hide the input.
        let safeTop = max(self.view.safeAreaInsets.top, self.quickStatusHeight)
        var keyboardTop: CGFloat?
        if let window = self.view.window, self.quickInputHeight > 0 {
            let keyboard = self.view.convert(CGPoint(x: 0, y: window.bounds.height - self.quickInputHeight), from: window)
            keyboardTop = keyboard.y
        }
        let layout = RGRayQuickLayout(titleBottom: safeTop + self.titleBottom,
            panelsBottom: self.quickHost?.rgPanelsBottom(in: self.view),
            screenBottom: self.view.bounds.height - self.view.safeAreaInsets.bottom,
            keyboardTop: keyboardTop, input: input, content: hasContent ? self.scrollView.contentSize.height : 0,
            needsSpace: needsSpace)
        if !layout.fitsScreen, self.view.window != nil, self.hostNavigation != nil, !self.quickClosing {
            self.expandTapped()
            return
        }
        if !layout.fitsKeyboard, keyboardTop != nil, self.inputTextView.isFirstResponder {
            self.inputTextView.resignFirstResponder()
        }
        guard abs(top.constant - layout.origin) > 0.5 || abs(self.shortHeight.constant - layout.height) > 0.5 else { return }
        top.constant = layout.origin
        self.shortHeight.constant = layout.height
        let motion: ContainedViewLayoutTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : transition
        if case let .animated(duration, curve) = motion {
            UIView.animate(withDuration: duration, delay: 0, options: [curve.viewAnimationOptions, .beginFromCurrentState, .allowUserInteraction]) {
                self.view.layoutIfNeeded()
                self.layoutGlass()
            }
        } else {
            self.view.layoutIfNeeded()
            self.layoutGlass()
        }
        if self.quickVisible && !self.quickClosing {
            self.quickHasWallpaper = self.quickHost?.rgUpdateHeaderOverlay(self.panelContainer, visible: true, transition: motion) ?? false
        }
    }

    private func refreshMode() {
        self.inputTextView.accessibilityHint = self.compact ? RGAppStrings.Ray.Entry.quick : RGAppStrings.Ray.Entry.long
        self.applyTheme()
        self.rebuildMenu()
        self.updateInputState()
    }

    @objc private func expandTapped() {
        self.openDialog(self.conversation)
    }

    private func openDialog(_ item: RGRayChatConversation) {
        self.speech.stop()
        guard item.accountID == self.context.account.id.rg, item.canDisplay else { return }
        if self.compact {
            guard let navigation = self.hostNavigation ?? (self.context.sharedContext.mainWindow?.viewController as? NavigationController) else { return }
            RGRayChatSessionManager.shared.promote(item)
            let screen = RGRayPanelController(context: self.context, dialog: item, compact: false)
            screen.showDetails = self.showDetails
            if item === self.conversation {
                screen.consentDismissed = self.consentDismissed
            }
            self.dismissQuickPanel { navigation.pushViewController(screen) }
            return
        }
        self.detachObserver()
        self.renderTask?.cancel()
        self.renderTask = nil
        self.verifyTask?.cancel()
        self.consentTask?.cancel()
        self.receiptExpanded = false
        self.sourcesExpanded = false
        self.transferConfirmed = false
        self.starters = []
        self.conversation = item
        self.initialScope = item.scope
        self.restoring = false
        self.consentDismissed = false
        self.consentGateVisible = false
        self.consentOffer = nil
        self.transcriptCount = -1
        self.archiveSignature = []
        self.sourcesSignature = []
        self.archiveSourcesSignature = []
        self.toolsSignature = []
        for stack in [self.archiveStack, self.sourcesStack, self.toolsStack, self.cardsStack] {
            for view in stack.arrangedSubviews { view.removeFromSuperview() }
        }
        self.cardViews.removeAll()
        self.lastVisibleApprovalIDs = []
        self.inputTextView.text = item.questionDraft
        self.updateInputHeightIfNeeded()
        self.currentState = item.state
        RGRayChatSessionManager.shared.promote(item)
        self.refreshMode()
        self.attachObserver()
        self.runVerification()
        self.refreshConsentGate()
        self.scrollToBottom(animated: false)
    }

    private func choosePerson(recipient: String? = nil) {
        let dialog = self.conversation
        let draft = self.inputTextView.text ?? ""
        guard !dialog.hasActiveWork, !self.restoring else { return }
        self.inputTextView.resignFirstResponder()
        let flow = RGRayPeopleFlow(context: self.context, presenter: self, dialog: dialog, current: { [weak self] in
            self?.conversation === dialog
        })
        flow.choose(recipient: recipient) { [weak self] item in
            guard let self, self.inputTextView.text == draft else { return }
            if recipient != nil {
                item.questionDraft = draft
                dialog.questionDraft = ""
            }
            self.openDialog(item)
        }
    }

    @objc private func saveSuggestedSkill() {
        guard let recipe = self.conversation.skillSuggestion else { return }
        self.showSkills(suggested: recipe)
    }

    private func showSkills(teaching: String? = nil, suggested: RaySkillRecipe? = nil, pulse: Bool = false) {
        guard !self.compact, !self.restoring, !self.conversation.hasActiveWork, self.conversation.memoryAccess == nil else { return }
        let dialog = self.conversation
        let original = self.inputTextView.text ?? ""
        self.inputTextView.resignFirstResponder()
        let flow = RGRaySkillFlow(context: self.context, presenter: self, dialog: dialog, current: { [weak self] in
            self?.conversation === dialog
        }, insert: { [weak self] command in
            guard let self, self.conversation === dialog, self.inputTextView.text == original else { return }
            if !command.isEmpty {
                self.inputTextView.text = original.isEmpty ? command : command + ": " + original
                self.inputTextView.becomeFirstResponder()
            } else if teaching != nil {
                self.inputTextView.text = ""
            }
            if suggested != nil { dialog.dismissSkillSuggestion() }
            self.textViewDidChange(self.inputTextView)
        })
        flow.start(teaching: teaching, suggested: suggested, pulse: pulse)
    }

    private func showPeople(author: RayAgreementAuthor? = nil) {
        guard !self.restoring, !self.conversation.hasActiveWork else { return }
        self.inputTextView.resignFirstResponder()
        let dialog = self.conversation
        let flow = RGRayPeopleFlow(context: self.context, presenter: self, dialog: dialog, current: { [weak self] in
            self?.conversation === dialog
        })
        flow.start(author: author)
    }

    private func manageMemory() {
        guard !self.compact, let navigation = self.navigationController as? NavigationController else { return }
        self.inputTextView.resignFirstResponder()
        rgOpenMenuTab(context: self.context, tab: RGRayMemoryMenu.tab, navigation: navigation)
    }

    /// Local owner-memory command from the full dialog. Shows an editable preview; the turn is
    /// not started and nothing is sent to the model.
    private func beginRemember(_ draft: String) {
        let original = self.conversation
        let input = self.inputTextView.text
        let flow = RGRayRememberFlow(
            draft: draft,
            context: self.context,
            presenter: self,
            onOpenMemory: { [weak self] in
                self?.manageMemory()
            },
            onSaved: { [weak self] in
                guard let self, self.conversation === original, self.inputTextView.text == input else { return }
                self.inputTextView.text = ""
                self.conversation.questionDraft = ""
                self.updateInputHeightIfNeeded()
                self.updateInputState()
            },
            onFinished: { [weak self] in
                self?.rememberFlow = nil
                self?.updateInputState()
            }
        )
        self.rememberFlow = flow
        self.updateInputState()
        flow.begin()
    }

    private func startMemoryDialog() {
        let original = self.conversation
        let account = original.accountID
        Task { @MainActor [weak self] in
            guard let self, !self.compact else { return }
            let binding = try? await RGRayMemoryBinding.load(context: self.context)
            guard self.conversation === original, self.view.window != nil,
                  RGRaySettings.isEnabled.value(for: account),
                  RGRayRuntime.shared.accessState(accountID: account) != nil else { return }
            guard let binding, binding.current(account), RGRaySettings.keepHistory.value(for: account),
                  binding.access.permits(binding.profile, accountID: RayAccountID(account.stringValue),
                                         normalizedURL: binding.access.domain.baseURL) else {
                let alert = UIAlertController(title: RGAppStrings.Ray.Memory.title,
                    message: RGAppStrings.Ray.Memory.needConsent, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.title, style: .default) { [weak self] _ in
                    self?.manageMemory()
                })
                alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
                self.view.window?.rootViewController?.present(alert, animated: true)
                return
            }
            self.openDialog(RGRayChatSessionManager.shared.freshMemory(accountID: account, access: binding.access))
        }
    }

    @objc private func toggleReceipt() {
        self.receiptExpanded.toggle()
        self.render(self.currentState)
    }

    private func rebuildMenu() {
        let manager = RGRayChatSessionManager.shared
        let account = self.conversation.accountID
        var actions: [UIMenuElement] = []
        if self.compact {
            if !self.starters.isEmpty && self.inputTextView.text.isEmpty && !self.speech.active {
                let shortcuts = self.starters.map { choice in
                    UIAction(title: choice.title, image: UIImage(systemName: choice.symbol)) { [weak self] _ in
                        self?.chooseStarter(choice.prompt)
                    }
                }
                actions.append(UIMenu(options: .displayInline, children: shortcuts))
            }
            actions.append(UIAction(title: RGAppStrings.Ray.Entry.expand, image: UIImage(systemName: "arrow.up.right")) { [weak self] _ in self?.expandTapped() })
            actions.append(UIAction(title: RGAppStrings.Ray.Chat.newDialog, image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in
                self?.openDialog(manager.fresh(scope: .global, accountID: account))
            })
        }
        if !self.compact {
            if self.conversation.memoryAccess == nil {
                actions.append(self.sourceMenu())
                actions.append(UIAction(title: RGAppStrings.Ray.Pulse.title, image: UIImage(systemName: "clock.arrow.circlepath")) { [weak self] _ in
                    self?.showSkills(pulse: true)
                })
                actions.append(UIAction(title: RGAppStrings.Ray.Skills.title, image: UIImage(systemName: "list.bullet.rectangle")) { [weak self] _ in
                    self?.showSkills()
                })
            }
            if self.initialScope.chatScope != nil {
                actions.append(UIAction(title: RGAppStrings.Ray.People.title, image: UIImage(systemName: "person.crop.circle")) { [weak self] _ in
                    self?.showPeople()
                })
            } else if self.conversation.memoryAccess == nil {
                actions.append(UIAction(title: RGAppStrings.Ray.People.find, image: UIImage(systemName: "person.crop.circle")) { [weak self] _ in
                    self?.choosePerson()
                })
            }
            actions.append(UIMenu(title: RGAppStrings.Ray.Memory.title, image: UIImage(systemName: "brain.head.profile"), children: [
                UIAction(title: RGAppStrings.Ray.Memory.newDialog, image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in self?.startMemoryDialog() },
                UIAction(title: RGAppStrings.Ray.Memory.title, image: UIImage(systemName: "list.bullet")) { [weak self] _ in self?.manageMemory() }
            ]))
        }
        if !actions.isEmpty { actions = [UIMenu(options: .displayInline, children: actions)] }
        let recent = manager.history(account: account).filter {
            $0 !== self.conversation && (!self.compact || $0.memoryAccess == nil)
        }
        if !recent.isEmpty {
            let choices = recent.map { item in
                let time = DateFormatter.localizedString(from: item.openedAt, dateStyle: .short, timeStyle: .short)
                let category = item.memoryAccess == nil
                    ? (item.scope.chatScope == nil ? RGAppStrings.Ray.Entry.long : RGAppStrings.Ray.Entry.quick)
                    : RGAppStrings.Ray.Memory.chatTitle
                let title = item.hasActiveWork ? RGAppStrings.Ray.Entry.resume : category + " · " + time
                return UIAction(title: title, image: UIImage(systemName: item.scope.chatScope == nil ? "bubble.left" : "text.bubble")) { [weak self, weak item] _ in
                    if let item { self?.openDialog(item) }
                }
            }
            actions.append(UIMenu(title: RGAppStrings.Ray.Chat.sessions, image: UIImage(systemName: "clock"), children: choices))
        }
        if self.conversation.memoryAccess == nil && RGRaySettings.keepHistory.value(for: account) {
            actions.append(UIAction(title: RGAppStrings.Ray.Entry.saved, image: UIImage(systemName: "archivebox")) { [weak self] _ in
                self?.showStoredDialogs()
            })
        }
        actions.append(UIAction(title: RGAppStrings.Ray.Entry.details, image: UIImage(systemName: "info.circle"), state: self.showDetails ? .on : .off) { [weak self] _ in
            guard let self else { return }
            self.showDetails.toggle()
            self.render(self.currentState)
            self.rebuildMenu()
        })
        self.menuButton.button.menu = UIMenu(children: actions)
    }

    private func showStoredDialogs() {
        let original = self.conversation
        Task { @MainActor [weak self] in
            guard let context = self?.context else { return }
            let items = await original.storedDialogs(context: context)
            guard let self, self.view.window != nil, self.conversation === original, original.canDisplay else { return }
            let alert = UIAlertController(title: RGAppStrings.Ray.Entry.saved, message: items.isEmpty ? RGAppStrings.Ray.Entry.noHistory : nil, preferredStyle: .actionSheet)
            for record in items {
                let time = DateFormatter.localizedString(from: record.updatedAt, dateStyle: .medium, timeStyle: .short)
                alert.addAction(UIAlertAction(title: time + " · " + String(record.messageCount), style: .default) { [weak self] _ in
                    guard let self, self.conversation === original, original.canDisplay else { return }
                    let manager = RGRayChatSessionManager.shared
                    if let live = manager.history(account: original.accountID).first(where: { $0.storedID == record.id }) {
                        self.openDialog(live)
                        return
                    }
                    let item = manager.fresh(scope: original.scope, accountID: original.accountID)
                    if original.selectedPersonOnly { item.restrictToSelectedPerson() }
                    Task { @MainActor [weak self] in
                        await item.restoreIfNeeded(context: context, requested: record.id)
                        guard let self, self.conversation === original, self.view.window != nil, item.storedID == record.id else { return }
                        self.openDialog(item)
                    }
                })
            }
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
            alert.popoverPresentationController?.sourceView = self.menuButton
            alert.popoverPresentationController?.sourceRect = self.menuButton.bounds
            self.view.window?.rootViewController?.present(alert, animated: true)
        }
    }

    private func renderTranscript(theme: PresentationTheme) {
        let transcript = self.conversation.transcript
        guard self.transcriptCount != transcript.count else { return }
        if self.transcriptCount < 0 || self.transcriptCount > transcript.count {
            for view in self.transcriptStack.arrangedSubviews { view.removeFromSuperview() }
        }
        let first = self.transcriptStack.arrangedSubviews.count
        self.transcriptCount = transcript.count
        self.transcriptStack.isHidden = transcript.isEmpty
        for line in transcript.dropFirst(first) {
            let text = RGRayAnswerTextView()
            text.apply(tokens: [.text(line.text)], font: RGRayPanelTypography.font(.body, weight: line.owner ? .medium : .regular), textColor: theme.list.itemPrimaryTextColor, linkColor: theme.list.itemAccentColor, format: !line.owner)
            if line.owner {
                text.textContainerInset = UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
                text.layer.cornerRadius = 19
                text.layer.cornerCurve = .continuous
                text.backgroundColor = theme.list.itemAccentColor.withAlphaComponent(theme.overallDarkAppearance ? 0.24 : 0.12)
                let row = UIStackView(arrangedSubviews: [UIView(), text])
                row.axis = .horizontal
                text.widthAnchor.constraint(lessThanOrEqualTo: row.widthAnchor, multiplier: 0.88).isActive = true
                text.setContentHuggingPriority(.defaultHigh, for: .horizontal)
                self.transcriptStack.addArrangedSubview(row)
            } else {
                self.transcriptStack.addArrangedSubview(text)
            }
        }
    }

    // MARK: Input

    public func textViewDidChange(_ textView: UITextView) {
        if textView === self.inputTextView {
            let wasEmpty = self.conversation.questionDraft.isEmpty
            self.conversation.questionDraft = textView.text ?? ""
            if self.compact && wasEmpty != self.conversation.questionDraft.isEmpty { self.rebuildMenu() }
            self.updateInputHeightIfNeeded()
            self.updateInputState()
        }
    }

    private func updateInputHeightIfNeeded() {
        guard self.isViewLoaded, self.inputHeightConstraint != nil else { return }
        let width = self.inputTextView.bounds.width
        guard width > 0 else { return }
        let measured = self.inputTextView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let limit: CGFloat = self.compact ? 84 : 120
        let height = max(44.0, min(limit, ceil(measured.height)))
        if abs(self.inputHeightConstraint.constant - height) > 0.5 {
            self.inputHeightConstraint.constant = height
        }
        let shouldScroll = measured.height > limit + 0.5
        if self.inputTextView.isScrollEnabled != shouldScroll {
            self.inputTextView.isScrollEnabled = shouldScroll
        }
    }

    private func updateInputState() {
        guard self.isViewLoaded else { return }
        let text = self.inputTextView.text ?? ""
        self.placeholderLabel.text = self.speech.recording ? RGAppStrings.Ray.Panel.listening : RGAppStrings.Ray.Panel.placeholder
        self.placeholderLabel.isHidden = !text.isEmpty
        let revoked = self.conversation.memoryAccess != nil && self.currentState.status.isInvalidated
        self.inputTextView.isEditable = !revoked && !self.speech.active
        let local = self.consentGateVisible && RGRayRememberCommand.parse(text) != nil
        let canStart = !revoked && self.rememberFlow == nil && !self.restoring && !self.currentState.turnActive
            && !self.currentState.hasPendingApproval && (!self.consentGateVisible || local)
        self.sendButton.setEnabled(canStart && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let canStop = self.currentState.turnActive || self.currentState.hasPendingApproval || self.speech.active
        self.stopButton.setEnabled(canStop)
        self.stopButton.isHidden = !canStop
        let microphone = text.isEmpty && !canStop && !self.currentState.status.isInvalidated && self.conversation.memoryAccess == nil
        self.dictateButton.isHidden = !microphone
        self.dictateButton.setEnabled(canStart)
        self.sendButton.isHidden = canStop || microphone
        self.editButton.isEnabled = canStart && text.isEmpty && !self.speech.active
        self.speakButton.isEnabled = !self.speech.active
        self.intro.isHidden = self.compact || self.conversation.memoryAccess != nil || self.currentState.userText != nil
            || !self.conversation.transcript.isEmpty || self.currentState.status != .idle || self.restoring
            || self.consentGateVisible || self.speech.recording || self.currentState.scopeNote != nil || !self.errorLabel.isHidden
        if !self.intro.isHidden { self.intro.setComposing(!text.isEmpty) }
        self.scheduleQuickLayout()
    }

    private func updateStarters() {
        let scope = self.initialScope.chatScope
        let empty = self.currentState.status == .idle && self.conversation.transcript.isEmpty
        let eligible = (self.compact || empty) && self.transferConfirmed && !self.consentGateVisible && !self.restoring
            && self.conversation.memoryAccess == nil && self.currentState.scopeNote == nil
            && !self.currentState.status.isInvalidated && !self.currentState.turnActive
            && (scope == nil || self.conversation.verifiedChatTitle != nil)
        let choices = eligible ? RGRayStarter.choices(selection: scope?.selectedMessages.count,
            settings: RGRaySettings.accessSettings(for: self.conversation.accountID)) : []
        if self.starters != choices {
            self.starters = choices
            if self.compact { self.rebuildMenu() }
        }
        guard !self.compact, empty else { return }
        let theme = self.appliedTheme ?? RGRayUISupport.theme(self.context)
        self.intro.update(choices: choices, selected: scope?.selectedMessages.isEmpty == false,
                          primary: theme.list.itemPrimaryTextColor, secondary: theme.list.itemSecondaryTextColor, accent: theme.list.itemAccentColor)
    }

    private func chooseStarter(_ prompt: String) {
        guard self.transferConfirmed, let choice = self.starters.first(where: { $0.prompt == prompt }),
              !self.consentGateVisible, self.conversation.canDisplay, !self.conversation.hasActiveWork,
              self.inputTextView.text.isEmpty, !self.speech.active else { return }
        if let command = RGRaySourceCommand.parse(prompt) {
            let hint = command == .analyze ? RGAppStrings.Ray.Media.analysisHint : RGAppStrings.Ray.Media.extractHint
            self.offerCommand(title: choice.title, hint: hint, draft: prompt)
        } else {
            self.insertDraft(prompt)
        }
    }

    private func insertDraft(_ text: String) {
        self.inputTextView.text = text
        self.textViewDidChange(self.inputTextView)
        self.inputTextView.becomeFirstResponder()
    }

    // MARK: Render

    private func updateContextVisibility() {
        guard let scope = self.initialScope.chatScope else {
            self.contextRow.isHidden = true
            return
        }
        self.contextRow.isHidden = self.compact && scope.selectedMessages.isEmpty
            && self.currentState.userText == nil && !self.consentGateVisible
            && !self.currentState.hasPendingApproval && self.scopeNoteLabel.isHidden
    }

    private func render(_ state: RGRayTurnState) {
        guard self.isViewLoaded, self.didSetup else { return }
        self.updateThemeIfNeeded()
        let theme = self.appliedTheme ?? RGRayUISupport.theme(self.context)
        let isDark = theme.overallDarkAppearance
        let primary = theme.list.itemPrimaryTextColor
        let secondary = theme.list.itemSecondaryTextColor
        let accent = theme.list.itemAccentColor
        let destructive = theme.list.itemDestructiveColor

        let wasNearBottom = self.isNearBottom()
        let previousApprovalIDs = self.lastVisibleApprovalIDs

        let memory = self.conversation.memoryAccess != nil
        let activeMemory = memory && !state.status.isInvalidated
        self.skillButton.isHidden = self.compact || memory || state.status.isInvalidated || self.conversation.skillSuggestion == nil
        let facts = self.conversation.sentFacts
        if !self.compact {
            let title = memory ? RGAppStrings.Ray.Memory.chatTitle : RGAppStrings.Ray.title
            if self.navigationItem.title != title { self.navigationItem.title = title }
        }
        self.memoryNote.textColor = secondary
        self.memoryNote.text = self.conversation.memoryUnavailable ? RGAppStrings.Ray.Memory.unavailable : RGAppStrings.Ray.Memory.modeInfo
        if activeMemory && self.conversation.memoryUnconfirmed { self.memoryNote.text = RGAppStrings.Ray.Memory.uncertain }
        self.memoryNote.isHidden = !activeMemory
        self.receiptButton.isHidden = !activeMemory || facts.isEmpty
        if self.receiptButton.isHidden { self.receiptExpanded = false }
        self.receiptButton.tintColor = accent
        self.receiptButton.setTitle(RGAppStrings.Ray.Memory.sent(count: facts.count), for: .normal)
        self.receiptButton.setImage(UIImage(systemName: self.receiptExpanded ? "chevron.down" : "chevron.forward"), for: .normal)
        self.receiptButton.accessibilityHint = RGAppStrings.Ray.Memory.sentHint
        self.receiptButton.isSelected = self.receiptExpanded
        self.receiptDetails.textColor = primary
        self.receiptDetails.isHidden = !self.receiptExpanded
        self.receiptDetails.text = self.receiptExpanded
            ? ([RGAppStrings.Ray.Memory.sentHint] + facts.map { $0.content }).joined(separator: "\n\n") : nil

        // Context header (never shows a chat title before it was verified as open).
        switch self.initialScope {
        case let .chat(chatScope):
            var lines: [String] = []
            if let title = self.conversation.verifiedChatTitle {
                lines.append(RGAppStrings.Ray.Panel.contextChat(value: title))
            } else {
                lines.append(RGAppStrings.Ray.Panel.contextChat(value: "—"))
            }
            if let threadID = chatScope.threadID {
                lines.append(RGAppStrings.Ray.Panel.contextTopic(value: String(threadID)))
            }
            if !chatScope.selectedMessages.isEmpty {
                lines.insert(RGAppStrings.Ray.Panel.contextSelected(count: chatScope.selectedMessages.count), at: 0)
            }
            self.contextLabel.text = lines.joined(separator: " · ")
            if let note = state.scopeNote {
                self.scopeNoteLabel.text = self.scopeNoteText(note)
                self.scopeNoteLabel.isHidden = false
            } else {
                self.scopeNoteLabel.isHidden = true
            }
        case .global:
            self.contextLabel.text = RGAppStrings.Ray.Panel.noContext
            self.scopeNoteLabel.isHidden = true
        }
        self.consentStack.isHidden = !self.consentGateVisible

        self.updateStarters()
        self.updateContextVisibility()
        self.renderTranscript(theme: theme)
        // User message.
        if let userText = state.userText, !userText.isEmpty {
            self.userLabel.text = userText
            self.userContainer.superview?.isHidden = false
        } else {
            self.userLabel.text = nil
            self.userContainer.superview?.isHidden = true
        }

        // Archived assistant answers (from previous tool iterations).
        if state.archivedAssistantTexts != self.archiveSignature {
            self.archiveSignature = state.archivedAssistantTexts
            for view in self.archiveStack.arrangedSubviews {
                view.removeFromSuperview()
            }
            let font = RGRayPanelTypography.font(.body)
            for text in state.archivedAssistantTexts {
                let textView = RGRayAnswerTextView()
                textView.accessibilityIdentifier = "ray.panel.archivedAnswer"
                textView.onLinkTap = { [weak self] target in
                    self?.linkTapped(target)
                }
                textView.apply(tokens: state.numberedTokens(for: text), font: font, textColor: primary, linkColor: accent)
                self.archiveStack.addArrangedSubview(textView)
            }
            self.archiveStack.isHidden = self.archiveStack.arrangedSubviews.isEmpty
        } else {
            let font = RGRayPanelTypography.font(.body)
            for (view, original) in zip(self.archiveStack.arrangedSubviews, state.archivedAssistantTexts) {
                (view as? RGRayAnswerTextView)?.apply(tokens: state.numberedTokens(for: original), font: font, textColor: primary, linkColor: accent)
            }
        }

        // Current streaming or final answer.
        let answerText = state.displayText
        if answerText.isEmpty {
            self.answerTextView.isHidden = true
            self.answerTextView.apply(tokens: [], font: RGRayPanelTypography.font(.body), textColor: primary, linkColor: accent)
        } else {
            self.answerTextView.isHidden = false
            self.answerTextView.apply(tokens: state.numberedTokens(for: answerText), font: RGRayPanelTypography.font(.body), textColor: primary, linkColor: accent)
        }

        // Status line.
        var statusParts: [String] = []
        var statusColor = secondary
        switch state.status {
        case .running:
            if state.displayText.isEmpty && state.tools.isEmpty && state.activity == nil {
                statusParts.append(RGAppStrings.Ray.Chat.thinking)
            }
        case .waitingApproval:
            statusParts.append(RGAppStrings.Ray.Panel.statusWaitingApproval)
            statusColor = .systemOrange
        case .cancelled:
            statusParts.append(RGAppStrings.Ray.Panel.statusStopped)
        case .invalidated:
            statusParts.append(RGAppStrings.Ray.Panel.invalidated)
            statusColor = destructive
        case .idle, .done, .failed:
            break
        }
        if state.hasPendingApproval && !statusParts.contains(RGAppStrings.Ray.Panel.statusWaitingApproval) {
            statusParts.append(RGAppStrings.Ray.Panel.statusWaitingApproval)
            statusColor = .systemOrange
        }
        self.statusLabel.text = statusParts.joined(separator: " · ")
        self.statusLabel.textColor = statusColor
        self.statusLabel.isHidden = statusParts.isEmpty

        if state.turnActive && !state.hasPendingApproval, let activity = state.activity {
            self.activityLabel.text = self.activityText(activity)
            self.activityLabel.isHidden = false
        } else {
            self.activityLabel.text = nil
            self.activityLabel.isHidden = true
        }

        // Tool statuses.
        if state.tools != self.toolsSignature {
            self.toolsSignature = state.tools
            for view in self.toolsStack.arrangedSubviews {
                view.removeFromSuperview()
            }
            for tool in state.tools {
                let label = RGRayPanelTypography.label(.footnote, color: secondary)
                label.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: UIFont.monospacedSystemFont(ofSize: 12.0, weight: .regular))
                label.adjustsFontForContentSizeCategory = true
                label.text = tool.name + " · " + self.toolStatusText(tool)
                if tool.status == .started {
                    label.textColor = secondary
                } else if tool.status == .ok {
                    label.textColor = secondary
                } else {
                    label.textColor = destructive
                }
                self.toolsStack.addArrangedSubview(label)
            }
        }
        self.toolsStack.isHidden = state.tools.isEmpty
        if state.turnActive && !state.hasPendingApproval && state.activity == nil && !state.tools.isEmpty && state.displayText.isEmpty {
            self.activityLabel.text = RGAppStrings.Ray.Panel.activityAnalyzing
            self.activityLabel.isHidden = false
        }
        self.progressRow.isHidden = self.statusLabel.isHidden && self.activityLabel.isHidden
        let showProgress = !self.progressRow.isHidden && state.turnActive && state.displayText.isEmpty && !state.hasPendingApproval && !UIAccessibility.isReduceMotionEnabled
        if self.progressIndicator.isAnimating != showProgress {
            if showProgress { self.progressIndicator.startAnimating() } else { self.progressIndicator.stopAnimating() }
        }
        self.progressIndicator.isHidden = !showProgress

        if let compaction = state.compaction {
            self.compactionLabel.text = RGAppStrings.Ray.Panel.compacted(before: String(compaction.tokensBefore), after: String(compaction.tokensAfter))
            self.compactionLabel.isHidden = false
        } else {
            self.compactionLabel.isHidden = true
        }
        if let usage = state.usage, usage.hasAnyValue {
            self.usageLabel.text = RGAppStrings.Ray.Panel.usage(input: String(usage.inputTokens), output: String(usage.outputTokens))
            self.usageLabel.isHidden = false
        } else {
            self.usageLabel.isHidden = true
        }
        if !self.showDetails {
            self.toolsStack.isHidden = true
            self.usageLabel.isHidden = true
            self.compactionLabel.isHidden = true
        }
        if let failure = state.failure {
            self.errorLabel.text = RGAppStrings.Ray.Panel.errorTitle + ": " + self.failureText(failure)
            self.errorLabel.isHidden = false
        } else {
            self.errorLabel.text = nil
            self.errorLabel.isHidden = true
        }

        // Approval cards: show every unresolved card (including a locally expired one until the
        // runner confirms the expiry); resolved cards disappear immediately.
        let visibleApprovals = state.approvals.filter { $0.resolvedOutcome == nil }
        let visibleIDs = visibleApprovals.map { $0.card.id }
        let wanted = Set(visibleIDs)
        for (id, view) in Array(self.cardViews) where !wanted.contains(id) {
            view.removeFromSuperview()
            self.cardViews[id] = nil
        }
        for approval in visibleApprovals {
            let view: RGRayApprovalCardView
            if let existing = self.cardViews[approval.card.id] {
                view = existing
            } else {
                let created = RGRayApprovalCardView(cardID: approval.card.id, state: approval)
                let cardID = approval.card.id
                created.onApprove = { [weak self] in
                    self?.conversation.respond(cardID: cardID, decision: .approve)
                }
                created.onDeny = { [weak self] in
                    self?.conversation.respond(cardID: cardID, decision: .deny)
                }
                created.onSubmitEdit = { [weak self] text in
                    self?.conversation.submitEdit(cardID: cardID, text: text)
                }
                created.onCancelEdit = { [weak self] in
                    self?.conversation.cancelEdit(cardID: cardID)
                }
                self.cardViews[cardID] = created
                view = created
            }
            view.update(state: approval, theme: theme, isDark: isDark)
        }
        if visibleIDs != previousApprovalIDs {
            for subview in self.cardsStack.arrangedSubviews {
                subview.removeFromSuperview()
            }
            for id in visibleIDs {
                if let view = self.cardViews[id] {
                    self.cardsStack.addArrangedSubview(view)
                }
            }
        }
        self.cardsStack.isHidden = visibleApprovals.isEmpty

        self.updateAnswerActions(state, accent: accent)
        self.updateInputState()

        let approvalChanged = visibleIDs != previousApprovalIDs
        self.lastVisibleApprovalIDs = visibleIDs
        if approvalChanged && state.hasPendingApproval {
            self.inputTextView.resignFirstResponder()
            UIAccessibility.post(notification: .announcement, argument: RGAppStrings.Ray.Panel.statusWaitingApproval)
        }
        if wasNearBottom || (approvalChanged && state.hasPendingApproval) {
            self.scrollToBottom(animated: false)
        }
    }

    private func updateAnswerActions(_ state: RGRayTurnState, accent: UIColor) {
        let count = state.sources.count + state.archiveSources.count
        let finished = !state.turnActive && !state.hasPendingApproval && !state.status.isInvalidated
        self.answerActions.isHidden = !finished || (state.userText == nil && state.displayText.isEmpty && count == 0)
        self.copyButton.isHidden = state.displayText.isEmpty
        self.speakButton.isHidden = self.copyButton.isHidden || self.conversation.memoryAccess != nil
        self.editButton.isHidden = state.userText == nil
        self.installPluginButton.isHidden = !finished || self.conversation.isPluginRewrite || state.status != .done || RGRayPluginAnswer.extractPluginSource(from: state.displayText) == nil
        self.sourcesButton.isHidden = count == 0
        if !finished || count == 0 { self.sourcesExpanded = false }
        if !self.sourcesExpanded && (!self.sourcesSignature.isEmpty || !self.archiveSourcesSignature.isEmpty) {
            self.sourcesSignature = []
            self.archiveSourcesSignature = []
            for view in self.sourcesStack.arrangedSubviews { view.removeFromSuperview() }
        }
        self.sourcesStack.isHidden = !self.sourcesExpanded
        guard finished && count > 0 else { return }
        self.answerActions.axis = self.traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
        let title = RGAppStrings.Ray.Panel.sourcesTitle + " · \(count)"
        self.sourcesButton.setTitle("  " + title, for: .normal)
        self.sourcesButton.accessibilityLabel = title
        self.sourcesButton.isSelected = self.sourcesExpanded
        self.sourcesButton.setImage(UIImage(systemName: self.sourcesExpanded ? "chevron.down" : "chevron.forward",
                                           withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1)), for: .normal)
        // Defer creating potentially hundreds of controls until the list is requested.
        guard self.sourcesExpanded else { return }
        let sourceTitle = self.conversation.verifiedChatTitle
        if state.sources != self.sourcesSignature || state.archiveSources != self.archiveSourcesSignature || sourceTitle != self.sourcesTitleSignature {
            self.sourcesSignature = state.sources
            self.archiveSourcesSignature = state.archiveSources
            self.sourcesTitleSignature = sourceTitle
            for view in self.sourcesStack.arrangedSubviews {
                view.removeFromSuperview()
            }
            for (index, ref) in state.sources.enumerated() {
                let button = RGRayClosureButton(type: .system)
                button.titleLabel?.font = RGRayPanelTypography.font(.footnote, weight: .medium)
                button.titleLabel?.adjustsFontForContentSizeCategory = true
                button.titleLabel?.numberOfLines = 0
                button.contentHorizontalAlignment = .leading
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
                button.setTitleColor(accent, for: .normal)
                let peerLabel: String
                if let chatPeer = self.initialScope.chatScope?.peerID, ref.peerID == chatPeer, let sourceTitle {
                    peerLabel = sourceTitle
                } else {
                    peerLabel = String(ref.peerID)
                }
                let title: String
                if let threadID = ref.threadID {
                    title = RGAppStrings.Ray.Panel.sourceChatTopicFormat(peer: peerLabel, thread: String(threadID), message: String(ref.messageID))
                } else {
                    title = RGAppStrings.Ray.Panel.sourceChatFormat(peer: peerLabel, message: String(ref.messageID))
                }
                button.setTitle("[\(index + 1)]  " + title, for: .normal)
                button.accessibilityIdentifier = "ray.panel.source.\(ref.peerID).\(ref.messageID)"
                button.accessibilityHint = RGAppStrings.Ray.Panel.sourcesTitle
                button.onTap = { [weak self] in
                    self?.telegramLinkTapped(ref)
                }
                self.sourcesStack.addArrangedSubview(button)
            }
            for (index, ref) in state.archiveSources.enumerated() {
                let button = RGRayClosureButton(type: .system)
                button.titleLabel?.font = RGRayPanelTypography.font(.footnote, weight: .medium)
                button.titleLabel?.adjustsFontForContentSizeCategory = true
                button.titleLabel?.numberOfLines = 0
                button.contentHorizontalAlignment = .leading
                button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
                button.setTitleColor(accent, for: .normal)
                button.setTitle("[\(state.sources.count + index + 1)]  " + RGAppStrings.Ray.Panel.archiveSource(message: String(ref.sequence.value)), for: .normal)
                button.accessibilityIdentifier = "ray.panel.archiveSource.\(ref.sessionID.rawValue).\(ref.sequence.value)"
                button.accessibilityHint = RGAppStrings.Ray.Panel.archiveSourceHint
                button.onTap = { [weak self] in
                    self?.archiveLinkTapped(ref)
                }
                self.sourcesStack.addArrangedSubview(button)
            }
        }
    }

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === self.scrollView { self.updateLatestButton() }
    }

    private func updateLatestButton() {
        let hidden = self.scrollView.bounds.height < 132 || !self.intro.isHidden
            || self.consentGateVisible || self.currentState.hasPendingApproval || self.isNearBottom()
        if self.latestButton.isHidden != hidden {
            self.latestButton.isHidden = hidden
            self.latestButton.setNeedsLayout()
        }
    }

    @objc private func jumpToLatest() {
        self.scrollToBottom(animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func isNearBottom() -> Bool {
        let contentHeight = self.scrollView.contentSize.height
        let visibleBottom = self.scrollView.contentOffset.y + self.scrollView.bounds.height
        return contentHeight <= 0.0 || visibleBottom >= contentHeight - 60.0
    }

    private func scrollToBottom(animated: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.intro.isHidden, !self.consentGateVisible else { return }
            self.view.layoutIfNeeded()
            let maxOffset = max(0.0, self.scrollView.contentSize.height - self.scrollView.bounds.height + self.scrollView.adjustedContentInset.bottom)
            if maxOffset > 0.0 {
                self.scrollView.setContentOffset(CGPoint(x: 0.0, y: maxOffset), animated: animated && !UIAccessibility.isReduceMotionEnabled)
            }
        }
    }

    // MARK: Text mapping

    private func scopeNoteText(_ note: RGRayScopeNote) -> String {
        switch note {
        case .chatProtected:
            return RGAppStrings.Ray.Panel.noteChatProtected
        case .chatNotAllowed:
            return RGAppStrings.Ray.Panel.noteChatNotAllowed
        case .contextTransferDisabled:
            return RGAppStrings.Ray.Panel.noteTransferDisabled
        case .noChatContext:
            return RGAppStrings.Ray.Panel.noContext
        case .chatUnavailable:
            return RGAppStrings.Ray.Panel.noteChatUnavailable
        }
    }

    private func activityText(_ activity: RayAgentActivity) -> String {
        switch activity {
        case .searchingMessages:
            return RGAppStrings.Ray.Panel.activitySearchingMessages
        case .readingHistory:
            return RGAppStrings.Ray.Panel.activityReadingHistory
        case .analyzing:
            return RGAppStrings.Ray.Panel.activityAnalyzing
        case .preparingReply:
            return RGAppStrings.Ray.Panel.activityPreparingReply
        case .waitingApproval:
            return RGAppStrings.Ray.Panel.activityWaitingApproval
        case .executingAction:
            return RGAppStrings.Ray.Panel.activityExecutingAction
        case .finished:
            return RGAppStrings.Ray.Panel.activityFinished
        case .failed:
            return RGAppStrings.Ray.Panel.activityFailed
        case .cancelled:
            return RGAppStrings.Ray.Panel.statusStopped
        }
    }

    private func toolStatusText(_ tool: RGRayToolActivity) -> String {
        switch tool.status {
        case .started:
            return RGAppStrings.Ray.Tool.started
        case .ok:
            return RGAppStrings.Ray.Tool.ok
        case .error:
            return (tool.name.hasPrefix("tg_") ? RGAppStrings.Ray.Tool.unknown : RGAppStrings.Ray.Tool.error)
        case .denied:
            return RGAppStrings.Ray.Tool.denied
        case .timeout:
            return (tool.name.hasPrefix("tg_") ? RGAppStrings.Ray.Tool.unknown : RGAppStrings.Ray.Tool.timeout)
        case .unavailable:
            return (tool.name.hasPrefix("tg_") ? RGAppStrings.Ray.Tool.unknown : RGAppStrings.Ray.Tool.unavailable)
        case .interrupted:
            return (tool.name.hasPrefix("tg_") ? RGAppStrings.Ray.Tool.unknown : RGAppStrings.Ray.Tool.interrupted)
        }
    }

    private func failureText(_ failure: RayFailure) -> String {
        switch failure.reason {
        case .configuration:
            switch failure.message {
            case RGRayChatConversation.FailureCode.skill:
                return RGAppStrings.Ray.Skills.unavailable
            case "mediaUnavailable": return RGAppStrings.Ray.Media.unavailable
            case "speechUnavailable": return RGAppStrings.Ray.Media.speechError
            case "analysisUnavailable": return RGAppStrings.Ray.Media.analysisHint
            case RGRayChatConversation.FailureCode.disabled:
                return RGAppStrings.Ray.Chat.disabled
            case RGRayChatConversation.FailureCode.noProfile:
                return RGAppStrings.Ray.Chat.noProfile
            case RGRayChatConversation.FailureCode.noKey:
                return RGAppStrings.Ray.Chat.noKey
            case RGRayChatConversation.FailureCode.invalidURL:
                return RGAppStrings.Ray.Settings.invalidUrl
            case "proxy":
                return RGAppStrings.Ray.Error.proxy
            default:
                return RGAppStrings.Ray.Error.configuration
            }
        case .provider:
            return RGAppStrings.Ray.Error.generic
        case .invalidResponse:
            return RGAppStrings.Ray.Error.invalidResponse
        case .unauthorized:
            return RGAppStrings.Ray.Error.unauthorized
        case .rateLimited:
            return RGAppStrings.Ray.Error.rateLimited
        case .modelUnavailable:
            return RGAppStrings.Ray.Error.modelUnavailable
        case .timeout:
            return RGAppStrings.Ray.Error.timeout
        case .contextOverflow:
            return RGAppStrings.Ray.Chat.contextOverflow
        case .budgetExhausted:
            return RGAppStrings.Ray.Chat.budget
        case .loopGuard:
            return RGAppStrings.Ray.Chat.loopGuard
        case .interrupted:
            return RGAppStrings.Ray.Chat.interrupted
        case .cancelled:
            return RGAppStrings.Ray.Error.cancelled
        case .storage:
            return RGAppStrings.Ray.Error.storage
        }
    }
}
