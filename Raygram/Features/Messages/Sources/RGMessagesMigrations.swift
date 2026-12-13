import Foundation
import RGCore
import RGFeaturesShared

/// Old RayGram keys → the settings of this zone. The «Прочее» master switch is not carried over
/// as a setting (every feature has its own toggle now): a flag that only worked behind the master
/// is migrated as its effective old value (master && flag), so nothing turns on that did not work.
enum RGMessagesMigrations {
    static func register() {
        RGMigrations.registerGlobal(id: "messages.v1") { legacy in
            RGMessagesMigrations.migrateGlobal(legacy)
        }
        // Read changes made from the second set of controls after messages.v1.
        RGMigrations.registerGlobal(id: "messages.unifyMenu.v1") { legacy in
            RGMessagesMigrations.migrateNotificationModes(legacy)
            move(legacy, "sendWithReturnKey", to: RGMessagesSettings.sendOnReturn)
            move(legacy, "disableSendAsButton", to: RGMessagesSettings.hideSendAsButton)
            move(legacy, "disableSnapDeletionEffect", to: RGMessagesSettings.disableDeleteEffect)
            if let words = legacy.stringArray("messageFilterKeywords") {
                var merged = RGMessagesSettings.keywords.value
                var seen = Set(merged.map { $0.lowercased() })
                for word in words {
                    let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && seen.insert(trimmed.lowercased()).inserted {
                        merged.append(trimmed)
                    }
                }
                if RGMessagesSettings.keywords.value.isEmpty && !merged.isEmpty {
                    RGMessagesSettings.keywordFilter.set(true)
                }
                RGMessagesSettings.keywords.set(merged)
                legacy.removeLegacyKey("messageFilterKeywords")
            }
        }
        RGMigrations.registerAccount(id: "messages.account.v1") { legacy, account in
            RGMessagesMigrations.migrateAccount(legacy, account: account)
        }
        // «Антипоиск» and «Язык бурмалды» were removed by the owner on 2026-10-27: the old client's
        // keys and this app's two switches (build 185 and earlier) go once.
        RGMigrations.registerGlobal(id: "messages.removedStages.v1") { legacy in
            for key in ["RG.invisibleText", "RG.burmalda.enabled", "RG.burmalda.dictionary"] {
                legacy.removeLegacyKey(key)
            }
            RGRetiredSettings.remove(keys: ["sending.antiSearch", "sending.burmalda"])
        }
        // Builds ≤ 185 had «…к следующему каналу» and «…к следующей теме» as two switches; since
        // 2026-10-27 they are one. Their stored values are carried over once, then dropped.
        RGMigrations.registerGlobal(id: "chats.scrollToNext.merge.v1") { _ in
            let channel = RGRetiredSettings.value("chats.disableScrollToNextChannel", as: Bool.self)
            let topic = RGRetiredSettings.value("chats.disableScrollToNextTopic", as: Bool.self)
            if RGScrollToNextMerge.merged(channel: channel, topic: topic) == true {
                RGMessagesSettings.disableScrollToNext.set(true)
            }
            RGRetiredSettings.remove(keys: ["chats.disableScrollToNextChannel", "chats.disableScrollToNextTopic"])
        }
        // «Выбрать от автора» in the message menu removed (owner, 2026-10-29): the stored switch of
        // builds ≤ 191 and the old client's key go once.
        RGMigrations.registerGlobal(id: "messageMenu.selectFromAuthor.removed.v1") { legacy in
            RGRetiredSettings.remove(keys: ["messageMenu.selectFromAuthor"])
            legacy.removeLegacyKey("contextShowSelectFromUser")
        }
        // «Безлимитные закрепы»: the old client copied every pinned list of an account to
        // `UserDefaults` (`RG.pinnedOverflowBackup.<account peer>.<group>`, rewritten on each change).
        // The lists themselves, tail included, are in the account's Postbox, which carries over, and the
        // first server list marks the pins beyond the limit as the tail — the copy is only removed.
        RGMigrations.registerAccountPeer(id: "chats.pinnedBackupCleanup.v1") { legacy, _, peer in
            guard let legacyPeerId = RGLegacyKeys.legacyInt64(of: peer) else {
                return
            }
            legacy.removeLegacyKey("RG.pinnedOverflowBackup.\(legacyPeerId).0")
            legacy.removeLegacyKey("RG.pinnedOverflowBackup.\(legacyPeerId).1")
        }
    }

    private static func move(_ legacy: RGLegacyDefaults, _ key: String, to setting: RGSetting<Bool>, gatedBy master: Bool? = nil, invert: Bool = false) {
        guard let value = legacy.bool(key) else {
            return
        }
        var effective = invert ? !value : value
        if let master {
            effective = effective && master
        }
        if effective != setting.defaultValue {
            setting.set(effective)
        }
        legacy.removeLegacyKey(key)
    }

    static func migrateGlobal(_ legacy: RGLegacyDefaults) {
        let master = legacy.bool("MiscSettings.isEnabled") ?? false
        legacy.removeLegacyKey("MiscSettings.isEnabled")
        legacy.removeLegacyKey("MiscSettings.initialized")

        // «Обходы ограничений» (behind the old master).
        move(legacy, "MiscSettings.bypassCopyProtection", to: RGMessagesSettings.copyProtectionBypass, gatedBy: master)
        move(legacy, "MiscSettings.addForwardAuthorAttribution", to: RGMessagesSettings.forwardAttribution, gatedBy: master)
        move(legacy, "MiscSettings.disableViewOnceAutoDelete", to: RGMessagesSettings.keepSelfDestructingMedia, gatedBy: master)
        move(legacy, "MiscSettings.bypassScreenshotProtection", to: RGMessagesSettings.screenshotBypass, gatedBy: master)
        move(legacy, "MiscSettings.blockAds", to: RGMessagesSettings.blockAds, gatedBy: master)
        move(legacy, "MiscSettings.bypassBotRestrictions", to: RGMessagesSettings.contentRestrictionsBypass, gatedBy: master)
        move(legacy, "MiscSettings.antiSpoiler", to: RGMessagesSettings.revealSpoilers, gatedBy: master)

        // Outgoing text.
        move(legacy, "MiscSettings.antiCaps", to: RGMessagesSettings.antiCaps, gatedBy: master)
        move(legacy, "MiscSettings.wordReplacementEnabled", to: RGMessagesSettings.wordReplacement, gatedBy: master)
        // «Антипоиск» and «Язык бурмалды» were removed (owner, 2026-10-27): only their keys go
        // (`messages.removedStages.v1`).
        move(legacy, "RG.hyperlinkSpoof.enabled", to: RGMessagesSettings.hyperlinkSpoof)
        RGMessagesMigrations.migrateReplacementRules(legacy)

        // Replies, stickers, inline bots, the input field.
        move(legacy, "MiscSettings.autoQuoteReply", to: RGMessagesSettings.autoQuoteReply)
        move(legacy, "MiscSettings.autoQuoteReplySkipDiscussions", to: RGMessagesSettings.autoQuoteSkipComments)
        move(legacy, "MiscSettings.anonymousStickers", to: RGMessagesSettings.anonymousStickers)
        move(legacy, "hideInlineBotAttribution", to: RGMessagesSettings.sendWithoutViaBot)
        move(legacy, "keepInlineBotCaption", to: RGMessagesSettings.keepInlineBotCaption)

        // Translation.
        if let backend = legacy.string("translationBackend") {
            switch backend {
            case "gtranslate":
                // The notice is shown once before Google is used (RGTranslationMenu).
                RGMessagesSettings.translationService.set(RGTranslationServiceKind.google.rawValue)
            case "system":
                RGMessagesSettings.translationService.set(RGTranslationServiceKind.system.rawValue)
            default:
                break
            }
            legacy.removeLegacyKey("translationBackend")
        }
        move(legacy, "quickTranslateButton", to: RGMessagesSettings.quickTranslateButton)
        move(legacy, "translateBeforeSending", to: RGMessagesSettings.translateBeforeSending)
        if let language = legacy.string("translateBeforeSendingLanguage"), !language.isEmpty {
            RGMessagesSettings.translateBeforeSendingLanguage.set(language)
            legacy.removeLegacyKey("translateBeforeSendingLanguage")
        }
        // The old per-chat languages were keyed by raw ids without a peer namespace and by the
        // account's peer id: they can not be mapped to chats safely and are not carried over.
        legacy.removeLegacyKey("outgoingLanguageTranslation")

        // Message menu (SG-G1): «show item» flags of the old menu; any hidden one turns the custom menu on.
        let menuKeys: [(String, RGSetting<Bool>)] = [
            ("contextShowReply", RGMessagesSettings.menuShowReply),
            ("contextShowPin", RGMessagesSettings.menuShowPin),
            ("contextShowReport", RGMessagesSettings.menuShowReport),
            ("contextShowRestrict", RGMessagesSettings.menuShowRestrict),
            ("contextShowSaveMedia", RGMessagesSettings.menuShowSaveMedia),
            ("contextShowMessageReplies", RGMessagesSettings.menuShowReplies)
        ]
        var customMenu = false
        for (key, setting) in menuKeys {
            if let value = legacy.bool(key) {
                setting.set(value)
                if !value {
                    customMenu = true
                }
                legacy.removeLegacyKey(key)
            }
        }
        if let value = legacy.bool("contextShowSaveToCloud") {
            RGMessagesSettings.menuSaveToCloud.set(value)
            customMenu = customMenu || value
            legacy.removeLegacyKey("contextShowSaveToCloud")
        }
        if let value = legacy.bool("contextShowHideForwardName") {
            RGMessagesSettings.menuForwardWithoutAuthor.set(value)
            customMenu = customMenu || value
            legacy.removeLegacyKey("contextShowHideForwardName")
        }
        // «Выбрать от автора» was removed (owner, 2026-10-29): only its key goes.
        legacy.removeLegacyKey("contextShowSelectFromUser")
        if customMenu {
            RGMessagesSettings.customMessageMenu.set(true)
        }
        // SG debug item, not carried over (Swiftgram infrastructure).
        legacy.removeLegacyKey("contextShowJson")

        // Gestures.
        if let value = legacy.string("messageDoubleTapActionOutgoing") {
            if value == "edit" {
                RGMessagesSettings.doubleTapToEdit.set(true)
            }
            legacy.removeLegacyKey("messageDoubleTapActionOutgoing")
        }
        if let value = legacy.string("videoPIPSwipeDirection") {
            if value == "none" {
                RGMessagesSettings.disableVideoPipSwipe.set(true)
            }
            legacy.removeLegacyKey("videoPIPSwipeDirection")
        }

        // «Чаты».
        move(legacy, "MiscSettings.unlimitedSearchHistory", to: RGMessagesSettings.unlimitedSearchHistory, gatedBy: master)
        move(legacy, "MiscSettings.hideGreetingSticker", to: RGMessagesSettings.hideGreetingSticker, gatedBy: master)
        move(legacy, "hideChannelBottomButton", to: RGMessagesSettings.hideChannelBottomButton)
        // One switch for channels and topics since 2026-10-27: on when either old one was on.
        if RGScrollToNextMerge.merged(channel: legacy.bool("disableScrollToNextChannel"), topic: legacy.bool("disableScrollToNextTopic")) == true {
            RGMessagesSettings.disableScrollToNext.set(true)
        }
        legacy.removeLegacyKey("disableScrollToNextChannel")
        legacy.removeLegacyKey("disableScrollToNextTopic")
        move(legacy, "hideRecordingButton", to: RGMessagesSettings.hideRecordButton)
    }

    /// The Pro screen kept writing these App Group keys after messages.v1.
    private static func migrateNotificationModes(_ legacy: RGLegacyDefaults) {
        let modes: [(String, RGSetting<String>)] = [
            ("pinnedMessageNotifications", RGMessagesSettings.pinnedNotifications),
            ("mentionsAndRepliesNotifications", RGMessagesSettings.mentionNotifications)
        ]
        for (key, setting) in modes {
            if setting.isDefault, let value = legacy.appGroupFirst.string(key) {
                switch value {
                case "silenced":
                    setting.set(RGNotificationDeliveryMode.silent.rawValue)
                case "disabled":
                    setting.set(RGNotificationDeliveryMode.disabled.rawValue)
                default:
                    break
                }
            }
            legacy.removeLegacyKey(key)
            legacy.removeLegacyKey(key + "Exceptions")
        }
    }

    /// One rule set from both old systems (the visible «Правила замены» and the hidden
    /// `RG.textReplacement`), deduplicated by the replaced text.
    private static func migrateReplacementRules(_ legacy: RGLegacyDefaults) {
        var rules: [RGTextReplacementRule] = []
        var seen = Set<String>()
        func add(_ source: String?, _ replacement: String?) {
            guard let source = source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty, let replacement else {
                return
            }
            let key = source.lowercased()
            if seen.insert(key).inserted {
                rules.append(RGTextReplacementRule(source: source, replacement: replacement))
            }
        }
        if let data = legacy.data("MiscSettings.wordReplacementRules"), let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            for item in array {
                add(item["source"] as? String, item["replacement"] as? String)
            }
        }
        legacy.removeLegacyKey("MiscSettings.wordReplacementRules")
        if let array = legacy.object("RG.textReplacement.rules") as? [[String: Any]] {
            for item in array {
                add(item["source"] as? String, item["replacement"] as? String)
            }
        }
        if legacy.bool("RG.textReplacement.enabled") == true && !rules.isEmpty {
            RGMessagesSettings.wordReplacement.set(true)
        }
        for key in ["RG.textReplacement.rules", "RG.textReplacement.enabled", "RG.textReplacement.draftSource", "RG.textReplacement.draftReplacement"] {
            legacy.removeLegacyKey(key)
        }
        if !rules.isEmpty {
            RGOutgoingPipeline.replacementRules.set(rules)
        }
    }

    static func migrateAccount(_ legacy: RGLegacyDefaults, account: RGAccountID) {
        // With the old per-account profiles on, the shared keys are the active account's values:
        // another account never takes them (a link target or local channels of someone else).
        func value(_ key: String) -> Any? {
            return legacy.legacyAccountValue(key, for: account)
        }
        if let text = value("RG.hyperlinkSpoof.targetId") as? String, let id = Int64(text.trimmingCharacters(in: .whitespaces)), id > 0, let key = RGPeerKey(namespace: 0, id: id) {
            RGMessagesSettings.hyperlinkTarget.set(key, for: account)
        }
        if let values = value("RG.channelCreatorSpoof.enabledPeerIds") as? [Any] {
            var keys = Set<RGPeerKey>()
            for item in values {
                if let number = item as? NSNumber {
                    keys.insert(RGLegacyKeys.peerKey(fromLegacyInt64: number.int64Value))
                }
            }
            if !keys.isEmpty {
                RGMessagesSettings.localCreatorChannels.set(keys, for: account)
            }
        }
    }
}
