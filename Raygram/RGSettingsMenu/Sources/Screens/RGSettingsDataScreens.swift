import Foundation
import UIKit
import UniformTypeIdentifiers
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ItemListUI
import PresentationDataUtils
import RGCore

// W1-3's own rows: «Настройки RayGram» (language, export / import with a diff / reset) and
// «О приложении» (version, links, license). Data operations are RGCore's (W1-1); this is the UI.

private let rgSourceCodeUrl = "https://github.com/TelegramMessenger/Telegram-iOS"
private let rgImportMaximumFileSize = 4 * 1024 * 1024

func rgRegisterBuiltInRows() {
    // Language: "" follows Telegram, otherwise one of the languages that have RayGram strings.
    RGMenuRegistry.register(RGMenuRow(
        id: "menu.language",
        section: .raygramSettingsLanguage,
        order: 100,
        title: { RGAppStrings.Menu.Settings.language },
        icon: .bundle("Chat/Context Menu/Translate"),
        kind: .choice(.global(RGLocalization.languageOverride), options: rgLanguageOptions())
    ))
    RGMenuRegistry.register(RGMenuRow(
        id: "menu.telegramLanguage",
        section: .raygramSettingsLanguage,
        order: 200,
        title: { RGAppStrings.Menu.Settings.telegramLanguage },
        icon: .bundle("Chat/Context Menu/Globe"),
        kind: .action({ menuContext in
            if let controller = RGSettingsMenuEnvironment.shared.makeTelegramLanguageController?(menuContext.context) {
                menuContext.push(controller)
            }
        }),
        isVisible: { _ in
            return RGSettingsMenuEnvironment.shared.makeTelegramLanguageController != nil
        }
    ))

    RGMenuRegistry.register(RGMenuRow(
        id: "menu.export",
        section: .raygramSettingsData,
        order: 100,
        title: { RGAppStrings.Menu.Settings.exportSettings },
        subtitle: { RGAppStrings.Menu.Settings.exportInfo },
        icon: .bundle("Chat/Context Menu/Share"),
        kind: .action({ menuContext in
            rgExportSettings(menuContext: menuContext)
        })
    ))
    RGMenuRegistry.register(RGMenuRow(
        id: "menu.import",
        section: .raygramSettingsData,
        order: 200,
        title: { RGAppStrings.Menu.Settings.importSettings },
        subtitle: { RGAppStrings.Menu.Settings.importInfo },
        icon: .bundle("Chat/Context Menu/Download"),
        kind: .action({ menuContext in
            rgPickSettingsFile(menuContext: menuContext)
        })
    ))
    RGMenuRegistry.register(RGMenuRow(
        id: "menu.reset",
        section: .raygramSettingsData,
        order: 300,
        title: { RGAppStrings.Menu.Settings.reset },
        kind: .action({ menuContext in
            rgConfirmResetAll(menuContext: menuContext)
        }),
        isDestructive: true
    ))

    RGMenuRegistry.register(RGMenuRow(
        id: "menu.about.version",
        section: .aboutInfo,
        order: 100,
        title: { RGAppStrings.Menu.About.version },
        icon: .ray,
        kind: .action({ menuContext in
            UIPasteboard.general.string = rgAppVersionString()
            menuContext.presentToast(RGAppStrings.Menu.About.versionCopied)
        }),
        label: { _ in
            return rgAppVersionString()
        }
    ))
    for (index, link) in rgMenuLinks.enumerated() {
        let id = link.id
        let url = link.url
        let username = link.username
        RGMenuRegistry.register(RGMenuRow(
            id: "menu.about.\(id)",
            section: .aboutLinks,
            order: (index + 1) * 100,
            title: {
                return rgMenuLinkTitle()
            },
            icon: link.icon,
            kind: .action({ menuContext in
                menuContext.openTelegramLink(url)
            }),
            label: { _ in
                return username
            }
        ))
    }
    RGMenuRegistry.register(RGMenuRow(
        id: "menu.about.source",
        section: .aboutLicense,
        order: 100,
        title: { RGAppStrings.Menu.About.sourceCode },
        icon: .bundle("Chat/Context Menu/Browser"),
        kind: .action({ menuContext in
            menuContext.context.sharedContext.applicationBindings.openUrl(rgSourceCodeUrl)
        })
    ))
}

/// RayGram's languages (owner's decision: en, ru, uk, ar). Names are resolved at display time,
/// so registering the row at launch does not parse every string table.
private let rgMenuLanguageCodes = ["en", "ru", "uk", "ar"]

private func rgLanguageOptions() -> [RGMenuChoiceOption] {
    var options: [RGMenuChoiceOption] = [RGMenuChoiceOption(value: "", title: { RGAppStrings.Core.Language.followTelegram })]
    for code in rgMenuLanguageCodes {
        options.append(RGMenuChoiceOption(value: code, title: {
            return RGLocalization.shared.availableLanguages.first(where: { $0.code == code })?.nativeName ?? code
        }))
    }
    return options
}

// MARK: - Export

/// The export goes to a temporary file that is removed when the share sheet closes; the file is
/// written off the main thread.
private func rgExportSettings(menuContext: RGMenuContext) {
    let store = RGSettingsStore.shared
    let data = store.exportData(accounts: store.registeredAccounts)
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyy-MM-dd"
    let fileName = "raygram-settings-\(formatter.string(from: Date())).json"

    Queue.concurrentDefaultQueue().async {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("raygram-export", isDirectory: true)
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName)
        let written = (try? data.write(to: url, options: .atomic)) != nil
        Queue.mainQueue().async {
            guard written else {
                menuContext.presentToast(RGAppStrings.Menu.Settings.exportFailed)
                return
            }
            let activityController = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            activityController.completionWithItemsHandler = { _, _, _, _ in
                Queue.concurrentDefaultQueue().async {
                    try? FileManager.default.removeItem(at: directory)
                }
            }
            menuContext.presentNative(activityController)
        }
    }
}

// MARK: - Import

/// `UIDocumentPickerViewController` holds its delegate weakly; this one keeps itself alive until a callback.
private final class RGDocumentPickerDelegate: NSObject, UIDocumentPickerDelegate {
    private let completion: (URL?) -> Void
    private var lifetime: RGDocumentPickerDelegate?

    init(completion: @escaping (URL?) -> Void) {
        self.completion = completion
        super.init()
        self.lifetime = self
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        self.completion(urls.first)
        self.lifetime = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        self.completion(nil)
        self.lifetime = nil
    }
}

private func rgPickSettingsFile(menuContext: RGMenuContext) {
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.json, UTType.data], asCopy: true)
    picker.allowsMultipleSelection = false
    let delegate = RGDocumentPickerDelegate(completion: { url in
        guard let url else {
            return
        }
        // The picked copy lives in our tmp/Inbox: read it off the main thread and delete it right away.
        Queue.concurrentDefaultQueue().async {
            var data: Data?
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
            if size > 0 && size <= rgImportMaximumFileSize {
                data = try? Data(contentsOf: url)
            }
            try? FileManager.default.removeItem(at: url)
            Queue.mainQueue().async {
                rgPreviewImport(data: data, menuContext: menuContext)
            }
        }
    })
    picker.delegate = delegate
    menuContext.presentNative(picker)
}

private func rgPreviewImport(data: Data?, menuContext: RGMenuContext) {
    guard let data else {
        menuContext.presentToast(RGSettingsImportError.invalidFormat.localizedText)
        return
    }
    let diff: RGSettingsImportDiff
    do {
        diff = try RGSettingsStore.shared.importPreview(data)
    } catch let error as RGSettingsImportError {
        menuContext.presentToast(error.localizedText)
        return
    } catch {
        menuContext.presentToast(RGSettingsImportError.invalidFormat.localizedText)
        return
    }
    if diff.isEmpty {
        menuContext.presentToast(RGAppStrings.Menu.Settings.importNoChanges)
        return
    }
    menuContext.push(rgMakeImportDiffController(diff: diff, menuContext: menuContext))
}

/// Compact JSON of a value → what a person reads.
private func rgImportValueText(_ json: String) -> String {
    switch json {
    case "true":
        return RGAppStrings.Menu.Settings.valueOn
    case "false":
        return RGAppStrings.Menu.Settings.valueOff
    case "null", "":
        return "—"
    default:
        break
    }
    var text = json
    if text.count >= 2 && text.hasPrefix("\"") && text.hasSuffix("\"") {
        text = String(text.dropFirst().dropLast())
    }
    if text.count > 48 {
        text = String(text.prefix(47)) + "…"
    }
    return text
}

private enum RGImportDiffEntry: ItemListNodeEntry {
    case changesHeader(String)
    case change(index: Int, title: String, detail: String, scope: String?)
    case notes(String)
    case apply(String)

    var section: ItemListSectionId {
        switch self {
        case .changesHeader, .change, .notes:
            return 0
        case .apply:
            return 1
        }
    }

    var stableId: Int {
        switch self {
        case .changesHeader:
            return 0
        case let .change(index, _, _, _):
            return 1 + index
        case .notes:
            return Int.max - 1
        case .apply:
            return Int.max
        }
    }

    static func <(lhs: RGImportDiffEntry, rhs: RGImportDiffEntry) -> Bool {
        return lhs.stableId < rhs.stableId
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let apply = arguments as! () -> Void
        switch self {
        case let .changesHeader(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text.uppercased(), sectionId: self.section)
        case let .change(_, title, detail, scope):
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, title: title, label: scope ?? "", labelStyle: .text, additionalDetailLabel: detail, sectionId: self.section, style: .blocks, disclosureStyle: .none, action: nil)
        case let .notes(text):
            return ItemListTextItem(presentationData: presentationData, text: .plain(text), sectionId: self.section)
        case let .apply(title):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: .generic, alignment: .center, sectionId: self.section, style: .blocks, action: {
                apply()
            })
        }
    }
}

private func rgMakeImportDiffController(diff: RGSettingsImportDiff, menuContext: RGMenuContext) -> ViewController {
    let context = menuContext.context
    var dismissImpl: (() -> Void)?
    let apply: () -> Void = {
        RGSettingsStore.shared.applyImport(diff)
        dismissImpl?()
        menuContext.presentToast(RGAppStrings.Menu.Settings.importDone)
    }

    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, RGLocalization.shared.languageCodeSignal)
    |> map { presentationData, _ -> (ItemListControllerState, (ItemListNodeState, () -> Void)) in
        let storage = RGMenuStorage.shared
        var entries: [RGImportDiffEntry] = [.changesHeader(RGAppStrings.Menu.Settings.importChanges(count: diff.changes.count))]
        for (index, change) in diff.changes.enumerated() {
            var title = change.key
            if let row = storage.row(forSettingKey: change.key) {
                title = row.title()
                // A child of «Скрыть в сообщениях» is «Время» on its own: name its group too.
                if let groupId = storage.groupByChildId[row.id], let group = storage.rowsById[groupId] {
                    title = group.title() + " › " + title
                }
            }
            let scope: String?
            switch change.scope {
            case .account:
                scope = RGAppStrings.Menu.Settings.scopeAccount
            case .global, .appGroup:
                scope = nil
            }
            entries.append(.change(index: index, title: title, detail: "\(rgImportValueText(change.oldValue)) → \(rgImportValueText(change.newValue))", scope: scope))
        }
        var notes: [String] = []
        if !diff.skippedKeys.isEmpty {
            notes.append(RGAppStrings.Menu.Settings.importSkipped(count: diff.skippedKeys.count))
        }
        if !diff.unknownKeys.isEmpty {
            notes.append(RGAppStrings.Menu.Settings.importUnknown(count: diff.unknownKeys.count))
        }
        if !diff.unmatchedAccounts.isEmpty {
            notes.append(RGAppStrings.Menu.Settings.importUnmatchedAccounts(count: diff.unmatchedAccounts.count))
        }
        if !notes.isEmpty {
            entries.append(.notes(notes.joined(separator: "\n")))
        }
        entries.append(.apply(RGAppStrings.Menu.Settings.importApply))

        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(RGAppStrings.Menu.Settings.importTitle), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, animateChanges: false)
        return (controllerState, (listState, apply))
    }

    let controller = ItemListController(context: context, state: signal)
    dismissImpl = { [weak controller] in
        if let navigationController = controller?.navigationController as? NavigationController {
            let _ = navigationController.popViewController(animated: true)
        }
    }
    return controller
}

// MARK: - Reset

private func rgConfirmResetAll(menuContext: RGMenuContext) {
    let presentationData = menuContext.presentationData
    menuContext.present(textAlertController(context: menuContext.context, title: RGAppStrings.Menu.Settings.resetTitle, text: RGAppStrings.Menu.Settings.resetText, actions: [
        TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
        TextAlertAction(type: .destructiveAction, title: RGAppStrings.Menu.Settings.resetConfirm, action: {
            let store = RGSettingsStore.shared
            store.resetAll(accounts: store.registeredAccounts)
            menuContext.presentToast(RGAppStrings.Menu.Settings.resetDone)
        })
    ]))
}
