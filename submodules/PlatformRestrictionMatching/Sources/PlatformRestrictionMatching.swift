import Foundation
import TelegramCore

public extension EngineRawMessage {
    func isRestricted(platform: String, contentSettings: ContentSettings) -> Bool {
        return self.restrictionReason(platform: platform, contentSettings: contentSettings) != nil
    }
    
    func restrictionReason(platform: String, contentSettings: ContentSettings) -> String? {
        // MARK: Swiftgram
        if let author = self.author {
            let chatId = author.id.id._internalGetInt64Value()
            if contentSettings.appConfiguration.sgWebSettings.global.forceReasons.contains(chatId) {
                return "Unavailable in RayGram due to App Store Guidelines"
            } else if contentSettings.appConfiguration.sgWebSettings.global.unforceReasons.contains(chatId) {
                return nil
            }
        }
        // RAY: features may ignore message restrictions (RGRestrictionHooks.messageRestriction)
        if !RGRestrictionHooks.messageRestrictionApplies(self) { return nil }
        if let attribute = self.restrictedContentAttribute {
            if let value = attribute.platformText(platform: platform, contentSettings: contentSettings) {
                return value
            }
        }
        return nil
    }
}

public extension RestrictedContentMessageAttribute {
    func platformText(platform: String, contentSettings: ContentSettings, chatId: Int64? = nil) -> String? {
        // MARK: RayGram
        if let chatId = chatId {
            if contentSettings.appConfiguration.sgWebSettings.global.forceReasons.contains(chatId) {
                return "Unavailable in RayGram due to App Store Guidelines"
            } else if contentSettings.appConfiguration.sgWebSettings.global.unforceReasons.contains(chatId) {
                return nil
            }
        }
        // RAY: features may ignore message restrictions for every reader of the text — bubble, copy, previews (RGRestrictionHooks.messageRestriction)
        if !RGRestrictionHooks.messageRestrictionApplies(nil) { return nil }
        for rule in self.rules {
            if rule.reason == "sensitive" {
                continue
            }
            if rule.appliesTo(platform: platform, contentSettings: contentSettings) {
                if !contentSettings.ignoreContentRestrictionReasons.contains(rule.reason) {
                    return rgExtrasRestrictionText(rule.text, reason: rule.reason, platform: rule.platform) // RAY: «Код ограничения» (RGExtrasCoreHooks.restrictionText)
                }
            }
        }
        return nil
    }
}

// MARK: Swiftgram
public extension EngineRawMessage {
    func canRevealContent(contentSettings: ContentSettings) -> Bool {
        if contentSettings.appConfiguration.sgWebSettings.global.canViewMessages && self.flags.contains(.CopyProtected) {
            let messageContentWasUnblocked = self.restrictedContentAttribute != nil && self.isRestricted(platform: "ios", contentSettings: ContentSettings.default) && !self.isRestricted(platform: "ios", contentSettings: contentSettings)
            var authorWasUnblocked: Bool = false
            if let author = self.author {
                authorWasUnblocked = author.restrictionText(platform: "ios", contentSettings: ContentSettings.default) != nil && author.restrictionText(platform: "ios", contentSettings: contentSettings) == nil
            }
            return messageContentWasUnblocked || authorWasUnblocked
        }
        return false
    }
}
//
