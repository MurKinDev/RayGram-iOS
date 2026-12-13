import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import RGCore
import RGSettingsMenu
import RGFeaturesShared
import RGStrings
import RGProUI
import RGAPIToken

/// Additional profile and gallery settings and links to the older controllers.
/// Rows already owned by Appearance and Messages are registered only in those modules.
enum RGSGLegacyMenu {
    private static let profileInfoSection = RGMenuSectionID("appearance.profileSettings.profile")
    private static let gallerySection = RGMenuSectionID("downloads.gallery")

    static func register() {
        RGSGLegacyMenu.registerProfile()
        RGSGLegacyMenu.registerMedia()
        RGSGLegacyMenu.registerActions()
    }

    // MARK: Strings

    /// The SG localization follows the menu's language (override ?? Telegram's ?? English).
    private static func sg(_ key: String, _ args: CVarArg...) -> String {
        return RGLocalizationManager.shared.localizedString(key, RGLocalization.shared.languageCode, args: args)
    }

    private static func registerProfile() {
        RGMenuRegistry.register(RGMenuRow(
            id: "extras.profile.showRegDate",
            section: RGSGLegacyMenu.profileInfoSection,
            order: 1200,
            title: { RGSGLegacyMenu.sg("Settings.ShowRegDate") },
            kind: .toggle(.global(RGExtrasSettings.showRegDate))
        ))
    }

    // MARK: Медиа («Галерея», after the calls zone's rows)

    private static func registerMedia() {
        RGMenuRegistry.register(RGMenuRow(
            id: "extras.gallery.combinedMediaViewer",
            section: RGSGLegacyMenu.gallerySection,
            order: 300,
            title: { RGSGLegacyMenu.sg("Settings.CombinedMediaViewer") },
            subtitle: { RGSGLegacyMenu.sg("Settings.CombinedMediaViewer.Notice") },
            kind: .toggle(.global(RGExtrasSettings.combinedMediaViewer))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "extras.gallery.videoControlsInFooter",
            section: RGSGLegacyMenu.gallerySection,
            order: 400,
            title: { RGSGLegacyMenu.sg("Settings.videoControlsInFooter") },
            kind: .toggle(.global(RGExtrasSettings.videoControlsInFooter))
        ))
    }

    // MARK: Кнопки-переходы

    private static func registerActions() {
        // «Резервная копия сессий» (the old block of its own) → «Безопасность › Аккаунты».
        RGMenuRegistry.register(RGMenuRow(
            id: "extras.sessions.backup",
            section: RGExtrasMenu.sessionsSection,
            order: 400,
            title: { RGSGLegacyMenu.sg("SessionBackup.Title") },
            subtitle: { RGSGLegacyMenu.sg("SessionBackup.Notice") },
            kind: .action({ menuContext in
                menuContext.push(sgSessionBackupManagerController(context: menuContext.context, presentationData: menuContext.presentationData))
            })
        ))
        // «Настройки контента» (the web settings) → «Ещё › Настройки RayGram › Данные».
        RGMenuRegistry.register(RGMenuRow(
            id: "extras.raygramSettings.content",
            section: .raygramSettingsData,
            order: 400,
            title: { RGSGLegacyMenu.sg("Settings.ContentSettings") },
            kind: .action({ menuContext in
                let _ = (getSGSettingsURL(context: menuContext.context) |> deliverOnMainQueue).start(next: { url in
                    menuContext.context.sharedContext.applicationBindings.openUrl(url)
                })
            }),
            isVisible: { menuContext in
                return menuContext.context.currentAppConfiguration.with({ $0 }).sgWebSettings.global.canEditSettings
            }
        ))
    }
}
