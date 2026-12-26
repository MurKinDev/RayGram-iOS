import Foundation
import UIKit
import AccountContext
import Display
import RGCore
import RayContracts
import RayPeople
import RGRayReads

struct RGRayPeopleBinding {
    let store: any RayPeopleStore
    let reader: RGRayReader
    let info: RayTelegramChatInfo
    let owner: Int64
    let scope: RayPeopleScope
    let selected: RayTelegramMessageRef?
    let valid: @Sendable () -> Bool

    func source(_ ref: RayTelegramMessageRef) async throws -> (RayTelegramMessage, RayAgreementAuthor) {
        guard valid(), ref.peerID == info.peerID, ref.accountID == scope.accountID,
              let read = await reader.readMessages([ref]).first, read.status == "ok",
              let message = read.message, message.ref == ref,
              let author = RayPersonResolver.author(of: message, in: info, owner: owner, scope: scope),
              valid() else { throw RayPeopleError.denied }
        return (message, author)
    }
}

/// Owner-only local operations. The card and its sources never enter a model turn or transcript.
@MainActor
final class RGRayPeopleFlow {
    private let context: AccountContext
    private weak var presenter: UIViewController?
    private let dialog: RGRayChatConversation
    private let current: () -> Bool
    private var binding: RGRayPeopleBinding?
    private var searchToken: RGRayValidityToken?
    private weak var visibleAlert: UIAlertController?
    private var invalidation: UUID?

    init(context: AccountContext, presenter: UIViewController, dialog: RGRayChatConversation, current: @escaping () -> Bool) {
        self.context = context
        self.presenter = presenter
        self.dialog = dialog
        self.current = current
        let account = dialog.accountID.stringValue
        self.invalidation = RGRayRuntime.shared.addInvalidationObserver { [weak self] key in
            guard key.isEmpty || key == account else { return }
            Task { @MainActor in
                self?.visibleAlert?.dismiss(animated: false)
            }
        }
    }

    deinit {
        if let invalidation { RGRayRuntime.shared.removeInvalidationObserver(invalidation) }
    }

    private var active: Bool {
        current() && dialog.canDisplay && !dialog.hasActiveWork && presenter?.viewIfLoaded?.window != nil && !Task.isCancelled
    }

    private func run(_ body: @escaping @MainActor (RGRayPeopleBinding) async throws -> Void) {
        Task { @MainActor in
            do {
                guard active, binding?.valid() != false else { throw RayPeopleError.denied }
                let live = try await dialog.peopleBinding(context: context)
                guard active, live.valid(), binding?.valid() != false else { throw RayPeopleError.denied }
                binding = live
                try await body(live)
            } catch {
                show(UIAlertController(title: RGAppStrings.Ray.People.title, message: RGAppStrings.Ray.People.error, preferredStyle: .alert), error: true)
            }
        }
    }

    private func show(_ alert: UIAlertController, error: Bool = false) {
        guard active, error || binding?.valid() != false,
              error || searchToken.map({ RGRayRuntime.shared.isValidAccess($0) }) != false,
              var top = presenter?.viewIfLoaded?.window?.rootViewController else { return }
        while let next = top.presentedViewController {
            if next.isBeingDismissed, let coordinator = next.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { _ in self.show(alert, error: error) }
                return
            }
            guard !(next is UIAlertController) else { return }
            top = next
        }
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
        visibleAlert = alert
        top.present(alert, animated: true)
    }

    func choose(recipient: String?, open: @escaping (RGRayChatConversation) -> Void) {
        let prompt = UIAlertController(title: RGAppStrings.Ray.People.find, message: RGAppStrings.Ray.People.searchHint, preferredStyle: .alert)
        prompt.addTextField { $0.text = recipient }
        prompt.addAction(UIAlertAction(title: RGAppStrings.Ray.People.find, style: .default) { [weak prompt] _ in
            guard let query = prompt?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else { return }
            Task { @MainActor in
                do {
                    let (matches, token) = try await self.dialog.findPeople(query, context: self.context)
                    self.searchToken = token
                    let alert = UIAlertController(title: RGAppStrings.Ray.People.find,
                        message: matches.isEmpty ? RGAppStrings.Ray.People.noMatches : RGAppStrings.Ray.People.choose, preferredStyle: .alert)
                    for match in matches {
                        let person = match.person
                        let title = "\(person.peerID) · \(person.displayName ?? "")" + (person.username.map { " @\($0)" } ?? "")
                        alert.addAction(UIAlertAction(title: title, style: .default) { _ in
                            guard self.active, RGRayRuntime.shared.isValidAccess(token) else { return }
                            let scope = RGRayChatScope(accountID: self.dialog.rayAccountID, peerID: person.peerID, threadID: nil)
                            let item = RGRayChatSessionManager.shared.fresh(scope: .chat(scope), accountID: self.dialog.accountID)
                            Task { @MainActor in
                                guard let live = try? await item.peopleBinding(context: self.context), live.valid(),
                                      self.active, RGRayRuntime.shared.isValidAccess(token) else {
                                    self.show(UIAlertController(title: RGAppStrings.Ray.People.find, message: RGAppStrings.Ray.People.error, preferredStyle: .alert), error: true)
                                    return
                                }
                                item.restrictToSelectedPerson()
                                open(item)
                            }
                        })
                    }
                    self.show(alert)
                } catch {
                    self.show(UIAlertController(title: RGAppStrings.Ray.People.find, message: RGAppStrings.Ray.People.error, preferredStyle: .alert), error: true)
                }
            }
        })
        show(prompt)
    }

    func start(author: RayAgreementAuthor?) {
        run { live in
            if let author {
                try await self.list(live, author: author)
                return
            }
            let person = try await live.store.person(peerID: live.info.peerID, scope: live.scope)
            if person?.observationsEnabled == true, let ref = live.selected,
               let (message, author) = try? await live.source(ref), author == .other,
               let text = message.text ?? message.caption, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               text.count <= 1024, text.utf8.count <= 4096, self.active, live.valid() {
                _ = try await live.store.addObservation(source: ref, text: text, kind: .statement, scope: live.scope)
            }
            let alert = UIAlertController(title: live.info.title, message: RGAppStrings.Ray.People.hint, preferredStyle: .alert)
            alert.addTextField {
                $0.placeholder = RGAppStrings.Ray.People.aliases
                $0.text = person?.aliases.joined(separator: ", ")
            }
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.People.save, style: .default) { [weak alert] _ in
                let aliases = (alert?.textFields?.first?.text ?? "").split(separator: ",").map { String($0) }
                self.run { fresh in
                    try await self.saveIdentity(fresh)
                    guard fresh.valid() else { throw RayPeopleError.denied }
                    _ = try await fresh.store.replaceAliases(peerID: fresh.info.peerID, aliases: aliases, scope: fresh.scope)
                }
            })
            if live.selected != nil {
                alert.addAction(UIAlertAction(title: RGAppStrings.Ray.People.add, style: .default) { _ in
                    self.run { fresh in
                        guard let ref = fresh.selected else { throw RayPeopleError.invalid }
                        let (message, author) = try await fresh.source(ref)
                        self.edit(message, author: author, existing: nil)
                    }
                })
            }
            for author in [RayAgreementAuthor.owner, .other] {
                alert.addAction(UIAlertAction(title: self.label(author), style: .default) { _ in
                    self.run { try await self.list($0, author: author) }
                })
            }
            if person != nil {
                alert.addAction(UIAlertAction(title: RGAppStrings.Ray.People.notes, style: .default) { _ in
                    self.run { try await self.notes($0) }
                })
                alert.addAction(UIAlertAction(title: RGAppStrings.Ray.People.remove, style: .destructive) { _ in
                    self.confirm(RGAppStrings.Ray.People.remove, name: live.info.title) { fresh in
                        try await fresh.store.deletePerson(peerID: fresh.info.peerID, scope: fresh.scope)
                    }
                })
            }
            self.show(alert)
        }
    }

    private func notes(_ live: RGRayPeopleBinding) async throws {
        guard let person = try await live.store.person(peerID: live.info.peerID, scope: live.scope) else { throw RayPeopleError.conflict }
        let notes = try await live.store.observations(peerID: person.peerID, scope: live.scope)
        let alert = UIAlertController(title: RGAppStrings.Ray.People.notes, message: RGAppStrings.Ray.People.notesHint, preferredStyle: .alert)
        let toggle = person.observationsEnabled ? RGAppStrings.Ray.People.disable : RGAppStrings.Ray.People.enable
        alert.addAction(UIAlertAction(title: toggle, style: .default) { _ in
            self.run { fresh in
                try await fresh.store.setObservationsEnabled(!person.observationsEnabled, peerID: person.peerID, scope: fresh.scope)
            }
        })
        let reads = await live.reader.readMessages(notes.map(\.source))
        for item in notes {
            guard let read = reads.first(where: { $0.ref == item.source && $0.status == "ok" }),
                  let message = read.message, message.ref == item.source,
                  RayPersonResolver.author(of: message, in: live.info, owner: live.owner, scope: live.scope) == .other else { continue }
            let label: String
            switch item.kind {
            case .statement: label = RGAppStrings.Ray.People.statement
            case .modelInference: label = RGAppStrings.Ray.People.inference
            case .ownerCorrection: label = RGAppStrings.Ray.People.correction
            }
            alert.addAction(UIAlertAction(title: "\(label): \(item.text)", style: .default) { _ in
                self.run { fresh in
                    let (original, author) = try await fresh.source(item.source)
                    guard author == .other else { throw RayPeopleError.denied }
                    let editor = UIAlertController(title: label, message: String(original.displayText.prefix(240)), preferredStyle: .alert)
                    editor.addTextField { $0.text = item.text }
                    editor.addAction(UIAlertAction(title: RGAppStrings.Ray.People.save, style: .default) { [weak editor] _ in
                        let text = editor?.textFields?.first?.text ?? ""
                        self.run { live in
                            guard (try await live.source(item.source)).1 == .other else { throw RayPeopleError.denied }
                            try await live.store.correctObservation(item, text: text, scope: live.scope)
                        }
                    })
                    editor.addAction(UIAlertAction(title: RGAppStrings.Ray.People.deleteNote, style: .destructive) { _ in
                        self.run { try await $0.store.deleteObservation(id: item.id, peerID: item.peerID, scope: $0.scope) }
                    })
                    self.show(editor)
                }
            })
        }
        show(alert)
    }

    private func saveIdentity(_ live: RGRayPeopleBinding) async throws {
        _ = try await live.store.upsertPerson(peerID: live.info.peerID, displayName: live.info.title,
                                              username: live.info.username, scope: live.scope)
    }

    private func confirm(_ title: String, name: String, body: @escaping @MainActor (RGRayPeopleBinding) async throws -> Void) {
        let alert = UIAlertController(title: title, message: name, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: title, style: .destructive) { _ in self.run(body) })
        show(alert)
    }

    private func label(_ author: RayAgreementAuthor) -> String {
        author == .owner ? RGAppStrings.Ray.People.mine : RGAppStrings.Ray.People.other
    }

    private func list(_ live: RGRayPeopleBinding, author: RayAgreementAuthor) async throws {
        let items = try await live.store.agreements(scope: live.scope, author: author, status: nil, peerID: live.info.peerID, limit: 20)
        let alert = UIAlertController(title: label(author), message: live.info.title, preferredStyle: .alert)
        let reads = await live.reader.readMessages(items.compactMap(\.source))
        for item in items {
            guard let ref = item.source, let read = reads.first(where: { $0.ref == ref && $0.status == "ok" }),
                  let message = read.message, message.ref == ref,
                  RayPersonResolver.author(of: message, in: live.info, owner: live.owner, scope: live.scope) == author else { continue }
            let title = (item.status == .fulfilled ? "✓ " : "") + item.text
            alert.addAction(UIAlertAction(title: title, style: .default) { _ in
                self.run { fresh in
                    let (original, actual) = try await fresh.source(ref)
                    guard actual == author else { throw RayPeopleError.denied }
                    self.edit(original, author: author, existing: item)
                }
            })
        }
        if alert.actions.isEmpty { alert.message = RGAppStrings.Ray.People.empty }
        show(alert)
    }

    private func edit(_ message: RayTelegramMessage, author: RayAgreementAuthor, existing: RayAgreement?) {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyy-MM-dd"
        format.isLenient = false
        let alert = UIAlertController(title: label(author), message: String(message.displayText.prefix(240)), preferredStyle: .alert)
        alert.addTextField { $0.text = existing?.text ?? String(message.displayText.prefix(1024)) }
        alert.addTextField {
            $0.placeholder = RGAppStrings.Ray.People.due
            $0.text = existing?.dueAt.map { format.string(from: $0) }
        }
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.People.save, style: .default) { [weak alert] _ in
            guard let fields = alert?.textFields, fields.count == 2 else { return }
            let text = fields[0].text ?? ""
            let raw = fields[1].text ?? ""
            self.run { fresh in
                let due = format.date(from: raw)
                guard raw.isEmpty || due.map({ format.string(from: $0) }) == raw,
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      (try await fresh.source(message.ref)).0 == message else { throw RayPeopleError.invalid }
                if let existing {
                    _ = try await fresh.store.updateAgreement(id: existing.id, revision: existing.revision, text: text,
                                                              dueAt: due, status: existing.status, scope: fresh.scope)
                } else {
                    try await self.saveIdentity(fresh)
                    guard fresh.valid() else { throw RayPeopleError.denied }
                    _ = try await fresh.store.addAgreement(text: text, author: author,
                        authorPeerID: author == .other ? fresh.info.peerID : nil,
                        recipientPeerID: author == .owner ? fresh.info.peerID : nil,
                        dueAt: due, source: message.ref, scope: fresh.scope)
                }
            }
        })
        if let existing {
            alert.addAction(UIAlertAction(title: existing.status == .open ? RGAppStrings.Ray.People.done : RGAppStrings.Ray.People.reopen, style: .default) { _ in
                self.run { fresh in
                    guard (try await fresh.source(message.ref)).1 == author else { throw RayPeopleError.denied }
                    _ = try await fresh.store.updateAgreement(id: existing.id, revision: existing.revision, text: existing.text,
                        dueAt: existing.dueAt, status: existing.status == .open ? .fulfilled : .open, scope: fresh.scope)
                }
            })
            alert.addAction(UIAlertAction(title: RGAppStrings.Ray.People.delete, style: .destructive) { _ in
                self.confirm(RGAppStrings.Ray.People.delete, name: existing.text) { fresh in
                    try await fresh.store.deleteAgreement(id: existing.id, scope: fresh.scope)
                }
            })
        }
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.People.source, style: .default) { _ in
            self.run { fresh in
                guard (try await fresh.source(message.ref)).1 == author,
                      let navigation = self.context.sharedContext.mainWindow?.viewController as? NavigationController else {
                    throw RayPeopleError.denied
                }
                RGRayLinkNavigator.open(ref: message.ref, context: self.context, navigationController: navigation, validate: fresh.valid)
            }
        })
        show(alert)
    }
}
