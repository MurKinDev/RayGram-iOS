import UIKit
import SwiftSignalKit
import Display
import AccountContext
import Postbox
import TelegramCore
import TelegramPresentationData
import RGCore
import RGSettingsMenu

@MainActor
enum RGRayMenuEditor {

    static func edit(
        in menu: RGMenuContext, title: String, hint: String, value: String = "", placeholder: String? = nil,
        keyboard: UIKeyboardType = .default, secure: Bool = false, remove: (() -> Void)? = nil, apply: @escaping (String) -> Void
    ) {
        let alert = UIAlertController(title: title, message: hint, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = secure ? nil : value
            field.placeholder = placeholder
            field.keyboardType = keyboard
            field.isSecureTextEntry = secure
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.smartQuotesType = .no
            field.smartDashesType = .no
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
        if let remove {
            alert.addAction(UIAlertAction(title: menu.presentationData.strings.Common_Delete, style: .destructive) { _ in remove() })
        }
        let done = UIAlertAction(title: menu.presentationData.strings.Common_Done, style: .default) { [weak alert] _ in
            guard let text = alert?.textFields?.first?.text else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !secure || !trimmed.isEmpty else { return }
            apply(trimmed)
        }
        alert.addAction(done)
        alert.preferredAction = done
        menu.presentNative(alert)
    }

    static func confirm(
        in menu: RGMenuContext, title: String, message: String, action: String, destructive: Bool, apply: @escaping () -> Void
    ) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: RGAppStrings.Ray.Action.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: action, style: destructive ? .destructive : .default) { _ in apply() })
        menu.presentNative(alert)
    }

    static func chooseExclusions(in menu: RGMenuContext) {
        let account = menu.accountID
        let context = menu.context
        let initial = RGRaySettings.excludedPeers.value(for: account)
        let picker = context.sharedContext.makeContactMultiselectionController(ContactMultiselectionControllerParams(
            context: context, mode: .chatSelection(ContactMultiselectionControllerMode.ChatSelection(
                title: RGAppStrings.Ray.Access.otherChats,
                searchPlaceholder: menu.presentationData.strings.Common_Search,
                selectedChats: Set(initial.map { PeerId(rgKey: $0) }),
                additionalCategories: nil, chatListFilters: nil
            )), alwaysEnabled: true))
        let _ = (picker.result |> take(1) |> deliverOnMainQueue).start(next: { [weak picker] result in
            defer { picker?.dismiss() }
            guard case let .result(peerIds, _) = result,
                  RGRayRuntime.shared.accessState(accountID: account) != nil,
                  RGRaySettings.excludedPeers.value(for: account) == initial else { return }
            var excluded = Set<RGPeerKey>()
            for peer in peerIds {
                if case let .peer(id) = peer { excluded.insert(id.rgKey) }
            }
            guard excluded != initial else { return }
            RGRaySettings.excludedPeers.set(excluded, for: account)
            RGRayRuntime.shared.invalidateAccess(accountID: account)
        })
        menu.present(picker, arguments: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
    }

    static func editTools(in menu: RGMenuContext) {
        let account = menu.accountID
        let setting = RGRaySettings.enabledTools
        let original = setting.value(for: account)
        edit(in: menu, title: RGAppStrings.Ray.Access.tools, hint: RGAppStrings.Ray.Access.toolsInfo, value: original) { text in
            guard RGRayRuntime.shared.generation(accountID: account) >= 0 else { return }
            let parts = text.split { $0 == "," || $0 == ";" || $0.isWhitespace }
            guard (text.isEmpty || !parts.isEmpty),
                  parts.allSatisfy({ !RGRayAccessSettings.decodeToolNames(String($0)).isEmpty }) else {
                menu.presentToast(RGAppStrings.Ray.Settings.invalidValue)
                return
            }
            let value = RGRayAccessSettings.encodeToolNames(RGRayAccessSettings.decodeToolNames(text))
            guard value != original else { return }
            setting.set(value, for: account)
            RGRayRuntime.shared.invalidateAccess(accountID: account)
        }
    }
}
