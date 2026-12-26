import Foundation
import UIKit
import UserNotifications
import Display
import TelegramPresentationData
import UndoUI
import AccountContext
import Postbox
import TelegramCore
import SwiftSignalKit
import RGCore
import RayAutonomy
import RayContracts
import RayStorage
import RaySkills
import RGRayReads

private let pulsePeers = Atomic(value: Set<Int64>())

@MainActor
final class RGRayPulse {
    static let shared = RGRayPulse()
    private let runtime = RGRayRuntime.shared
    private weak var context: AccountContext?
    private var accounts: Disposable?
    private var passcode: Disposable?
    private var unlocked = false
    private var timer: Foundation.Timer?
    private var observing = false
    private var worker: Task<Void, Never>?
    private var pending: [MessageId] = []
    private var watching = Set<Int64>() {
        didSet { _ = pulsePeers.modify { _ in watching } }
    }
    private var lastBanner = Date.distantPast
    private let reminderID = "ray.pulse.next"
    private var reminderDate: Date?

    func clearReminder() {
        reminderDate = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [reminderID])
    }

    func scheduleReminder(_ book: RayPulseBook) {
        let next = book.rules.compactMap { rule -> Date? in
            guard rule.kind == .reminder, !rule.paused, let date = rule.next, !rule.quiet(at: date),
                  date > Date() else { return nil }
            return date
        }.min()
        guard next != reminderDate else { return }
        clearReminder()
        guard let next else { return }
        reminderDate = next
        let content = UNMutableNotificationContent()
        content.body = RGAppStrings.Ray.Pulse.notification
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, next.timeIntervalSinceNow), repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: reminderID, content: content, trigger: trigger), withCompletionHandler: nil)
    }

    nonisolated static func registerEvents() {
        RGUpdateHooks.messagesWillBeStored.register { request in
            let peers = pulsePeers.with { $0 }
            guard !peers.isEmpty, case .UpperHistoryBlock = request.location,
                  let source = request.transaction.transactionSourceIdentity else { return }
            let ids = request.messages.prefix(128).compactMap { message -> MessageId? in
                guard case let .Id(id) = message.id, id.namespace == Namespaces.Message.Cloud,
                      peers.contains(id.peerId.toInt64()),
                      message.flags.contains(.Incoming), !message.flags.contains(.CopyProtected),
                      id.peerId.namespace != Namespaces.Peer.SecretChat,
                      !request.transaction.messageExists(id: id) else { return nil }
                return id
            }
            guard !ids.isEmpty else { return }
            request.transaction.afterCommit {
                Task { @MainActor in
                    let pulse = RGRayPulse.shared
                    guard pulse.context?.account.postbox.transactionSourceIdentity == source,
                          pulse.ready, !pulse.watching.isEmpty else { return }
                    for id in ids where pulse.watching.contains(id.peerId.toInt64()) && !pulse.pending.contains(id) {
                        pulse.pending.append(id)
                    }
                    pulse.pending = Array(pulse.pending.suffix(64))
                    if !pulse.pending.isEmpty { pulse.wake() }
                }
            }
        }
    }

    func observe(_ context: AccountContext) {
        accounts?.dispose()
        passcode?.dispose()
        suspend()
        unlocked = false
        self.context = nil
        if !observing {
            observing = true
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(suspend), name: UIApplication.willResignActiveNotification, object: nil)
            center.addObserver(self, selector: #selector(wake), name: UIApplication.didBecomeActiveNotification, object: nil)
            _ = runtime.addInvalidationObserver { _ in
                Task { @MainActor in
                    RGRayPulse.shared.suspend()
                    RGRayPulse.shared.clearReminder()
                    RGRayPulse.shared.wake()
                }
            }
        }
        accounts = (context.sharedContext.activeAccountContexts |> deliverOnMainQueue).start(next: { [weak self] value in
            guard let self, self.context !== value.primary else { return }
            self.suspend()
            self.clearReminder()
            self.context = value.primary
            self.wake()
        })
        passcode = (context.sharedContext.appLockContext.isPasscodeLocked |> deliverOnMainQueue).start(next: { [weak self] locked in
            self?.unlocked = !locked
            if locked { self?.suspend() } else { self?.wake() }
        })
    }

    func cancel() { worker?.cancel() }

    @objc private func suspend() {
        cancel()
        timer?.invalidate()
        timer = nil
        pending.removeAll()
        watching.removeAll()
    }

    private var ready: Bool {
        guard unlocked, UIApplication.shared.applicationState == .active, let account = context?.account.id.rg else { return false }
        return RGRaySettings.isEnabled.value(for: account) && RGRaySettings.pulseEnabled.value(for: account)
            && RGRaySettings.keepHistory.value(for: account) && RGRaySettings.allowStorage.value(for: account)
    }

    @objc func wake() {
        guard ready, let context else { suspend(); return }
        if timer == nil {
            timer = Foundation.Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in
                Task { @MainActor in RGRayPulse.shared.wake() }
            }
        }
        guard worker == nil, !runtime.isBusy(accountID: context.account.id.rg) else { return }
        worker = Task {
            defer {
                worker = nil
                if ready && timer == nil && Task.isCancelled { wake() }
            }
            try? await tick(context)
        }
    }

    private func tick(_ context: AccountContext) async throws {
        let account = context.account.id.rg
        let settings = RGRaySettings.accessSettings(for: account)
        guard let profile = try await runtime.activeProfile(accountID: account, basePath: context.account.basePath),
              let address = RayEndpoint.address(profile.baseURL),
              let token = runtime.validityToken(accountID: account, profile: profile, accessSettings: settings) else { return }
        let domain = RayMemoryDomain(accountID: RayAccountID(account.stringValue), profileID: profile.id, baseURL: address)
        let store = try await runtime.storage(accountID: account, basePath: context.account.basePath)
        let book = try await store.pulse(domain, model: profile.model)
        guard valid(token) else { return }
        scheduleReminder(book)
        let rules = book.rules.filter { !$0.paused }
        if rules.isEmpty {
            timer?.invalidate()
            timer = nil
        }
        watching = Set(rules.filter { $0.kind == .monitor }.compactMap(\.peer))
        let events = pending
        pending.removeAll()
        for rule in rules where (rule.next.map { $0 <= Date() } ?? false) || (rule.kind == .monitor && !events.isEmpty) {
            guard valid(token) else { return }
            var trigger: RayTelegramMessage?
            if let peer = rule.peer, rule.kind == .monitor {
                let refs = events.filter { $0.peerId.toInt64() == peer }.suffix(30).map {
                    RayTelegramMessageRef(accountID: domain.accountID, peerID: peer, namespace: $0.namespace, messageID: $0.id, threadID: rule.thread)
                }
                guard !refs.isEmpty, let reader = try? await reader(for: rule, token: token) else { continue }
                let messages = await reader.readMessages(refs).compactMap(\.message)
                trigger = messages.filter { rule.matches($0, now: Date()) }.max { $0.ref.messageID < $1.ref.messageID }
                guard trigger != nil else { continue }
            }
            let event = trigger
            guard valid(token) else { return }
            let claimed = try await store.pulse(domain, model: profile.model) { state in
                try Task.checkCancellation()
                guard state.claim(rule, now: Date(), message: event) != nil else { throw RayPulseError.conflict }
            }
            guard valid(token) else {
                if let run = claimed.runs.first, run.status == .running {
                    _ = try? await store.pulse(domain, model: profile.model) { try $0.finish(run, status: .interrupted) }
                }
                return
            }
            scheduleReminder(claimed)
            guard let run = claimed.runs.first, run.status == .running else { continue }
            do {
                guard valid(token) else { throw CancellationError() }
                let result = try await execute(rule, run: run, event: event, token: token, profile: profile, store: store, domain: domain)
                guard valid(token) else { throw CancellationError() }
                _ = try await store.pulse(domain, model: profile.model) { state in
                    try Task.checkCancellation()
                    try state.finish(run, status: .done, answer: result.0, refs: result.1)
                }
                if valid(token), Date().timeIntervalSince(lastBanner) >= 60 {
                    lastBanner = Date()
                    let banner = UndoOverlayController(
                        presentationData: context.sharedContext.currentPresentationData.with { $0 },
                        content: .info(title: nil, text: RGAppStrings.Ray.Pulse.ready, timeout: nil, customUndoText: nil),
                        elevatedLayout: false, action: { _ in false })
                    context.sharedContext.mainWindow?.present(banner, on: .root)
                }
            } catch {
                let interrupted = error is CancellationError || !valid(token)
                _ = try? await store.pulse(domain, model: profile.model) { state in
                    try state.finish(run, status: interrupted ? .interrupted : .failed)
                }
            }
        }
    }

    private func valid(_ token: RGRayValidityToken) -> Bool {
        ready && !Task.isCancelled && context?.account.id.rg == token.accountID &&
            runtime.isValidAccess(token) && !runtime.isBusy(accountID: token.accountID)
    }

    func reader(for rule: RayPulseRule, token: RGRayValidityToken) async throws -> RGRayReader {
        guard let context, ready, valid(token) else { throw RayPulseError.unavailable }
        let settings = RGRaySettings.accessSettings(for: token.accountID)
        var policy = settings.policy(profileID: RayProfileID(token.profileID), baseURL: token.baseURL, currentPeerID: rule.peer)
        guard policy.allowStorage, policy.allowContextTransfer else { throw RayPulseError.unavailable }
        policy.allowMutatingActions = false
        if rule.kind == .unread || rule.kind == .pending {
            guard policy.allowSearchOutsideCurrentChat,
                  rule.kind == .pending ? (policy.allowsTool("tg_search") && policy.allowsTool("tg_history")) : policy.allowsTool("tg_unread")
            else { throw RayPulseError.unavailable }
            let index = await RGRayReader.chatIndex(context: context, excluding: settings.excludedPeerIDs)
            policy.allowedPeerIDs = Set(index.ordered).subtracting(settings.excludedPeerIDs)
            policy.chatOrder = index.ordered
            policy.unreadOrder = index.unread
            policy.personalOrder = index.personal
        } else {
            guard let peer = rule.peer, policy.allowCurrentChat, policy.allowsTool("tg_history"),
                  !settings.excludedPeerIDs.contains(peer) else { throw RayPulseError.unavailable }
            policy.allowSearchOutsideCurrentChat = false
        }
        let snapshot = RayClientContextSnapshot(accountID: RayAccountID(token.accountID.stringValue),
            capabilityGeneration: token.capabilityGeneration,
            currentChat: rule.peer.map { RayTelegramChatInfo(peerID: $0, type: .unknown, title: "", isCurrent: true) },
            currentThreadID: rule.thread, selectedMessages: [], draftDigest: nil, capturedAt: Date(), accessRevision: token.accessRevision)
        return RGRayReader(context: context, snapshot: snapshot, policy: policy, isValid: { await self.valid(token) })
    }

    private func execute(_ rule: RayPulseRule, run: RayPulseRun, event: RayTelegramMessage?, token: RGRayValidityToken, profile: RayProfile,
                         store: RayStorage, domain: RayMemoryDomain) async throws -> (String, [RayTelegramMessageRef]) {
        if rule.kind == .reminder { return (rule.prompt, []) }
        let reader = try await reader(for: rule, token: token)
        let messages: [RayTelegramMessage]
        if let event {
            messages = [event]
        } else if let peer = rule.peer {
            let chat = RayTelegramChatRef(accountID: domain.accountID, peerID: peer, threadID: rule.thread)
            messages = try await reader.chatHistory(RayTelegramHistoryRequest(chat: chat, limit: 20, topicID: rule.thread)).get().messages
        } else {
            messages = try await reader.pulseDigest(pending: rule.kind == .pending)
        }
        let safe = messages.filter { $0.pulseReadable && $0.ref.accountID == domain.accountID }
        guard !safe.isEmpty else { return (RGAppStrings.Ray.Pulse.empty, []) }
        var instruction = rule.kind == .monitor ? RGAppStrings.Ray.Pulse.match + ": " + rule.prompt : rule.prompt
        if let id = rule.skillID {
            let catalog = try await store.skills(domain).catalog
            guard let skill = catalog.entries.first(where: { $0.id == id }), catalog.enabled(skill),
                  skill.version == rule.skillVersion, skill.folder == nil,
                  (rule.kind == .unread && skill.recipe == .unread) || (rule.kind == .pending && skill.recipe == .pending)
                    || (rule.kind == .goal && [.summary, .reply].contains(skill.recipe)) else {
                throw RayPulseError.unavailable
            }
            instruction += "\n" + skill.instructions
        }
        let refs = safe.map(\.ref)
        guard valid(token), let key = runtime.secret(for: profile, accountID: token.accountID), !key.isEmpty else {
            throw RayPulseError.unavailable
        }
        let provider = try runtime.makeProvider(profile: profile, secret: key)
        let answer = try await RayPulseAnalysis.run(provider: provider, instruction: instruction, sources: safe) {
            guard await self.valid(token), let state = try? await store.pulse(domain, model: profile.model),
                  state.runs.contains(run) else { return false }
            if let id = rule.skillID {
                guard let catalog = try? await store.skills(domain).catalog,
                      let skill = catalog.entries.first(where: { $0.id == id }),
                      skill.version == rule.skillVersion, catalog.enabled(skill) else { return false }
            }
            let live = await reader.readMessages(refs).compactMap(\.message)
            guard live.count == safe.count, zip(live, safe).allSatisfy({ a, b in
                a.pulseReadable && a.ref == b.ref && a.text == b.text && a.editDate == b.editDate && a.date == b.date
            }) else { return false }
            return await self.valid(token)
        }
        return (answer, refs)
    }
}
