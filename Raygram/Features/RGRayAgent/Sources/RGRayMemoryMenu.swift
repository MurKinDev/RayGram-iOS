import Foundation
import UIKit
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import RGCore
import RGSettingsMenu
import RayContracts
import RayProviders
import RayMemory
import RayStorage


enum RGRayMemoryMenu {
    static let tab = RGMenuTabID("ray.memory")
    static let section = RGMenuSectionID("ray.memory.facts")

    static func register(home: RGMenuScreenID, links: RGMenuSectionID) {
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(id: tab, parent: home, title: { RGAppStrings.Ray.Memory.title }, searchKeywords: { [RGAppStrings.Ray.Memory.add, RGAppStrings.Ray.Memory.search, RGAppStrings.Ray.Memory.share] }),
            linkIn: links, order: 40, subtitle: { RGAppStrings.Ray.Memory.info }, icon: .system("brain.head.profile"))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: section, screen: .tab(tab), order: 100, footer: { _ in RGAppStrings.Ray.Memory.changeHint }))
        RGMenuRegistry.register(dynamicRowsIn: section) { menu in
            MainActor.assumeIsolated { RGRayMemorySession(menu).rows() }
        }
    }
}

@MainActor
enum RGRayMemoryChangeCenter {
    private static var observers: [UUID: (RayMemoryDomain) -> Void] = [:]

    static func addObserver(_ observer: @escaping (RayMemoryDomain) -> Void) -> UUID {
        let token = UUID()
        self.observers[token] = observer
        return token
    }

    static func removeObserver(_ token: UUID) {
        self.observers[token] = nil
    }

    static func post(_ domain: RayMemoryDomain) {
        for observer in Array(self.observers.values) {
            observer(domain)
        }
    }
}

@MainActor
struct RGRayMemoryBinding {
    let profile: RayProfile
    let storage: RayStorage
    let access: RayMemoryAccess
    let revision: Int

    func current(_ account: RGAccountID) -> Bool {
        RGRayRuntime.shared.accessState(accountID: account)?.accessRevision == self.revision &&
        RGRaySettings.activeProfile.value(for: account) == self.profile.id.rawValue &&
        self.access.domain.accountID == RayAccountID(account.stringValue)
    }

    static func load(context: AccountContext) async throws -> Self {
        let runtime = RGRayRuntime.shared
        let account = context.account.id.rg
        let path = context.account.basePath
        guard let revision = runtime.accessState(accountID: account)?.accessRevision,
              let profile = try await runtime.activeProfile(accountID: account, basePath: path),
              let url = try? RayAPIURL.normalizeBaseURL(profile.baseURL).get() else { throw RayMemoryError.denied }
        let storage = try await runtime.storage(accountID: account, basePath: path)
        let domain = RayMemoryDomain(accountID: RayAccountID(account.stringValue), profileID: profile.id,
                                     baseURL: RaySessionScope(profile: profile, baseURL: url).baseURL)
        let access = try await storage.memoryAccess(domain)
        let binding = Self(profile: profile, storage: storage, access: access, revision: revision)
        guard binding.current(account) else { throw RayMemoryError.conflict }
        return binding
    }
}

@MainActor
private final class RGRayMemorySession {
    private static let screens = NSHashTable<RGRayMemorySession>.weakObjects()
    private let menu: RGMenuContext
    private let changes = ValuePromise<Int>(0)
    private var version = 0
    private var binding: RGRayMemoryBinding?
    private var records: [RayOwnerFact] = []
    private var query = ""
    private var busy = false
    private var errorText: String?
    private var observer: UUID?
    private var memoryObserver: UUID?
    private weak var alert: UIAlertController?

    init(_ menu: RGMenuContext) {
        self.menu = menu
        Self.screens.add(self)
        let account = menu.accountID.stringValue
        self.observer = RGRayRuntime.shared.addInvalidationObserver { [weak self] key in
            guard key.isEmpty || key == account else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.alert?.dismiss(animated: false)
                self.query = ""
                self.reset(busy: false)
            }
        }
        self.memoryObserver = RGRayMemoryChangeCenter.addObserver { [weak self] domain in
            guard let self else { return }
            if let current = self.binding?.access.domain, current != domain { return }
            self.alert?.dismiss(animated: false)
            self.query = ""
            self.reload()
        }
    }

    deinit {
        if let observer { RGRayRuntime.shared.removeInvalidationObserver(observer) }
        if let memoryObserver {
            Task { @MainActor in RGRayMemoryChangeCenter.removeObserver(memoryObserver) }
        }
    }

    func rows() -> Signal<[RGMenuRow], NoError> {
        self.reload()
        return self.changes.get() |> deliverOnMainQueue |> map { [self] _ in
            MainActor.assumeIsolated { self.makeRows() }
        }
    }

    private func reset(busy: Bool) {
        self.version += 1
        self.busy = busy
        self.records = []
        self.binding = nil
        self.errorText = nil
        self.changes.set(self.version)
    }

    private func reload() {
        self.reset(busy: true)
        let ticket = self.version
        Task { [weak self] in
            guard let self else { return }
            do {
                let b = try await RGRayMemoryBinding.load(context: self.menu.context)
                var facts: [RayOwnerFact] = []
                if b.access.enabled {
                    if self.query.isEmpty {
                        facts = try await b.storage.listFacts(b.access)
                    } else {
                        facts = try await b.storage.searchFacts(self.query, access: b.access, limit: 50)
                    }
                }
                guard ticket == self.version, b.current(self.menu.accountID) else { return }
                self.binding = b
                self.records = facts
            } catch {
                guard ticket == self.version else { return }
                self.errorText = (error as? RayMemoryError) == .denied ? RGAppStrings.Ray.Access.consentInvalidUrl : RGAppStrings.Ray.Memory.unavailable
            }
            self.busy = false
            self.changes.set(ticket)
        }
    }

    private func commit(_ change: RayMemoryChange, _ binding: RGRayMemoryBinding) {
        guard !self.busy, self.binding?.access == binding.access, binding.current(self.menu.accountID) else { return }
        self.reset(busy: true)
        let ticket = self.version
        let domain = binding.access.domain
        RGRayChatSessionManager.shared.forgetMemoryDialogs(domain)
        Task {
            do {
                guard ticket == self.version, binding.current(self.menu.accountID) else { return }
                _ = try await binding.storage.changeMemory(change, expected: binding.access)
                RGRayChatSessionManager.shared.forgetMemoryDialogs(domain)
                self.query = ""
                RGRayMemoryChangeCenter.post(domain)
            } catch {
                guard ticket == self.version else { return }
                switch error as? RayMemoryError {
                case .duplicate: self.menu.presentToast(RGAppStrings.Ray.Memory.duplicate)
                case .conflict: self.menu.presentToast(RGAppStrings.Ray.Memory.conflict)
                case .invalidText: self.menu.presentToast(RGAppStrings.Ray.Settings.invalidValue)
                default: self.menu.presentToast(RGAppStrings.Ray.Memory.unavailable)
                }
            }
            if ticket == self.version { self.reload() }
        }
    }

    private func present(_ dialog: UIAlertController) {
        let show = { [weak self] in
            guard let self, self.binding?.current(self.menu.accountID) == true else { return }
            self.alert = dialog
            self.menu.presentNative(dialog)
        }
        // UIKit dismisses an alert automatically when its action is selected.
        if let current = self.alert, current.presentingViewController != nil {
            if let transition = current.transitionCoordinator, transition.animate(alongsideTransition: nil, completion: { _ in show() }) {
                return
            }
            current.dismiss(animated: true, completion: show)
        } else {
            show()
        }
    }

    private func clearArchive(_ snapshot: RGRayMemoryBinding) {
        guard !self.busy, self.binding?.access == snapshot.access, snapshot.current(self.menu.accountID) else { return }
        let dialog = UIAlertController(title: RGAppStrings.Ray.Memory.archiveClear,
                                       message: RGAppStrings.Ray.Memory.archiveClearHint, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
        dialog.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.archiveClear, style: .destructive) { [weak self] _ in
            guard let self, self.binding?.access == snapshot.access, snapshot.current(self.menu.accountID) else { return }
            let scope = RayArchiveScope(
                accountID: RayAccountID(self.menu.accountID.stringValue),
                profileID: snapshot.profile.id,
                baseURL: snapshot.access.domain.baseURL,
                sessionPrefix: ""
            )
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    try await snapshot.storage.deleteRayArchiveDerivatives(scope: scope)
                    guard snapshot.current(self.menu.accountID) else { return }
                    self.menu.presentToast(RGAppStrings.Ray.Memory.archiveCleared)
                } catch {
                    guard snapshot.current(self.menu.accountID) else { return }
                    self.menu.presentToast(RGAppStrings.Ray.Memory.unavailable)
                }
            }
        })
        self.present(dialog)
    }

    private func confirm(_ title: String, _ details: String, _ change: RayMemoryChange,
                         _ snapshot: RGRayMemoryBinding, destructive: Bool = false) {
        guard self.binding?.access == snapshot.access, snapshot.current(self.menu.accountID) else { return }
        let dialog = UIAlertController(title: title, message: details, preferredStyle: .alert)
        dialog.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
        dialog.addAction(UIAlertAction(title: title, style: destructive ? .destructive : .default) { [weak self] _ in
            self?.commit(change, snapshot)
        })
        self.present(dialog)
    }

    private func edit(_ fact: RayOwnerFact?, _ snapshot: RGRayMemoryBinding) {
        let dialog = UIAlertController(title: fact == nil ? RGAppStrings.Ray.Memory.add : RGAppStrings.Ray.Memory.edit,
                                       message: [RGAppStrings.Ray.Memory.factHint, RGAppStrings.Ray.Memory.tagHint].joined(separator: "\n"), preferredStyle: .alert)
        dialog.addTextField { field in
            field.placeholder = RGAppStrings.Ray.Memory.fact
            field.text = fact?.text
            field.autocorrectionType = .no
        }
        dialog.addTextField { field in
            field.placeholder = RGAppStrings.Ray.Memory.tags
            field.text = fact?.tags.joined(separator: ", ")
            field.autocorrectionType = .no
        }
        dialog.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
        dialog.addAction(UIAlertAction(title: self.menu.presentationData.strings.Common_Done, style: .default) { [weak self, weak dialog] _ in
            guard let self, let fields = dialog?.textFields, fields.count == 2 else { return }
            let tags = (fields[1].text ?? "").split(separator: ",").map(String.init)
            guard let (text, labels) = try? RayMemoryText.validated(fields[0].text ?? "", tags: tags) else {
                self.menu.presentToast(RGAppStrings.Ray.Settings.invalidValue)
                return
            }
            let change: RayMemoryChange = fact.map {
                .replace(id: $0.id, revision: $0.revision, text: text, tags: labels)
            } ?? .add(text: text, tags: labels)
            let details = [text, labels.joined(separator: ", "), RGAppStrings.Ray.Memory.changeHint].filter { !$0.isEmpty }.joined(separator: "\n\n")
            guard fact == nil else {
                self.confirm(RGAppStrings.Ray.Memory.save, details, change, snapshot)
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let matches = try await snapshot.storage.searchFacts(text, access: snapshot.access, limit: 3)
                    guard self.binding?.access == snapshot.access, snapshot.current(self.menu.accountID) else { return }
                    if matches.contains(where: { RayMemoryText.canonical($0.text) == RayMemoryText.canonical(text) }) {
                        self.menu.presentToast(RGAppStrings.Ray.Memory.duplicate)
                        return
                    }
                    guard let prior = matches.first else {
                        self.confirm(RGAppStrings.Ray.Memory.save, details, change, snapshot)
                        return
                    }
                    // A lexical match cannot decide whether a preference has changed.
                    // Give the owner the choice, even for an opposite preference.
                    let comparison = [details, RGAppStrings.Ray.Memory.similar, prior.text, prior.tags.joined(separator: ", ")]
                        .filter { !$0.isEmpty }.joined(separator: "\n\n")
                    let preview = UIAlertController(title: RGAppStrings.Ray.Memory.save, message: comparison, preferredStyle: .alert)
                    preview.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.separate, style: .default) { [weak self] _ in
                        self?.commit(change, snapshot)
                    })
                    preview.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.replace, style: .destructive) { [weak self] _ in
                        self?.commit(.replace(id: prior.id, revision: prior.revision, text: text, tags: labels), snapshot)
                    })
                    preview.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
                    self.present(preview)
                } catch {
                    self.menu.presentToast(RGAppStrings.Ray.Memory.unavailable)
                }
            }
        })
        self.present(dialog)
    }

    private func makeRows() -> [RGMenuRow] {
        var rows: [RGMenuRow] = []
        func row(_ id: String, _ title: String, _ detail: String? = nil, destructive: Bool = false,
                 action: ((RGRayMemorySession) -> Void)? = nil) {
            rows.append(RGMenuRow(
                id: "ray.memory." + id, section: RGRayMemoryMenu.section, order: rows.count,
                title: { title }, subtitle: detail.map { text in { text } },
                kind: .action { [weak self] _ in
                    guard let self, !self.busy else { return }
                    action?(self)
                }, isEnabled: { _ in action != nil }, isDestructive: destructive))
        }
        guard let b = self.binding, b.current(self.menu.accountID) else {
            if self.busy { row("loading", RGAppStrings.Ray.Settings.loading) }
            else { row("retry", RGAppStrings.Ray.Settings.retry, self.errorText) { $0.reload() } }
            return rows
        }
        let access = b.access
        let destination = [b.profile.name, access.domain.baseURL, b.profile.model].joined(separator: "\n")
        row("profile", RGAppStrings.Ray.Memory.activeProfile, destination)
        row("storage", access.enabled ? RGAppStrings.Ray.Memory.disable : RGAppStrings.Ray.Memory.enable, RGAppStrings.Ray.Memory.localInfo) {
            $0.confirm(access.enabled ? RGAppStrings.Ray.Memory.disable : RGAppStrings.Ray.Memory.enable, RGAppStrings.Ray.Memory.localInfo, .storage(!access.enabled), b)
        }
        if !access.searchAvailable { row("unavailable", RGAppStrings.Ray.Memory.unavailable) }
        if access.enabled {
            if access.model != nil {
                row("revoke", RGAppStrings.Ray.Memory.revoke, destination, destructive: true) { $0.commit(.consent(model: nil), b) }
            } else if access.searchAvailable && !b.profile.model.isEmpty {
                row("share", RGAppStrings.Ray.Memory.share, destination) {
                    $0.confirm(RGAppStrings.Ray.Memory.allow, RGAppStrings.Ray.Memory.consent + "\n\n" + destination, .consent(model: b.profile.model), b)
                }
            }
            if access.searchAvailable {
                row("add", RGAppStrings.Ray.Memory.add) { $0.edit(nil, b) }
                row("search", RGAppStrings.Ray.Memory.search, self.query.isEmpty ? RGAppStrings.Ray.Memory.searchHint : self.query) { session in
                    let search = UIAlertController(title: RGAppStrings.Ray.Memory.search, message: RGAppStrings.Ray.Memory.searchHint, preferredStyle: .alert)
                    search.addTextField { field in
                        field.text = session.query
                        field.clearButtonMode = .whileEditing
                        field.autocorrectionType = .no
                    }
                    search.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
                    search.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.search, style: .default) { [weak session, weak search] _ in
                        guard let session, b.current(session.menu.accountID) else { return }
                        session.query = search?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        session.reload()
                    })
                    session.present(search)
                }
            }
            if self.records.isEmpty { row("empty", self.query.isEmpty ? RGAppStrings.Ray.Memory.empty : RGAppStrings.Ray.Memory.noMatch) }
            for fact in self.records {
                let details = [fact.text, fact.tags.joined(separator: ", ")].filter { !$0.isEmpty }.joined(separator: "\n\n")
                row(fact.id, fact.text, fact.tags.joined(separator: ", ")) { session in
                    let dialog = UIAlertController(title: RGAppStrings.Ray.Memory.fact, message: details, preferredStyle: .alert)
                    if access.searchAvailable {
                        dialog.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.edit, style: .default) { [weak session] _ in session?.edit(fact, b) })
                        dialog.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.forget, style: .destructive) { [weak session] _ in
                            session?.confirm(RGAppStrings.Ray.Memory.forget, details + "\n\n" + RGAppStrings.Ray.Memory.changeHint, .forget(id: fact.id, revision: fact.revision), b, destructive: true)
                        })
                    }
                    dialog.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
                    session.present(dialog)
                }
            }
        }
        if access.revision > 0 && access.searchAvailable {
            row("clear", RGAppStrings.Ray.Memory.clear, destructive: true) { $0.confirm(RGAppStrings.Ray.Memory.clear, RGAppStrings.Ray.Memory.clearHint, .clear, b, destructive: true) }
        }
        if access.searchAvailable {
            row("archiveClear", RGAppStrings.Ray.Memory.archiveClear, RGAppStrings.Ray.Memory.archiveClearHint, destructive: true) { $0.clearArchive(b) }
        }
        return rows
    }
}
