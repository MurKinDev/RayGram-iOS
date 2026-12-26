import Foundation
import UIKit
import AccountContext
import TelegramCore
import RGCore
import RayContracts
import RayProviders
import RayStorage
import RaySkills
import RayAutonomy
import RGRayReads

@MainActor
final class RGRaySkillFlow {
    private weak var presenter: UIViewController?
    private let context: AccountContext
    private let dialog: RGRayChatConversation
    private let current: () -> Bool
    private let insert: (String) -> Void
    private weak var visible: UIAlertController?
    private var observer: UUID?
    private var token: RGRayValidityToken?
    private var storage: RayStorage?
    private var snapshot: RaySkillSnapshot?
    private var maySave = false

    init(context: AccountContext, presenter: UIViewController, dialog: RGRayChatConversation,
         current: @escaping () -> Bool, insert: @escaping (String) -> Void) {
        self.context = context
        self.presenter = presenter
        self.dialog = dialog
        self.current = current
        self.insert = insert
        let account = dialog.accountID.stringValue
        self.observer = RGRayRuntime.shared.addInvalidationObserver { [weak self] key in
            guard key.isEmpty || key == account else { return }
            Task { @MainActor in self?.visible?.dismiss(animated: false) }
        }
    }

    deinit {
        if let observer { RGRayRuntime.shared.removeInvalidationObserver(observer) }
    }

    private var active: Bool {
        current() && dialog.canDisplay && !dialog.hasActiveWork && !Task.isCancelled &&
            presenter?.viewIfLoaded?.window != nil && token.map { RGRayRuntime.shared.isValidAccess($0) } != false
    }

    func start(teaching: String?, suggested: RaySkillRecipe?, pulse: Bool = false) {
        Task { @MainActor in
            do {
                let runtime = RGRayRuntime.shared
                let account = dialog.accountID
                let path = context.account.basePath
                guard active, context.account.id.rg == account,
                      let profile = try await runtime.activeProfile(accountID: account, basePath: path),
                      let url = try? RayAPIURL.normalizeBaseURL(profile.baseURL).get() else { throw RaySkillError.unavailable }
                let settings = RGRaySettings.accessSettings(for: account)
                guard let token = runtime.validityToken(accountID: account, profile: profile, accessSettings: settings) else { throw RaySkillError.unavailable }
                self.token = token
                let policy = settings.policy(profileID: profile.id, baseURL: profile.baseURL, currentPeerID: dialog.scope.chatScope?.peerID)
                maySave = policy.allowStorage && policy.allowContextTransfer && RGRaySettings.keepHistory.value(for: account) && dialog.memoryAccess == nil
                guard active else { return }
                let store = try await runtime.storage(accountID: account, basePath: path)
                let domain = RayMemoryDomain(accountID: dialog.rayAccountID, profileID: profile.id,
                                             baseURL: RaySessionScope(profile: profile, baseURL: url).baseURL)
                let saved = try await store.skills(domain)
                guard active else { return }
                storage = store
                snapshot = saved
                if pulse {
                    pulseList()
                } else if let teaching {
                    let parts = teaching.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                    let name = parts.count == 2 ? String(parts[0]) : ""
                    let body = parts.count == 2 ? String(parts[1]) : teaching
                    edit(existing: saved.catalog.named(name), name: name, body: body)
                } else if let suggested {
                    edit(existing: nil, name: "", body: "", suggested: suggested)
                } else {
                    list(saved.catalog)
                }
            } catch { message(RGAppStrings.Ray.Skills.unavailable) }
        }
    }

    private func show(_ alert: UIAlertController) {
        guard active, var top = presenter?.viewIfLoaded?.window?.rootViewController else { return }
        while let next = top.presentedViewController {
            if next.isBeingDismissed, let coordinator = next.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in self.show(alert) }
                return
            }
            guard !(next is UIAlertController) else { return }
            top = next
        }
        let close = alert.actions.isEmpty ? RGAppStrings.Ray.Panel.close : RGAppStrings.Ray.Action.cancel
        alert.addAction(UIAlertAction(title: close, style: .cancel))
        visible = alert
        top.present(alert, animated: true)
    }

    private func message(_ text: String) {
        show(UIAlertController(title: RGAppStrings.Ray.Skills.title, message: text, preferredStyle: .alert))
    }

    private func label(_ recipe: RaySkillRecipe) -> String {
        switch recipe {
        case .summary: return RGAppStrings.Ray.Skills.summary
        case .reply: return RGAppStrings.Ray.Skills.reply
        case .agreements: return RGAppStrings.Ray.Skills.agreements
        case .unread: return RGAppStrings.Ray.Skills.unread
        case .period: return RGAppStrings.Ray.Skills.period
        case .pending: return RGAppStrings.Ray.Skills.pending
        case .text: return RGAppStrings.Ray.Skills.text
        }
    }

    private func name(_ item: RaySkill) -> String { item.builtin ? label(item.recipe) : item.name }

    private func list(_ catalog: RaySkillCatalog) {
        let alert = UIAlertController(title: RGAppStrings.Ray.Skills.title, message: maySave ? RGAppStrings.Ray.Skills.info : RGAppStrings.Ray.Skills.unavailable, preferredStyle: .alert)
        if maySave {
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.create, style: .default) { _ in self.edit(existing: nil, name: "", body: "") })
        }
        for item in catalog.entries {
            let title = name(item) + (catalog.enabled(item) ? "" : " · " + RGAppStrings.Ray.Skills.disabled)
            alert.addAction(UIAlertAction(title: title, style: .default) { _ in self.details(item, catalog: catalog) })
        }
        show(alert)
    }

    private func describe(_ item: RaySkill) -> String {
        let tools = item.requiredTools.sorted().joined(separator: ", ")
        return ["\(label(item.recipe)) · v\(item.version)", item.folder.map { "📁 " + $0 } ?? "", item.instructions,
                tools.isEmpty ? "" : RGAppStrings.Ray.Skills.rights + ": " + tools].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func details(_ item: RaySkill, catalog: RaySkillCatalog) {
        let command = "/skill " + name(item)
        let alert = UIAlertController(title: name(item), message: describe(item) + "\n\n" + command, preferredStyle: .alert)
        if catalog.enabled(item) && maySave {
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.apply, style: .default) { _ in
                guard self.active else { return }
                self.insert(command)
            })
        }
        if maySave || catalog.enabled(item) {
            alert.addAction(UIAlertAction(title: catalog.enabled(item) ? RGAppStrings.Ray.Skills.disable : RGAppStrings.Ray.Skills.enable, style: .default) { _ in
                self.save { try $0.change(item, .toggle) }
            })
        }
        if !item.builtin {
            let locked = catalog.locked(item)
            alert.addAction(UIAlertAction(title: locked ? RGAppStrings.Ray.Skills.unpin : RGAppStrings.Ray.Skills.pin, style: .default) { _ in
                self.save { try $0.change(item, .pin) }
            })
            if !locked {
                if maySave {
                    alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.edit, style: .default) { _ in
                        self.edit(existing: item, name: item.name, body: item.instructions)
                    })
                    if let prior = catalog.prior(item) {
                        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.rollback, style: .default) { _ in
                            self.review(name: item.name, body: prior.instructions, recipe: prior.recipe, folder: prior.folder)
                        })
                    }
                }
                alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.remove, style: .destructive) { _ in
                    let confirm = UIAlertController(title: RGAppStrings.Ray.Skills.remove, message: item.name, preferredStyle: .alert)
                    confirm.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.remove, style: .destructive) { _ in
                        self.save { try $0.change(item, .remove) }
                    })
                    self.show(confirm)
                })
            }
        }
        show(alert)
    }

    private func edit(existing: RaySkill?, name: String, body: String, suggested: RaySkillRecipe? = nil, folder: String? = nil) {
        guard maySave else { message(RGAppStrings.Ray.Skills.unavailable); return }
        let alert = UIAlertController(title: existing == nil ? RGAppStrings.Ray.Skills.create : RGAppStrings.Ray.Skills.edit, message: RGAppStrings.Ray.Skills.example, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = RGAppStrings.Ray.Skills.name
            field.text = name
            field.isEnabled = existing == nil
        }
        alert.addTextField { field in
            field.placeholder = RGAppStrings.Ray.Skills.instructions
            field.text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.choose, style: .default) { [weak alert] _ in
            guard let fields = alert?.textFields, fields.count == 2 else { return }
            let title = fields[0].text ?? ""
            let instructions = fields[1].text ?? ""
            let options = UIAlertController(title: RGAppStrings.Ray.Skills.choose, message: title, preferredStyle: .alert)
            for recipe in RaySkillRecipe.allCases {
                let selected = recipe == (existing?.recipe ?? suggested)
                options.addAction(UIAlertAction(title: (selected ? "✓ " : "") + self.label(recipe), style: .default) { _ in
                    if recipe.accountWide {
                        let scope = UIAlertController(title: self.label(recipe), message: RGAppStrings.Ray.Skills.folder, preferredStyle: .alert)
                        scope.addTextField { $0.text = folder ?? existing?.folder }
                        scope.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.review, style: .default) { [weak scope] _ in
                            self.review(name: title, body: instructions, recipe: recipe, folder: scope?.textFields?.first?.text)
                        })
                        self.show(scope)
                    } else {
                        self.review(name: title, body: instructions, recipe: recipe, folder: nil)
                    }
                })
            }
            self.show(options)
        })
        show(alert)
    }

    private func review(name: String, body: String, recipe: RaySkillRecipe, folder: String?) {
        guard let catalog = snapshot?.catalog, maySave else { return }
        do {
            let draft = try catalog.propose(name: name, instructions: body, recipe: recipe, folder: folder)
            let before = catalog.named(name).map { RGAppStrings.Ray.Skills.before + "\n" + describe($0) + "\n\n" } ?? ""
            let text = before + RGAppStrings.Ray.Skills.after + "\n" + describe(draft) + "\n\n" + RGAppStrings.Ray.Skills.notice
            let alert = UIAlertController(title: draft.name, message: text, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.edit, style: .default) { _ in
                self.edit(existing: catalog.named(name), name: name, body: body, suggested: recipe, folder: folder)
            })
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.People.save, style: .default) { _ in
                self.save { try $0.publish(draft) }
            })
            show(alert)
        } catch {
            let alert = UIAlertController(title: RGAppStrings.Ray.Skills.review, message: RGAppStrings.Ray.Skills.invalid, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.edit, style: .default) { _ in
                self.edit(existing: nil, name: name, body: body, suggested: recipe, folder: folder)
            })
            show(alert)
        }
    }

    private func save(_ change: (inout RaySkillCatalog) throws -> Void) {
        guard active, let snapshot, let storage else { return }
        var catalog = snapshot.catalog
        do { try change(&catalog) } catch { message(RGAppStrings.Ray.Skills.conflict); return }
        let updated = catalog
        Task { @MainActor in
            guard active else { return }
            do {
                try await storage.saveSkills(updated, replacing: snapshot)
                guard active else { return }
                self.insert("")
                self.message(RGAppStrings.Ray.Skills.saved)
            } catch { message(RGAppStrings.Ray.Skills.conflict) }
        }
    }
}

// Pulse shares the full dialog's validity token, presentation and skill snapshot.
private extension RGRaySkillFlow {
    func pulseAlert(_ title: String, _ detail: String) -> UIAlertController {
        UIAlertController(title: title, message: detail, preferredStyle: .alert)
    }

    func pulseError() { show(pulseAlert(RGAppStrings.Ray.Pulse.title, RGAppStrings.Ray.Pulse.error)) }

    func pulseList(update: @escaping @Sendable (inout RayPulseBook) throws -> Void = { _ in }) {
        guard active, let storage, let snapshot, let token, token.keepHistory,
              RGRaySettings.allowStorage.value(for: dialog.accountID) else { pulseError(); return }
        Task {
            do {
                let book = try await storage.pulse(snapshot.domain, model: token.model, update: update)
                guard active else { return }
                if !book.rules.isEmpty { RGRaySettings.pulseEnabled.set(true, for: dialog.accountID) }
                RGRayPulse.shared.scheduleReminder(book)
                RGRayPulse.shared.wake()
                let alert = pulseAlert(RGAppStrings.Ray.Pulse.title, RGAppStrings.Ray.Pulse.info)
                for rule in book.rules {
                    let label = rule.paused ? RGAppStrings.Ray.Skills.disabled :
                        rule.next.map(pulseTime) ?? (rule.kind == .monitor ? RGAppStrings.Ray.Pulse.monitor : RGAppStrings.Ray.Pulse.log)
                    let title = rule.peer == nil || (rule.peer == dialog.scope.chatScope?.peerID && rule.thread == dialog.scope.chatScope?.threadID) ?
                        String(rule.prompt.prefix(32)) : RGAppStrings.Ray.Pulse.goal
                    alert.addAction(UIAlertAction(title: "\(title) · \(label)", style: .default) { _ in
                        self.pulseDetails(rule, book)
                    })
                }
                if book.rules.count < 16 {
                    alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Pulse.reminder, style: .default) { _ in self.pulseEdit(.reminder) })
                    if maySave {
                        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Panel.unread, style: .default) { _ in self.pulseEdit(.unread) })
                        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Panel.pending, style: .default) { _ in self.pulseEdit(.pending) })
                        if dialog.scope.chatScope?.accountID == dialog.rayAccountID {
                            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Pulse.goal, style: .default) { _ in self.pulseEdit(.goal) })
                            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Pulse.monitor, style: .default) { _ in self.pulseEdit(.monitor) })
                        }
                        let choices = snapshot.catalog.entries.filter {
                            !$0.builtin && snapshot.catalog.enabled($0) && $0.folder == nil &&
                            ([.unread, .pending].contains($0.recipe) || (dialog.scope.chatScope != nil && [.summary, .reply].contains($0.recipe)))
                        }
                        if !choices.isEmpty {
                            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Skills.title, style: .default) { _ in
                                let menu = self.pulseAlert(RGAppStrings.Ray.Pulse.title, RGAppStrings.Ray.Skills.choose)
                                for skill in choices {
                                    menu.addAction(UIAlertAction(title: self.name(skill), style: .default) { _ in
                                        self.pulseEdit(skill.recipe == .pending ? .pending : (skill.recipe == .unread ? .unread : .goal), skill: skill)
                                    })
                                }
                                self.show(menu)
                            })
                        }
                    }
                }
                show(alert)
            } catch { pulseError() }
        }
    }

    func pulseTime(_ date: Date) -> String {
        DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short)
    }

    func pulseDetails(_ rule: RayPulseRule, _ book: RayPulseBook) {
        let sameChat = rule.peer == nil || (rule.peer == dialog.scope.chatScope?.peerID && rule.thread == dialog.scope.chatScope?.threadID)
        let runs = book.runs.filter { $0.rule == rule.id }
        let alert = pulseAlert(sameChat ? rule.prompt : RGAppStrings.Ray.Pulse.goal, rule.zone + "\n" + RGAppStrings.Ray.Pulse.times)
        alert.addAction(UIAlertAction(title: rule.paused ? RGAppStrings.Ray.Skills.enable : RGAppStrings.Ray.Skills.disable, style: .default) { _ in
            self.pulseList { try $0.change(rule, delete: false) }
        })
        if sameChat && (rule.kind == .reminder || maySave) {
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Pulse.edit, style: .default) { _ in
                let skill = self.snapshot?.catalog.entries.first { $0.id == rule.skillID }
                guard rule.skillID == nil || skill != nil else { self.pulseError(); return }
                self.pulseEdit(rule.kind, existing: rule, skill: skill)
            })
        }
        let labels = RGAppStrings.Ray.Pulse.states.components(separatedBy: "|")
        for run in runs {
            let index = RayPulseRun.Status.allCases.firstIndex(of: run.status) ?? 0
            let status = labels.indices.contains(index) ? labels[index] : run.status.rawValue
            alert.addAction(UIAlertAction(title: status + " · " + pulseTime(run.started), style: .default) { _ in
                Task { @MainActor in
                    let info = "\(RGAppStrings.Ray.Pulse.times)\n\(self.pulseTime(run.planned)) → \(self.pulseTime(run.started)) · \(run.skipped)"
                    guard let answer = run.answer, sameChat else { self.show(self.pulseAlert(status, info)); return }
                    if !run.refs.isEmpty {
                        guard let token = self.token, let reader = try? await RGRayPulse.shared.reader(for: rule, token: token) else {
                            self.pulseError(); return
                        }
                        let messages = await reader.readMessages(run.refs).compactMap(\.message)
                        guard messages.count == run.refs.count, messages.allSatisfy({ $0.pulseReadable && ($0.editDate ?? $0.date) <= run.started }) else {
                            self.pulseError(); return
                        }
                    }
                    self.show(self.pulseAlert(status, info + "\n\n" + answer))
                }
            })
        }
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Pulse.remove, style: .destructive) { _ in
            self.pulseList { try $0.change(rule, delete: true) }
        })
        show(alert)
    }

    func pulseEdit(_ kind: RayPulseRule.Kind, existing: RayPulseRule? = nil, skill: RaySkill? = nil) {
        let title: String
        let suggestion: String
        switch kind {
        case .unread: title = RGAppStrings.Ray.Panel.unread; suggestion = title
        case .pending: title = RGAppStrings.Ray.Panel.pending; suggestion = title
        case .goal: title = RGAppStrings.Ray.Pulse.goal; suggestion = skill?.recipe == .reply ? RGAppStrings.Ray.Panel.replyPrompt : RGAppStrings.Ray.Panel.summaryPrompt
        case .monitor: title = RGAppStrings.Ray.Pulse.monitor; suggestion = ""
        case .reminder: title = RGAppStrings.Ray.Pulse.reminder; suggestion = ""
        }
        let alert = pulseAlert(title, kind == .monitor ? RGAppStrings.Ray.Pulse.keyword : RGAppStrings.Ray.Pulse.schedule)
        alert.addTextField {
            $0.placeholder = kind == .monitor ? RGAppStrings.Ray.Pulse.keyword : RGAppStrings.Ray.Skills.instructions
            $0.text = existing?.prompt ?? suggestion
        }
        if kind != .monitor {
            alert.addTextField { field in
                field.keyboardType = .numbersAndPunctuation
                switch existing?.schedule {
                case let .daily(minute): field.text = String(format: "%02d:%02d", minute / 60, minute % 60)
                case let .interval(minutes): field.text = "+\(minutes)"
                default: field.text = kind == .reminder ? "30" : "09:00"
                }
            }
        }
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Pulse.review, style: .default) { [weak alert] _ in
            guard self.active, let fields = alert?.textFields, let prompt = fields.first?.text, let token = self.token else { return }
            do {
                let now = Date()
                let schedule: RayPulseRule.Schedule = kind == .monitor ? .event : try .parse(fields.last?.text ?? "", now: now)
                let chat = kind == .goal || kind == .monitor ? self.dialog.scope.chatScope : nil
                let rule = try RayPulseRule(id: existing?.id ?? UUID(), kind: kind, prompt: prompt, schedule: schedule,
                    zone: TimeZone.current.identifier, peer: chat?.peerID, thread: chat?.threadID,
                    skillID: skill?.id, skillVersion: skill?.version, now: now)
                if let date = rule.next, rule.quiet(at: date), case .once = schedule { throw RayPulseError.invalid }
                let notice = kind == .reminder ? RGAppStrings.Ray.Pulse.local : "\(token.model) · \(URL(string: token.baseURL)?.host ?? "")\n" + RGAppStrings.Ray.Pulse.notice
                let details = [rule.prompt, skill.map { self.describe($0) }, rule.next.map(self.pulseTime),
                               kind == .monitor ? nil : fields.last?.text, rule.zone, notice].compactMap { $0 }.joined(separator: "\n")
                let review = self.pulseAlert(title, details)
                review.addAction(UIAlertAction(title: RGAppStrings.Ray.Pulse.save, style: .default) { _ in
                    self.pulseList { try $0.save(rule, replacing: existing?.revision) }
                })
                self.show(review)
            } catch { self.pulseError() }
        })
        show(alert)
    }
}
