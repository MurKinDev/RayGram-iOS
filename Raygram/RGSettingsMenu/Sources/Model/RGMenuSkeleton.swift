import Foundation
import RGCore

// The fixed part of the menu (PLAN §2, FOUNDATION_SPEC §5.1): six categories, every tab with its
// «кнопка с подписью», and the sections features register their rows into. Each tab gets two
// sections: `<tab>.preview` (order 100) and `<tab>.main` (order 200); features add more as needed.

extension RGMenuCategory {
    public var title: String {
        switch self {
        case .privacy:
            return RGAppStrings.Menu.Category.privacy
        case .messages:
            return RGAppStrings.Menu.Category.messages
        case .media:
            return RGAppStrings.Menu.Category.media
        case .appearance:
            return RGAppStrings.Menu.Category.appearance
        case .security:
            return RGAppStrings.Menu.Category.security
        case .more:
            return RGAppStrings.Menu.Category.more
        }
    }

    public var subtitle: String {
        switch self {
        case .privacy:
            return RGAppStrings.Menu.Category.privacyInfo
        case .messages:
            return RGAppStrings.Menu.Category.messagesInfo
        case .media:
            return RGAppStrings.Menu.Category.mediaInfo
        case .appearance:
            return RGAppStrings.Menu.Category.appearanceInfo
        case .security:
            return RGAppStrings.Menu.Category.securityInfo
        case .more:
            return RGAppStrings.Menu.Category.moreInfo
        }
    }

    public var icon: RGMenuIcon {
        switch self {
        case .privacy:
            return .ray
        case .messages:
            return .bundle("Chat/Context Menu/Message")
        case .media:
            return .bundle("Chat/Context Menu/Image")
        case .appearance:
            return .bundle("Chat/Context Menu/Customize")
        case .security:
            return .bundle("Chat/Context Menu/Lock")
        case .more:
            return .bundle("Chat/Context Menu/More")
        }
    }
}

extension RGMenuTabID {
    // Privacy
    public static let privacyRayExceptions = RGMenuTabID("privacy.rayExceptions")
    public static let privacySendDelay = RGMenuTabID("privacy.sendDelay")
    public static let privacySpoofing = RGMenuTabID("privacy.spoofing")
    public static let privacyAnonymousMode = RGMenuTabID("privacy.anonymousMode")
    // Messages
    public static let messagesAntiDelete = RGMenuTabID("messages.antiDelete")
    public static let messagesRestrictions = RGMenuTabID("messages.restrictions")
    public static let messagesSending = RGMenuTabID("messages.sending")
    public static let messagesTranslation = RGMenuTabID("messages.translation")
    public static let messagesMenuGestures = RGMenuTabID("messages.menuGestures")
    public static let messagesExport = RGMenuTabID("messages.export")
    // Media and calls
    public static let mediaVoice = RGMenuTabID("media.voice")
    public static let mediaCameraVideoMessages = RGMenuTabID("media.cameraVideoMessages")
    public static let mediaCalls = RGMenuTabID("media.calls")
    public static let mediaDownloads = RGMenuTabID("media.downloads")
    // Appearance
    public static let appearanceMessages = RGMenuTabID("appearance.messages")
    public static let appearanceChatList = RGMenuTabID("appearance.chatList")
    public static let appearancePanels = RGMenuTabID("appearance.panels")
    public static let appearanceThemeBackground = RGMenuTabID("appearance.themeBackground")
    public static let appearanceIcons = RGMenuTabID("appearance.icons")
    public static let appearanceProfileSettings = RGMenuTabID("appearance.profileSettings")
    // Security
    public static let securityChatProtection = RGMenuTabID("security.chatProtection")
    public static let securityPasscode = RGMenuTabID("security.passcode")
    public static let securityAccounts = RGMenuTabID("security.accounts")
    // More
    public static let moreVpn = RGMenuTabID("more.vpn")
    public static let moreFakeGifts = RGMenuTabID("more.fakeGifts")
    public static let moreRayGramSettings = RGMenuTabID("more.raygramSettings")
    public static let moreAbout = RGMenuTabID("more.about")
}

extension RGMenuSectionID {
    // Category screens
    public static let privacyPreview = RGMenuSectionID("privacy.preview")
    public static let privacyRayMode = RGMenuSectionID("privacy.rayMode")
    public static let privacyTabs = RGMenuSectionID("privacy.tabs")
    public static let privacyTraces = RGMenuSectionID("privacy.traces")
    public static let messagesPreview = RGMenuSectionID("messages.preview")
    public static let messagesTabs = RGMenuSectionID("messages.tabs")
    public static let messagesChats = RGMenuSectionID("messages.chats")
    public static let mediaTabs = RGMenuSectionID("media.tabs")
    public static let appearanceTabs = RGMenuSectionID("appearance.tabs")
    public static let securityTabs = RGMenuSectionID("security.tabs")
    public static let moreTabs = RGMenuSectionID("more.tabs")
    // «Настройки RayGram» and «О приложении»
    public static let raygramSettingsLanguage = RGMenuSectionID("more.raygramSettings.language")
    public static let raygramSettingsData = RGMenuSectionID("more.raygramSettings.data")
    public static let aboutInfo = RGMenuSectionID("more.about.info")
    public static let aboutLinks = RGMenuSectionID("more.about.links")
    public static let aboutLicense = RGMenuSectionID("more.about.license")

    /// `<tab>.preview`, order 100 on the tab screen.
    public static func preview(of tab: RGMenuTabID) -> RGMenuSectionID {
        return RGMenuSectionID(tab.rawValue + ".preview")
    }

    /// `<tab>.main`, order 200 on the tab screen.
    public static func main(of tab: RGMenuTabID) -> RGMenuSectionID {
        return RGMenuSectionID(tab.rawValue + ".main")
    }
}

private struct RGSkeletonTab {
    let id: RGMenuTabID
    let section: RGMenuSectionID
    let order: Int
    let title: () -> String
    let info: () -> String
    let icon: RGMenuIcon
    let emoji: String
}

private func rgSkeletonTabs() -> [RGSkeletonTab] {
    return [
        RGSkeletonTab(id: .privacyRayExceptions, section: .privacyTabs, order: 100, title: { RGAppStrings.Menu.Tab.Privacy.rayExceptions }, info: { RGAppStrings.Menu.Tab.Privacy.rayExceptionsInfo }, icon: .bundle("Chat/Context Menu/Eye"), emoji: "👥"),
        RGSkeletonTab(id: .privacySendDelay, section: .privacyTabs, order: 200, title: { RGAppStrings.Menu.Tab.Privacy.sendDelay }, info: { RGAppStrings.Menu.Tab.Privacy.sendDelayInfo }, icon: .bundle("Chat/Context Menu/Schedule"), emoji: "⏳"),
        RGSkeletonTab(id: .privacySpoofing, section: .privacyTabs, order: 300, title: { RGAppStrings.Menu.Tab.Privacy.spoofing }, info: { RGAppStrings.Menu.Tab.Privacy.spoofingInfo }, icon: .bundle("Chat/Context Menu/Replace"), emoji: "🎭"),
        RGSkeletonTab(id: .privacyAnonymousMode, section: .privacyTabs, order: 400, title: { RGAppStrings.Menu.Tab.Privacy.anonymousMode }, info: { RGAppStrings.Menu.Tab.Privacy.anonymousModeInfo }, icon: .bundle("Chat/Context Menu/EyeLocked"), emoji: "🕶"),

        RGSkeletonTab(id: .messagesAntiDelete, section: .messagesTabs, order: 100, title: { RGAppStrings.Menu.Tab.Messages.antiDelete }, info: { RGAppStrings.Menu.Tab.Messages.antiDeleteInfo }, icon: .bundle("Chat/Context Menu/Delete"), emoji: "🗑"),
        RGSkeletonTab(id: .messagesRestrictions, section: .messagesTabs, order: 200, title: { RGAppStrings.Menu.Tab.Messages.restrictions }, info: { RGAppStrings.Menu.Tab.Messages.restrictionsInfo }, icon: .bundle("Chat/Context Menu/Copy"), emoji: "🔓"),
        RGSkeletonTab(id: .messagesSending, section: .messagesTabs, order: 300, title: { RGAppStrings.Menu.Tab.Messages.sending }, info: { RGAppStrings.Menu.Tab.Messages.sendingInfo }, icon: .bundle("Chat/Context Menu/FormatText"), emoji: "✉️"),
        RGSkeletonTab(id: .messagesTranslation, section: .messagesTabs, order: 400, title: { RGAppStrings.Menu.Tab.Messages.translation }, info: { RGAppStrings.Menu.Tab.Messages.translationInfo }, icon: .bundle("Chat/Context Menu/Translate"), emoji: "🌐"),
        RGSkeletonTab(id: .messagesMenuGestures, section: .messagesTabs, order: 500, title: { RGAppStrings.Menu.Tab.Messages.menuGestures }, info: { RGAppStrings.Menu.Tab.Messages.menuGesturesInfo }, icon: .bundle("Chat/Context Menu/List"), emoji: "👆"),
        RGSkeletonTab(id: .messagesExport, section: .messagesTabs, order: 600, title: { RGAppStrings.Menu.Tab.Messages.export }, info: { RGAppStrings.Menu.Tab.Messages.exportInfo }, icon: .bundle("Chat/Context Menu/Share"), emoji: "📦"),

        RGSkeletonTab(id: .mediaVoice, section: .mediaTabs, order: 100, title: { RGAppStrings.Menu.Tab.Media.voice }, info: { RGAppStrings.Menu.Tab.Media.voiceInfo }, icon: .bundle("Chat/Context Menu/VoiceChat"), emoji: "🎙"),
        RGSkeletonTab(id: .mediaCameraVideoMessages, section: .mediaTabs, order: 200, title: { RGAppStrings.Menu.Tab.Media.cameraVideoMessages }, info: { RGAppStrings.Menu.Tab.Media.cameraVideoMessagesInfo }, icon: .bundle("Chat/Context Menu/Camera"), emoji: "📹"),
        RGSkeletonTab(id: .mediaCalls, section: .mediaTabs, order: 300, title: { RGAppStrings.Menu.Tab.Media.calls }, info: { RGAppStrings.Menu.Tab.Media.callsInfo }, icon: .bundle("Chat/Context Menu/PhoneCall"), emoji: "📞"),
        RGSkeletonTab(id: .mediaDownloads, section: .mediaTabs, order: 400, title: { RGAppStrings.Menu.Tab.Media.downloads }, info: { RGAppStrings.Menu.Tab.Media.downloadsInfo }, icon: .bundle("Chat/Context Menu/Download"), emoji: "⚡️"),

        RGSkeletonTab(id: .appearanceMessages, section: .appearanceTabs, order: 100, title: { RGAppStrings.Menu.Tab.Appearance.messages }, info: { RGAppStrings.Menu.Tab.Appearance.messagesInfo }, icon: .bundle("Chat/Context Menu/MessageBubble"), emoji: "💬"),
        RGSkeletonTab(id: .appearanceChatList, section: .appearanceTabs, order: 200, title: { RGAppStrings.Menu.Tab.Appearance.chatList }, info: { RGAppStrings.Menu.Tab.Appearance.chatListInfo }, icon: .bundle("Chat/Context Menu/Chats"), emoji: "📋"),
        RGSkeletonTab(id: .appearancePanels, section: .appearanceTabs, order: 300, title: { RGAppStrings.Menu.Tab.Appearance.panels }, info: { RGAppStrings.Menu.Tab.Appearance.panelsInfo }, icon: .bundle("Chat/Context Menu/AlignBottom"), emoji: "🧩"),
        RGSkeletonTab(id: .appearanceThemeBackground, section: .appearanceTabs, order: 400, title: { RGAppStrings.Menu.Tab.Appearance.themeBackground }, info: { RGAppStrings.Menu.Tab.Appearance.themeBackgroundInfo }, icon: .bundle("Chat/Context Menu/ApplyTheme"), emoji: "🎨"),
        RGSkeletonTab(id: .appearanceIcons, section: .appearanceTabs, order: 500, title: { RGAppStrings.Menu.Tab.Appearance.icons }, info: { RGAppStrings.Menu.Tab.Appearance.iconsInfo }, icon: .bundle("Chat/Context Menu/Apps"), emoji: "🖼"),
        RGSkeletonTab(id: .appearanceProfileSettings, section: .appearanceTabs, order: 600, title: { RGAppStrings.Menu.Tab.Appearance.profileSettings }, info: { RGAppStrings.Menu.Tab.Appearance.profileSettingsInfo }, icon: .bundle("Chat/Context Menu/User"), emoji: "🪪"),

        RGSkeletonTab(id: .securityChatProtection, section: .securityTabs, order: 100, title: { RGAppStrings.Menu.Tab.Security.chatProtection }, info: { RGAppStrings.Menu.Tab.Security.chatProtectionInfo }, icon: .bundle("Chat/Context Menu/Lock"), emoji: "🔐"),
        RGSkeletonTab(id: .securityPasscode, section: .securityTabs, order: 300, title: { RGAppStrings.Menu.Tab.Security.passcode }, info: { RGAppStrings.Menu.Tab.Security.passcodeInfo }, icon: .bundle("Chat/Context Menu/FaceId"), emoji: "🔢"),
        RGSkeletonTab(id: .securityAccounts, section: .securityTabs, order: 400, title: { RGAppStrings.Menu.Tab.Security.accounts }, info: { RGAppStrings.Menu.Tab.Security.accountsInfo }, icon: .bundle("Chat/Context Menu/AddUser"), emoji: "👤"),

        RGSkeletonTab(id: .moreVpn, section: .moreTabs, order: 100, title: { RGAppStrings.Menu.Tab.More.vpn }, info: { RGAppStrings.Menu.Tab.More.vpnInfo }, icon: .bundle("Chat/Context Menu/Globe"), emoji: "🛡"),
        RGSkeletonTab(id: .moreFakeGifts, section: .moreTabs, order: 300, title: { RGAppStrings.Menu.Tab.More.fakeGifts }, info: { RGAppStrings.Menu.Tab.More.fakeGiftsInfo }, icon: .bundle("Chat/Context Menu/Gift"), emoji: "🎁"),
        RGSkeletonTab(id: .moreRayGramSettings, section: .moreTabs, order: 400, title: { RGAppStrings.Menu.Tab.More.raygramSettings }, info: { RGAppStrings.Menu.Tab.More.raygramSettingsInfo }, icon: .bundle("Chat/Context Menu/Settings"), emoji: "⚙️"),
        RGSkeletonTab(id: .moreAbout, section: .moreTabs, order: 500, title: { RGAppStrings.Menu.Tab.More.about }, info: { RGAppStrings.Menu.Tab.More.aboutInfo }, icon: .bundle("Chat/Context Menu/Info"), emoji: "👻")
    ]
}

func rgRegisterMenuSkeleton() {
    // Category screens.
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .privacyPreview, screen: .category(.privacy), order: 100))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .privacyRayMode, screen: .category(.privacy), order: 200, header: { RGAppStrings.Menu.Section.Privacy.rayMode }))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .privacyTabs, screen: .category(.privacy), order: 300))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .privacyTraces, screen: .category(.privacy), order: 400, header: { RGAppStrings.Menu.Section.Privacy.traces }))

    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .messagesPreview, screen: .category(.messages), order: 100))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .messagesTabs, screen: .category(.messages), order: 200))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .messagesChats, screen: .category(.messages), order: 300, header: { RGAppStrings.Menu.Section.Messages.chats }))

    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .mediaTabs, screen: .category(.media), order: 100))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .appearanceTabs, screen: .category(.appearance), order: 100))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .securityTabs, screen: .category(.security), order: 100))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .moreTabs, screen: .category(.more), order: 100))

    // Tabs, their links and their default sections.
    for tab in rgSkeletonTabs() {
        let emoji = tab.emoji
        let info = tab.info
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: tab.id,
                parent: RGMenuStorage.shared.sectionsById[tab.section]?.screen ?? .root,
                title: tab.title,
                topView: RGMenuTopView(content: .emoji(emoji), text: info),
                searchKeywords: { [info()] }
            ),
            linkIn: tab.section,
            order: tab.order,
            subtitle: info,
            icon: tab.icon
        )
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .preview(of: tab.id), screen: .tab(tab.id), order: 100))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .main(of: tab.id), screen: .tab(tab.id), order: 200))
    }

    // «Настройки RayGram» and «О приложении» carry W1-3's own rows (see RGSettingsDataScreens.swift).
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .raygramSettingsLanguage, screen: .tab(.moreRayGramSettings), order: 300, header: { RGAppStrings.Menu.Settings.languageHeader }, footer: { _ in RGAppStrings.Menu.Settings.languageFooter }))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .raygramSettingsData, screen: .tab(.moreRayGramSettings), order: 400, header: { RGAppStrings.Menu.Settings.dataHeader }, footer: { _ in RGAppStrings.Menu.Settings.dataFooter }))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .aboutInfo, screen: .tab(.moreAbout), order: 300))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .aboutLinks, screen: .tab(.moreAbout), order: 400, header: { RGAppStrings.Menu.Root.links }))
    RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .aboutLicense, screen: .tab(.moreAbout), order: 500, header: { RGAppStrings.Menu.About.licenseHeader }, footer: { _ in RGAppStrings.Menu.About.licenseFooter }))
}
