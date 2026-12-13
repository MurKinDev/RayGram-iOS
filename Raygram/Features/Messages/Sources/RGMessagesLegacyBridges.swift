import RGCore
import RGSimpleSettings
import RGFeaturesShared

/// Keep host code that still reads SGSimpleSettings in sync with the RayGram registry.
enum RGMessagesLegacyBridges {
    static func register() {
        RGMigrations.registerLegacyMirror(RGMessagesSettings.quickTranslateButton) {
            SGSimpleSettings.shared.quickTranslateButton = $0
        }
        RGMigrations.registerLegacyMirror(RGMessagesSettings.hideChannelBottomButton) {
            SGSimpleSettings.shared.hideChannelBottomButton = $0
        }
        RGMigrations.registerLegacyMirror(RGMessagesSettings.sendOnReturn) {
            SGSimpleSettings.shared.sendWithReturnKey = $0
        }
        RGMigrations.registerLegacyMirror(RGMessagesSettings.hideSendAsButton) {
            SGSimpleSettings.shared.disableSendAsButton = $0
        }
        RGMigrations.registerLegacyMirror(RGMessagesSettings.disableDeleteEffect) {
            SGSimpleSettings.shared.disableSnapDeletionEffect = $0
        }
        RGMigrations.registerLegacyMirror(RGMessagesSettings.hideRecordButton) {
            SGSimpleSettings.shared.hideRecordingButton = $0
        }
        RGMigrations.registerLegacyMirror(RGMessagesSettings.disableScrollToNext) {
            SGSimpleSettings.shared.disableScrollToNextChannel = $0
            SGSimpleSettings.shared.disableScrollToNextTopic = $0
        }

        // Imported choices must still respect consent and OS availability.
        RGMigrations.registerLegacyMirror(RGMessagesSettings.translationService) { _ in
            RGMessagesLegacyBridges.updateTranslationBackend()
        }
        RGMigrations.registerLegacyMirror(RGMessagesSettings.translationThirdPartyAccepted) { _ in
            RGMessagesLegacyBridges.updateTranslationBackend()
        }
    }

    private static func updateTranslationBackend() {
        let backend: SGSimpleSettings.TranslationBackend
        switch RGMessagesPolicy.translationService {
        case .telegram:
            backend = .default
        case .google:
            backend = .gtranslate
        case .system:
            backend = .system
        }
        if SGSimpleSettings.shared.translationBackend != backend.rawValue {
            SGSimpleSettings.shared.translationBackend = backend.rawValue
        }
    }
}
