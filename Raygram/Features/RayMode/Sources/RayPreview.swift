import Foundation
import UIKit
import RGCore
import RGSettingsMenu
import RGFeaturesShared

/// The «Приватность» preview: a mini chat as the other person sees you. The header is your own
/// avatar with «в сети» / «был(а) недавно»; while ray mode keeps your read receipt their message
/// stays at one check (no mark by the time — the owner had it removed). It follows the switches of
/// the account the menu is open for.
enum RGRayPreview {
    static func register() {
        RGMenuRegistry.register(RGMenuRow(
            id: "rayMode.preview",
            section: .privacyPreview,
            order: 100,
            title: { "" },
            kind: .preview(.miniChat(RGMiniChatConfiguration(scope: "rayMode", height: 196.0, content: { context in
                let account = context.accountID
                let hidesOnline = RGRayPolicy.isFunctionOn(.online, account: account)
                let hidesReads = RGRayPolicy.isFunctionOn(.readReceipts, account: account)
                let status: String
                let statusIsAccent: Bool
                if hidesOnline {
                    status = RGAppStrings.RayMode.Preview.recently
                    statusIsAccent = false
                } else {
                    status = RGAppStrings.RayMode.Preview.online
                    statusIsAccent = true
                }
                var question = RGPreviewMessage(id: 1, isOutgoing: true, text: RGAppStrings.RayMode.Preview.question, ageSeconds: 240)
                if hidesReads {
                    question.isUnread = true
                }
                var messages = [question]
                if !hidesReads {
                    messages.append(RGPreviewMessage(id: 2, isOutgoing: false, text: RGAppStrings.RayMode.Preview.answer, ageSeconds: 120))
                }
                return RGMiniChatContent(header: RGMiniChatHeader(peer: .account, status: status, statusIsAccent: statusIsAccent), messages: messages)
            })))
        ))
    }
}
