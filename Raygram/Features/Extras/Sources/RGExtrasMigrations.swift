import Foundation
import RGCore
import RGFeaturesShared

/// Keys of the old client (its Swiftgram layer) that map to RGExtras settings. Runs once.
enum RGExtrasMigrations {
    static func register() {
        RGMigrations.registerGlobal(id: "extras.unifyMenu.v1") { legacy in
            if legacy.bool("forceSystemSharing") == true {
                RGExtrasSettings.systemShareSheet.set(true)
            }
            if legacy.appGroupFirst.bool("hideAccountInNotifications") == true {
                RGExtrasSettings.hideAccountInNotifications.set(true)
            }
            legacy.removeLegacyKey("hideAccountInNotifications")
            if let value = legacy.bool("showRegDate") {
                RGExtrasSettings.showRegDate.set(value)
            }
            if let value = legacy.bool("combinedMediaViewer") {
                RGExtrasSettings.combinedMediaViewer.set(value)
            }
            if let value = legacy.bool("videoControlsInFooter") {
                RGExtrasSettings.videoControlsInFooter.set(value)
            }
        }
        RGMigrations.registerGlobal(id: "extras.v1") { legacy in
            // «В историю» in the share sheet: on by default there, our switch hides it.
            if let value = legacy.appGroupFirst.bool("showRepostToStoryV2") {
                if !value {
                    RGExtrasSettings.hideRepostToStory.set(true)
                }
                legacy.removeLegacyKey("showRepostToStoryV2")
            }
            legacy.removeLegacyKey("showRepostToStory")
        }
        // «Скрыть поиск в таббаре» removed (owner, 2026-10-28): nothing in this Telegram puts the
        // search button next to the tab bar, the switch did nothing. Its stored value goes too.
        RGMigrations.registerGlobal(id: "extras.hideTabBarSearch.removed.v1") { _ in
            RGRetiredSettings.remove(keys: ["extras.hideTabBarSearch"])
        }
        // «Данные сообщения (JSON)» in the message menu removed (owner, 2026-10-29).
        RGMigrations.registerGlobal(id: "extras.messageJson.removed.v1") { legacy in
            RGRetiredSettings.remove(keys: ["extras.messageJson"])
            legacy.removeLegacyKey("contextShowJson")
        }
    }
}
