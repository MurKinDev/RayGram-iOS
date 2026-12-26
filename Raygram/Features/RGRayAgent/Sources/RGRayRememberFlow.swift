import Foundation
import UIKit
import AccountContext
import Display
import TelegramPresentationData
import UndoUI
import RGCore
import RayContracts
import RayMemory
import RayStorage

/// Presents the editable preview of an owner-typed `запомни …` / `remember …` command and saves
/// the confirmed fact into the active profile's local owner memory. Nothing is stored before the
/// owner presses Save, nothing is sent to a model, and a duplicate or similar fact is never
/// replaced without a separate confirmation.
@MainActor
final class RGRayRememberFlow {
    private let draft: String
    private let context: AccountContext
    private weak var presenter: UIViewController?
    private let onOpenMemory: () -> Void
    private let onSaved: () -> Void
    private let onFinished: () -> Void

    init(
        draft: String,
        context: AccountContext,
        presenter: UIViewController,
        onOpenMemory: @escaping () -> Void,
        onSaved: @escaping () -> Void,
        onFinished: @escaping () -> Void
    ) {
        self.draft = draft
        self.context = context
        self.presenter = presenter
        self.onOpenMemory = onOpenMemory
        self.onSaved = onSaved
        self.onFinished = onFinished
    }

    func begin() {
        let account = self.context.account.id.rg
        Task { @MainActor [weak self] in
            guard let self else { return }
            let binding: RGRayMemoryBinding
            do {
                binding = try await RGRayMemoryBinding.load(context: self.context)
            } catch {
                self.finish(toast: RGAppStrings.Ray.Memory.unavailable)
                return
            }
            guard binding.current(account), RGRayRuntime.shared.accessState(accountID: account) != nil else {
                self.finish(toast: RGAppStrings.Ray.Memory.conflict)
                return
            }
            if !binding.access.enabled {
                self.promptEnable()
                return
            }
            guard binding.access.searchAvailable else {
                self.finish(toast: RGAppStrings.Ray.Memory.unavailable)
                return
            }
            self.presentPreview(binding, account: account)
        }
    }

    private func promptEnable() {
        let alert = UIAlertController(title: RGAppStrings.Ray.Memory.title,
                                      message: RGAppStrings.Ray.Memory.rememberDisabled, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel) { [weak self] _ in
            self?.onFinished()
        })
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.open, style: .default) { [weak self] _ in
            self?.onOpenMemory()
            self?.onFinished()
        })
        self.present(alert)
    }

    private func presentPreview(_ binding: RGRayMemoryBinding, account: RGAccountID) {
        let alert = UIAlertController(title: RGAppStrings.Ray.Memory.rememberTitle,
                                      message: RGAppStrings.Ray.Memory.rememberHint, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = self.draft
            field.placeholder = RGAppStrings.Ray.Memory.fact
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addTextField { field in
            field.placeholder = RGAppStrings.Ray.Memory.tags
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel) { [weak self] _ in
            self?.onFinished()
        })
        let save = UIAlertAction(title: RGAppStrings.Ray.Memory.save, style: .default) { [weak self, weak alert] _ in
            guard let self else { return }
            let fields = alert?.textFields ?? []
            let raw = fields.first?.text ?? ""
            let rawTags = fields.count == 2 ? (fields[1].text ?? "") : ""
            let tags = rawTags.split(separator: ",").map(String.init)
            let validated: (String, [String])
            do {
                validated = try RayMemoryText.validated(raw, tags: tags)
            } catch {
                self.finish(toast: RGAppStrings.Ray.Settings.invalidValue)
                return
            }
            self.submit(text: validated.0, tags: validated.1, binding: binding, account: account)
        }
        alert.addAction(save)
        alert.preferredAction = save
        self.present(alert)
    }

    private func submit(text: String, tags: [String], binding: RGRayMemoryBinding, account: RGAccountID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard binding.current(account),
                  let latest = try? await binding.storage.memoryAccess(binding.access.domain),
                  latest == binding.access else {
                self.finish(toast: RGAppStrings.Ray.Memory.conflict)
                return
            }
            do {
                let matches = try await binding.storage.searchFacts(text, access: binding.access, limit: 3)
                guard binding.current(account) else {
                    self.finish(toast: RGAppStrings.Ray.Memory.conflict)
                    return
                }
                guard !matches.contains(where: { RayMemoryText.canonical($0.text) == RayMemoryText.canonical(text) }) else {
                    self.finish(toast: RGAppStrings.Ray.Memory.duplicate)
                    return
                }
                if let prior = matches.first {
                    self.presentSimilar(prior: prior, text: text, tags: tags, binding: binding, account: account)
                } else {
                    self.commit(.add(text: text, tags: tags), binding: binding, account: account)
                }
            } catch {
                self.finish(toast: RGAppStrings.Ray.Memory.unavailable)
            }
        }
    }

    private func presentSimilar(prior: RayOwnerFact, text: String, tags: [String], binding: RGRayMemoryBinding, account: RGAccountID) {
        let comparison = [RGAppStrings.Ray.Memory.similar, prior.text, prior.tags.joined(separator: ", ")]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
        let alert = UIAlertController(title: RGAppStrings.Ray.Memory.rememberTitle, message: comparison, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.separate, style: .default) { [weak self] _ in
            self?.commit(.add(text: text, tags: tags), binding: binding, account: account)
        })
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Memory.replace, style: .destructive) { [weak self] _ in
            self?.commit(.replace(id: prior.id, revision: prior.revision, text: text, tags: tags), binding: binding, account: account)
        })
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel) { [weak self] _ in
            self?.onFinished()
        })
        self.present(alert)
    }

    private func commit(_ change: RayMemoryChange, binding: RGRayMemoryBinding, account: RGAccountID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard binding.current(account) else {
                self.finish(toast: RGAppStrings.Ray.Memory.conflict)
                return
            }
            do {
                _ = try await binding.storage.changeMemory(change, expected: binding.access)
                guard binding.current(account) else {
                    self.onFinished()
                    return
                }
                RGRayChatSessionManager.shared.forgetMemoryDialogs(binding.access.domain)
                RGRayMemoryChangeCenter.post(binding.access.domain)
                self.toast(RGAppStrings.Ray.Memory.saved)
                self.onSaved()
                self.onFinished()
            } catch {
                switch error as? RayMemoryError {
                case .duplicate: self.finish(toast: RGAppStrings.Ray.Memory.duplicate)
                case .conflict: self.finish(toast: RGAppStrings.Ray.Memory.conflict)
                case .invalidText: self.finish(toast: RGAppStrings.Ray.Settings.invalidValue)
                default: self.finish(toast: RGAppStrings.Ray.Memory.unavailable)
                }
            }
        }
    }

    private func finish(toast text: String) {
        self.toast(text)
        self.onFinished()
    }

    private func toast(_ text: String) {
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let controller = UndoOverlayController(
            presentationData: presentationData,
            content: .info(title: nil, text: text, timeout: nil, customUndoText: nil),
            elevatedLayout: false,
            action: { _ in return false }
        )
        self.context.sharedContext.mainWindow?.present(controller, on: .root)
    }

    private func present(_ alert: UIAlertController) {
        guard let root = self.presenter?.view.window?.rootViewController else {
            self.onFinished()
            return
        }
        var top: UIViewController = root
        while let next = top.presentedViewController {
            if next.isBeingDismissed, let coordinator = next.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.present(alert) }
                return
            }
            guard !(next is UIAlertController) else {
                self.onFinished()
                return
            }
            top = next
        }
        top.present(alert, animated: true)
    }
}
