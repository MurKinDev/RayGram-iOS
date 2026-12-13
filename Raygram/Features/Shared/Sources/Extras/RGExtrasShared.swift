import Foundation
import TelegramCore
import RGCore

/// The part of RGExtras (Swiftgram-parity features, W5-SG) that the extensions also link: the
/// settings (the notification service reads `hideAccountInNotifications`) and the handlers of the
/// points compiled into TelegramCore.
public enum RGExtrasShared {
    /// Called from `RGFeaturesShared.registerForApp()` and `.registerForExtension()`.
    public static func register() {
        RGExtrasSettings.declare()

        RGExtrasCoreHooks.restrictionText.register({ text, reason, platform in
            if !RGExtrasSettings.restrictionReasonCode.value || reason.isEmpty {
                return text
            }
            return text + "\n" + reason + "-" + platform
        })

        if RGCore.environment?.process.isApp ?? false {
            RGExtrasCoreHooks.searchesPartialWords.register({
                return RGExtrasSettings.searchPartialWords.value
            })
        }
    }
}
