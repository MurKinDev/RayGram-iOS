import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import RGCore
import RGHooks
import RGFeaturesShared

/// Answers Telegram's translation requests with the chosen service. Telegram (the default) answers
/// nil: upstream does the request. Google is used only after the user accepted the notice
/// (`RGMessagesPolicy.translationService`); system translation only on iOS 18+.
enum RGTranslationProviders {
    static func register() {
        RGTranslationHooks.translateTexts.register({ request in
            let service = RGMessagesPolicy.translationService
            if service == .telegram {
                return nil
            }
            return RGTranslationEngine.translate(request.texts, toLang: request.toLang, service: service)
        })
        RGTranslationHooks.translateMessages.register({ request in
            let service = RGMessagesPolicy.translationService
            if service == .telegram {
                return nil
            }
            return RGTranslationProviders.translateMessages(request, service: service)
        })
    }

    /// Like upstream: translates the stored messages and keeps the result in
    /// `TranslationMessageAttribute` (text, poll options and solution, voice transcription), through
    /// `RGStoredMessagesTranslation` (RGFeaturesShared), which the chat translation without Premium
    /// shares. Rich messages (an InstantPage body) are left to Telegram: `rgTranslateMessages`
    /// (RGHooks) sends them to Telegram's translation next to this one.
    static func translateMessages(_ request: RGMessagesTranslationRequest, service: RGTranslationServiceKind) -> Signal<Void, TranslationError> {
        let toLang = request.toLang
        return RGStoredMessagesTranslation.translate(postbox: request.account.postbox, messageIds: request.messageIds, toLang: toLang, translateTexts: { texts in
            return RGTranslationEngine.translate(texts, toLang: toLang, service: service)
        })
    }
}
