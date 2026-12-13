// Compiled into ShareExtensionContext (filegroup //RayGram/RGHooks:ShareExtensionHookSources):
// launch of RayGram in the share extension. Accounts opened there go through `Account.init`,
// whose Core point loads their RayGram settings (RGAccountHooks).

import Foundation
import RGCore
import RGFeaturesShared

private var rgShareExtensionStarted = false

/// RAY hook target: on the main thread, before `initializeAccountManagement()` and before any
/// account is opened. The first call starts RayGram in the process; a later one (iOS may keep the
/// process for the next share) reads the settings files again.
func rgShareExtensionDidStart(appGroupPath: String) {
    assert(Thread.isMainThread)
    if rgShareExtensionStarted {
        RGCore.reloadSettings()
        return
    }
    rgShareExtensionStarted = true
    RGCore.bootstrap(RGCoreEnvironment(appGroupPath: appGroupPath, process: .share))
    RGFeaturesShared.registerForExtension()
    rgShareExtensionRegisterPhotoHandlers()
    RGHookRegistry.freeze()
}
