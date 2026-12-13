import Foundation
import UIKit
import Display
import AccountContext
import RGCore
import RGHooks

// Registrations on the Settings tab points (dynamic rows, order) and on
// `RGChatScreenHooks.openDocument`.

enum RGInterfacePending {
    static func register() {
        RGSettingsTabPending.register()

        // R9: an `.icons` pack or a `.rgbadge` tapped in a chat installs instead of opening as a
        // document (the old client did this for icon packs, `OpenChatMessage.swift:241`).
        RGChatScreenHooks.openDocument.register({ request in
            let name = request.fileName.lowercased()
            let url = URL(fileURLWithPath: request.path)
            if name.hasSuffix("." + RGIconPackStorage.fileExtension) {
                RGIconPackScreens.install(archive: url, context: request.context, from: request.controller, confirm: true)
                return true
            }
            if name.hasSuffix(".rgbadge") {
                RGBadgeGallery.importFile(url, context: request.context, from: request.controller)
                return true
            }
            return false
        })
    }
}
