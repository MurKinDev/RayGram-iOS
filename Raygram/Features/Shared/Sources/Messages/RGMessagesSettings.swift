import Foundation
import RGCore

// Settings of the «Сообщения» zone (W2-3). Declared here, in the light shared module, because
// upstream modules below the feature layer (TranslateUI, ChatPresentationInterfaceState, the chat
// nodes, TelegramUI) and the notification service read some of them. Each is declared once.
// Toggles default to off; `messageMenu.*` children only matter while their master is on.

public enum RGTranslationServiceKind: String {
    case telegram
    case google
    case system
}

public enum RGNotificationDeliveryMode: String {
    case standard = "default"
    case silent
    case disabled
}

public enum RGMessagesSettings {
    // MARK: Restrictions («Обходы ограничений»)
    public static let copyProtectionBypass = RGSetting<Bool>("restrictions.copyProtectionBypass", default: false)
    public static let forwardAttribution = RGSetting<Bool>("restrictions.forwardAttribution", default: false)
    public static let keepSelfDestructingMedia = RGSetting<Bool>("restrictions.keepSelfDestructingMedia", default: false)
    public static let screenshotBypass = RGSetting<Bool>("restrictions.screenshotBypass", default: false)
    public static let blockAds = RGSetting<Bool>("restrictions.blockAds", default: false)
    public static let contentRestrictionsBypass = RGSetting<Bool>("restrictions.contentRestrictionsBypass", default: false)
    public static let revealSpoilers = RGSetting<Bool>("restrictions.revealSpoilers", default: false)

    // MARK: Sending («Отправка»)
    public static let wordReplacement = RGSetting<Bool>("sending.wordReplacement", default: false)
    public static let antiCaps = RGSetting<Bool>("sending.antiCaps", default: false)
    public static let hyperlinkSpoof = RGSetting<Bool>("sending.hyperlinkSpoof", default: false)
    /// The profile every outgoing text links to; per account (a peer of that account).
    public static let hyperlinkTarget = RGAccountSetting<RGPeerKey?>("sending.hyperlinkTarget", default: nil)
    public static let autoQuoteReply = RGSetting<Bool>("sending.autoQuoteReply", default: false)
    /// Sub-option of the quote: comments under channel posts are answered without a quote.
    public static let autoQuoteSkipComments = RGSetting<Bool>("sending.autoQuoteSkipComments", default: true)
    public static let anonymousStickers = RGSetting<Bool>("sending.anonymousStickers", default: false)
    public static let sendWithoutViaBot = RGSetting<Bool>("sending.sendWithoutViaBot", default: false)
    /// Sub-option: keep the bot's caption when the result is re-sent as a normal message.
    public static let keepInlineBotCaption = RGSetting<Bool>("sending.keepInlineBotCaption", default: true)
    public static let sendOnReturn = RGSetting<Bool>("sending.sendOnReturn", default: false)
    public static let hideSendAsButton = RGSetting<Bool>("sending.hideSendAsButton", default: false)

    // MARK: Translation («Перевод»)
    public static let translationService = RGSetting<String>("translation.service", default: RGTranslationServiceKind.telegram.rawValue)
    /// The user saw and accepted the notice that texts go to a third-party service.
    public static let translationThirdPartyAccepted = RGSetting<Bool>("translation.thirdPartyAccepted", default: false, flags: [.noExport])
    public static let quickTranslateButton = RGSetting<Bool>("translation.quickButton", default: false)
    public static let translateBeforeSending = RGSetting<Bool>("translation.beforeSending", default: false)
    public static let translateBeforeSendingLanguage = RGSetting<String>("translation.beforeSendingLanguage", default: "en")
    /// Outgoing language per chat (peer key → language code); per account.
    public static let outgoingLanguages = RGAccountSetting<[String: String]>("translation.outgoingLanguages", default: [:])
    public static let photoTranslation = RGSetting<Bool>("translation.photo", default: false)

    // MARK: Message menu and gestures («Меню и жесты»)
    // Defaults follow Swiftgram (W6-SGD, owner's decision 2026-10-29): its menu always has «В Избранное»,
    // «Без автора» and «Ограничить» (`contextShow…` = true), so the custom menu and these items are on;
    // Telegram's own items stay shown. Turned-off items are hidden — no «RayGram» submenu, and no
    // «Выбрать от автора» (both removed by the owner, 2026-10-29).
    public static let customMessageMenu = RGSetting<Bool>("messageMenu.custom", default: true)
    public static let menuShowReply = RGSetting<Bool>("messageMenu.reply", default: true)
    public static let menuShowPin = RGSetting<Bool>("messageMenu.pin", default: true)
    public static let menuShowReport = RGSetting<Bool>("messageMenu.report", default: true)
    public static let menuShowRestrict = RGSetting<Bool>("messageMenu.restrict", default: true)
    public static let menuShowSaveMedia = RGSetting<Bool>("messageMenu.saveMedia", default: true)
    public static let menuShowReplies = RGSetting<Bool>("messageMenu.replies", default: true)
    public static let menuSaveToCloud = RGSetting<Bool>("messageMenu.saveToCloud", default: true)
    public static let menuForwardWithoutAuthor = RGSetting<Bool>("messageMenu.forwardWithoutAuthor", default: true)
    /// Order of the menu's items by their stable ids («tg.reply», «rg.saveToCloud»…); [] = Telegram's
    /// order. Applied with the custom menu on.
    public static let menuOrder = RGSetting<[String]>("messageMenu.order", default: [])
    public static let doubleTapToEdit = RGSetting<Bool>("gestures.doubleTapToEdit", default: false)
    public static let disableVideoPipSwipe = RGSetting<Bool>("gestures.disableVideoPipSwipe", default: false)

    // MARK: Chats («Чаты»)
    // «Безлимитные закрепы» have no setting: always on (owner's decision 2026-10-22); their per-account
    // state lives in the account's Postbox (RGMessages, `RGPinnedTailStore`).
    public static let unlimitedSearchHistory = RGSetting<Bool>("chats.unlimitedSearchHistory", default: false)
    public static let hideGreetingSticker = RGSetting<Bool>("chats.hideGreetingSticker", default: false)
    public static let keywordFilter = RGSetting<Bool>("chats.keywordFilter", default: false)
    public static let keywords = RGSetting<[String]>("chats.keywords", default: [])
    public static let hideChannelBottomButton = RGSetting<Bool>("chats.hideChannelBottomButton", default: false)
    /// «Без перехода к следующему каналу и теме»: one switch since 2026-10-27 (was one per channel / topic).
    public static let disableScrollToNext = RGSetting<Bool>("chats.disableScrollToNext", default: false)
    public static let disableDeleteEffect = RGSetting<Bool>("chats.disableDeleteEffect", default: false)
    public static let hideRecordButton = RGSetting<Bool>("chats.hideRecordButton", default: false)
    /// Channels shown as if the user created them («локальный режим»); per account.
    public static let localCreatorChannels = RGAccountSetting<Set<RGPeerKey>>("chats.localCreatorChannels", default: [])

    // MARK: Notifications («Уведомления», read by the notification service)
    public static let pinnedNotifications = RGSetting<String>("notifications.pinned", default: RGNotificationDeliveryMode.standard.rawValue, scope: .appGroup, flags: [.extensions])
    public static let mentionNotifications = RGSetting<String>("notifications.mentions", default: RGNotificationDeliveryMode.standard.rawValue, scope: .appGroup, flags: [.extensions])
    /// Per chat (peer key → mode), per account.
    public static let pinnedNotificationExceptions = RGAccountSetting<[String: String]>("notifications.pinnedExceptions", default: [:], flags: [.extensions])
    public static let mentionNotificationExceptions = RGAccountSetting<[String: String]>("notifications.mentionExceptions", default: [:], flags: [.extensions])

    /// Touches every declaration so the registry knows them before export, search and migrations.
    static func declare() {
        let _ = RGMessagesSettings.copyProtectionBypass
        let _ = RGMessagesSettings.forwardAttribution
        let _ = RGMessagesSettings.keepSelfDestructingMedia
        let _ = RGMessagesSettings.screenshotBypass
        let _ = RGMessagesSettings.blockAds
        let _ = RGMessagesSettings.contentRestrictionsBypass
        let _ = RGMessagesSettings.revealSpoilers
        let _ = RGMessagesSettings.wordReplacement
        let _ = RGMessagesSettings.antiCaps
        let _ = RGMessagesSettings.hyperlinkSpoof
        let _ = RGMessagesSettings.hyperlinkTarget
        let _ = RGMessagesSettings.autoQuoteReply
        let _ = RGMessagesSettings.autoQuoteSkipComments
        let _ = RGMessagesSettings.anonymousStickers
        let _ = RGMessagesSettings.sendWithoutViaBot
        let _ = RGMessagesSettings.keepInlineBotCaption
        let _ = RGMessagesSettings.sendOnReturn
        let _ = RGMessagesSettings.hideSendAsButton
        let _ = RGMessagesSettings.translationService
        let _ = RGMessagesSettings.translationThirdPartyAccepted
        let _ = RGMessagesSettings.quickTranslateButton
        let _ = RGMessagesSettings.translateBeforeSending
        let _ = RGMessagesSettings.translateBeforeSendingLanguage
        let _ = RGMessagesSettings.outgoingLanguages
        let _ = RGMessagesSettings.photoTranslation
        let _ = RGMessagesSettings.customMessageMenu
        let _ = RGMessagesSettings.menuShowReply
        let _ = RGMessagesSettings.menuShowPin
        let _ = RGMessagesSettings.menuShowReport
        let _ = RGMessagesSettings.menuShowRestrict
        let _ = RGMessagesSettings.menuShowSaveMedia
        let _ = RGMessagesSettings.menuShowReplies
        let _ = RGMessagesSettings.menuSaveToCloud
        let _ = RGMessagesSettings.menuForwardWithoutAuthor
        let _ = RGMessagesSettings.menuOrder
        let _ = RGMessagesSettings.doubleTapToEdit
        let _ = RGMessagesSettings.disableVideoPipSwipe
        let _ = RGMessagesSettings.unlimitedSearchHistory
        let _ = RGMessagesSettings.hideGreetingSticker
        let _ = RGMessagesSettings.keywordFilter
        let _ = RGMessagesSettings.keywords
        let _ = RGMessagesSettings.hideChannelBottomButton
        let _ = RGMessagesSettings.disableScrollToNext
        let _ = RGMessagesSettings.disableDeleteEffect
        let _ = RGMessagesSettings.hideRecordButton
        let _ = RGMessagesSettings.localCreatorChannels
        let _ = RGMessagesSettings.pinnedNotifications
        let _ = RGMessagesSettings.mentionNotifications
        let _ = RGMessagesSettings.pinnedNotificationExceptions
        let _ = RGMessagesSettings.mentionNotificationExceptions
    }
}
