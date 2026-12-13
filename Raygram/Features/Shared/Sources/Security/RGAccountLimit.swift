import Foundation
import RGCore
import TelegramCore

/// How many accounts can be signed in at once — the one place that says it. Owner decision
/// 2026-10-22: 100, the same in every place that checks it, with and without Premium, no toggle.
/// Upstream: 3, or 4 with Premium. Every check asks `RGLimitHooks.accountLimit` (see
/// RGHooks/HOOKS.md), so code that needs the limit reads `RGLimitHooks.maximumNumberOfAccounts`
/// (with the point empty it answers upstream's) rather than this constant.
public enum RGAccountLimit {
    public static let maximumNumberOfAccounts: Int = 100

    /// From `RGSecurityShared.register()`. App only: the extensions never add accounts.
    static func register() {
        guard RGCore.environment?.process.isApp ?? false else {
            return
        }
        RGLimitHooks.accountLimit.register({ _ in
            return RGAccountLimit.maximumNumberOfAccounts
        })
    }
}
