import Foundation
import RGCore
import RGHooks
import RGFeaturesShared

/// Entry point of the RGMessages feature module (W2-3): restriction bypasses, the outgoing text
/// pipeline, translation, the message menu and gestures, the «Чаты» and «Уведомления» sections.
public enum RGMessagesModule {
    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        // Settings shared with upstream modules and the extensions are declared by
        // RGMessagesShared.register() (called before this one by RGFeaturesShared.registerForApp()).
        let _ = RGOutgoingPipeline.replacementRules

        RGRestrictionHandlers.register()
        RGKeptMediaMenu.register()
        RGMessageDecorations.register()
        RGOutgoingPipeline.register()
        RGOutgoingTransforms.register()
        RGTranslationProviders.register()
        RGTranslateBeforeSending.register()
        RGPhotoTranslation.register()
        RGTranslationMenu.register()
        RGTranslationQuickAction.register()
        RGMessageMenuCustomization.register()
        RGInputAndGestures.register()
        RGMessagesLegacyBridges.register()
        RGAutoQuote.register()
        RGOutgoingLanguageMenu.register()
        RGChatsHandlers.register()
        RGPinnedChats.register()
        RGLocalCreatorMode.register()

        RGMessagesMenu.register()
        RGMessagesMigrations.register()

        // Placeholders of dropped pushes the notification extension did not live to remove
        // (RGEmptyNotifications); one async query, nothing when there are none.
        RGLifecycleHooks.applicationDidBecomeActive.register({
            RGEmptyNotifications.removeDelivered()
        })
    }
}
