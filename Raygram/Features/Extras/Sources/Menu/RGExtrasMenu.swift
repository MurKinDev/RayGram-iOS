import Foundation
import SwiftSignalKit
import RGCore
import RGHooks
import RGSettingsMenu
import RGFeaturesShared

/// Where the Swiftgram-parity features live in the RayGram menu (W5-SG): next to the similar rows
/// of each tab, in a few sections of their own. No new tab: every feature found its place.
enum RGExtrasMenu {
    // Own sections.
    static let linksSection = RGMenuSectionID("extras.links")
    static let messageToolsSection = RGMenuSectionID("extras.messageTools")
    static let groupsSection = RGMenuSectionID("extras.groups")
    static let chatListMenuSection = RGMenuSectionID("extras.chatListMenu")
    static let languageSection = RGMenuSectionID("extras.language")
    static let cacheSection = RGMenuSectionID("extras.cache")
    static let sessionsSection = RGMenuSectionID("extras.sessions")
    /// Right under «Уведомления» (no header of its own: the zone's footer speaks of chat exceptions).
    static let notificationsSection = RGMenuSectionID("extras.notifications")
    static let videoSection = RGMenuSectionID("extras.video")

    // Sections of other zones the rows join (at the end, after their own rows).
    static let sendingInputSection = RGMenuSectionID("sending.input")
    static let passcodeOptionsSection = RGMenuSectionID("security.passcode.options")
    /// W2-5's «Таббар» section of «Панели».
    static let panelsTabBarSection = RGMenuSectionID("appearance.panels.tabBar")

    static func register() {
        RGExtrasMenu.registerSections()
        RGExtrasMenu.registerMessages()
        RGExtrasMenu.registerGroups()
        RGExtrasMenu.registerAppearance()
        RGExtrasMenu.registerMedia()
        RGExtrasMenu.registerSecurity()
    }

    private static func registerSections() {
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGExtrasMenu.linksSection, screen: .tab(.messagesMenuGestures), order: 400, header: { RGAppStrings.Extras.Menu.linksHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGExtrasMenu.messageToolsSection, screen: .tab(.messagesMenuGestures), order: 500, header: { RGAppStrings.Extras.Menu.messageToolsHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGExtrasMenu.groupsSection, screen: .category(.messages), order: 350, header: { RGAppStrings.Extras.Menu.groupsHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGExtrasMenu.chatListMenuSection, screen: .tab(.appearanceChatList), order: 700, header: { RGAppStrings.Extras.Menu.chatListMenuHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGExtrasMenu.languageSection, screen: .tab(.appearanceProfileSettings), order: 600, header: { RGAppStrings.Extras.Menu.languageHeader }, footer: { _ in RGAppStrings.Extras.Menu.languageFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGExtrasMenu.cacheSection, screen: .tab(.mediaDownloads), order: 700, header: { RGAppStrings.Extras.Menu.cacheHeader }, footer: { _ in RGAppStrings.Extras.Menu.cacheFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGExtrasMenu.sessionsSection, screen: .tab(.securityAccounts), order: 400, header: { RGAppStrings.Extras.Menu.sessionsHeader }, footer: { _ in RGAppStrings.Extras.Menu.sessionsFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGExtrasMenu.notificationsSection, screen: .category(.messages), order: 410))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGExtrasMenu.videoSection, screen: .tab(.mediaDownloads), order: 650, header: { RGAppStrings.Extras.Menu.videoHeader }))
    }

    // MARK: Сообщения

    private static func registerMessages() {
        // Under «Уведомления» (category screen).
        RGMenuRegistry.register(toggle("extras.extraMuteDurations", section: RGExtrasMenu.notificationsSection, order: 100, setting: RGExtrasSettings.extraMuteDurations, title: { RGAppStrings.Extras.Menu.extraMuteDurations }, subtitle: { RGAppStrings.Extras.Menu.extraMuteDurationsInfo }))
        RGMenuRegistry.register(toggle("extras.hideAccountInNotifications", section: RGExtrasMenu.notificationsSection, order: 200, setting: RGExtrasSettings.hideAccountInNotifications, title: { RGAppStrings.Extras.Menu.hideAccountInNotifications }, subtitle: { RGAppStrings.Extras.Menu.hideAccountInNotificationsInfo }))

        // «Чаты» (category screen).
        RGMenuRegistry.register(toggle("extras.searchPartialWords", section: .messagesChats, order: 1200, setting: RGExtrasSettings.searchPartialWords, title: { RGAppStrings.Extras.Menu.searchPartialWords }, subtitle: { RGAppStrings.Extras.Menu.searchPartialWordsInfo }))

        // «Отправка» › «Ввод».
        RGMenuRegistry.register(toggle("extras.mentionChain", section: RGExtrasMenu.sendingInputSection, order: 9000, setting: RGExtrasSettings.mentionChain, title: { RGAppStrings.Extras.Menu.mentionChain }, subtitle: { RGAppStrings.Extras.Menu.mentionChainInfo }))
        RGMenuRegistry.register(toggle("extras.noRecordTooltip", section: RGExtrasMenu.sendingInputSection, order: 9100, setting: RGExtrasSettings.noRecordTooltip, title: { RGAppStrings.Extras.Menu.noRecordTooltip }, subtitle: { RGAppStrings.Extras.Menu.noRecordTooltipInfo }))

        // «Меню и жесты» › «Ссылки и «Поделиться»».
        let links = RGExtrasMenu.linksSection
        RGMenuRegistry.register(toggle("extras.linkPreviewOpensMedia", section: links, order: 100, setting: RGExtrasSettings.linkPreviewOpensMedia, title: { RGAppStrings.Extras.Menu.linkPreviewOpensMedia }, subtitle: { RGAppStrings.Extras.Menu.linkPreviewOpensMediaInfo }))
        RGMenuRegistry.register(toggle("extras.linkMenuShare", section: links, order: 200, setting: RGExtrasSettings.linkMenuShare, title: { RGAppStrings.Extras.Menu.linkMenuShare }, subtitle: { RGAppStrings.Extras.Menu.linkMenuShareInfo }))
        RGMenuRegistry.register(toggle("extras.bioLinks", section: links, order: 300, setting: RGExtrasSettings.bioLinks, title: { RGAppStrings.Extras.Menu.bioLinks }, subtitle: { RGAppStrings.Extras.Menu.bioLinksInfo }))
        RGMenuRegistry.register(toggle("extras.moreBrowsers", section: links, order: 400, setting: RGExtrasSettings.moreBrowsers, title: { RGAppStrings.Extras.Menu.moreBrowsers }, subtitle: { RGAppStrings.Extras.Menu.moreBrowsersInfo }))
        RGMenuRegistry.register(toggle("extras.systemShareSheet", section: links, order: 500, setting: RGExtrasSettings.systemShareSheet, title: { RGAppStrings.Extras.Menu.systemShareSheet }, subtitle: { RGAppStrings.Extras.Menu.systemShareSheetInfo }))
        RGMenuRegistry.register(toggle("extras.hideRepostToStory", section: links, order: 600, setting: RGExtrasSettings.hideRepostToStory, title: { RGAppStrings.Extras.Menu.hideRepostToStory }, subtitle: { RGAppStrings.Extras.Menu.hideRepostToStoryInfo }))

        // «Меню и жесты» › «Меню и выделение».
        let tools = RGExtrasMenu.messageToolsSection
        RGMenuRegistry.register(toggle("extras.selectionPanelButtons", section: tools, order: 200, setting: RGExtrasSettings.selectionPanelButtons, title: { RGAppStrings.Extras.Menu.selectionPanelButtons }, subtitle: { RGAppStrings.Extras.Menu.selectionPanelButtonsInfo }))
    }

    // MARK: Сообщения › Группы и каналы

    private static func registerGroups() {
        let section = RGExtrasMenu.groupsSection
        RGMenuRegistry.register(toggle("extras.adminListsForAllAdmins", section: section, order: 100, setting: RGExtrasSettings.adminListsForAllAdmins, title: { RGAppStrings.Extras.Menu.adminListsForAllAdmins }, subtitle: { RGAppStrings.Extras.Menu.adminListsForAllAdminsInfo }))
        RGMenuRegistry.register(toggle("extras.recentActionsShortcut", section: section, order: 200, setting: RGExtrasSettings.recentActionsShortcut, title: { RGAppStrings.Extras.Menu.recentActionsShortcut }, subtitle: { RGAppStrings.Extras.Menu.recentActionsShortcutInfo }))
        RGMenuRegistry.register(toggle("extras.administratorsMenuItem", section: section, order: 300, setting: RGExtrasSettings.administratorsMenuItem, title: { RGAppStrings.Extras.Menu.administratorsMenuItem }, subtitle: { RGAppStrings.Extras.Menu.administratorsMenuItemInfo }))
        RGMenuRegistry.register(toggle("extras.hiddenPinnedMenuItem", section: section, order: 400, setting: RGExtrasSettings.hiddenPinnedMenuItem, title: { RGAppStrings.Extras.Menu.hiddenPinnedMenuItem }, subtitle: { RGAppStrings.Extras.Menu.hiddenPinnedMenuItemInfo }))
        RGMenuRegistry.register(toggle("extras.restrictUntilTime", section: section, order: 500, setting: RGExtrasSettings.restrictUntilTime, title: { RGAppStrings.Extras.Menu.restrictUntilTime }, subtitle: { RGAppStrings.Extras.Menu.restrictUntilTimeInfo }))
        RGMenuRegistry.register(toggle("extras.restrictionReasonCode", section: section, order: 600, setting: RGExtrasSettings.restrictionReasonCode, title: { RGAppStrings.Extras.Menu.restrictionReasonCode }, subtitle: { RGAppStrings.Extras.Menu.restrictionReasonCodeInfo }))
        RGMenuRegistry.register(toggle("extras.discussionButton", section: section, order: 700, setting: RGExtrasSettings.discussionButton, title: { RGAppStrings.Extras.Menu.discussionButton }, subtitle: { RGAppStrings.Extras.Menu.discussionButtonInfo }))
    }

    // MARK: Оформление

    private static func registerAppearance() {
        let chatList = RGExtrasMenu.chatListMenuSection
        RGMenuRegistry.register(toggle("extras.archiveInChatMenu", section: chatList, order: 100, setting: RGExtrasSettings.archiveInChatMenu, title: { RGAppStrings.Extras.Menu.archiveInChatMenu }, subtitle: { RGAppStrings.Extras.Menu.archiveInChatMenuInfo }))
        RGMenuRegistry.register(toggle("extras.hidePremiumOffers", section: chatList, order: 200, setting: RGExtrasSettings.hidePremiumOffers, title: { RGAppStrings.Extras.Menu.hidePremiumOffers }, subtitle: { RGAppStrings.Extras.Menu.hidePremiumOffersInfo }))

        // «Панели» › tab bar (W2-5's section).

        RGMenuRegistry.register(toggle("extras.extraLanguages", section: RGExtrasMenu.languageSection, order: 100, setting: RGExtrasSettings.extraLanguages, title: { RGAppStrings.Extras.Menu.extraLanguages }, subtitle: { RGAppStrings.Extras.Menu.extraLanguagesInfo }))
    }

    // MARK: Медиа › Загрузки и качество

    private static func registerMedia() {
        RGMenuRegistry.register(toggle("extras.youTubePictureInPicture", section: RGExtrasMenu.videoSection, order: 100, setting: RGExtrasSettings.youTubePictureInPicture, title: { RGAppStrings.Extras.Menu.youTubePictureInPicture }, subtitle: { RGAppStrings.Extras.Menu.youTubePictureInPictureInfo }))
        RGMenuRegistry.register(toggle("extras.extraCacheOptions", section: RGExtrasMenu.cacheSection, order: 100, setting: RGExtrasSettings.extraCacheOptions, title: { RGAppStrings.Extras.Menu.extraCacheOptions }, subtitle: { RGAppStrings.Extras.Menu.extraCacheOptionsInfo }))
    }

    // MARK: Безопасность

    private static func registerSecurity() {
        RGMenuRegistry.register(toggle("extras.autolockFiveSeconds", section: RGExtrasMenu.passcodeOptionsSection, order: 9000, setting: RGExtrasSettings.autolockFiveSeconds, title: { RGAppStrings.Extras.Menu.autolockFiveSeconds }, subtitle: { RGAppStrings.Extras.Menu.autolockFiveSecondsInfo }))
        let sessions = RGExtrasMenu.sessionsSection
        RGMenuRegistry.register(toggle("extras.sessionDetails", section: sessions, order: 100, setting: RGExtrasSettings.sessionDetails, title: { RGAppStrings.Extras.Menu.sessionDetails }, subtitle: { RGAppStrings.Extras.Menu.sessionDetailsInfo }))
        RGMenuRegistry.register(toggle("extras.qrLoginAlways", section: sessions, order: 200, setting: RGExtrasSettings.qrLoginAlways, title: { RGAppStrings.Extras.Menu.qrLoginAlways }, subtitle: { RGAppStrings.Extras.Menu.qrLoginAlwaysInfo }))
        RGMenuRegistry.register(toggle("extras.logoutReason", section: sessions, order: 300, setting: RGExtrasSettings.logoutReason, title: { RGAppStrings.Extras.Menu.logoutReason }, subtitle: { RGAppStrings.Extras.Menu.logoutReasonInfo }))
        // «Аккаунты» (W3-4's tab), after its own rows.
        RGMenuRegistry.register(toggle("extras.addAccountRow", section: RGMenuSectionID.main(of: RGMenuTabID.securityAccounts), order: 9000, setting: RGExtrasSettings.addAccountRow, title: { RGAppStrings.Extras.Menu.addAccountRow }, subtitle: { RGAppStrings.Extras.Menu.addAccountRowInfo }))
        // The row is built with the Settings tab, which Telegram rebuilds only when its own data
        // changes: the switch rebuilds it at once.
        RGExtrasMenu.addAccountRowDisposable = (RGExtrasSettings.addAccountRow.signal
        |> deliverOnMainQueue).start(next: { _ in
            RGSettingsTabHooks.invalidate()
        })
    }

    private static var addAccountRowDisposable: Disposable?

    private static func toggle(_ id: String, section: RGMenuSectionID, order: Int, setting: RGSetting<Bool>, title: @escaping () -> String, subtitle: (() -> String)? = nil) -> RGMenuRow {
        return RGMenuRow(id: id, section: section, order: order, title: title, subtitle: subtitle, kind: .toggle(.global(setting)))
    }
}
