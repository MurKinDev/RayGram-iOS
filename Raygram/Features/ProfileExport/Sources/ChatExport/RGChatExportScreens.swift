import Foundation
import UIKit
import Display
import AppBundle
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import LocalizedPeerData
import ContextUI
import ItemListUI
import RGCore
import RGHooks
import RGSettingsMenu

// Screens of the export: what to include (the choice is remembered), the progress with "Cancel",
// the result ("Save to Files", "Share ZIP", "Done" — the temporary tree is deleted
// after it was saved), and the list of exports left unfinished. Entry points: «…» of a profile and
// Messages › Chat export.

enum RGChatExportMenu {
    static let infoSection = RGMenuSectionID("messages.export.info")

    static func register() {
        RGMenuRegistry.register(RGMenuRow(
            id: "chatExport.chat",
            section: .main(of: .messagesExport),
            order: 100,
            title: { RGAppStrings.ChatExport.Menu.chat },
            subtitle: { RGAppStrings.ChatExport.Menu.chatInfo },
            icon: .bundle("Chat/Context Menu/Message"),
            kind: .action({ context in
                rgChatExportPickChat(context: context.context, push: { controller in
                    context.push(controller)
                })
            }),
            searchKeywords: { [RGAppStrings.ChatExport.Menu.keywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "chatExport.account",
            section: .main(of: .messagesExport),
            order: 200,
            title: { RGAppStrings.ChatExport.Menu.account },
            subtitle: { RGAppStrings.ChatExport.Menu.accountInfo },
            icon: .bundle("Chat/Context Menu/Archive"),
            kind: .action({ context in
                context.push(rgMakeChatExportSetupScreen(context: context.context, mode: .account, title: RGAppStrings.ChatExport.Setup.accountTitle))
            }),
            searchKeywords: { [RGAppStrings.ChatExport.Menu.keywords] }
        ))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: RGChatExportMenu.infoSection,
            screen: .tab(.messagesExport),
            order: 300,
            footer: { _ in RGAppStrings.ChatExport.Menu.footer }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "chatExport.jobs",
            section: RGChatExportMenu.infoSection,
            order: 100,
            title: { RGAppStrings.ChatExport.Menu.jobs },
            subtitle: { RGAppStrings.ChatExport.Menu.jobsInfo },
            icon: .bundle("Chat/Context Menu/Download"),
            kind: .action({ context in
                if RGChatExportManager.shared.current != nil {
                    // The screen of the current export offers «Save to Files» and «Share ZIP» once it
                    // is done: the same check as before an export starts.
                    RGChatExportAuth.authenticate(reason: RGAppStrings.ChatExport.Jobs.authReason, completion: { success in
                        if success {
                            context.push(rgMakeChatExportProgressScreen(context: context.context))
                        }
                    })
                } else {
                    context.push(rgMakeChatExportJobsScreen(context: context.context))
                }
            }),
            searchKeywords: { [RGAppStrings.ChatExport.Menu.keywords] }
        ))

        RGPeerInfoHooks.menuItems.register({ peerInfo in
            if peerInfo.isSettings {
                return []
            }
            let context = peerInfo.context
            let peer = peerInfo.chatPeer ?? peerInfo.peer
            weak let controller = peerInfo.controller
            return [.action(ContextMenuActionItem(text: RGAppStrings.ChatExport.Menu.profileItem, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Download"), color: theme.contextMenu.primaryColor)
            }, action: { contextController, _ in
                contextController?.dismiss(completion: nil)
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                let title = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                controller?.push(rgMakeChatExportSetupScreen(context: context, mode: .chat(peer.id.rgKey), title: title))
            }))]
        })
    }
}

private func rgChatExportPickChat(context: AccountContext, push: @escaping (ViewController) -> Void) {
    let picker = context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(context: context, filter: [.doNotSearchMessages], hasContactSelector: false, title: RGAppStrings.ChatExport.Menu.chat))
    picker.peerSelected = { [weak picker] peer, _ in
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let title = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
        let setup = rgMakeChatExportSetupScreen(context: context, mode: .chat(peer.id.rgKey), title: title)
        if let navigationController = picker?.navigationController as? NavigationController {
            navigationController.replaceTopController(setup, animated: true)
        } else {
            push(setup)
        }
    }
    push(picker)
}

private func rgChatExportSizeLabel(_ value: String) -> String {
    if value == "0" {
        return RGAppStrings.ChatExport.Setup.sizeUnlimited
    }
    return RGAppStrings.ChatExport.Setup.sizeMegabytes(size: value)
}

private func rgChatExportErrorText(_ code: String?) -> String {
    switch code {
    case "noSpace":
        return RGAppStrings.ChatExport.Progress.errorNoSpace
    case "chatNotFound":
        return RGAppStrings.ChatExport.Progress.errorChatNotFound
    default:
        return RGAppStrings.ChatExport.Progress.errorWrite
    }
}

// MARK: - Setup

func rgMakeChatExportSetupScreen(context: AccountContext, mode: RGChatExportMode, title: String) -> ViewController {
    weak var controllerRef: ItemListController?

    let model = combineLatest(queue: .mainQueue(), RGSettingsStore.shared.revision, RGLocalization.shared.languageCodeSignal)
    |> map { _, _ -> RGPEScreenModel in
        var model = RGPEScreenModel(title: RGAppStrings.ChatExport.Setup.title)
        let options = RGChatExportSettings.currentOptions()

        model.sections.append([
            RGPERow(id: "target", kind: .header(RGAppStrings.ChatExport.Setup.target)),
            RGPERow(id: "targetName", kind: .info(title))
        ])

        let toggles: [(String, String, RGSetting<Bool>)] = [
            ("photos", RGAppStrings.ChatExport.Setup.photos, RGChatExportSettings.photos),
            ("videos", RGAppStrings.ChatExport.Setup.videos, RGChatExportSettings.videos),
            ("voice", RGAppStrings.ChatExport.Setup.voiceMessages, RGChatExportSettings.voiceMessages),
            ("round", RGAppStrings.ChatExport.Setup.videoMessages, RGChatExportSettings.videoMessages),
            ("stickers", RGAppStrings.ChatExport.Setup.stickers, RGChatExportSettings.stickers),
            ("gifs", RGAppStrings.ChatExport.Setup.gifs, RGChatExportSettings.gifs),
            ("files", RGAppStrings.ChatExport.Setup.files, RGChatExportSettings.files)
        ]
        var mediaRows: [RGPERow] = [RGPERow(id: "mediaHeader", kind: .header(RGAppStrings.ChatExport.Setup.mediaHeader))]
        for (id, label, setting) in toggles {
            mediaRows.append(RGPERow(id: id, kind: .check(title: label, subtitle: nil, checked: setting.value)))
            model.tap[id] = {
                setting.set(!setting.value)
            }
        }
        if options.includesMedia {
            mediaRows.append(RGPERow(id: "size", kind: .disclosure(title: RGAppStrings.ChatExport.Setup.sizeLimit, label: rgChatExportSizeLabel(RGChatExportSettings.sizeLimit.value), icon: nil, enabled: true)))
            model.tap["size"] = {
                rgPEPresentActionSheet(context: context, from: controllerRef, buttons: RGChatExportSettings.sizeLimitValues.map { value in
                    return (title: rgChatExportSizeLabel(value), isDestructive: false, action: {
                        RGChatExportSettings.sizeLimit.set(value)
                    })
                })
            }
        }
        mediaRows.append(RGPERow(id: "mediaFooter", kind: .footer(RGAppStrings.ChatExport.Setup.mediaFooter)))
        model.sections.append(mediaRows)

        let format = RGChatExportSettings.format.value
        model.sections.append([
            RGPERow(id: "formatHeader", kind: .header(RGAppStrings.ChatExport.Setup.formatHeader)),
            RGPERow(id: "formatHTML", kind: .check(title: RGAppStrings.ChatExport.Setup.formatHtml, subtitle: nil, checked: format == "html")),
            RGPERow(id: "formatJSON", kind: .check(title: RGAppStrings.ChatExport.Setup.formatJson, subtitle: nil, checked: format == "json")),
            RGPERow(id: "formatBoth", kind: .check(title: RGAppStrings.ChatExport.Setup.formatBoth, subtitle: nil, checked: format != "html" && format != "json"))
        ])
        model.tap["formatHTML"] = {
            RGChatExportSettings.format.set("html")
        }
        model.tap["formatJSON"] = {
            RGChatExportSettings.format.set("json")
        }
        model.tap["formatBoth"] = {
            RGChatExportSettings.format.set("both")
        }

        var startFooter = RGAppStrings.ChatExport.Setup.startFooter
        if case .account = mode {
            startFooter = RGAppStrings.ChatExport.Setup.accountFooter
        }
        if let free = RGChatExportJob.freeSpace() {
            startFooter += "\n" + RGAppStrings.ChatExport.Setup.freeSpace(size: RGChatExportFormat.fileSize(free))
        }
        model.sections.append([
            RGPERow(id: "start", kind: .action(title: RGAppStrings.ChatExport.Setup.start, destructive: false, enabled: true)),
            RGPERow(id: "startFooter", kind: .footer(startFooter))
        ])
        model.tap["start"] = {
            guard let controller = controllerRef else {
                return
            }
            if RGChatExportManager.shared.isBusy {
                rgPEPresentToast(context: context, from: controller, text: RGAppStrings.ChatExport.Setup.alreadyRunning)
                return
            }
            if let free = RGChatExportJob.freeSpace(), free < RGChatExportJob.minimumFreeSpace {
                rgPEPresentToast(context: context, from: controller, text: RGAppStrings.ChatExport.Progress.errorNoSpace)
                return
            }
            RGChatExportAuth.authenticate(reason: RGAppStrings.ChatExport.Setup.authReason, completion: { success in
                guard success, let controller = controllerRef else {
                    return
                }
                if RGChatExportManager.shared.start(context: context, mode: mode, title: title) {
                    if let navigationController = controller.navigationController as? NavigationController {
                        navigationController.replaceTopController(rgMakeChatExportProgressScreen(context: context), animated: true)
                    }
                } else {
                    rgPEPresentToast(context: context, from: controller, text: RGAppStrings.ChatExport.Setup.alreadyRunning)
                }
            })
        }
        return model
    }
    let controller = rgPEMakeListController(context: context, model: model)
    controllerRef = controller
    return controller
}

// MARK: - Progress and result

private final class RGChatExportPickerDelegate: NSObject, UIDocumentPickerDelegate {
    let completed: () -> Void

    init(completed: @escaping () -> Void) {
        self.completed = completed
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        self.completed()
    }
}

/// Keeps the document picker's delegate alive as long as the screen.
private final class RGChatExportDelegateHolder {
    var delegate: RGChatExportPickerDelegate?
}

private func rgPEPresentNative(_ controller: UIViewController, from presenter: ViewController?) {
    guard var top = presenter?.view.window?.rootViewController else {
        return
    }
    while let presented = top.presentedViewController {
        top = presented
    }
    if let popover = controller.popoverPresentationController {
        popover.sourceView = top.view
        popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0.0, height: 0.0)
        popover.permittedArrowDirections = []
    }
    top.present(controller, animated: true)
}

func rgMakeChatExportProgressScreen(context: AccountContext) -> ViewController {
    weak var controllerRef: ItemListController?
    let pickerDelegate = RGChatExportDelegateHolder()
    let archiving = ValuePromise<Float?>(nil, ignoreRepeated: true)
    let archiveDisposable = MetaDisposable()

    let model = combineLatest(queue: .mainQueue(), RGChatExportManager.shared.progress, archiving.get(), RGLocalization.shared.languageCodeSignal)
    |> map { progress, archiveProgress, _ -> RGPEScreenModel in
        var model = RGPEScreenModel(title: RGAppStrings.ChatExport.Progress.title)
        guard let progress = progress, let job = RGChatExportManager.shared.current else {
            model.sections.append([RGPERow(id: "none", kind: .info(RGAppStrings.ChatExport.Progress.none))])
            return model
        }
        let jobId = progress.jobId

        var status: String
        switch progress.stage {
        case .planning:
            status = RGAppStrings.ChatExport.Progress.planning
        case .sections:
            status = RGAppStrings.ChatExport.Progress.sections
        case .chats:
            status = RGAppStrings.ChatExport.Progress.chat(index: "\(min(progress.chatIndex + 1, progress.chatCount))", count: progress.chatCount, name: progress.chatName ?? "")
        case .finished:
            status = RGAppStrings.ChatExport.Progress.finished
        case .failed:
            status = RGAppStrings.ChatExport.Progress.failed(reason: rgChatExportErrorText(progress.errorCode))
        }
        let stats = RGAppStrings.ChatExport.Progress.stats(messages: "\(progress.messages)", files: "\(progress.files)", size: RGChatExportFormat.fileSize(progress.bytes))
        model.sections.append([
            RGPERow(id: "header", kind: .header(progress.title)),
            RGPERow(id: "status", kind: .info(status + "\n" + stats))
        ])

        switch progress.stage {
        case .finished:
            var rows: [RGPERow] = [
                RGPERow(id: "saveFiles", kind: .action(title: RGAppStrings.ChatExport.Progress.saveToFiles, destructive: false, enabled: archiveProgress == nil)),
                RGPERow(id: "shareZip", kind: .action(title: archiveProgress.map { RGAppStrings.ChatExport.Progress.archiving(percent: "\(Int($0 * 100.0))") } ?? RGAppStrings.ChatExport.Progress.shareZip, destructive: false, enabled: archiveProgress == nil)),
                RGPERow(id: "done", kind: .action(title: RGAppStrings.ChatExport.Progress.done, destructive: true, enabled: true))
            ]
            rows.append(RGPERow(id: "doneFooter", kind: .footer(RGAppStrings.ChatExport.Progress.doneFooter)))
            model.sections.append(rows)
            let finish = {
                archiveDisposable.set(nil)
                RGChatExportManager.shared.discard(jobId: jobId)
                controllerRef?.dismiss()
            }
            model.tap["saveFiles"] = {
                let picker = UIDocumentPickerViewController(forExporting: [job.resultURL], asCopy: true)
                let delegate = RGChatExportPickerDelegate(completed: finish)
                pickerDelegate.delegate = delegate
                picker.delegate = delegate
                rgPEPresentNative(picker, from: controllerRef)
            }
            model.tap["shareZip"] = {
                archiving.set(0.0)
                archiveDisposable.set((RGChatExportManager.shared.archive(folder: job.resultURL)
                |> deliverOnMainQueue).start(next: { value, url in
                    archiving.set(url == nil && value < 1.0 ? value : nil)
                    if let url = url {
                        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                        activity.completionWithItemsHandler = { _, completed, _, _ in
                            if completed {
                                finish()
                            }
                        }
                        rgPEPresentNative(activity, from: controllerRef)
                    } else if value >= 1.0, let controller = controllerRef {
                        rgPEPresentToast(context: context, from: controller, text: RGAppStrings.ChatExport.Progress.zipFailed)
                    }
                }))
            }
            model.tap["done"] = finish
        case .failed:
            model.sections.append([
                RGPERow(id: "retry", kind: .action(title: RGAppStrings.ChatExport.Progress.retry, destructive: false, enabled: true)),
                RGPERow(id: "delete", kind: .action(title: RGAppStrings.ChatExport.Progress.delete, destructive: true, enabled: true))
            ])
            model.tap["retry"] = {
                if let free = RGChatExportJob.freeSpace(), free < RGChatExportJob.minimumFreeSpace, let controller = controllerRef {
                    rgPEPresentToast(context: context, from: controller, text: RGAppStrings.ChatExport.Progress.errorNoSpace)
                    return
                }
                RGChatExportManager.shared.retry()
            }
            model.tap["delete"] = {
                RGChatExportManager.shared.discard(jobId: jobId)
                controllerRef?.dismiss()
            }
        case .planning, .sections, .chats:
            model.sections.append([
                RGPERow(id: "cancel", kind: .action(title: RGAppStrings.ChatExport.Progress.cancel, destructive: true, enabled: true)),
                RGPERow(id: "cancelFooter", kind: .footer(RGAppStrings.ChatExport.Progress.runningFooter))
            ])
            model.tap["cancel"] = {
                rgPEConfirmDestructive(context: context, from: controllerRef, title: RGAppStrings.ChatExport.Progress.cancelTitle, text: RGAppStrings.ChatExport.Progress.cancelText, confirm: RGAppStrings.ChatExport.Progress.cancel, action: {
                    RGChatExportManager.shared.cancel()
                    controllerRef?.dismiss()
                })
            }
        }
        return model
    }
    let controller = rgPEMakeListController(context: context, model: model)
    controllerRef = controller

    // The screen does not lock while it shows a running export.
    let idleDisposable = MetaDisposable()
    controller.didAppear = { _ in
        idleDisposable.set((RGChatExportManager.shared.progress
        |> deliverOnMainQueue).start(next: { progress in
            UIApplication.shared.isIdleTimerDisabled = progress?.isRunning == true
        }))
    }
    controller.didDisappear = { _ in
        idleDisposable.set(nil)
        UIApplication.shared.isIdleTimerDisabled = false
    }
    return controller
}

// MARK: - Unfinished exports

func rgMakeChatExportJobsScreen(context: AccountContext) -> ViewController {
    weak var controllerRef: ItemListController?
    let format = RGChatExportFormat(languageCode: RGLocalization.shared.languageCode)

    let model = combineLatest(queue: .mainQueue(), RGChatExportManager.shared.storedJobs(accountId: context.account.id.int64), RGLocalization.shared.languageCodeSignal)
    |> map { journals, _ -> RGPEScreenModel in
        var model = RGPEScreenModel(title: RGAppStrings.ChatExport.Jobs.title)
        var rows: [RGPERow] = [RGPERow(id: "header", kind: .header(RGAppStrings.ChatExport.Jobs.header))]
        if journals.isEmpty {
            rows.append(RGPERow(id: "empty", kind: .info(RGAppStrings.ChatExport.Jobs.empty)))
        }
        for journal in journals {
            let id = "job" + journal.id
            let state: String
            switch journal.stage {
            case .finished:
                state = RGAppStrings.ChatExport.Jobs.finished
            case .failed:
                state = rgChatExportErrorText(journal.errorCode)
            case .planning, .sections, .chats:
                state = RGAppStrings.ChatExport.Jobs.paused(index: "\(journal.chatIndex)", count: journal.chats.count)
            }
            rows.append(RGPERow(id: id, kind: .disclosure(title: journal.title, label: format.full(journal.createdAt) + " · " + state, icon: nil, enabled: true)))
            model.tap[id] = {
                var buttons: [(title: String, isDestructive: Bool, action: () -> Void)] = []
                if journal.stage != .finished {
                    buttons.append((title: RGAppStrings.ChatExport.Jobs.resume, isDestructive: false, action: {
                        RGChatExportAuth.authenticate(reason: RGAppStrings.ChatExport.Setup.authReason, completion: { success in
                            guard success, let controller = controllerRef else {
                                return
                            }
                            if RGChatExportManager.shared.resume(context: context, journal: journal) {
                                controller.push(rgMakeChatExportProgressScreen(context: context))
                            } else {
                                rgPEPresentToast(context: context, from: controller, text: RGAppStrings.ChatExport.Setup.alreadyRunning)
                            }
                        })
                    }))
                } else {
                    buttons.append((title: RGAppStrings.ChatExport.Jobs.open, isDestructive: false, action: {
                        // A finished export can be saved or shared from its screen: Face ID first, as
                        // before it was made.
                        RGChatExportAuth.authenticate(reason: RGAppStrings.ChatExport.Jobs.authReason, completion: { success in
                            guard success, let controller = controllerRef else {
                                return
                            }
                            if RGChatExportManager.shared.resume(context: context, journal: journal) {
                                controller.push(rgMakeChatExportProgressScreen(context: context))
                            }
                        })
                    }))
                }
                buttons.append((title: RGAppStrings.ChatExport.Jobs.delete, isDestructive: true, action: {
                    RGChatExportManager.shared.discard(jobId: journal.id)
                }))
                rgPEPresentActionSheet(context: context, from: controllerRef, title: journal.title, buttons: buttons)
            }
        }
        rows.append(RGPERow(id: "footer", kind: .footer(RGAppStrings.ChatExport.Jobs.footer)))
        model.sections.append(rows)
        return model
    }
    let controller = rgPEMakeListController(context: context, model: model)
    controllerRef = controller
    return controller
}
