import Foundation
import UIKit
import TelegramCore
import AccountContext
import RGHooks
import RGFeaturesShared

/// «Показывать прежние версии под текстом»: the versions go into their own node under the text
/// of the bubble (`RGMessageDecoration.footnote`), so they are neither selected nor copied with
/// the message text and keep their own transparency.
/// Drawn by ChatMessageTextBubbleContentNode (`RGMessageFootnote`, `RGMessageDecoration.footnote`).
func rgApplyEditHistoryFootnote(_ decoration: inout RGMessageDecoration, history: RGEditHistoryMessageAttribute, context: AccountContext) {
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    let value = RGAntiDeleteDecorations.versionsText(history, presentationData: presentationData)
    if value.text.isEmpty {
        return
    }
    let alpha = RGAntiDeleteSettings.alpha(forTransparency: RGAntiDeleteSettings.versionsTransparency.value)
    decoration.footnote = RGMessageFootnote(text: value.text, entities: value.entities, alpha: alpha)
}
