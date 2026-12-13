import Foundation
import UIKit
import Postbox
import TelegramCore
import AccountContext
import RGCore
import RGHooks
import RGFeaturesShared

/// Per-message decisions of this zone, computed once per message version by the shared decoration
/// cache (RGMessageDecorationHooks) and read by every cell type: revealed spoilers, keyword-filter
/// dimming, the mark on kept view-once media, hidden «via @bot» on own messages, the mark on
/// messages written in the local creator mode.
enum RGMessageDecorations {
    static let keptMediaMark = "🔥 "
    static let localOnlyMark = "📍 "
    static let filteredAlpha: CGFloat = 0.3

    static func register() {
        RGMessageDecorationHooks.decorations.register({ decoration, context in
            RGMessageDecorations.decorate(&decoration, context: context)
        }, order: 300)
    }

    static func decorate(_ decoration: inout RGMessageDecoration, context: RGMessageDecorationContext) {
        let message = context.message
        let accountPeerId = context.context.account.peerId
        let isIncoming = message.effectivelyIncoming(accountPeerId)

        if RGMessagesSettings.revealSpoilers.value {
            decoration.revealsSpoilers = true
        }
        if isIncoming && RGMessagesSettings.keywordFilter.value && RGKeywordMatcher.shared.matches(message.text) {
            decoration.alpha = min(decoration.alpha, RGMessageDecorations.filteredAlpha)
        }
        if isIncoming && RGMessagesSettings.keepSelfDestructingMedia.value && message.rgRawContainsSecretMedia { // raw: the media itself is drawn as ordinary
            decoration.statusPrefix = (decoration.statusPrefix ?? "") + RGMessageDecorations.keptMediaMark
        }
        if !isIncoming && RGMessagesSettings.sendWithoutViaBot.value {
            decoration.hidesViaBot = true
        }
        if message.id.namespace == Namespaces.Message.Local && RGMessagesPolicy.isLocalCreatorMode(accountId: context.context.account.id, peerId: message.id.peerId) {
            decoration.statusPrefix = (decoration.statusPrefix ?? "") + RGMessageDecorations.localOnlyMark
        }
    }
}

/// Case-insensitive keyword matching; the lowercased word list is rebuilt only when the setting
/// changes, the text of each message is checked once (the decoration cache keeps the answer).
final class RGKeywordMatcher {
    static let shared = RGKeywordMatcher()

    private let lock = NSLock()
    private var source: [String] = []
    private var prepared: [String] = []

    func matches(_ text: String) -> Bool {
        if text.isEmpty {
            return false
        }
        let keywords = RGMessagesSettings.keywords.value
        if keywords.isEmpty {
            return false
        }
        self.lock.lock()
        if self.source != keywords {
            self.source = keywords
            self.prepared = keywords.compactMap { keyword in
                let value = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }
        let words = self.prepared
        self.lock.unlock()
        for word in words {
            if text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                return true
            }
        }
        return false
    }
}
