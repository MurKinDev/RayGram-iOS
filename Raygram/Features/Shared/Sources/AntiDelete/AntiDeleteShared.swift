import Foundation
import Postbox
import TelegramCore
import RGCore

/// The part of RGAntiDelete that the extensions (notification service, share) also link: settings with
/// `.extensions`, NSE handlers, attribute declarations. Owner: W2-2.
public enum RGAntiDeleteShared {
    /// Called from `RGFeaturesShared.registerForApp()` and `.registerForExtension()`; check
    /// `RGCore.environment?.process` for what only one of them needs.
    public static func register() {
        RGAntiDeleteSettings.declare()

        // Attributes: before any Postbox opens, in every process that decodes messages.
        RGMessageAttributeHooks.declareEncodables.register({
            rgDeclareAntiDeleteAttributes()
        })

        // Capture, the same in the app and in the notification service (which marks the shared
        // Postbox itself and hands the index entries to the app).
        RGUpdateHooks.messagesWillBeDeleted.register({ request in
            return RGAntiDeleteCapture.messagesWillBeDeleted(request)
        })
        RGUpdateHooks.historyWillBeCleared.register({ request in
            return RGAntiDeleteCapture.historyWillBeCleared(request)
        })
        RGUpdateHooks.messageWillBeEdited.register({ request, attributes in
            return RGAntiDeleteCapture.messageWillBeEdited(request, attributes)
        })
        // Telegram 13.5: a history fill does not ask the server again about what is kept already.
        RGUpdateHooks.keptMessages.register({ transaction, accountPeerId, ids in
            return RGAntiDeleteCapture.keptMessages(transaction: transaction, accountPeerId: accountPeerId, ids: ids)
        })
        // A message stored again from the server (holes, validation) keeps its local attributes.
        RGMessageAttributeHooks.mergeAttributes.register({ previous, updated in
            RGAntiDeleteCapture.carryOverLocalAttributes(from: previous, into: &updated)
        })

        let isApp = RGCore.environment?.process.isApp ?? true
        if isApp {
            RGAccountHooks.accountWillStart.register({ context in
                RGAntiDeleteAccounts.shared.accountDidStart(context)
                if !context.isSupplementary {
                    RGAntiDeleteLegacyImport.importIfNeeded(accountId: context.id, postbox: context.postbox)
                }
            })
            RGAccountHooks.accountWillBeRemoved.register({ id in
                RGAntiDeleteAccounts.shared.accountWillBeRemoved(id)
            })
        }
    }
}
