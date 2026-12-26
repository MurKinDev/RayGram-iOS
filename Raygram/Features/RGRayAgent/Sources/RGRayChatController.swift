import Foundation
import UIKit
import AccountContext
import TelegramCore
import Display
import TelegramPresentationData
import RGCore
import RayContracts
import RayProviders
import RayCore
import RayStorage

private struct RGRayChatItem {
    enum Kind {
        case user
        case assistant
        case tool
        case system
    }

    var kind: Kind
    var text: String
    var secondary: String?
}

/// The Ray dialog. It uses the active connection profile and the real runner; tool calls and their
/// safe results are shown as they happen. Closing the screen does not cancel the turn; the stop
/// button does.
@MainActor
public final class RGRayChatController: ViewController, UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate {
    private let context: AccountContext
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let inputField = UITextField()
    private let sendButton = UIButton(type: .system)
    private let stopButton = UIButton(type: .system)

    private var items: [RGRayChatItem] = []
    private var profile: RayProfile
    private let modelChanged: (String) -> Void
    private var storage: RayStorage?
    private var memoryStore: RayMemoryConversationStore?
    private var sessionID: RaySessionID?
    private var sessions: [RaySession] = []
    private var secret: String?
    private var basePath = ""
    private var activeTask: Task<Void, Never>?
    private var running = false
    private var loadTask: Task<Void, Never>?
    private var profileScope: RaySessionScope?
    private var activeToken: Int = -1
    private var lastUsage: RayUsage?
    private var cancelledByUser = false

    public init(context: AccountContext, profile: RayProfile, modelChanged: @escaping (String) -> Void) {
        self.context = context
        self.profile = profile
        self.modelChanged = modelChanged
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: context.sharedContext.currentPresentationData.with { $0 }))
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()

        self.navigationItem.title = RGAppStrings.Ray.Chat.title
        self.navigationItem.rightBarButtonItems = [
            UIBarButtonItem(title: "+", style: .plain, target: self, action: #selector(self.newDialog)),
            UIBarButtonItem(title: RGAppStrings.Ray.Chat.sessions, style: .plain, target: self, action: #selector(self.showSessions)),
            UIBarButtonItem(title: RGAppStrings.Ray.Settings.model, style: .plain, target: self, action: #selector(self.chooseModel))
        ]

        let theme = RGRayUISupport.theme(self.context)
        RGRayUISupport.applyBackground(self.view, theme: theme)

        self.tableView.dataSource = self
        self.tableView.delegate = self
        self.tableView.rowHeight = UITableView.automaticDimension
        self.tableView.estimatedRowHeight = 60.0
        self.tableView.separatorStyle = .none
        self.tableView.backgroundColor = theme.list.plainBackgroundColor
        self.tableView.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(self.tableView)

        self.inputField.delegate = self
        self.inputField.placeholder = RGAppStrings.Ray.Chat.placeholder
        self.inputField.font = Font.regular(17.0)
        self.inputField.textColor = theme.list.itemPrimaryTextColor
        self.inputField.tintColor = theme.list.itemAccentColor
        self.inputField.backgroundColor = theme.list.itemBlocksBackgroundColor
        self.inputField.layer.cornerRadius = 18.0
        self.inputField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        self.inputField.leftViewMode = .always
        self.inputField.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        self.inputField.rightViewMode = .always
        self.inputField.heightAnchor.constraint(equalToConstant: 40.0).isActive = true

        self.sendButton.setTitle(RGAppStrings.Ray.Chat.send, for: .normal)
        self.sendButton.titleLabel?.font = Font.medium(17.0)
        self.sendButton.setTitleColor(theme.list.itemAccentColor, for: .normal)
        self.sendButton.addTarget(self, action: #selector(self.sendTapped), for: .touchUpInside)

        self.stopButton.setTitle(RGAppStrings.Ray.Chat.stop, for: .normal)
        self.stopButton.titleLabel?.font = Font.medium(17.0)
        self.stopButton.setTitleColor(theme.list.itemDestructiveColor, for: .normal)
        self.stopButton.addTarget(self, action: #selector(self.stopTapped), for: .touchUpInside)

        let inputRow = UIStackView(arrangedSubviews: [self.inputField, self.sendButton, self.stopButton])
        inputRow.axis = .horizontal
        inputRow.spacing = 8.0
        inputRow.alignment = .center
        inputRow.translatesAutoresizingMaskIntoConstraints = false
        self.view.addSubview(inputRow)

        NSLayoutConstraint.activate([
            self.tableView.topAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.topAnchor),
            self.tableView.leadingAnchor.constraint(equalTo: self.view.leadingAnchor),
            self.tableView.trailingAnchor.constraint(equalTo: self.view.trailingAnchor),
            self.tableView.bottomAnchor.constraint(equalTo: inputRow.topAnchor, constant: -8.0),

            inputRow.leadingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.leadingAnchor, constant: 12.0),
            inputRow.trailingAnchor.constraint(equalTo: self.view.safeAreaLayoutGuide.trailingAnchor, constant: -12.0),
            inputRow.bottomAnchor.constraint(equalTo: self.view.keyboardLayoutGuide.topAnchor, constant: -8.0)
        ])

        self.updateRunningState()
        self.load()
    }

    // MARK: - Loading

    private func load() {
        self.loadTask?.cancel()
        self.basePath = self.context.account.basePath
        let accountID = self.context.account.id.rg
        RGRayRuntime.shared.activate(context: self.context)
        self.sendButton.isEnabled = false
        self.loadTask = Task { [weak self] in
            guard let self else { return }
            guard RGRaySettings.isEnabled.value(for: accountID) else {
                self.appendSystem(RGAppStrings.Ray.Chat.disabled)
                return
            }
            do {
                self.storage = try await RGRayRuntime.shared.storage(accountID: accountID, basePath: self.basePath)
                guard !Task.isCancelled, RGRayRuntime.shared.generation(accountID: accountID) >= 0 else { return }
                self.apply(profile: self.profile, accountID: accountID)
                try await self.restoreSession(accountID: accountID)
                self.sendButton.isEnabled = true
            } catch let failure as RayStorageFailure {
                self.appendSystem(RGAppStrings.Ray.Error.storage)
                self.appendSystem(failure.localizedDescription)
            } catch {
                self.appendSystem(RGAppStrings.Ray.Error.storage)
            }
            self.tableView.reloadData()
        }
    }

    private func apply(profile: RayProfile, accountID: RGAccountID) {
        self.profile = profile
        self.secret = RGRayRuntime.shared.secret(for: profile, accountID: accountID)
        self.navigationItem.title = RGAppStrings.Ray.Chat.title + " · " + profile.model
        if case let .success(url) = RayAPIURL.normalizeBaseURL(profile.baseURL) {
            self.profileScope = RaySessionScope(profile: profile, baseURL: url)
        } else {
            self.profileScope = nil
        }
        if self.secret?.isEmpty ?? true {
            self.appendSystem(RGAppStrings.Ray.Chat.noKey)
        }
    }

    private func restoreSession(accountID: RGAccountID) async throws {
        guard let storage = self.storage else { return }
        if RGRaySettings.keepHistory.value(for: accountID), let scope = self.profileScope {
            // Only dialogs of this profile and this normalized address are opened. Dialogs without
            // a scope (old rows) stay in the database but are never reattached implicitly.
            self.sessions = try await storage.listSessions(profileID: scope.profileID, baseURL: scope.baseURL)
                .filter { RGRaySessionDomain.isStandalone($0.id) }
            let active = RGRaySettings.activeSession.value(for: accountID)
            if let session = self.sessions.first(where: { $0.id.rawValue == active }) ?? self.sessions.first {
                self.sessionID = session.id
                let messages = try await storage.messages(in: session.id)
                self.items = messages.map { self.item(for: $0) }
            } else {
                self.sessionID = nil
            }
        } else if RGRaySettings.keepHistory.value(for: accountID) {
            // Configured history but no valid address: do not guess a scope.
            self.sessions = []
            self.sessionID = nil
        } else {
            self.sessions = []
            self.memoryStore = nil
        }
        if self.items.isEmpty {
            self.appendSystem(RGAppStrings.Ray.Chat.empty)
        }
        self.tableView.reloadData()
    }

    private func item(for message: RayMessage) -> RGRayChatItem {
        switch message.role {
        case .user:
            return RGRayChatItem(kind: .user, text: message.text, secondary: nil)
        case .assistant:
            return RGRayChatItem(kind: .assistant, text: message.text, secondary: nil)
        case .system:
            return RGRayChatItem(kind: .system, text: message.text, secondary: nil)
        case .tool:
            let result = message.toolResults.first
            return RGRayChatItem(kind: .tool, text: self.toolTitle(result), secondary: self.toolOutput(result))
        }
    }

    private func toolTitle(_ result: RayToolResult?) -> String {
        guard let result else { return RGAppStrings.Ray.Chat.toolResult(name: "tool") }
        return result.isError ? RGAppStrings.Ray.Chat.toolFailed(name: result.name) : RGAppStrings.Ray.Chat.toolResult(name: result.name)
    }

    private func toolOutput(_ result: RayToolResult?) -> String? {
        guard let result else { return nil }
        let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return String(text.prefix(1_500))
    }

    // MARK: - Sending

    @objc private func sendTapped() {
        guard !self.running, self.sendButton.isEnabled else { return }
        guard let text = self.inputField.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return
        }
        let accountID = self.context.account.id.rg
        guard RGRaySettings.isEnabled.value(for: accountID) else {
            self.appendSystem(RGAppStrings.Ray.Chat.disabled)
            return
        }
        let profile = self.profile
        guard self.profileScope != nil else {
            self.appendSystem(RGAppStrings.Ray.Settings.invalidUrl)
            return
        }
        guard self.secret?.isEmpty == false else {
            self.appendSystem(RGAppStrings.Ray.Chat.noKey)
            return
        }
        guard let storage = self.storage else {
            self.appendSystem(RGAppStrings.Ray.Error.storage)
            return
        }
        // Reserve the turn synchronously, before the first await, so a double tap and an earlier
        // cancelled turn cannot share one generation.
        guard !RGRayRuntime.shared.isBusy(accountID: accountID) else {
            self.appendSystem(RGAppStrings.Ray.Entry.busy)
            return
        }
        guard let reservation = RGRayRuntime.shared.beginTurn(accountID: accountID) else {
            self.appendSystem(RGAppStrings.Ray.Chat.noProfile)
            return
        }
        let token = reservation.token
        self.activeToken = token
        self.cancelledByUser = false
        self.running = true
        self.updateRunningState()
        self.inputField.text = ""
        self.inputField.resignFirstResponder()
        self.append(RGRayChatItem(kind: .user, text: text, secondary: nil))

        let keepHistory = RGRaySettings.keepHistory.value(for: accountID)
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                RGRayRuntime.shared.finishTurn(accountID: accountID, generation: token)
                self.finishOwnTurn(token: token)
            }
            do {
                await reservation.previous?.value
                try Task.checkCancellation()
                let sessionID = try await self.ensureSession(accountID: accountID, storage: storage, profile: profile, keepHistory: keepHistory, token: token)
                try Task.checkCancellation()
                guard self.owns(token, accountID: accountID) else { return }
                let store: RayConversationStore
                if keepHistory {
                    store = storage
                } else if let memoryStore = self.memoryStore {
                    store = memoryStore
                } else {
                    let created = RGRayRuntime.shared.memoryStore(accountID: accountID, sessionID: sessionID)
                    self.memoryStore = created
                    store = created
                }
                let runner = try RGRayRuntime.shared.makeRunner(profile: profile, store: store, accountID: accountID, retention: keepHistory ? .persistent : .ephemeral)
                await self.consume(runner: runner, sessionID: sessionID, text: text, accountID: accountID, token: token)
            } catch let failure as RayProviderFailure {
                if self.owns(token, accountID: accountID) { self.appendSystem(self.errorText(failure)) }
            } catch {
                if self.owns(token, accountID: accountID) { self.appendSystem(RGAppStrings.Ray.Error.storage) }
            }
        }
        self.activeTask = task
        RGRayRuntime.shared.registerActiveTurn(accountID: accountID, generation: token, task: task)
    }

    private func owns(_ token: Int, accountID: RGAccountID) -> Bool {
        return self.activeToken == token && RGRayRuntime.shared.isCurrent(accountID: accountID, generation: token)
    }

    private func ensureSession(accountID: RGAccountID, storage: RayStorage, profile: RayProfile, keepHistory: Bool, token: Int) async throws -> RaySessionID {
        if let sessionID = self.sessionID {
            return sessionID
        }
        let number = self.sessions.count + 1
        let title = RGAppStrings.Ray.Chat.sessionTitle(number: String(number))
        let session = RaySession(
            id: RaySessionID("session-\(UUID().uuidString.lowercased())"),
            title: title,
            createdAt: Date(),
            updatedAt: Date(),
            retention: keepHistory ? .persistent : .ephemeral,
            messageCount: 0,
            profileID: profile.id,
            baseURL: self.profileScope?.baseURL
        )
        if keepHistory {
            try await storage.createSession(session)
            guard self.owns(token, accountID: accountID) else { throw CancellationError() }
            self.sessions.insert(session, at: 0)
            RGRaySettings.activeSession.set(session.id.rawValue, for: accountID)
        } else {
            let store = RGRayRuntime.shared.memoryStore(accountID: accountID, sessionID: session.id)
            try await store.createSession(session)
            guard self.owns(token, accountID: accountID) else { throw CancellationError() }
            self.memoryStore = store
        }
        self.sessionID = session.id
        return session.id
    }

    private func consume(runner: RayAgentRunner, sessionID: RaySessionID, text: String, accountID: RGAccountID, token: Int) async {
        self.navigationItem.prompt = RGAppStrings.Ray.Chat.thinking
        self.lastUsage = nil
        let operationID = RayUUIDGenerator().operationID()
        let (events, producer) = runner.startRun(sessionID: sessionID, userText: text, operationID: operationID)
        var sawFinish = false
        var assistantIndex: Int?
        var streamedText = ""
        do {
            for try await event in events {
                guard self.owns(token, accountID: accountID) else { break }
                switch event {
                case .iteration:
                    assistantIndex = nil
                    streamedText = ""
                case .activity, .approvalRequired, .approvalResolved, .compaction:
                    break
                case let .textDelta(delta):
                    streamedText += delta
                    if let index = assistantIndex, index < self.items.count {
                        self.items[index].text = streamedText
                        self.reloadItem(index)
                    } else {
                        assistantIndex = self.append(RGRayChatItem(kind: .assistant, text: streamedText, secondary: nil))
                    }
                case let .reasoningDelta(delta):
                    _ = delta
                case let .toolStarted(call):
                    self.append(RGRayChatItem(kind: .tool, text: RGAppStrings.Ray.Chat.toolCall(name: call.name), secondary: nil))
                case let .toolFinished(result):
                    self.append(RGRayChatItem(kind: .tool, text: self.toolTitle(result), secondary: self.toolOutput(result)))
                case let .usage(usage):
                    self.lastUsage = usage
                case let .finished(result):
                    sawFinish = true
                    self.finish(result: result, assistantIndex: assistantIndex, streamedText: streamedText)
                }
            }
            if !sawFinish && !self.cancelledByUser && self.owns(token, accountID: accountID) {
                self.appendSystem(RGAppStrings.Ray.Chat.interrupted)
            }
        } catch is CancellationError {
            if self.owns(token, accountID: accountID) {
                self.appendSystem(RGAppStrings.Ray.Chat.cancelled)
            }
        } catch let failure as RayFailure {
            if self.owns(token, accountID: accountID) {
                self.appendSystem(self.message(for: failure))
            }
        } catch {
            if self.owns(token, accountID: accountID) {
                self.appendSystem(RGAppStrings.Ray.Error.invalidResponse)
            }
        }
        // The stream consumer can end before cancellation has been persisted by the producer.
        producer.cancel()
        await producer.value
    }

    /// Clears the UI only for the turn that still owns it; a late answer of an old generation must
    /// not unlock the input of a newer turn.
    private func finishOwnTurn(token: Int) {
        guard self.activeToken == token else { return }
        self.activeToken = -1
        self.running = false
        self.updateRunningState()
        self.navigationItem.prompt = nil
        self.activeTask = nil
    }

    private func finish(result: RayTurnResult, assistantIndex: Int?, streamedText: String) {
        switch result.outcome {
        case .done:
            if let index = assistantIndex, index < self.items.count, !result.text.isEmpty {
                self.items[index].text = result.text
                self.reloadItem(index)
            } else if !result.text.isEmpty {
                _ = self.append(RGRayChatItem(kind: .assistant, text: result.text, secondary: nil))
            } else {
                self.appendSystem(RGAppStrings.Ray.Chat.emptyResponse)
            }
        case .cancelled:
            break
        case let .failed(failure):
            self.appendSystem(self.message(for: failure))
        }
        var secondary: [String] = []
        if let usage = self.lastUsage, usage.hasAnyValue {
            secondary.append(RGAppStrings.Ray.Chat.usage(input: String(usage.inputTokens), output: String(usage.outputTokens)))
        }
        let seconds = max(0, Int(result.finishedAt.timeIntervalSince(result.startedAt)))
        secondary.append(RGAppStrings.Ray.Chat.duration(seconds: String(seconds)))
        if !secondary.isEmpty {
            self.append(RGRayChatItem(kind: .system, text: secondary.joined(separator: " · "), secondary: nil))
        }
    }

    @objc private func stopTapped() {
        self.cancelledByUser = true
        RGRayRuntime.shared.cancelActiveTurn(accountID: self.context.account.id.rg)
        self.appendSystem(RGAppStrings.Ray.Chat.cancelled)
        self.activeToken = -1
        self.running = false
        self.updateRunningState()
        self.navigationItem.prompt = nil
        self.activeTask = nil
    }

    @objc private func newDialog() {
        self.cancelledByUser = true
        RGRayRuntime.shared.cancelActiveTurn(accountID: self.context.account.id.rg)
        self.activeToken = -1
        self.activeTask = nil
        self.running = false
        self.updateRunningState()
        self.navigationItem.prompt = nil
        self.items.removeAll()
        self.sessionID = nil
        self.memoryStore = nil
        self.lastUsage = nil
        let accountID = self.context.account.id.rg
        RGRaySettings.activeSession.set("", for: accountID)
        if !RGRaySettings.keepHistory.value(for: accountID) {
            self.appendSystem(RGAppStrings.Ray.Chat.temporary)
        } else {
            self.appendSystem(RGAppStrings.Ray.Chat.persistent)
        }
        self.tableView.reloadData()
    }

    @objc private func chooseModel() {
        let profile = self.profile
        guard case let .success(baseURL) = RayAPIURL.normalizeBaseURL(profile.baseURL) else { return }
        let accountID = self.context.account.id.rg
        let generation = RGRayRuntime.shared.generation(accountID: accountID)
        guard generation >= 0 else { return }
        let apiKey = self.secret ?? ""
        Task { [weak self] in
            guard let self else { return }
            do {
                let models = try await RayModelsService.fetch(baseURL: baseURL, apiKey: apiKey, transport: RGRayRuntime.shared.transportPolicy())
                guard RGRayRuntime.shared.isCurrent(accountID: accountID, generation: generation) else { return }
                let sheet = UIAlertController(title: RGAppStrings.Ray.Settings.model, message: nil, preferredStyle: .actionSheet)
                for model in models.prefix(50) {
                    sheet.addAction(UIAlertAction(title: model.id, style: .default, handler: { [weak self] _ in
                        guard let self else { return }
                        guard RGRayRuntime.shared.isCurrent(accountID: accountID, generation: generation) else { return }
                        var updated = profile
                        updated.model = model.id
                        self.profile = updated
                        self.navigationItem.title = RGAppStrings.Ray.Chat.title + " · " + model.id
                        self.modelChanged(model.id)
                    }))
                }
                sheet.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel, handler: nil))
                if let popover = sheet.popoverPresentationController {
                    popover.sourceView = self.view
                    popover.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1.0, height: 1.0)
                    popover.permittedArrowDirections = []
                }
                if models.isEmpty {
                    self.appendSystem(RGAppStrings.Ray.Settings.modelsEmpty)
                } else {
                    self.present(sheet, animated: true)
                }
            } catch {
                self.appendSystem(RGAppStrings.Ray.Settings.modelsFailed(error: self.errorText(error as? RayProviderFailure)))
            }
        }
    }

    @objc private func showSessions() {
        let accountID = self.context.account.id.rg
        guard RGRaySettings.keepHistory.value(for: accountID) else {
            self.appendSystem(RGAppStrings.Ray.Chat.temporary)
            return
        }
        Task { [weak self] in
            guard let self, let storage = self.storage else { return }
            guard let scope = self.profileScope,
                  let storedSessions = try? await storage.listSessions(profileID: scope.profileID, baseURL: scope.baseURL),
                  self.profileScope == scope, RGRayRuntime.shared.generation(accountID: accountID) >= 0 else { return }
            let sessions = storedSessions.filter { RGRaySessionDomain.isStandalone($0.id) }
            self.sessions = sessions
            let sheet = UIAlertController(title: RGAppStrings.Ray.Chat.sessions, message: nil, preferredStyle: .actionSheet)
            for session in sessions {
                sheet.addAction(UIAlertAction(title: session.title, style: .default, handler: { [weak self] _ in
                    guard let self else { return }
                    self.selectSession(session)
                }))
            }
            sheet.addAction(UIAlertAction(title: RGAppStrings.Ray.Chat.newDialog, style: .default, handler: { [weak self] _ in
                self?.newDialog()
            }))
            if let current = self.sessionID, !self.running {
                sheet.addAction(UIAlertAction(title: RGAppStrings.Ray.Chat.deleteSession, style: .destructive, handler: { [weak self] _ in
                    guard let self else { return }
                    Task {
                        guard self.sessionID == current, !self.running else { return }
                        do {
                            try await storage.deleteSession(id: current)
                        } catch {
                            self.appendSystem(RGAppStrings.Ray.Error.storage)
                            return
                        }
                        guard self.sessionID == current else { return }
                        if RGRaySettings.activeSession.value(for: accountID) == current.rawValue {
                            RGRaySettings.activeSession.set("", for: accountID)
                        }
                        self.sessionID = nil
                        self.items.removeAll()
                        self.appendSystem(RGAppStrings.Ray.Chat.empty)
                        self.tableView.reloadData()
                    }
                }))
            }
            sheet.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel, handler: nil))
            if let popover = sheet.popoverPresentationController {
                popover.sourceView = self.view
                popover.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 1.0, height: 1.0)
                popover.permittedArrowDirections = []
            }
            self.present(sheet, animated: true)
        }
    }

    private func selectSession(_ session: RaySession) {
        guard let scope = self.profileScope, session.scope == scope else { return }
        self.cancelledByUser = true
        RGRayRuntime.shared.cancelActiveTurn(accountID: self.context.account.id.rg)
        self.activeToken = -1
        self.activeTask = nil
        self.running = false
        self.updateRunningState()
        self.sessionID = session.id
        RGRaySettings.activeSession.set(session.id.rawValue, for: self.context.account.id.rg)
        self.items.removeAll()
        Task { [weak self] in
            guard let self, let storage = self.storage else { return }
            let messages = (try? await storage.messages(in: session.id)) ?? []
            guard self.sessionID == session.id, !self.running else { return }
            self.items = messages.map { self.item(for: $0) }
            if self.items.isEmpty {
                self.appendSystem(RGAppStrings.Ray.Chat.empty)
            }
            self.tableView.reloadData()
        }
    }

    // MARK: - UI

    @discardableResult
    private func append(_ item: RGRayChatItem) -> Int {
        self.items.append(item)
        self.tableView.reloadData()
        self.scrollToBottom()
        return self.items.count - 1
    }

    private func appendSystem(_ text: String) {
        _ = self.append(RGRayChatItem(kind: .system, text: text, secondary: nil))
    }

    private func reloadItem(_ index: Int) {
        guard index >= 0, index < self.items.count else { return }
        let indexPath = IndexPath(row: index, section: 0)
        if self.tableView.numberOfRows(inSection: 0) > index {
            self.tableView.reloadRows(at: [indexPath], with: .none)
        } else {
            self.tableView.reloadData()
        }
        self.scrollToBottom()
    }

    private func scrollToBottom() {
        guard !self.items.isEmpty else { return }
        let indexPath = IndexPath(row: self.items.count - 1, section: 0)
        self.tableView.scrollToRow(at: indexPath, at: .bottom, animated: false)
    }

    private func updateRunningState() {
        self.sendButton.isHidden = self.running
        self.stopButton.isHidden = !self.running
    }

    private func message(for failure: RayFailure) -> String {
        switch failure.reason {
        case .unauthorized: return RGAppStrings.Ray.Error.unauthorized
        case .rateLimited: return RGAppStrings.Ray.Error.rateLimited + "\n" + RGAppStrings.Ray.Chat.retryHint
        case .modelUnavailable: return RGAppStrings.Ray.Error.modelUnavailable
        case .timeout: return RGAppStrings.Ray.Error.timeout + "\n" + RGAppStrings.Ray.Chat.retryHint
        case .provider: return RGAppStrings.Ray.Error.transport + "\n" + RGAppStrings.Ray.Chat.retryHint
        case .invalidResponse:
            if failure.message.contains("empty") {
                return RGAppStrings.Ray.Chat.emptyResponse
            }
            return RGAppStrings.Ray.Error.invalidResponse
        case .contextOverflow: return RGAppStrings.Ray.Chat.contextOverflow
        case .budgetExhausted: return RGAppStrings.Ray.Chat.budget
        case .loopGuard: return RGAppStrings.Ray.Chat.loopGuard
        case .configuration: return RGAppStrings.Ray.Error.configuration
        case .storage: return RGAppStrings.Ray.Error.storage
        case .cancelled: return RGAppStrings.Ray.Chat.cancelled
        case .interrupted: return RGAppStrings.Ray.Chat.interrupted
        }
    }

    private func errorText(_ failure: RayProviderFailure?) -> String {
        guard let failure else { return RGAppStrings.Ray.Error.invalidResponse }
        switch failure.kind {
        case .unauthorized, .forbidden: return RGAppStrings.Ray.Error.unauthorized
        case .rateLimited: return RGAppStrings.Ray.Error.rateLimited + "\n" + RGAppStrings.Ray.Chat.retryHint
        case .modelUnavailable: return RGAppStrings.Ray.Error.modelUnavailable
        case .timeout: return RGAppStrings.Ray.Error.timeout + "\n" + RGAppStrings.Ray.Chat.retryHint
        case .transport: return RGAppStrings.Ray.Error.transport
        case .proxyRequired: return RGAppStrings.Ray.Error.proxy
        case .invalidResponse, .incompleteToolArguments: return RGAppStrings.Ray.Error.invalidResponse
        case .server, .unsupported, .cancelled: return RGAppStrings.Ray.Error.transport
        }
    }

    // MARK: - Table

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return self.items.count
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let identifier = "ray.message"
        let cell = tableView.dequeueReusableCell(withIdentifier: identifier) ?? UITableViewCell(style: .subtitle, reuseIdentifier: identifier)
        let theme = RGRayUISupport.theme(self.context)
        let item = self.items[indexPath.row]
        cell.backgroundColor = .clear
        cell.selectionStyle = .none
        var content = cell.defaultContentConfiguration()
        content.text = item.text
        content.textProperties.numberOfLines = 0
        content.secondaryText = item.secondary
        content.secondaryTextProperties.numberOfLines = 0
        content.secondaryTextProperties.font = Font.regular(12.0)
        content.secondaryTextProperties.color = theme.list.itemSecondaryTextColor
        switch item.kind {
        case .user:
            content.textProperties.font = Font.medium(16.0)
            content.textProperties.color = theme.list.itemAccentColor
        case .assistant:
            content.textProperties.font = Font.regular(16.0)
            content.textProperties.color = theme.list.itemPrimaryTextColor
        case .tool, .system:
            content.textProperties.font = Font.regular(13.0)
            content.textProperties.color = theme.list.itemSecondaryTextColor
        }
        cell.contentConfiguration = content
        return cell
    }

    // MARK: - Input

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        self.sendTapped()
        return false
    }
}
