import Foundation
import AccountContext
import Display
import ItemListUI
import RGCore
import RGHooks
import RGSettingsMenu
import SwiftSignalKit
import UIKit

public enum RGPluginsModule {
    private static var registered = false

    public static func register() {
        assert(Thread.isMainThread)
        guard !self.registered else { return }
        self.registered = true
        RGPluginsHookRouter.register()
        RGRayPluginRewriteHooks.validate.register({ source, expectedID in
            RGPluginPython.rewriteDiagnostic(source: source, expectedID: expectedID)
        }, order: 100)
        RGRayPluginRewriteHooks.install.register({ request in
            let source = request.source
            DispatchQueue.global(qos: .userInitiated).async {
                let diagnostic = RGPluginPython.rewriteDiagnostic(source: source, expectedID: nil)
                DispatchQueue.main.async {
                    if let diagnostic {
                        rgPluginError(context: request.context, from: request.presenter, title: RGPluginStrings.importError, text: diagnostic)
                    } else {
                        rgPluginPresentSourcePreview(context: request.context, from: request.presenter, source: source, fileName: request.fileName)
                    }
                }
            }
            return true
        }, order: 100)
        RGRayPluginRewriteHooks.complete.register({ request in
            MainActor.assumeIsolated {
                rgPluginInstallRewrittenFromRay(
                    context: request.context,
                    source: request.source,
                    expectedID: request.expectedID
                )
            }
        }, order: 100)
        RGRayPluginRewriteHooks.failure.register({ request in
            MainActor.assumeIsolated {
                guard UIApplication.shared.applicationState == .active, request.context.sharedContext.mainWindow != nil else { return false }
                rgPluginError(context: request.context, from: nil, title: request.title, text: request.message)
                return true
            }
        }, order: 100)
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(
            id: RGMenuTabID("more.plugins"),
            parent: .category(.more),
            title: { RGPluginStrings.plugins },
            makeScreen: { rgPluginManagerController(context: $0.context) }
        ), linkIn: .moreTabs, order: 200, subtitle: { RGPluginStrings.menuSubtitle }, icon: .system("puzzlepiece.extension"))
    }
}

func rgOpenPlugins(context: AccountContext, pluginID: String? = nil) {
    assert(Thread.isMainThread)
    guard let navigation = rgPluginNavigation(context: context, from: nil) else { return }
    navigation.pushViewController(rgPluginManagerController(context: context))
    if let pluginID, RGPluginMetadataParser.isValidId(pluginID) {
        navigation.pushViewController(rgPluginDetailController(context: context, id: pluginID))
    }
}

private func rgPluginManagerController(context: AccountContext) -> ItemListController {
    let manager = RGPluginsManager.shared
    manager.activate(context: context)
    let handle = RGPluginScreenHandle()
    let model = combineLatest(queue: .mainQueue(), manager.snapshots, manager.safeMode, RGLocalization.shared.languageCodeSignal)
    |> map { snapshots, safeMode, _ -> RGPluginListModel in
        var model = RGPluginListModel(title: RGPluginStrings.plugins)
        model.toggle("safeMode", 0, title: RGPluginStrings.safeMode, value: safeMode, interactive: false) { enabled in
            if enabled {
                manager.setSafeMode(true)
            } else {
                rgPluginConfirm(context: context, from: handle.controller, title: RGPluginStrings.resumeTitle, text: RGPluginStrings.safeModeActive, confirm: RGPluginStrings.resume) {
                    manager.setSafeMode(false)
                }
            }
        }
        if safeMode {
            model.add("safeMode.info", 0, .text(RGPluginStrings.safeModeActive))
        }

        model.add("installed", 1, .header(RGPluginStrings.installed))
        if snapshots.isEmpty {
            model.add("empty", 1, .text(RGPluginStrings.empty))
        }
        for snapshot in snapshots {
            model.add("plugin.\(snapshot.id)", 1, .disclosure(title: snapshot.record.metadata.name, value: rgPluginStatus(snapshot, safeMode: safeMode), subtitle: snapshot.state.errorMessage.map { String($0.prefix(160)) })) {
                handle.push(rgPluginDetailController(context: context, id: snapshot.id))
            }
        }

        model.add("import", 2, .header(RGPluginStrings.importSection))
        model.add("files", 2, .action(title: RGPluginStrings.files)) {
            rgPluginPickFile(context: context, from: handle.controller)
        }
        model.add("clipboard", 2, .action(title: RGPluginStrings.clipboard)) {
            rgPluginImportClipboard(context: context, from: handle.controller)
        }
        model.add("url", 2, .action(title: RGPluginStrings.url)) {
            handle.push(rgPluginURLController(context: context))
        }
        model.add("reloadAll", 3, .action(title: RGPluginStrings.reloadAll, enabled: !safeMode && snapshots.contains(where: { $0.record.enabled }))) {
            manager.reload(nil)
        }
        let systemMenu = RGPluginsHookRouter.systemMenuEntries(context: context, locations: [.mainMenu, .drawerMenu])
        if !systemMenu.isEmpty {
            model.add("pluginActions.header", 2, .header(RGPluginStrings.pluginActions))
            for entry in systemMenu {
                let descriptor = entry.descriptor
                let rowID = "pluginActions.\(entry.pluginId).\(descriptor.itemId)"
                model.add(rowID, 2, .action(title: descriptor.text)) {
                    RGPluginsHookRouter.invokeSystemMenu(context: context, pluginId: entry.pluginId, itemId: descriptor.itemId)
                }
            }
        }
        return model
    }
    return rgPluginList(context: context, handle: handle, model: model)
}

private func rgPluginStatus(_ snapshot: RGPluginSnapshot, safeMode: Bool) -> String {
    switch snapshot.state {
    case .loaded: return RGPluginStrings.loaded
    case .error: return RGPluginStrings.error
    case .disabled:
        return snapshot.record.enabled && safeMode ? RGPluginStrings.paused : RGPluginStrings.disabled
    }
}

private func rgPluginDetailController(context: AccountContext, id: String) -> ItemListController {
    let manager = RGPluginsManager.shared
    let handle = RGPluginScreenHandle()
    let model = combineLatest(queue: .mainQueue(), manager.snapshots, manager.safeMode, RGLocalization.shared.languageCodeSignal)
    |> map { snapshots, safeMode, _ -> RGPluginListModel in
        guard let snapshot = snapshots.first(where: { $0.id == id }) else {
            var model = RGPluginListModel(title: RGPluginStrings.plugins)
            model.add("removed", 0, .text(RGPluginStrings.unavailable))
            return model
        }
        let metadata = snapshot.record.metadata
        var model = RGPluginListModel(title: metadata.name)
        rgPluginMetadataRows(metadata, in: &model)
        if let source = snapshot.record.sourceUrl.flatMap({ URL(string: $0) }).flatMap(rgPluginURLOrigin) {
            model.add("metadata.origin", 0, .disclosure(title: RGPluginStrings.sourceOrigin, value: source))
        }
        model.toggle("enabled", 1, title: RGPluginStrings.enabled, subtitle: rgPluginStatus(snapshot, safeMode: safeMode), value: snapshot.record.enabled, enabled: !safeMode || snapshot.record.enabled, interactive: false) { enabled in
            if enabled {
                handle.push(rgPluginEnableController(context: context, record: snapshot.record))
            } else {
                manager.setEnabled(id, enabled: false, expectedRecord: snapshot.record)
            }
        }
        if let error = snapshot.state.errorMessage {
            model.add("error", 1, .text(error))
        }
        rgPluginPermissionRows(metadata, in: &model, section: 2)
        model.add("settings", 3, .disclosure(title: RGPluginStrings.settings, enabled: snapshot.state.isLoaded)) {
            handle.push(rgPluginSettingsController(context: context, id: id))
        }
        if !snapshot.state.isLoaded {
            model.add("settings.info", 3, .text(RGPluginStrings.settingsUnavailable))
        }
        model.add("logs", 4, .disclosure(title: RGPluginStrings.logs, value: String(snapshot.logCount))) {
            handle.push(rgPluginLogsController(context: context, id: id))
        }
        model.add("source", 4, .disclosure(title: RGPluginStrings.source)) {
            guard let source = manager.source(id) else {
                rgPluginError(context: context, from: handle.controller, title: RGPluginStrings.error, text: RGPluginStrings.loadError)
                return
            }
            handle.push(RGPluginSourceController(context: context, code: source))
        }
        model.add("rewrite", 4, .action(title: RGRayPluginRewriteText.rewrite)) {
            guard let source = manager.source(id) else {
                rgPluginError(context: context, from: handle.controller, title: RGPluginStrings.error, text: RGPluginStrings.loadError)
                return
            }
            let error = snapshot.state.errorMessage ?? manager.logs.entries(for: id).last(where: { $0.level == .error })?.message
            let hint = metadata.isPython ? error.flatMap { RGPluginPython.errorHint($0) } : nil
            rgPluginRequestRayRewrite(context: context, from: handle.controller, source: source, fileName: nil, pluginID: id, errorHint: hint)
        }
        model.add("export", 4, .action(title: RGPluginStrings.export)) {
            rgPluginExportSource(context: context, id: id, from: handle.controller)
        }
        model.add("reload", 5, .action(title: RGPluginStrings.reload, enabled: snapshot.record.enabled && !safeMode)) {
            manager.reload(id)
        }
        model.add("reset", 5, .action(title: RGPluginStrings.reset, destructive: true)) {
            rgPluginConfirm(context: context, from: handle.controller, title: RGPluginStrings.reset, text: RGPluginStrings.resetWarning, confirm: RGPluginStrings.reset, destructive: true) {
                manager.resetSettings(id)
            }
        }
        model.add("remove", 6, .action(title: RGPluginStrings.remove, destructive: true)) {
            rgPluginConfirm(context: context, from: handle.controller, title: RGPluginStrings.remove, text: RGPluginStrings.removeWarning, confirm: RGPluginStrings.remove, destructive: true) {
                manager.remove(id)
                handle.close()
            }
        }
        return model
    }
    return rgPluginList(context: context, handle: handle, model: model)
}

private func rgPluginEnableController(context: AccountContext, record: RGPluginRecord) -> ItemListController {
    let manager = RGPluginsManager.shared
    let handle = RGPluginScreenHandle()
    let model = combineLatest(queue: .mainQueue(), manager.snapshots, manager.safeMode, RGLocalization.shared.languageCodeSignal)
    |> map { snapshots, safeMode, _ -> RGPluginListModel in
        var model = RGPluginListModel(title: RGPluginStrings.enableTitle)
        guard snapshots.first(where: { $0.id == record.metadata.id })?.record == record else {
            model.add("changed", 0, .text(RGPluginStrings.changed))
            return model
        }
        model.add("id", 0, .disclosure(title: "ID", value: record.metadata.id))
        model.add("warning", 0, .text(RGPluginStrings.enableWarning))
        rgPluginPermissionRows(record.metadata, in: &model, section: 1)
        model.add("enable", 2, .action(title: RGPluginStrings.enable, enabled: !safeMode)) {
            manager.setEnabled(record.metadata.id, enabled: true, expectedRecord: record)
            handle.close()
        }
        return model
    }
    return rgPluginList(context: context, handle: handle, model: model)
}
