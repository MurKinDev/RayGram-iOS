import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import TranslateUI
import RGCore
import RGHooks
import RGSettingsMenu
import RGFeaturesShared

/// The service choice of the «Перевод» tab. Google is a third-party service: before it is used the
/// user sees what is sent where and confirms; declining keeps Telegram. A Google choice migrated
/// from the old client asks once at launch (nothing goes to Google until then).
enum RGTranslationMenu {
    static func register() {
        RGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            RGTranslationMenu.askMigratedConsentIfNeeded(context: context)
        })
    }

    static func serviceTitle(_ kind: RGTranslationServiceKind) -> String {
        switch kind {
        case .telegram:
            return RGAppStrings.Translation.Menu.serviceTelegram
        case .google:
            return RGAppStrings.Translation.Menu.serviceGoogle
        case .system:
            return RGAppStrings.Translation.Menu.serviceSystem
        }
    }

    static func chooseService(menuContext: RGMenuContext) {
        let context = menuContext.context
        rgPresentActionSheet(context: context, title: RGAppStrings.Translation.Menu.service, actions: [
            (RGTranslationMenu.serviceTitle(.telegram), false, {
                RGMessagesSettings.translationService.set(RGTranslationServiceKind.telegram.rawValue)
            }),
            (RGTranslationMenu.serviceTitle(.google), false, {
                RGTranslationMenu.confirmGoogle(context: context, present: { menuContext.present($0) })
            }),
            (RGTranslationMenu.serviceTitle(.system), false, {
                if #available(iOS 18.0, *) {
                    RGMessagesSettings.translationService.set(RGTranslationServiceKind.system.rawValue)
                } else {
                    menuContext.presentToast(RGAppStrings.Translation.systemUnavailable)
                }
            })
        ], present: { menuContext.present($0) })
    }

    static func confirmGoogle(context: AccountContext, present: @escaping (ViewController) -> Void) {
        if RGMessagesSettings.translationThirdPartyAccepted.value {
            RGMessagesSettings.translationService.set(RGTranslationServiceKind.google.rawValue)
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        present(textAlertController(context: context, title: RGAppStrings.Translation.Consent.title, text: RGAppStrings.Translation.Consent.text, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: RGAppStrings.Translation.Consent.accept, action: {
                RGMessagesSettings.translationThirdPartyAccepted.set(true)
                RGMessagesSettings.translationService.set(RGTranslationServiceKind.google.rawValue)
            })
        ]))
    }

    private static var askedMigratedConsent = false

    private static func askMigratedConsentIfNeeded(context: AccountContext) {
        if RGTranslationMenu.askedMigratedConsent {
            return
        }
        RGTranslationMenu.askedMigratedConsent = true
        guard RGMessagesSettings.translationService.value == RGTranslationServiceKind.google.rawValue, !RGMessagesSettings.translationThirdPartyAccepted.value else {
            return
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let alert = textAlertController(context: context, title: RGAppStrings.Translation.Consent.title, text: RGAppStrings.Translation.Consent.text, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {
                RGMessagesSettings.translationService.set(RGTranslationServiceKind.telegram.rawValue)
            }),
            TextAlertAction(type: .defaultAction, title: RGAppStrings.Translation.Consent.accept, action: {
                RGMessagesSettings.translationThirdPartyAccepted.set(true)
            })
        ])
        context.sharedContext.mainWindow?.present(alert, on: .root)
    }

    /// Languages for «Язык отправки»: popular first, then every supported one, named in the
    /// language of the interface.
    static func languageOptions() -> [RGMenuChoiceOption] {
        var codes: [String] = []
        var seen = Set<String>()
        for code in popularTranslationLanguages + supportedTranslationLanguages where seen.insert(code).inserted {
            codes.append(code)
        }
        return codes.map { code in
            return RGMenuChoiceOption(value: code, title: {
                return RGTranslationMenu.languageName(code)
            })
        }
    }

    static func languageName(_ code: String) -> String {
        let locale = Locale(identifier: RGLocalization.shared.languageCode)
        let name = locale.localizedString(forLanguageCode: code) ?? code
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}
