import Foundation
import RGCore

/// The part of RGRayMode that the extensions (notification service, share) also link: the
/// settings and the policy that decides what leaves the device (read receipts, story views,
/// "typing", online, send delay). Owner: W2-1.
public enum RGRayModeShared {
    /// Called from `RGFeaturesShared.registerForApp()` and `.registerForExtension()`; check
    /// `RGCore.environment?.process` for what only one of them needs.
    public static func register() {
        RGRaySettings.declare()
        RGRayCoreHandlers.register()
    }
}
