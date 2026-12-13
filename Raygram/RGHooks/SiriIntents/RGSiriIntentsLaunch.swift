// Compiled into IntentsExtensionLib (filegroup //RayGram/RGHooks:SiriIntentsHookSources):
// launch of RayGram in the Siri intents extension. «Mark as read» from Siri goes through
// `applyMaxReadIndexInteractively` → `RGPresenceHooks.sendReadReceipt`, whose ray-mode handler
// lives in RGFeaturesShared; without this launch the point is empty there and Siri reads past
// ray mode. Accounts opened by the extension go through `Account.init` (RGAccountHooks).

import Foundation
import RGCore
import RGFeaturesShared

private var rgSiriIntentsStarted = false
private let rgSiriIntentsLock = NSLock()

/// RAY hook target: before `initializeAccountManagement()` and before any account is opened. The
/// first call starts RayGram in the process; a later one (iOS keeps the process for the next
/// request) reads the settings files again, so chat protection and ray mode changed in the app
/// apply at once.
func rgSiriIntentsDidStart(appGroupPath: String) {
    rgSiriIntentsLock.lock()
    defer {
        rgSiriIntentsLock.unlock()
    }
    if rgSiriIntentsStarted {
        RGCore.reloadSettings()
        return
    }
    rgSiriIntentsStarted = true
    RGCore.bootstrap(RGCoreEnvironment(appGroupPath: appGroupPath, process: .intents))
    // Handlers register on the main thread (RGHookPoint contract).
    if Thread.isMainThread {
        RGFeaturesShared.registerForExtension()
    } else {
        DispatchQueue.main.sync {
            RGFeaturesShared.registerForExtension()
        }
    }
    RGHookRegistry.freeze()
}
