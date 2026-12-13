import Foundation
import Display
import AccountContext
import RGSettingsMenu

// RAY: RayGram's menu in Telegram's own settings search. The places come from RGSettingsMenu
// (`rgSettingsSearchItems`), the same index the RayGram root screen searches; breadcrumbs start
// at «RayGram», and opening a result pushes the screen and highlights the row — through the
// menu's access gates (a locked category asks for the code first, possibly pushing later).
func rgSettingsSearchableItems(context: AccountContext) -> [SettingsSearchableItem] {
    return rgSettingsSearchItems(context: context).map { item in
        let open = item.open
        return SettingsSearchableItem(
            id: item.id,
            title: item.title,
            alternate: item.keywords,
            icon: .raygram,
            breadcrumbs: item.breadcrumbs,
            present: { context, _, present in
                open(context, { controller in
                    present(.push, controller)
                })
            }
        )
    }
}
