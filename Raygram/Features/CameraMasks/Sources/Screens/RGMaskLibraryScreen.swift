import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import ItemListUI
import PresentationDataUtils
import RGCore
import RGFeaturesShared

enum RGMaskLibraryTarget {
    /// The user's own choice for round videos and calls.
    case current
    /// The anonymous mode's mask.
    case anonymous
}

/// What the library screen shows: refreshed by the stores' signals, read by the content closure.
private final class RGMaskLibraryState {
    var userEntries: [RGMaskStoreEntry] = []
    var catalogEntries: [RGMaskCatalogEntry] = []
    var cacheSize: Int64?
}

/// «Маски»: pick a mask (built-in, own, from the catalog) and manage the catalog cache. Opening it
/// refreshes the catalog if it is stale (only while masks are in use); nothing else touches the
/// network, and the cache size is computed once in the background, not on every update.
func rgMakeMaskLibraryScreen(context: AccountContext, target: RGMaskLibraryTarget) -> ViewController {
    let state = RGMaskLibraryState()
    let accountId = context.account.id.rg
    let refresh = ValuePromise<Int>(0, ignoreRepeated: false)
    var refreshValue = 0
    let bump = {
        refreshValue += 1
        refresh.set(refreshValue)
    }
    let extra: Signal<Void, NoError> = combineLatest(
        RGMaskStore.shared.entries,
        RGMaskCatalog.shared.entries,
        RGMaskEngine.shared.changes.get(),
        refresh.get()
    )
    |> deliverOnMainQueue
    |> map { userEntries, catalogEntries, _, _ -> Void in
        state.userEntries = userEntries
        state.catalogEntries = catalogEntries
        return Void()
    }

    weak var controllerRef: ViewController?
    let languageCode = { RGLocalization.shared.languageCode }

    let currentSelection: () -> RGMaskSelection = {
        switch target {
        case .current:
            return RGMaskSelection(storage: RGMaskSettings.selection.value)
        case .anonymous:
            return RGMaskSelection(storage: RGAnonymousMode.mask.value)
        }
    }
    let select: (RGMaskSelection) -> Void = { selection in
        switch target {
        case .current:
            RGMaskEngine.shared.select(selection, account: accountId)
        case .anonymous:
            RGAnonymousMode.mask.set(selection.storage)
            RGMaskEngine.shared.retry(selection)
        }
    }

    let controller = rgMakeListScreen(context: context, extra: extra, content: {
        let selected = currentSelection()
        var rows: [RGListRow] = []

        rows.append(RGListRow(id: "builtin.header", section: 0, kind: .header(RGAppStrings.CameraMasks.Masks.builtInSection)))
        if case .current = target {
            rows.append(RGListRow(id: "none", section: 0, kind: .checkbox(title: RGAppStrings.CameraMasks.Masks.none, subtitle: nil, checked: selected == .none, enabled: true), action: {
                select(.none)
            }))
        }
        for id in RGBuiltInMasks.ids {
            let selection = RGMaskSelection.builtIn(id)
            rows.append(RGListRow(id: "builtin." + id, section: 0, kind: .checkbox(title: RGBuiltInMasks.glyph(id: id) + "  " + RGBuiltInMasks.title(id: id), subtitle: nil, checked: selected == selection, enabled: true), action: {
                select(selection)
            }))
        }

        rows.append(RGListRow(id: "user.header", section: 1, kind: .header(RGAppStrings.CameraMasks.Masks.ownSection)))
        for entry in state.userEntries {
            let selection = RGMaskSelection.user(entry.id)
            rows.append(RGListRow(id: "user." + entry.id, section: 1, kind: .checkbox(title: entry.manifest.displayName(languageCode: languageCode()), subtitle: RGAppStrings.CameraMasks.Studio.layers(count: entry.manifest.effects.count), checked: selected == selection, enabled: true), action: {
                select(selection)
            }))
        }
        rows.append(RGListRow(id: "user.create", section: 1, kind: .action(title: RGAppStrings.CameraMasks.Studio.create, destructive: false, enabled: true), action: {
            controllerRef?.push(rgMakeMaskStudioHome(context: context))
        }))

        rows.append(RGListRow(id: "catalog.header", section: 2, kind: .header(RGAppStrings.CameraMasks.Masks.catalogSection)))
        if !RGMaskCatalog.isAvailable {
            rows.append(RGListRow(id: "catalog.unavailable", section: 2, kind: .footer(RGAppStrings.CameraMasks.Masks.catalogUnavailable)))
        } else if state.catalogEntries.isEmpty {
            rows.append(RGListRow(id: "catalog.empty", section: 2, kind: .footer(RGAppStrings.CameraMasks.Masks.catalogEmpty)))
        } else {
            for entry in state.catalogEntries {
                let selection = RGMaskSelection.catalog(entry.id)
                rows.append(RGListRow(id: "catalog." + entry.id, section: 2, kind: .checkbox(title: entry.displayName(languageCode: languageCode()), subtitle: nil, checked: selected == selection, enabled: true), action: {
                    select(selection)
                }))
            }
        }

        if case .current = target, RGMaskCatalog.isAvailable {
            let fetchedAt = RGMaskSettings.catalogFetchedAt.value
            let fetchedLabel: String
            if fetchedAt > 0.0 {
                let formatter = DateFormatter()
                formatter.dateStyle = .short
                formatter.timeStyle = .short
                fetchedLabel = formatter.string(from: Date(timeIntervalSince1970: fetchedAt))
            } else {
                fetchedLabel = RGAppStrings.CameraMasks.Masks.never
            }
            rows.append(RGListRow(id: "cache.header", section: 3, kind: .header(RGAppStrings.CameraMasks.Masks.cacheSection)))
            rows.append(RGListRow(id: "cache.refresh", section: 3, kind: .disclosure(title: RGAppStrings.CameraMasks.Masks.refreshCatalog, label: fetchedLabel, icon: nil, enabled: true), action: {
                RGMaskCatalog.shared.refreshIfNeeded(force: true)
            }))
            let sizeLabel = state.cacheSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "…"
            rows.append(RGListRow(id: "cache.size", section: 3, kind: .disclosure(title: RGAppStrings.CameraMasks.Masks.cacheSize, label: sizeLabel, icon: nil, enabled: true), action: {
                guard let controller = controllerRef else {
                    return
                }
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                controller.present(textAlertController(context: context, title: RGAppStrings.CameraMasks.Masks.clearCacheTitle, text: RGAppStrings.CameraMasks.Masks.clearCacheText, actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .destructiveAction, title: RGAppStrings.CameraMasks.Masks.clearCacheConfirm, action: {
                        RGMaskCatalog.shared.clearCache(completion: {
                            state.cacheSize = 0
                            bump()
                        })
                    })
                ]), in: .window(.root))
            }))
            rows.append(RGListRow(id: "cache.limit", section: 3, kind: .disclosure(title: RGAppStrings.CameraMasks.Masks.cacheLimit, label: RGAppStrings.CameraMasks.Masks.megabytes(value: RGMaskSettings.cacheLimit.value), icon: nil, enabled: true), action: {
                let sheet = UIAlertController(title: RGAppStrings.CameraMasks.Masks.cacheLimit, message: nil, preferredStyle: .actionSheet)
                for value in ["50", "100", "200", "400", "800", "1024"] {
                    let prefix = value == RGMaskSettings.cacheLimit.value ? "✓ " : ""
                    sheet.addAction(UIAlertAction(title: prefix + RGAppStrings.CameraMasks.Masks.megabytes(value: value), style: .default, handler: { _ in
                        RGMaskSettings.cacheLimit.set(value)
                    }))
                }
                sheet.addAction(UIAlertAction(title: context.sharedContext.currentPresentationData.with({ $0 }).strings.Common_Cancel, style: .cancel))
                rgPresentNative(sheet, from: controllerRef)
            }))
        }
        rows.append(RGListRow(id: "footer", section: 4, kind: .footer(RGAppStrings.CameraMasks.Masks.footer)))

        let title: String
        switch target {
        case .current:
            title = RGAppStrings.CameraMasks.Masks.title
        case .anonymous:
            title = RGAppStrings.CameraMasks.Anonymous.mask
        }
        return RGListScreenContent(title: title, rows: rows)
    })
    controllerRef = controller

    if RGMaskEngine.isActive(for: accountId) || target == .anonymous {
        RGMaskCatalog.shared.refreshIfNeeded()
    }
    if case .current = target {
        RGMaskCatalog.shared.cacheSize(completion: { size in
            state.cacheSize = size
            bump()
        })
    }
    return controller
}

extension RGMaskLibraryTarget: Equatable {}
