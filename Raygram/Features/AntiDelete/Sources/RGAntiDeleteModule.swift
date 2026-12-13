import Foundation
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import RGCore
import RGHooks
import RGSettingsMenu
import RGFeaturesShared
import ChatListUI

/// Entry point of the RGAntiDelete feature module. Owner: W2-2.
/// The capture itself (Postbox attributes, the index, the notification service) is registered by
/// `RGAntiDeleteShared` (RGFeaturesShared); this module adds the menu, the chat UI and the
/// background maintenance of the app.
public enum RGAntiDeleteModule {
    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        RGAntiDeleteMenu.register()
        RGAntiDeleteMigrations.register()
        RGAntiDeleteQuickActions.register()

        // Bubbles of every type: transparency, status marks, the local edit, previous versions.
        RGMessageDecorationHooks.decorations.register({ decoration, context in
            RGAntiDeleteDecorations.decorate(&decoration, context)
        }, order: 100)

        // Message menu.
        RGMessageMenuHooks.items.register({ context in
            return RGAntiDeleteMessageMenu.items(context)
        })
        RGMessageMenuHooks.filter.register({ items, context in
            return RGAntiDeleteMessageMenu.filter(items, context)
        }, order: 100)

        // Profile «…».
        RGPeerInfoHooks.menuItems.register({ context in
            return RGAntiDeletePeerMenu.items(context)
        })

        // Chat list preview with the local edit; late, so a locked chat's hidden preview wins.
        RGChatListHooks.previewText.register({ row in
            return RGAntiDeleteChatList.previewText(row)
        }, order: 1000)

        // Reply to a deleted message → a quote, before the other outgoing transformers.
        RGOutgoingHooks.messages.register({ messages, context in
            RGAntiDeleteReplyQuote.transform(&messages, context: context)
        }, order: -100)
        RGChatScreenHooks.replySubject.register({ subject, request in
            RGAntiDeleteReplyQuote.warmUp(request)
            return subject
        })

        // A chat opens: archived media of its kept messages go back into the cache if it lost them.
        RGChatScreenHooks.lifecycle.register({ event, screen in
            guard case .willAppear = event, !screen.isPreview, let peerId = screen.chatLocation.peerId else {
                return
            }
            let context = screen.context
            if RGAntiDeleteAccounts.shared.count(account: context.account.id, kind: .deleted, peerId: peerId) == 0 {
                return
            }
            guard let basePath = RGAntiDeleteAccounts.shared.basePath(for: context.account.id) else {
                return
            }
            RGAntiDeleteMediaArchive.restore(postbox: context.account.postbox, basePath: basePath, peerId: peerId, completion: { restored in
                if !restored.isEmpty {
                    Queue.mainQueue().async {
                        RGMessageDecorationHooks.redraw(messageIds: restored)
                    }
                }
            })
        })

        // Excluded folders follow folder changes of every running account.
        RGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            RGAntiDeleteFolderSync.start(sharedContext: context.sharedContext)
            RGAntiDeleteModule.sharedContext = context.sharedContext
        })

        // Background work only on return to the app, throttled (RGCore scheduler).
        RGForegroundTaskScheduler.shared.register(id: "antiDelete.inbox", minimumInterval: 60.0, delay: 1.0, task: { done in
            RGAntiDeleteIndexQueue.shared.drainInbox(completion: {
                Queue.mainQueue().async {
                    done()
                }
            })
            return EmptyDisposable
        })
        RGForegroundTaskScheduler.shared.register(id: "antiDelete.autoClear", minimumInterval: 6.0 * 60.0 * 60.0, delay: 8.0, task: { done in
            return (RGAntiDeleteOperations.pruneAllAccounts()
            |> deliverOnMainQueue).start(completed: {
                done()
            })
        })
        RGForegroundTaskScheduler.shared.register(id: "antiDelete.folders", minimumInterval: 15.0 * 60.0, delay: 5.0, task: { done in
            guard let sharedContext = RGAntiDeleteModule.sharedContext else {
                done()
                return EmptyDisposable
            }
            return (RGAntiDeleteFolderSync.refreshAll(sharedContext: sharedContext)
            |> deliverOnMainQueue).start(completed: {
                done()
            })
        })
    }

    /// Set when the first account's UI is up (main thread); used by the foreground refresh.
    fileprivate static weak var sharedContext: SharedAccountContext?
}
