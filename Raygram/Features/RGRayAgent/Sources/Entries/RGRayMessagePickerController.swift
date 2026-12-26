import Foundation
import UIKit
import Display
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import SwiftSignalKit
import ComponentFlow
import GlassBackgroundComponent
import RGCore
import RGFeaturesShared
import RayContracts

private struct RGRayMessagePickerRow {
    let message: Message
    let snippet: String
    let dateText: String
}

/// Picks recent local messages of one chat/topic and opens Ray with the selected messages. No
/// message is read for protected or secret chats (the picker shows the empty state instead).
@MainActor
public final class RGRayMessagePickerController: ViewController, UITableViewDataSource, UITableViewDelegate {
    private enum State {
        case loading
        case loaded
        case empty
        case failed
    }

    private enum LoadError: Error {
        case timeout
    }

    private let context: AccountContext
    private let accountID: RGAccountID
    private let peerID: Int64
    private let threadID: Int64?
    private weak var returnPresenter: ViewController?

    private let headerView = RGRayMessagePickerHeaderView()
    private let headerStack = UIStackView()
    private let cancelButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    private let doneButton = UIButton(type: .system)
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let statusStack = UIStackView()
    private let activityIndicator = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let dateFormatter = DateFormatter()

    private var rows: [RGRayMessagePickerRow] = []
    private var selectedIDs = Set<MessageId>()
    private var state: State = .loading
    private var loadDisposable: Disposable?
    private var loadGeneration: Int = 0
    private var appliedTheme: PresentationTheme?
    private var didSetup = false

    public init(context: AccountContext, accountID: RGAccountID, peerID: Int64, threadID: Int64?) {
        self.context = context
        self.accountID = accountID
        self.peerID = peerID
        self.threadID = threadID
        super.init(navigationBarPresentationData: nil)
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    public static func present(context: AccountContext, accountID: RGAccountID, peerID: Int64, threadID: Int64?, from: ViewController? = nil) {
        let presenter = from ?? rgRayRootViewController(context, excluding: nil)
        guard let presenter else {
            return
        }
        let controller = RGRayMessagePickerController(context: context, accountID: accountID, peerID: peerID, threadID: threadID)
        controller.returnPresenter = presenter
        presenter.present(
            controller,
            in: .window(.root),
            with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet)
        )
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        self.view.accessibilityIdentifier = "rg.ray.picker"
        self.title = RGAppStrings.Ray.Entry.pickerTitle

        self.dateFormatter.locale = Locale(identifier: RGLocalization.shared.languageCode)
        self.dateFormatter.dateStyle = .short
        self.dateFormatter.timeStyle = .short

        self.configureHeader()
        self.configureTable()
        self.configureStatus()
        self.didSetup = true
        self.applyTheme()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(self.reduceTransparencyChanged),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            object: nil
        )
        self.startLoading()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if self.didSetup {
            self.applyTheme()
        }
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        self.stopLoading()
    }

    // MARK: - UI

    private func configureHeader() {
        self.headerView.translatesAutoresizingMaskIntoConstraints = false
        self.headerView.accessibilityIdentifier = "rg.ray.picker.header"
        self.view.addSubview(self.headerView)

        self.titleLabel.text = RGAppStrings.Ray.Entry.pickerTitle
        self.titleLabel.textAlignment = .center
        self.titleLabel.numberOfLines = 1
        self.titleLabel.lineBreakMode = .byTruncatingTail
        self.titleLabel.adjustsFontForContentSizeCategory = true
        self.titleLabel.adjustsFontSizeToFitWidth = true
        self.titleLabel.minimumScaleFactor = 0.7
        self.titleLabel.accessibilityTraits = .header
        self.titleLabel.accessibilityIdentifier = "rg.ray.picker.title"
        self.titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        self.cancelButton.setTitle(RGAppStrings.Ray.Entry.pickerCancel, for: .normal)
        self.cancelButton.titleLabel?.adjustsFontForContentSizeCategory = true
        self.cancelButton.titleLabel?.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont.systemFont(ofSize: 17.0, weight: .regular))
        self.cancelButton.accessibilityIdentifier = "rg.ray.picker.cancel"
        self.cancelButton.addTarget(self, action: #selector(self.cancelTapped), for: .touchUpInside)
        self.cancelButton.setContentHuggingPriority(.required, for: .horizontal)
        self.cancelButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        self.cancelButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44.0).isActive = true

        self.doneButton.setTitle(RGAppStrings.Ray.Entry.pickerDone, for: .normal)
        self.doneButton.titleLabel?.adjustsFontForContentSizeCategory = true
        self.doneButton.titleLabel?.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont.systemFont(ofSize: 17.0, weight: .semibold))
        self.doneButton.accessibilityIdentifier = "rg.ray.picker.done"
        self.doneButton.addTarget(self, action: #selector(self.doneTapped), for: .touchUpInside)
        self.doneButton.setContentHuggingPriority(.required, for: .horizontal)
        self.doneButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        self.doneButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44.0).isActive = true

        self.headerStack.axis = .horizontal
        self.headerStack.alignment = .center
        self.headerStack.spacing = 8.0
        self.headerStack.translatesAutoresizingMaskIntoConstraints = false
        self.headerStack.addArrangedSubview(self.cancelButton)
        self.headerStack.addArrangedSubview(self.titleLabel)
        self.headerStack.addArrangedSubview(self.doneButton)
        self.cancelButton.widthAnchor.constraint(equalTo: self.doneButton.widthAnchor).isActive = true
        self.headerView.addSubview(self.headerStack)

        let safe = self.view.safeAreaLayoutGuide
        let leading = self.headerView.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 12.0)
        let trailing = self.headerView.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -12.0)
        let centerX = self.headerView.centerXAnchor.constraint(equalTo: safe.centerXAnchor)
        let maxWidth = self.headerView.widthAnchor.constraint(lessThanOrEqualToConstant: 560.0)
        let preferredWidth = self.headerView.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -24.0)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            self.headerStack.leadingAnchor.constraint(equalTo: self.headerView.leadingAnchor, constant: 8.0),
            self.headerStack.trailingAnchor.constraint(equalTo: self.headerView.trailingAnchor, constant: -8.0),
            self.headerStack.topAnchor.constraint(equalTo: self.headerView.topAnchor, constant: 6.0),
            self.headerStack.bottomAnchor.constraint(equalTo: self.headerView.bottomAnchor, constant: -6.0),
            self.headerView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12.0),
            leading,
            trailing,
            centerX,
            maxWidth,
            preferredWidth
        ])
    }

    private func configureTable() {
        self.tableView.translatesAutoresizingMaskIntoConstraints = false
        self.tableView.dataSource = self
        self.tableView.delegate = self
        self.tableView.backgroundColor = .clear
        self.tableView.separatorStyle = .singleLine
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 72.0
        self.tableView.allowsMultipleSelection = false
        self.tableView.tableFooterView = UIView()
        self.tableView.accessibilityIdentifier = "rg.ray.picker.table"
        self.tableView.register(RGRayMessagePickerCell.self, forCellReuseIdentifier: "RGRayMessagePickerCell")
        self.view.addSubview(self.tableView)

        let safe = self.view.safeAreaLayoutGuide
        let leading = self.tableView.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 12.0)
        let trailing = self.tableView.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -12.0)
        let centerX = self.tableView.centerXAnchor.constraint(equalTo: safe.centerXAnchor)
        let maxWidth = self.tableView.widthAnchor.constraint(lessThanOrEqualToConstant: 640.0)
        let preferredWidth = self.tableView.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -24.0)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            self.tableView.topAnchor.constraint(equalTo: self.headerView.bottomAnchor, constant: 12.0),
            self.tableView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            leading,
            trailing,
            centerX,
            maxWidth,
            preferredWidth
        ])
    }

    private func configureStatus() {
        self.statusStack.axis = .vertical
        self.statusStack.alignment = .center
        self.statusStack.spacing = 10.0
        self.statusStack.translatesAutoresizingMaskIntoConstraints = false
        self.statusStack.isUserInteractionEnabled = false

        self.activityIndicator.hidesWhenStopped = true
        self.activityIndicator.isAccessibilityElement = false

        self.statusLabel.textAlignment = .center
        self.statusLabel.numberOfLines = 0
        self.statusLabel.adjustsFontForContentSizeCategory = true
        self.statusLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont.systemFont(ofSize: 16.0, weight: .regular))
        self.statusLabel.accessibilityIdentifier = "rg.ray.picker.status"

        self.statusStack.addArrangedSubview(self.activityIndicator)
        self.statusStack.addArrangedSubview(self.statusLabel)
        self.view.addSubview(self.statusStack)

        NSLayoutConstraint.activate([
            self.statusStack.centerXAnchor.constraint(equalTo: self.tableView.centerXAnchor),
            self.statusStack.centerYAnchor.constraint(equalTo: self.tableView.centerYAnchor),
            self.statusStack.leadingAnchor.constraint(greaterThanOrEqualTo: self.tableView.leadingAnchor, constant: 16.0),
            self.statusStack.trailingAnchor.constraint(lessThanOrEqualTo: self.tableView.trailingAnchor, constant: -16.0)
        ])
    }

    private func applyTheme() {
        let theme = RGRayUISupport.theme(self.context)
        self.appliedTheme = theme
        RGRayUISupport.applyBackground(self.view, theme: theme)
        self.headerView.apply(theme: theme)

        self.titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: UIFont.systemFont(ofSize: 17.0, weight: .semibold))
        self.titleLabel.textColor = theme.rootController.navigationBar.primaryTextColor
        let accent = theme.rootController.navigationBar.accentTextColor
        self.cancelButton.setTitleColor(accent, for: .normal)
        self.cancelButton.setTitleColor(accent.withAlphaComponent(0.45), for: .disabled)
        self.doneButton.setTitleColor(accent, for: .normal)
        self.doneButton.setTitleColor(accent.withAlphaComponent(0.45), for: .disabled)
        self.tableView.separatorColor = theme.list.itemBlocksSeparatorColor
        self.statusLabel.textColor = theme.list.itemSecondaryTextColor
        self.activityIndicator.color = theme.list.itemSecondaryTextColor

        self.tableView.reloadData()
        self.updateStatus()
    }

    private func updateStatus() {
        switch self.state {
        case .loading:
            self.statusLabel.text = RGAppStrings.Ray.Entry.pickerLoading
            self.activityIndicator.startAnimating()
            self.statusStack.isHidden = false
            self.tableView.accessibilityElementsHidden = true
        case .empty:
            self.statusLabel.text = RGAppStrings.Ray.Entry.pickerEmpty
            self.activityIndicator.stopAnimating()
            self.statusStack.isHidden = false
            self.tableView.accessibilityElementsHidden = true
        case .failed:
            self.statusLabel.text = RGAppStrings.Ray.Entry.pickerError
            self.activityIndicator.stopAnimating()
            self.statusStack.isHidden = false
            self.tableView.accessibilityElementsHidden = true
        case .loaded:
            self.statusLabel.text = nil
            self.activityIndicator.stopAnimating()
            self.statusStack.isHidden = true
            self.tableView.accessibilityElementsHidden = false
        }
        self.updateDoneButton()
    }

    private func updateDoneButton() {
        self.doneButton.isEnabled = self.state == .loaded && !self.selectedIDs.isEmpty
    }

    // MARK: - Loading

    private func startLoading() {
        self.stopLoading()
        let generation = self.loadGeneration
        self.state = .loading
        self.rows = []
        self.selectedIDs.removeAll()
        self.tableView.reloadData()
        self.updateStatus()

        let peerId = PeerId(self.peerID)
        if peerId.namespace == Namespaces.Peer.SecretChat || RGRaySettings.excludedPeers.value(for: self.accountID).contains(peerId.rgKey) || RGChatProtection.isProtected(account: self.accountID, peerId: peerId) {
            self.state = .empty
            self.updateStatus()
            return
        }

        let threadID = self.threadID
        let postbox = self.context.account.postbox
        let views = postbox.aroundMessageHistoryViewForLocation(
            .peer(peerId: peerId, threadId: threadID),
            anchor: .upperBound,
            ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: Set<MessageId>(),
            count: 60,
            fixedCombinedReadStates: nil,
            topTaggedMessageIdNamespaces: Set(),
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            namespaces: .not(Namespaces.Message.allNonRegular),
            orderStatistics: []
        )
        let signal: Signal<[Message], LoadError> = views
        |> mapToSignal { view, _, _ -> Signal<[Message], NoError> in
            var messages: [Message] = []
            for entry in view.entries {
                let message = entry.message
                if message.id.peerId == peerId {
                    messages.append(message)
                }
            }
            if !messages.isEmpty {
                return .single(messages)
            }
            if !view.isLoading {
                return .single([])
            }
            return .complete()
        }
        |> take(1)
        |> castError(LoadError.self)
        |> timeout(12.0, queue: Queue.mainQueue(), alternate: .fail(.timeout))
        |> deliverOnMainQueue

        self.loadDisposable = signal.start(next: { [weak self] messages in
            MainActor.assumeIsolated {
                guard let self else {
                    return
                }
                self.finishLoading(messages: messages, generation: generation)
            }
        }, error: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else {
                    return
                }
                self.failLoading(generation: generation)
            }
        })
    }

    private func stopLoading() {
        self.loadDisposable?.dispose()
        self.loadDisposable = nil
        self.loadGeneration += 1
    }

    private func finishLoading(messages: [Message], generation: Int) {
        guard generation == self.loadGeneration else {
            return
        }
        let peerId = PeerId(self.peerID)
        var seen = Set<MessageId>()
        var loaded: [Message] = []
        for message in messages where message.id.peerId == peerId {
            if message.isCopyProtected() || message.containsSecretMedia {
                continue
            }
            if seen.insert(message.id).inserted {
                loaded.append(message)
            }
        }
        loaded.sort { lhs, rhs in
            if lhs.id.id != rhs.id.id {
                return lhs.id.id > rhs.id.id
            }
            if lhs.id.namespace != rhs.id.namespace {
                return lhs.id.namespace > rhs.id.namespace
            }
            return lhs.timestamp > rhs.timestamp
        }

        var newRows: [RGRayMessagePickerRow] = []
        for message in loaded {
            let trimmed = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let snippet = String(trimmed.prefix(160))
            let dateText = self.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)))
            newRows.append(RGRayMessagePickerRow(message: message, snippet: snippet, dateText: dateText))
        }
        self.rows = newRows
        self.state = newRows.isEmpty ? .empty : .loaded
        self.updateStatus()
        self.tableView.reloadData()
    }

    private func failLoading(generation: Int) {
        guard generation == self.loadGeneration else {
            return
        }
        self.rows = []
        self.selectedIDs.removeAll()
        self.state = .failed
        self.updateStatus()
        self.tableView.reloadData()
    }

    // MARK: - Actions

    @objc private func cancelTapped() {
        self.stopLoading()
        self.dismiss(completion: nil)
    }

    @objc private func doneTapped() {
        guard self.state == .loaded, !self.selectedIDs.isEmpty else {
            return
        }
        let refs = self.selectedRefs()
        guard !refs.isEmpty else {
            return
        }
        let context = self.context
        let accountID = self.accountID
        let peerID = self.peerID
        let threadID = self.threadID
        let presenter = self.returnPresenter ?? rgRayRootViewController(context, excluding: self)
        self.stopLoading()
        // Display's dismiss(completion:) calls the completion synchronously before the sheet/pop
        // animation ends, so present the panel after the animation from the original presenter.
        self.dismiss(completion: nil)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            let scope = RGRayChatScope(
                accountID: RayAccountID(accountID.stringValue),
                peerID: peerID,
                threadID: threadID,
                selectedMessages: refs
            )
            RGRayPanelController.present(context: context, scope: .chat(scope), from: presenter)
        }
    }

    @objc private func reduceTransparencyChanged() {
        self.applyTheme()
        self.headerView.setNeedsLayout()
    }

    private func selectedRefs() -> [RayTelegramMessageRef] {
        let peerId = PeerId(self.peerID)
        let rayAccountID = RayAccountID(self.accountID.stringValue)
        let threadID = self.threadID
        var refs: [RayTelegramMessageRef] = []
        for id in self.selectedIDs where id.peerId == peerId {
            refs.append(RayTelegramMessageRef(
                accountID: rayAccountID,
                peerID: self.peerID,
                namespace: id.namespace,
                messageID: id.id,
                threadID: threadID
            ))
        }
        refs.sort { lhs, rhs in
            if lhs.messageID != rhs.messageID {
                return lhs.messageID < rhs.messageID
            }
            if lhs.namespace != rhs.namespace {
                return lhs.namespace < rhs.namespace
            }
            return lhs.peerID < rhs.peerID
        }
        return refs
    }

    // MARK: - UITableViewDataSource

    public func numberOfSections(in tableView: UITableView) -> Int {
        return 1
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.rows.count
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard indexPath.row < self.rows.count else {
            return UITableViewCell()
        }
        let row = self.rows[indexPath.row]
        let cell = tableView.dequeueReusableCell(withIdentifier: "RGRayMessagePickerCell", for: indexPath) as! RGRayMessagePickerCell
        let theme = self.appliedTheme ?? RGRayUISupport.theme(self.context)
        let isSelected = self.selectedIDs.contains(row.message.id)
        cell.configure(row: row, isSelected: isSelected, theme: theme)
        cell.accessibilityIdentifier = "rg.ray.picker.cell.\(row.message.id.namespace):\(row.message.id.id)"
        return cell
    }

    // MARK: - UITableViewDelegate

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        guard indexPath.row < self.rows.count else {
            return
        }
        let row = self.rows[indexPath.row]
        let id = row.message.id
        if self.selectedIDs.contains(id) {
            self.selectedIDs.remove(id)
        } else {
            self.selectedIDs.insert(id)
        }
        let theme = self.appliedTheme ?? RGRayUISupport.theme(self.context)
        let isSelected = self.selectedIDs.contains(id)
        if let cell = tableView.cellForRow(at: indexPath) as? RGRayMessagePickerCell {
            cell.configure(row: row, isSelected: isSelected, theme: theme)
        }
        self.updateDoneButton()
    }
}

// MARK: - Header glass

private final class RGRayMessagePickerHeaderView: UIView {
    private let glass = GlassBackgroundView()
    private var isDark = false
    private var fallbackColor: UIColor = .secondarySystemBackground

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.cornerCurve = .continuous
        self.glass.isUserInteractionEnabled = false
        self.addSubview(self.glass)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(theme: PresentationTheme) {
        self.isDark = theme.overallDarkAppearance
        self.fallbackColor = theme.list.itemBlocksBackgroundColor
        self.setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        if bounds.width <= 0.0 || bounds.height <= 0.0 {
            return
        }
        let reduceTransparency = UIAccessibility.isReduceTransparencyEnabled
        let radius = bounds.height / 2.0
        self.layer.cornerRadius = radius
        self.backgroundColor = reduceTransparency ? self.fallbackColor : .clear
        self.glass.isHidden = reduceTransparency
        self.glass.frame = bounds
        if !reduceTransparency {
            self.glass.update(
                size: bounds.size,
                cornerRadius: radius,
                isDark: self.isDark,
                tintColor: .init(kind: .panel),
                isInteractive: false,
                isVisible: true,
                transition: .immediate
            )
        }
    }
}

// MARK: - Cell

private final class RGRayMessagePickerCell: UITableViewCell {
    private let snippetLabel = UILabel()
    private let dateLabel = UILabel()
    private let stack = UIStackView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        self.backgroundColor = .clear
        self.contentView.backgroundColor = .clear
        self.selectionStyle = .default
        self.isAccessibilityElement = true

        self.snippetLabel.numberOfLines = 2
        self.snippetLabel.lineBreakMode = .byTruncatingTail
        self.snippetLabel.adjustsFontForContentSizeCategory = true
        self.snippetLabel.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont.systemFont(ofSize: 16.0, weight: .regular))

        self.dateLabel.numberOfLines = 1
        self.dateLabel.lineBreakMode = .byTruncatingTail
        self.dateLabel.adjustsFontForContentSizeCategory = true
        self.dateLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: UIFont.systemFont(ofSize: 12.0, weight: .regular))

        self.stack.axis = .vertical
        self.stack.spacing = 4.0
        self.stack.translatesAutoresizingMaskIntoConstraints = false
        self.stack.addArrangedSubview(self.snippetLabel)
        self.stack.addArrangedSubview(self.dateLabel)
        self.contentView.addSubview(self.stack)

        NSLayoutConstraint.activate([
            self.stack.leadingAnchor.constraint(equalTo: self.contentView.leadingAnchor, constant: 4.0),
            self.stack.trailingAnchor.constraint(equalTo: self.contentView.trailingAnchor, constant: -4.0),
            self.stack.topAnchor.constraint(equalTo: self.contentView.topAnchor, constant: 10.0),
            self.stack.bottomAnchor.constraint(equalTo: self.contentView.bottomAnchor, constant: -10.0)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(row: RGRayMessagePickerRow, isSelected: Bool, theme: PresentationTheme) {
        self.snippetLabel.text = row.snippet
        self.dateLabel.text = row.dateText
        self.snippetLabel.textColor = theme.list.itemPrimaryTextColor
        self.dateLabel.textColor = theme.list.itemSecondaryTextColor
        self.tintColor = theme.list.itemAccentColor
        self.accessoryType = isSelected ? .checkmark : .none
        self.accessibilityLabel = row.snippet.isEmpty ? row.dateText : row.snippet + ", " + row.dateText
        if isSelected {
            self.accessibilityTraits = [.button, .selected]
        } else {
            self.accessibilityTraits = .button
        }
    }
}

/// The root navigation controller is `TelegramRootController` (a `NavigationController`, not a
/// `ViewController`), so a modal sheet is presented from the top `ViewController` in its stack.
@MainActor
private func rgRayRootViewController(_ context: AccountContext, excluding excluded: UIViewController?) -> ViewController? {
    guard let root = context.sharedContext.mainWindow?.viewController else {
        return nil
    }
    if let navigationController = root as? NavigationController {
        for controller in navigationController.viewControllers.reversed() {
            if let excluded, controller === excluded {
                continue
            }
            if let controller = controller as? ViewController {
                return controller
            }
        }
    }
    if let controller = root as? ViewController, controller !== excluded {
        return controller
    }
    return nil
}
