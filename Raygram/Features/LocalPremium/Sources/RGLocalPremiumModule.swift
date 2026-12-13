import Foundation
import RGCore
import RGHooks

/// Entry point of the Local Premium feature: the menu tab and the profile rows.
public enum RGLocalPremiumModule {
    public static func register() {
        assert(Thread.isMainThread)
        RGLocalPremiumMenu.register()
        RGLocalPremiumProfile.register()
    }
}
