// Compiled into TelegramCore (filegroup //Raygram/RGHooks:TelegramCoreHookSources).
// The account's Stars balance as features show it («Локальные звёзды»: a number shown on this
// device only). TON balances are never touched.

import Foundation
import SwiftSignalKit
import RGCore

public enum RGStarsHooks {
    /// Policy: the Stars balance shown instead of the real one (first non-nil wins; nil = the real
    /// one). Asked on the main queue on every publish of a Stars balance (`StarsContext`) and on
    /// every read of its `currentState`: answer from memory.
    public static let displayedBalance = RGHookPoint<(StarsAmount) -> StarsAmount?>("stars.displayedBalance")

    /// Every live Stars balance publishes its state again through `displayedBalance` — call after
    /// the shown balance changed. Any thread.
    public static func invalidate() {
        rgStarsBalanceInvalidations.putNext(Void())
    }
}

private let rgStarsBalanceInvalidations = ValuePipe<Void>()

/// RAY hook target: `StarsContextImpl` (publish) and `StarsContext.currentState` — the state as
/// features show it. A TON state passes as it is.
func rgDisplayedStarsState(_ state: StarsContext.State, ton: Bool) -> StarsContext.State {
    if ton || RGStarsHooks.displayedBalance.isEmpty {
        return state
    }
    for handler in RGStarsHooks.displayedBalance.handlers {
        if let balance = handler(state.balance) {
            var state = state
            state.balance = balance
            return state
        }
    }
    return state
}

/// RAY hook target: `StarsContextImpl.init`. `republish` runs on the main queue after
/// `RGStarsHooks.invalidate()`. Nil — nothing subscribed — for TON and while no feature changes
/// the shown balance.
func rgObserveStarsBalanceInvalidation(ton: Bool, _ republish: @escaping () -> Void) -> Disposable? {
    if ton || RGStarsHooks.displayedBalance.isEmpty {
        return nil
    }
    return rgStarsBalanceInvalidations.signal().start(next: { _ in
        Queue.mainQueue().async {
            republish()
        }
    })
}
