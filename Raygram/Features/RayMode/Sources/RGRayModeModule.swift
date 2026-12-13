import Foundation
import SwiftSignalKit
import TelegramCore
import RGCore
import RGFeaturesShared

/// Entry point of the RGRayMode feature module. Owner: W2-1.
///
/// The decisions about what leaves the device live in `RGFeaturesShared` (`RGRayModeShared`,
/// registered by the aggregator for the app and the extensions alike). This module is the app's
/// side: the menu, the chat-screen tracking, the explicit reads and the menu items.
public enum RGRayModeModule {
    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        RGRayMigrations.register()
        RGRayLegacyBridges.register()
        RGRayMenu.register()
        RGRayMenuItems.register()
        RGRayChatTracking.register()
        RGRayBlockedPeers.register()
        RGRayTraces.register()
        RGRayQuickActions.register()
        RGRayLastSeenBadge.register()
        RGRayShortcut.register()

        RGAccountHooks.accountWillBeRemoved.register({ id in
            let account = id.rg
            Queue.mainQueue().async {
                RGRayAccounts.shared.accountWillBeRemoved(account)
                RGRayBlockedPeers.shared.clear(account: account)
            }
        }, order: 100)

        // Throttled work on return to the app (never on every activation, never in the background):
        // the blocked lists of the accounts that hide them, and «Прочитать локально» re-applied
        // after a server reset of the read state.
        RGForegroundTaskScheduler.shared.register(id: "rayMode.refresh", minimumInterval: 30.0 * 60.0, delay: 4.0, task: { done in
            let contexts = RGRayAccounts.shared.contexts
            var signals: [Signal<Never, NoError>] = []
            for context in contexts {
                let account = context.account.id.rg
                if RGRaySettings.hideBlockedMessages.value(for: account) {
                    // The current list stays in use until the new one is complete.
                    RGRayBlockedPeers.shared.reload(context: context)
                }
                signals.append(RGRayAccounts.reapplyLocalReads(context: context))
            }
            if signals.isEmpty {
                done()
                return EmptyDisposable
            }
            return combineLatest(signals).start(completed: {
                done()
            })
        })
    }
}
