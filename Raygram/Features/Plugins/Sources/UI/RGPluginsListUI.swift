import Foundation
import UIKit
import AccountContext
import Display
import ItemListUI
import PresentationDataUtils
import RGCore
import SwiftSignalKit
import TelegramPresentationData

final class RGPluginScreenHandle {
    weak var controller: ViewController?
    var filePickerDelegate: UIDocumentPickerDelegate?

    func push(_ controller: ViewController) {
        self.controller?.push(controller)
    }

    func close() {
        self.controller?.dismiss(animated: true)
    }
}

func rgPluginNavigation(context: AccountContext, from presenter: ViewController?) -> NavigationController? {
    return (presenter?.navigationController as? NavigationController)
        ?? (context.sharedContext.mainWindow?.viewController as? NavigationController)
}

@discardableResult
func rgPluginPresentNative(_ controller: UIViewController, from presenter: ViewController?) -> Bool {
    guard var root = presenter?.viewIfLoaded?.window?.rootViewController else { return false }
    while let next = root.presentedViewController, !next.isBeingDismissed {
        root = next
    }
    if let popover = controller.popoverPresentationController {
        popover.sourceView = root.view
        popover.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.midY, width: 1, height: 1)
        popover.permittedArrowDirections = []
    }
    root.present(controller, animated: true)
    return true
}

func rgPluginConfirm(context: AccountContext, from presenter: ViewController?, title: String, text: String, confirm: String, destructive: Bool = false, action: @escaping () -> Void) {
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    let controller = textAlertController(context: context, title: title, text: text, actions: [
        TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {}),
        TextAlertAction(type: destructive ? .destructiveAction : .defaultAction, title: confirm, action: action)
    ], actionLayout: .vertical)
    if let presenter, presenter.viewIfLoaded?.window != nil {
        presenter.present(controller, in: .window(.root))
    } else {
        context.sharedContext.presentGlobalController(controller, nil)
    }
}

func rgPluginError(context: AccountContext, from presenter: ViewController?, title: String, text: String) {
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    let controller = textAlertController(context: context, title: title, text: text, actions: [
        TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})
    ])
    if let presenter, presenter.viewIfLoaded?.window != nil {
        presenter.present(controller, in: .window(.root))
    } else {
        context.sharedContext.presentGlobalController(controller, nil)
    }
}

struct RGPluginListRow: Equatable {
    enum Kind: Equatable {
        case header(String)
        case text(String)
        case action(title: String, destructive: Bool = false, enabled: Bool = true)
        case disclosure(title: String, value: String = "", subtitle: String? = nil, icon: String? = nil, enabled: Bool = true, accent: Bool = false, destructive: Bool = false)
        case toggle(title: String, subtitle: String? = nil, icon: String? = nil, value: Bool, enabled: Bool = true, interactive: Bool = true)
        case check(title: String, selected: Bool)
        case input(value: String, placeholder: String, limit: Int, multiline: Bool, url: Bool)
    }
    let id: String
    let section: Int32
    let kind: Kind
}

struct RGPluginListModel {
    var title: String
    var rows: [RGPluginListRow] = []
    var taps: [String: () -> Void] = [:]
    var toggles: [String: (Bool) -> Void] = [:]
    var inputs: [String: (String) -> Void] = [:]
    var right: ItemListNavigationButton?

    mutating func add(_ id: String, _ section: Int32, _ kind: RGPluginListRow.Kind, tap: (() -> Void)? = nil) {
        self.rows.append(RGPluginListRow(id: id, section: section, kind: kind))
        self.taps[id] = tap
    }

    mutating func toggle(_ id: String, _ section: Int32, title: String, subtitle: String? = nil, icon: String? = nil, value: Bool, enabled: Bool = true, interactive: Bool = true, action: @escaping (Bool) -> Void) {
        self.add(id, section, .toggle(title: title, subtitle: subtitle, icon: icon, value: value, enabled: enabled, interactive: interactive))
        self.toggles[id] = action
    }
}

private final class RGPluginListHandlers {
    var taps: [String: () -> Void] = [:]
    var toggles: [String: (Bool) -> Void] = [:]
    var inputs: [String: (String) -> Void] = [:]
}

private struct RGPluginListEntry: ItemListNodeEntry {
    let row: RGPluginListRow
    let index: Int

    var section: ItemListSectionId { self.row.section }
    var stableId: String { self.row.id }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.index < rhs.index }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let handlers = arguments as! RGPluginListHandlers
        let id = self.row.id
        let tap: () -> Void = { handlers.taps[id]?() }
        switch self.row.kind {
        case let .header(text):
            return ItemListSectionHeaderItem(presentationData: presentationData, text: text, sectionId: self.section)
        case let .text(text):
            return ItemListMultilineTextItem(presentationData: presentationData, text: text, enabledEntityTypes: [], systemStyle: .glass, sectionId: self.section, style: .blocks)
        case let .action(title, destructive, enabled):
            return ItemListActionItem(presentationData: presentationData, systemStyle: .glass, title: title, kind: enabled ? (destructive ? .destructive : .generic) : .disabled, alignment: .natural, sectionId: self.section, style: .blocks, action: { tap() })
        case let .disclosure(title, value, subtitle, icon, enabled, accent, destructive):
            let selectable = enabled && handlers.taps[id] != nil
            return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: icon.flatMap { UIImage(systemName: $0) }, title: title, enabled: enabled, titleColor: accent ? .accent : .primary, label: value, additionalDetailLabel: subtitle, additionalDetailLabelColor: destructive ? .destructive : .generic, rgAdditionalDetailMaximumNumberOfLines: 3, sectionId: self.section, style: .blocks, disclosureStyle: selectable ? .arrow : .none, action: selectable ? { tap() } : nil)
        case let .toggle(title, subtitle, icon, value, enabled, interactive):
            return ItemListSwitchItem(presentationData: presentationData, systemStyle: .glass, icon: icon.flatMap { UIImage(systemName: $0) }, title: title, text: subtitle, value: value, enableInteractiveChanges: interactive, enabled: enabled, maximumNumberOfLines: 2, sectionId: self.section, style: .blocks, updated: { handlers.toggles[id]?($0) })
        case let .check(title, selected):
            return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, title: title, style: .left, checked: selected, zeroSeparatorInsets: false, sectionId: self.section, action: { tap() })
        case let .input(value, placeholder, limit, multiline, url):
            if multiline {
                return ItemListMultilineInputItem(presentationData: presentationData, systemStyle: .glass, text: value, placeholder: placeholder, maxLength: ItemListMultilineInputItemTextLimit(value: limit, display: false), sectionId: self.section, style: .blocks, minimalHeight: 88, textUpdated: { handlers.inputs[id]?($0) }, shouldUpdateText: { $0.count <= limit })
            } else {
                return ItemListSingleLineInputItem(presentationData: presentationData, systemStyle: .glass, title: NSAttributedString(), text: value, placeholder: placeholder, type: .regular(capitalization: !url, autocorrection: !url), clearType: .always, maxLength: limit, sectionId: self.section, textUpdated: { handlers.inputs[id]?($0) }, action: {})
            }
        }
    }
}

func rgPluginList(context: AccountContext, handle: RGPluginScreenHandle, model: Signal<RGPluginListModel, NoError>) -> ItemListController {
    let handlers = RGPluginListHandlers()
    let state = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, model)
    |> map { presentationData, model -> (ItemListControllerState, (ItemListNodeState, RGPluginListHandlers)) in
        handlers.taps = model.taps
        handlers.toggles = model.toggles
        handlers.inputs = model.inputs
        let data = ItemListPresentationData(presentationData)
        let entries = model.rows.enumerated().map { RGPluginListEntry(row: $0.element, index: $0.offset) }
        return (
            ItemListControllerState(presentationData: data, title: .text(model.title), leftNavigationButton: nil, rightNavigationButton: model.right, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false),
            (ItemListNodeState(presentationData: data, entries: entries, style: .blocks, animateChanges: false), handlers)
        )
    }
    let controller = ItemListController(context: context, state: state)
    handle.controller = controller
    return controller
}

func rgPluginPermissionText(_ permissions: [String]) -> String {
    let normalized = permissions.map { $0.lowercased() }
    let known = Set(normalized.compactMap { RGPluginPermission(rawValue: $0)?.rawValue })
    var lines = known.sorted().map { "• " + RGPluginStrings.permission($0) }
    if lines.isEmpty { lines.append(RGPluginStrings.none) }
    if normalized.contains(where: { !known.contains($0) }) { lines.append(RGPluginStrings.unknownPermissions) }
    return lines.joined(separator: "\n")
}

func rgPluginMetadataRows(_ metadata: RGPluginMetadata, in model: inout RGPluginListModel) {
    model.add("metadata.name", 0, .header(metadata.name))
    if !metadata.description.isEmpty {
        model.add("metadata.description", 0, .text(metadata.description))
    }
    model.add("metadata.id", 0, .disclosure(title: "ID", value: metadata.id))
    model.add("metadata.language", 0, .disclosure(title: RGPluginStrings.language, value: metadata.isPython ? "Python (Brython)" : "JavaScript"))
    if metadata.isPython {
        model.add("metadata.python", 0, .text(RGPluginStrings.pythonNote))
    }
    model.add("metadata.version", 0, .disclosure(title: RGPluginStrings.version, value: metadata.version))
    if !metadata.author.isEmpty {
        model.add("metadata.author", 0, .disclosure(title: RGPluginStrings.author, value: metadata.author))
    }
    if let minimum = metadata.minAppVersion {
        model.add("metadata.minimum", 0, .disclosure(title: RGPluginStrings.minimumVersion, value: minimum))
    }
}

func rgPluginPermissionRows(_ metadata: RGPluginMetadata, in model: inout RGPluginListModel, section: Int32) {
    model.add("permissions.header", section, .header(RGPluginStrings.permissions))
    model.add("permissions.body", section, .text(rgPluginPermissionText(metadata.permissions)))
}
