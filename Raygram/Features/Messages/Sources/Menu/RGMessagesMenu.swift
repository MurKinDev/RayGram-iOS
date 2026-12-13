import Foundation
import UIKit
import Display
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import ItemListUI
import TranslateUI
import RGCore
import RGSettingsMenu
import RGFeaturesShared

/// Menu rows of the zone (PLAN §2.2): «Сообщения» › «Обходы ограничений», «Отправка», «Перевод»,
/// «Меню и жесты» and the «Чаты» / «Уведомления» sections of the category screen.
/// Order is sparse (step 100); titles are evaluated at display time.
enum RGMessagesMenu {
    static let rulesTab = RGMenuTabID("sending.rules")
    static let keywordsTab = RGMenuTabID("chats.keywords")
    static let localCreatorTab = RGMenuTabID("chats.localCreator")
    static let exceptionsTab = RGMenuTabID("notifications.exceptions")

    static let sendingTextSection = RGMenuSectionID("sending.text")
    static let sendingRepliesSection = RGMenuSectionID("sending.replies")
    static let sendingInputSection = RGMenuSectionID("sending.input")
    static let translationServiceSection = RGMenuSectionID("translation.service")
    static let gesturesSection = RGMenuSectionID("gestures.main")
    static let notificationsSection = RGMenuSectionID("notifications.main")

    static func register() {
        RGMessagesMenu.registerRestrictions()
        RGMessagesMenu.registerSending()
        RGMessagesMenu.registerTranslation()
        RGMessagesMenu.registerMenuAndGestures()
        RGMessagesMenu.registerChats()
        RGMessagesMenu.registerNotifications()
    }

    private static func toggle(_ id: String, section: RGMenuSectionID, order: Int, setting: RGSetting<Bool>, title: @escaping () -> String, subtitle: (() -> String)? = nil, isVisible: ((RGMenuContext) -> Bool)? = nil, keywords: @escaping () -> [String] = { [] }) -> RGMenuRow {
        return RGMenuRow(id: id, section: section, order: order, title: title, subtitle: subtitle, kind: .toggle(.global(setting)), isVisible: isVisible, searchKeywords: keywords)
    }

    // MARK: Restrictions

    private static func registerRestrictions() {
        let section = RGMenuSectionID.main(of: .messagesRestrictions)
        RGMenuRegistry.register(toggle("restrictions.copyProtection", section: section, order: 100, setting: RGMessagesSettings.copyProtectionBypass, title: { RGAppStrings.Restrictions.Menu.copyProtection }, subtitle: { RGAppStrings.Restrictions.Menu.copyProtectionInfo }, keywords: { [RGAppStrings.Restrictions.Menu.keywordForward] }))
        RGMenuRegistry.register(toggle("restrictions.forwardAttribution", section: section, order: 200, setting: RGMessagesSettings.forwardAttribution, title: { RGAppStrings.Restrictions.Menu.forwardAttribution }, subtitle: { RGAppStrings.Restrictions.Menu.forwardAttributionInfo }, isVisible: { _ in RGMessagesSettings.copyProtectionBypass.value }))
        RGMenuRegistry.register(toggle("restrictions.keepSelfDestructing", section: section, order: 300, setting: RGMessagesSettings.keepSelfDestructingMedia, title: { RGAppStrings.Restrictions.Menu.keepSelfDestructing }, subtitle: { RGAppStrings.Restrictions.Menu.keepSelfDestructingInfo }, keywords: { [RGAppStrings.Restrictions.Menu.keywordViewOnce] }))
        RGMenuRegistry.register(toggle("restrictions.screenshots", section: section, order: 400, setting: RGMessagesSettings.screenshotBypass, title: { RGAppStrings.Restrictions.Menu.screenshots }, subtitle: { RGAppStrings.Restrictions.Menu.screenshotsInfo }, keywords: { [RGAppStrings.Restrictions.Menu.keywordScreenshot] }))
        RGMenuRegistry.register(toggle("restrictions.blockAds", section: section, order: 500, setting: RGMessagesSettings.blockAds, title: { RGAppStrings.Restrictions.Menu.blockAds }, subtitle: { RGAppStrings.Restrictions.Menu.blockAdsInfo }))
        RGMenuRegistry.register(toggle("restrictions.contentRestrictions", section: section, order: 600, setting: RGMessagesSettings.contentRestrictionsBypass, title: { RGAppStrings.Restrictions.Menu.contentRestrictions }, subtitle: { RGAppStrings.Restrictions.Menu.contentRestrictionsInfo }))
        RGMenuRegistry.register(toggle("restrictions.revealSpoilers", section: section, order: 700, setting: RGMessagesSettings.revealSpoilers, title: { RGAppStrings.Restrictions.Menu.revealSpoilers }, subtitle: { RGAppStrings.Restrictions.Menu.revealSpoilersInfo }))
    }

    // MARK: Sending

    private static func registerSending() {
        let screen = RGMenuScreenID.tab(.messagesSending)
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGMessagesMenu.sendingTextSection, screen: screen, order: 300, header: { RGAppStrings.Sending.Menu.textHeader }, footer: { _ in RGAppStrings.Sending.Menu.textFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGMessagesMenu.sendingRepliesSection, screen: screen, order: 400, header: { RGAppStrings.Sending.Menu.repliesHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGMessagesMenu.sendingInputSection, screen: screen, order: 500, header: { RGAppStrings.Sending.Menu.inputHeader }))

        RGMenuRegistry.register(RGMenuRow(id: "sending.preview", section: .preview(of: .messagesSending), order: 100, title: { "" }, kind: .preview(.miniChat(RGMiniChatConfiguration(scope: "sending", height: 150.0, content: { context in
            return RGSendingPreview.content(context)
        })))))

        let text = RGMessagesMenu.sendingTextSection
        RGMenuRegistry.register(toggle("sending.wordReplacement", section: text, order: 100, setting: RGMessagesSettings.wordReplacement, title: { RGAppStrings.Sending.Menu.wordReplacement }, subtitle: { RGAppStrings.Sending.Menu.wordReplacementInfo }, keywords: { [RGAppStrings.Sending.Menu.keywordText] }))
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(id: RGMessagesMenu.rulesTab, parent: screen, title: { RGAppStrings.Sending.Rules.title }, makeScreen: { context in
            return rgMakeReplacementRulesScreen(menuContext: context)
        }))
        RGMenuRegistry.register(RGMenuRow(id: "sending.rules", section: text, order: 200, title: { RGAppStrings.Sending.Menu.rules }, kind: .tab(RGMessagesMenu.rulesTab), isVisible: { _ in RGMessagesSettings.wordReplacement.value }, label: { _ in
            return RGAppStrings.Sending.Menu.rulesCount(count: RGOutgoingPipeline.replacementRules.value.count)
        }))
        RGMenuRegistry.register(toggle("sending.antiCaps", section: text, order: 300, setting: RGMessagesSettings.antiCaps, title: { RGAppStrings.Sending.Menu.antiCaps }, subtitle: { RGAppStrings.Sending.Menu.antiCapsInfo }))
        RGMenuRegistry.register(toggle("sending.hyperlink", section: text, order: 600, setting: RGMessagesSettings.hyperlinkSpoof, title: { RGAppStrings.Sending.Menu.hyperlink }, subtitle: { RGAppStrings.Sending.Menu.hyperlinkInfo }))
        RGMenuRegistry.register(RGMenuRow(id: "sending.hyperlinkTarget", section: text, order: 700, title: { RGAppStrings.Sending.Menu.hyperlinkTarget }, kind: .action({ context in
            RGHyperlinkTarget.edit(menuContext: context)
        }), isVisible: { _ in RGMessagesSettings.hyperlinkSpoof.value }, label: { context in
            return RGHyperlinkTarget.label(menuContext: context)
        }))

        let replies = RGMessagesMenu.sendingRepliesSection
        RGMenuRegistry.register(toggle("sending.autoQuote", section: replies, order: 100, setting: RGMessagesSettings.autoQuoteReply, title: { RGAppStrings.Sending.Menu.autoQuote }, subtitle: { RGAppStrings.Sending.Menu.autoQuoteInfo }))
        RGMenuRegistry.register(toggle("sending.autoQuoteSkipComments", section: replies, order: 200, setting: RGMessagesSettings.autoQuoteSkipComments, title: { RGAppStrings.Sending.Menu.autoQuoteSkipComments }, isVisible: { _ in RGMessagesSettings.autoQuoteReply.value }))
        RGMenuRegistry.register(toggle("sending.anonymousStickers", section: replies, order: 300, setting: RGMessagesSettings.anonymousStickers, title: { RGAppStrings.Sending.Menu.anonymousStickers }, subtitle: { RGAppStrings.Sending.Menu.anonymousStickersInfo }))
        RGMenuRegistry.register(toggle("sending.withoutVia", section: replies, order: 400, setting: RGMessagesSettings.sendWithoutViaBot, title: { RGAppStrings.Sending.Menu.withoutVia }, subtitle: { RGAppStrings.Sending.Menu.withoutViaInfo }))
        RGMenuRegistry.register(toggle("sending.keepCaption", section: replies, order: 500, setting: RGMessagesSettings.keepInlineBotCaption, title: { RGAppStrings.Sending.Menu.keepCaption }, isVisible: { _ in RGMessagesSettings.sendWithoutViaBot.value }))

        let input = RGMessagesMenu.sendingInputSection
        RGMenuRegistry.register(toggle("sending.sendOnReturn", section: input, order: 100, setting: RGMessagesSettings.sendOnReturn, title: { RGAppStrings.Sending.Menu.sendOnReturn }, subtitle: { RGAppStrings.Sending.Menu.sendOnReturnInfo }))
        RGMenuRegistry.register(toggle("sending.hideSendAs", section: input, order: 200, setting: RGMessagesSettings.hideSendAsButton, title: { RGAppStrings.Sending.Menu.hideSendAs }))
    }

    // MARK: Translation

    private static func registerTranslation() {
        let screen = RGMenuScreenID.tab(.messagesTranslation)
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGMessagesMenu.translationServiceSection, screen: screen, order: 300, footer: { _ in RGAppStrings.Translation.Menu.serviceFooter }))

        // An incoming message in another language shows the quick translate button (when it is on),
        // the outgoing one the translation before sending.
        RGMenuRegistry.register(RGMenuRow(id: "translation.preview", section: .preview(of: .messagesTranslation), order: 100, title: { "" }, kind: .preview(.miniChat(RGMiniChatConfiguration(scope: "translation", height: 200.0, content: { _ in
            return RGMiniChatContent(header: nil, messages: [
                RGPreviewMessage(id: 1, isOutgoing: false, text: RGAppStrings.Translation.Preview.incoming, ageSeconds: 120),
                RGPreviewMessage(id: 2, isOutgoing: true, text: RGAppStrings.Translation.Preview.result, reply: RGPreviewReply(author: RGAppStrings.Translation.Preview.input, text: RGAppStrings.Translation.Preview.source), ageSeconds: 60)
            ])
        })))))

        RGMenuRegistry.register(RGMenuRow(id: "translation.service", section: RGMessagesMenu.translationServiceSection, order: 100, title: { RGAppStrings.Translation.Menu.service }, kind: .action({ context in
            RGTranslationMenu.chooseService(menuContext: context)
        }), searchKeywords: { [RGAppStrings.Translation.Menu.keyword] }, label: { _ in
            return RGTranslationMenu.serviceTitle(RGTranslationServiceKind(rawValue: RGMessagesSettings.translationService.value) ?? .telegram)
        }))

        let main = RGMenuSectionID.main(of: .messagesTranslation)
        RGMenuRegistry.register(toggle("translation.quickButton", section: main, order: 100, setting: RGMessagesSettings.quickTranslateButton, title: { RGAppStrings.Translation.Menu.quickButton }, subtitle: { RGAppStrings.Translation.Menu.quickButtonInfo }))
        RGMenuRegistry.register(toggle("translation.beforeSending", section: main, order: 200, setting: RGMessagesSettings.translateBeforeSending, title: { RGAppStrings.Translation.Menu.beforeSending }, subtitle: { RGAppStrings.Translation.Menu.beforeSendingInfo }))
        RGMenuRegistry.register(RGMenuRow(id: "translation.beforeSendingLanguage", section: main, order: 300, title: { RGAppStrings.Translation.Menu.beforeSendingLanguage }, kind: .choice(.global(RGMessagesSettings.translateBeforeSendingLanguage), options: RGTranslationMenu.languageOptions()), isVisible: { _ in RGMessagesSettings.translateBeforeSending.value }))
        RGMenuRegistry.register(toggle("translation.photo", section: main, order: 400, setting: RGMessagesSettings.photoTranslation, title: { RGAppStrings.Translation.Menu.photo }, subtitle: { RGAppStrings.Translation.Menu.photoInfo }))
        RGMenuRegistry.register(RGMenuRow(id: "translation.telegramSettings", section: main, order: 500, title: { RGAppStrings.Translation.Menu.telegramSettings }, subtitle: { RGAppStrings.Translation.Menu.telegramSettingsInfo }, kind: .action({ context in
            if let make = RGSettingsMenuEnvironment.shared.makeTelegramLanguageController {
                context.push(make(context.context))
            }
        }), isVisible: { _ in RGSettingsMenuEnvironment.shared.makeTelegramLanguageController != nil }))
    }

    // MARK: Menu and gestures

    private static func registerMenuAndGestures() {
        let main = RGMenuSectionID.main(of: .messagesMenuGestures)
        // The items themselves (show / hide, order by ≡) are a screen of their own:
        // the row «Пункты меню» right below is RGInterface's (it owns the reorderable list).
        RGMenuRegistry.register(toggle("messageMenu.custom", section: main, order: 100, setting: RGMessagesSettings.customMessageMenu, title: { RGAppStrings.MessageMenu.Menu.custom }, subtitle: { RGAppStrings.MessageMenu.Menu.customInfo }))

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGMessagesMenu.gesturesSection, screen: .tab(.messagesMenuGestures), order: 300, header: { RGAppStrings.Gestures.Menu.header }))
        RGMenuRegistry.register(toggle("gestures.doubleTapToEdit", section: RGMessagesMenu.gesturesSection, order: 100, setting: RGMessagesSettings.doubleTapToEdit, title: { RGAppStrings.Gestures.Menu.doubleTapToEdit }, subtitle: { RGAppStrings.Gestures.Menu.doubleTapToEditInfo }))
        RGMenuRegistry.register(toggle("gestures.disableVideoPipSwipe", section: RGMessagesMenu.gesturesSection, order: 200, setting: RGMessagesSettings.disableVideoPipSwipe, title: { RGAppStrings.Gestures.Menu.disableVideoPipSwipe }, subtitle: { RGAppStrings.Gestures.Menu.disableVideoPipSwipeInfo }))
    }

    // MARK: Chats

    private static func registerChats() {
        let section = RGMenuSectionID.messagesChats
        RGMenuRegistry.register(toggle("chats.unlimitedSearch", section: section, order: 200, setting: RGMessagesSettings.unlimitedSearchHistory, title: { RGAppStrings.Chats.Menu.unlimitedSearch }, subtitle: { RGAppStrings.Chats.Menu.unlimitedSearchInfo }))
        RGMenuRegistry.register(toggle("chats.hideGreeting", section: section, order: 300, setting: RGMessagesSettings.hideGreetingSticker, title: { RGAppStrings.Chats.Menu.hideGreeting }, subtitle: { RGAppStrings.Chats.Menu.hideGreetingInfo }))
        RGMenuRegistry.register(toggle("chats.keywordFilter", section: section, order: 400, setting: RGMessagesSettings.keywordFilter, title: { RGAppStrings.Chats.Menu.keywordFilter }, subtitle: { RGAppStrings.Chats.Menu.keywordFilterInfo }))
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(id: RGMessagesMenu.keywordsTab, parent: .category(.messages), title: { RGAppStrings.Chats.Keywords.title }, makeScreen: { context in
            return rgMakeKeywordsScreen(menuContext: context)
        }))
        RGMenuRegistry.register(RGMenuRow(id: "chats.keywords", section: section, order: 500, title: { RGAppStrings.Chats.Menu.keywords }, kind: .tab(RGMessagesMenu.keywordsTab), isVisible: { _ in RGMessagesSettings.keywordFilter.value }, label: { _ in
            return RGAppStrings.Chats.Menu.keywordsCount(count: RGMessagesSettings.keywords.value.count)
        }))
        RGMenuRegistry.register(toggle("chats.hideChannelButton", section: section, order: 600, setting: RGMessagesSettings.hideChannelBottomButton, title: { RGAppStrings.Chats.Menu.hideChannelButton }, subtitle: { RGAppStrings.Chats.Menu.hideChannelButtonInfo }))
        // One switch for channels and forum topics (2026-10-27).
        RGMenuRegistry.register(toggle("chats.noNext", section: section, order: 700, setting: RGMessagesSettings.disableScrollToNext, title: { RGAppStrings.Chats.Menu.noNext }, subtitle: { RGAppStrings.Chats.Menu.noNextInfo }))
        RGMenuRegistry.register(toggle("chats.noDeleteEffect", section: section, order: 900, setting: RGMessagesSettings.disableDeleteEffect, title: { RGAppStrings.Chats.Menu.noDeleteEffect }, subtitle: { RGAppStrings.Chats.Menu.noDeleteEffectInfo }))
        RGMenuRegistry.register(toggle("chats.hideRecordButton", section: section, order: 1000, setting: RGMessagesSettings.hideRecordButton, title: { RGAppStrings.Chats.Menu.hideRecordButton }, subtitle: { RGAppStrings.Chats.Menu.hideRecordButtonInfo }))
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(id: RGMessagesMenu.localCreatorTab, parent: .category(.messages), title: { RGAppStrings.Chats.LocalCreator.title }, makeScreen: { context in
            return rgMakeLocalCreatorScreen(menuContext: context)
        }))
        RGMenuRegistry.register(RGMenuRow(id: "chats.localCreator", section: section, order: 1100, title: { RGAppStrings.Chats.Menu.localCreator }, subtitle: { RGAppStrings.Chats.Menu.localCreatorInfo }, kind: .tab(RGMessagesMenu.localCreatorTab), label: { context in
            return RGAppStrings.Chats.Menu.localCreatorCount(count: RGMessagesSettings.localCreatorChannels.value(for: context.accountID).count)
        }))
        // «Безлимитные закрепы» have no switch (always on, owner's decision 2026-10-22). The section
        // ends with what the user has to know about them: where they work and that the pins beyond
        // Telegram's limit stay on this device. Found by search as «закрепы».
        RGMenuRegistry.register(RGMenuRow(id: "chats.unlimitedPins", section: section, order: 10000, title: { RGAppStrings.Chats.Menu.unlimitedPins }, subtitle: { RGAppStrings.Chats.Menu.unlimitedPinsInfo }, kind: .custom({ context in
            return ItemListTextItem(presentationData: context.itemListPresentationData, text: .plain(RGAppStrings.Chats.Menu.unlimitedPinsInfo), sectionId: context.sectionId)
        }), searchKeywords: { [RGAppStrings.Chats.Menu.keywordPins] }))
    }

    // MARK: Notifications

    private static func registerNotifications() {
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGMessagesMenu.notificationsSection, screen: .category(.messages), order: 400, header: { RGAppStrings.Notifications.Menu.header }, footer: { _ in RGAppStrings.Notifications.Menu.footer }))
        let options = [
            RGMenuChoiceOption(value: RGNotificationDeliveryMode.standard.rawValue, title: { RGAppStrings.Notifications.Menu.modeStandard }),
            RGMenuChoiceOption(value: RGNotificationDeliveryMode.silent.rawValue, title: { RGAppStrings.Notifications.Menu.modeSilent }),
            RGMenuChoiceOption(value: RGNotificationDeliveryMode.disabled.rawValue, title: { RGAppStrings.Notifications.Menu.modeDisabled })
        ]
        let section = RGMessagesMenu.notificationsSection
        RGMenuRegistry.register(RGMenuRow(id: "notifications.pinned", section: section, order: 100, title: { RGAppStrings.Notifications.Menu.pinned }, kind: .choice(.global(RGMessagesSettings.pinnedNotifications), options: options)))
        RGMenuRegistry.register(RGMenuRow(id: "notifications.mentions", section: section, order: 200, title: { RGAppStrings.Notifications.Menu.mentions }, kind: .choice(.global(RGMessagesSettings.mentionNotifications), options: options)))
        // Sideload builds without aps-environment: keep-alive + local notifications instead of APNs.
        RGMenuRegistry.register(RGMenuRow(id: "notifications.localPush", section: section, order: 250, title: { RGAppStrings.LocalPush.Menu.title }, subtitle: {
            let status = RGLocalPushShared.statusLabel()
            return status.isEmpty ? RGAppStrings.LocalPush.Menu.subtitle : "\(status) · \(RGAppStrings.LocalPush.Menu.subtitle)"
        }, kind: .toggle(.global(RGLocalPushSettings.backgroundNotifications))))
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(id: RGMessagesMenu.exceptionsTab, parent: .category(.messages), title: { RGAppStrings.Notifications.Exceptions.title }, makeScreen: { context in
            return rgMakeNotificationExceptionsScreen(menuContext: context)
        }))
        RGMenuRegistry.register(RGMenuRow(id: "notifications.exceptions", section: section, order: 300, title: { RGAppStrings.Notifications.Menu.exceptions }, kind: .tab(RGMessagesMenu.exceptionsTab), label: { context in
            return RGAppStrings.Notifications.Menu.exceptionsCount(count: RGNotificationExceptions.peerKeys(accountId: context.accountID).count)
        }))
    }
}

/// «было → станет» on a real bubble: the sample text run through the enabled stages.
enum RGSendingPreview {
    static func content(_ context: RGMenuContext) -> RGMiniChatContent {
        let sample = RGAppStrings.Sending.Preview.sample
        let configuration = RGOutgoingPipeline.configuration(accountId: context.accountID)
        let pipelineContext = RGTextPipelineContext(isBot: false, isSavedMessages: false, isVerbatim: false)
        let result = RGOutgoingPipeline.run(RGOutgoingText(text: sample, entities: []), configuration: configuration, context: pipelineContext, hyperlinkTarget: nil)
        return RGMiniChatContent(header: nil, messages: [
            RGPreviewMessage(id: 1, isOutgoing: true, text: result.text, reply: RGPreviewReply(author: RGAppStrings.Sending.Preview.before, text: sample), ageSeconds: 60)
        ])
    }
}
