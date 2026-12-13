import Foundation
import RGCore
import RGHooks
import RGFeaturesShared

/// «Через 5 секунд» in Telegram's auto-lock menu (RGPasscodeUIHooks, the points W3-4's extra values
/// use). The app lock renews its «last active» mark every 2.5 s while 5 s is the chosen timeout
/// (`RGExtrasPolicy.appLockActivityRenewInterval(autolockTimeout:)`), so a short leave is measured fairly.
enum RGExtrasAutolock {
    static let fiveSeconds: Int32 = 5

    static func register() {
        RGPasscodeUIHooks.autolockValues.register({ values in
            if !RGExtrasSettings.autolockFiveSeconds.value {
                return values
            }
            var result = values.filter { $0 != 0 }
            result.append(RGExtrasAutolock.fiveSeconds)
            return [0] + Set(result).sorted()
        }, order: -100)
        // Before W3-4's titles: they count whole minutes and would call 5 s «1 minute».
        RGPasscodeUIHooks.autolockTitle.register({ timeout in
            if timeout > 0 && timeout < 60 {
                return RGAppStrings.Extras.Autolock.seconds(count: Int(timeout))
            }
            return nil
        }, order: -100)
    }
}
