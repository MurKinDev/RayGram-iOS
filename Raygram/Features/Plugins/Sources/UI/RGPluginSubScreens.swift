import Foundation
import UIKit
import AccountContext
import AsyncDisplayKit
import Display
import ItemListUI
import RGCore
import SwiftSignalKit
import TelegramPresentationData

func rgPluginSettingsController(context: AccountContext, id: String, parent: String? = nil, title: String? = nil) -> ItemListController {
    let manager = RGPluginsManager.shared
    let handle = RGPluginScreenHandle()
    let reload = Signal<Void, NoError>.single(()) |> then(manager.settingsReloads |> filter { $0 == id } |> map { _ in () })
    let running = manager.snapshots
    |> map { snapshots in snapshots.first(where: { $0.id == id && $0.state.isLoaded })?.record }
    |> distinctUntilChanged
    let rows = combineLatest(queue: .mainQueue(), running, reload)
    |> mapToSignal { record, _ -> Signal<(Bool, [RGPluginSettingDescriptor]?), NoError> in
        guard record != nil else { return .single((false, nil)) }
        return Signal { subscriber in
            subscriber.putNext((true, nil))
            manager.settings(id, parent: parent) { descriptors in
                subscriber.putNext((true, descriptors))
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
    let model = combineLatest(queue: .mainQueue(), rows, RGLocalization.shared.languageCodeSignal)
    |> map { state, _ -> RGPluginListModel in
        var model = RGPluginListModel(title: title ?? RGPluginStrings.settings)
        guard state.0 else {
            model.add("unavailable", 0, .text(RGPluginStrings.settingsUnavailable))
            return model
        }
        guard let descriptors = state.1 else { return model }
        if descriptors.isEmpty { model.add("empty", 0, .text(RGPluginStrings.noSettings)) }
        var section: Int32 = 0
        for (index, item) in descriptors.enumerated() {
            let rowID = "setting.\(index).\(item.id)"
            let value = item.key.flatMap { manager.value(id, key: $0) } ?? item.defaultValue
            let action: (() -> Void)?
            if item.hasSubScreen {
                action = { handle.push(rgPluginSettingsController(context: context, id: id, parent: item.id, title: item.title)) }
            } else if item.hasOnClick {
                action = { manager.clickSetting(id, descriptor: item) }
            } else {
                action = nil
            }
            switch item.type {
            case .header:
                if index != 0 { section += 1 }
                model.add(rowID, section, .header(item.title))
            case .divider:
                section += 1
            case .switch:
                model.toggle(rowID, section, title: item.title, subtitle: item.subtitle, icon: item.icon, value: value?.boolValue ?? false, enabled: item.key != nil, interactive: false) {
                    manager.changeSetting(id, descriptor: item, value: .bool($0))
                }
            case .selector:
                let selection = value?.doubleValue.flatMap { Int(exactly: $0) }
                let option = selection.flatMap { item.items.indices.contains($0) ? item.items[$0] : nil }
                model.add(rowID, section, .disclosure(title: item.title, value: option ?? "", subtitle: item.subtitle, icon: item.icon, enabled: item.key != nil && !item.items.isEmpty)) {
                    handle.push(rgPluginSelector(context: context, id: id, descriptor: item, selection: selection))
                }
            case .input, .editText:
                model.add(rowID, section, .disclosure(title: item.title, subtitle: item.subtitle, icon: item.icon, enabled: item.key != nil)) {
                    handle.push(rgPluginSettingEditor(context: context, id: id, descriptor: item, value: value?.stringValue ?? ""))
                }
            case .text:
                if item.destructive, let action {
                    model.add(rowID, section, .action(title: item.title, destructive: true), tap: action)
                    if let subtitle = item.subtitle { model.add(rowID + ".subtitle", section, .text(subtitle)) }
                } else {
                    model.add(rowID, section, .disclosure(title: item.title, subtitle: item.subtitle, icon: item.icon, accent: item.accent), tap: action)
                }
            }
        }
        return model
    }
    return rgPluginList(context: context, handle: handle, model: model)
}

private func rgPluginSelector(context: AccountContext, id: String, descriptor: RGPluginSettingDescriptor, selection: Int?) -> ItemListController {
    let handle = RGPluginScreenHandle()
    var model = RGPluginListModel(title: descriptor.title)
    for (index, label) in descriptor.items.enumerated() {
        model.add("option.\(index)", 0, .check(title: label, selected: selection == index)) {
            RGPluginsManager.shared.changeSetting(id, descriptor: descriptor, value: .number(Double(index)))
            handle.close()
        }
    }
    return rgPluginList(context: context, handle: handle, model: .single(model))
}

private func rgPluginSettingEditor(context: AccountContext, id: String, descriptor: RGPluginSettingDescriptor, value: String) -> ItemListController {
    let handle = RGPluginScreenHandle()
    let maxLength = max(0, descriptor.maxLength)
    let draft = ValuePromise<String>(String(value.prefix(maxLength)), ignoreRepeated: true)
    let model = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, draft.get())
    |> map { presentationData, draftValue -> RGPluginListModel in
        var model = RGPluginListModel(title: descriptor.title)
        model.add("input", 0, .input(value: draftValue, placeholder: descriptor.hint ?? "", limit: maxLength, multiline: descriptor.multiline, url: false))
        model.inputs["input"] = { draft.set(String($0.prefix(maxLength))) }
        if let subtitle = descriptor.subtitle { model.add("input.info", 0, .text(subtitle)) }
        model.right = ItemListNavigationButton(content: .text(presentationData.strings.Common_Save), style: .bold, enabled: true, action: {
            RGPluginsManager.shared.changeSetting(id, descriptor: descriptor, value: .string(draftValue))
            handle.close()
        })
        return model
    }
    return rgPluginList(context: context, handle: handle, model: model)
}

func rgPluginLogsController(context: AccountContext, id: String) -> ItemListController {
    let logs = RGPluginsManager.shared.logs
    let handle = RGPluginScreenHandle()
    let events = Signal<[RGPluginLogEntry], NoError> { subscriber in
        let token = logs.addObserver { updated in
            if updated == id {
                DispatchQueue.main.async { subscriber.putNext(logs.entries(for: id)) }
            }
        }
        subscriber.putNext(logs.entries(for: id))
        return ActionDisposable { logs.removeObserver(token) }
    }
    let model = combineLatest(queue: .mainQueue(), events, RGLocalization.shared.languageCodeSignal)
    |> map { entries, _ -> RGPluginListModel in
        var model = RGPluginListModel(title: RGPluginStrings.logs)
        model.add("copy", 0, .action(title: RGPluginStrings.copyLogs, enabled: !entries.isEmpty)) {
            UIPasteboard.general.string = logs.entries(for: id).map(rgPluginLogLine).joined(separator: "\n")
        }
        model.add("clear", 0, .action(title: RGPluginStrings.clearLogs, destructive: true, enabled: !entries.isEmpty)) {
            logs.clear(pluginId: id)
        }
        if entries.isEmpty { model.add("empty", 1, .text(RGPluginStrings.noLogs)) }
        for (index, entry) in entries.reversed().enumerated() {
            model.add("log.\(entry.id)", Int32(index) + 1, .text(rgPluginLogLine(entry)))
        }
        return model
    }
    return rgPluginList(context: context, handle: handle, model: model)
}

private func rgPluginLogLine(_ entry: RGPluginLogEntry) -> String {
    let timestamp = Date(timeIntervalSince1970: entry.timestamp).formatted(date: .omitted, time: .standard)
    return "\(timestamp) [\(entry.level.rawValue.uppercased())] \(entry.message)"
}

final class RGPluginSourceController: ViewController {
    private let textView = UITextView()

    init(context: AccountContext, code: String) {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        super.init(navigationBarPresentationData: NavigationBarPresentationData(presentationData: presentationData))
        self.title = RGPluginStrings.sourceTitle
        self.textView.backgroundColor = presentationData.theme.list.plainBackgroundColor
        self.textView.textColor = presentationData.theme.list.itemPrimaryTextColor
        self.textView.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 13, weight: .regular))
        self.textView.adjustsFontForContentSizeCategory = true
        self.textView.isEditable = false
        self.textView.isSelectable = true
        self.textView.isScrollEnabled = true
        self.textView.contentInsetAdjustmentBehavior = .never
        self.textView.textContainerInset = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        self.textView.text = code
    }

    required init(coder: NSCoder) { preconditionFailure("init(coder:) is not supported") }

    override func loadDisplayNode() {
        super.loadDisplayNode()
        self.displayNode.backgroundColor = self.textView.backgroundColor
        self.displayNode.view.insertSubview(self.textView, at: 0)
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        let top = self.navigationLayout(layout: layout).navigationFrame.maxY
        let frame = CGRect(x: layout.safeInsets.left, y: top, width: max(0, layout.size.width - layout.safeInsets.left - layout.safeInsets.right), height: max(0, layout.size.height - top - layout.safeInsets.bottom))
        transition.updateFrame(view: self.textView, frame: frame)
    }
}

func rgPluginExportSource(context: AccountContext, id: String, from presenter: ViewController?) {
    guard RGPluginMetadataParser.isValidId(id), let code = RGPluginsManager.shared.source(id) else {
        rgPluginError(context: context, from: presenter, title: RGPluginStrings.error, text: RGPluginStrings.loadError)
        return
    }
    DispatchQueue.global(qos: .userInitiated).async { [weak presenter] in
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            let url = directory.appendingPathComponent(id + "." + RGPluginFileFormats.primaryExtension)
            try Data(code.utf8).write(to: url, options: .atomic)
            DispatchQueue.main.async {
                let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                controller.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: directory) }
                if !rgPluginPresentNative(controller, from: presenter) {
                    try? FileManager.default.removeItem(at: directory)
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: directory)
            DispatchQueue.main.async {
                rgPluginError(context: context, from: presenter, title: RGPluginStrings.error, text: error.localizedDescription)
            }
        }
    }
}
