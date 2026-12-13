import RGCore
import RGSimpleSettings

/// Keep host code that still reads SGSimpleSettings in sync with the RayGram registry.
enum RGInterfaceLegacyBridges {
    static func register() {
        RGMigrations.registerLegacyMirror(InterfaceSettings.hideTabTitles) {
            SGSimpleSettings.shared.showTabNames = !$0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.hideTabBar) {
            SGSimpleSettings.shared.hideTabBar = $0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.wideTabBar) {
            SGSimpleSettings.shared.wideTabBar = $0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.compactList) {
            SGSimpleSettings.shared.compactChatList = $0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.formattingToolbar) {
            SGSimpleSettings.shared.inputToolbar = $0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.compactFolderTabs) {
            SGSimpleSettings.shared.compactFolderNames = $0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.tabBarSearch) {
            SGSimpleSettings.shared.tabBarSearchEnabled = $0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.disableStoryCameraSwipe) {
            SGSimpleSettings.shared.disableSwipeToRecordStory = $0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.emojiTabFirst) {
            SGSimpleSettings.shared.forceEmojiTab = $0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.standardEmojiFirst) {
            SGSimpleSettings.shared.defaultEmojisFirst = $0
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.previewLines) {
            // The legacy layout counts the title and supports only one or two text lines.
            SGSimpleSettings.shared.chatListLines = $0 == "1" ? "2" : "3"
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.allChatsTitle) {
            SGSimpleSettings.shared.allChatsTitleLengthOverride = $0 == "long" ? "long" : "none"
        }
        RGMigrations.registerLegacyMirror(InterfaceSettings.swipeActions) {
            SGSimpleSettings.shared.disableChatSwipeOptions = $0 == "none"
            SGSimpleSettings.shared.disableDeleteChatSwipeOption = $0 == "noDelete"
        }
    }
}
