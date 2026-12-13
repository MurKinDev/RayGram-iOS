import Foundation

/// Entry point of the RGInterface feature module. Owner: W2-5.
public enum RGInterfaceModule {
    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        assert(Thread.isMainThread)
        InterfaceSettings.declare()
        InterfaceMigrations.register()
        RGInterfaceLegacyBridges.register()
        // Hot paths read this snapshot; it follows every settings change from here on.
        InterfaceSnapshots.shared.start()

        RGChatListFeature.register()
        RGFoldersFeature.register()
        RGTabBarFeature.register()
        RGSettingsTabLayout.register()
        RGInputFeature.register()
        RGInputBarEditor.register()
        RGQuickButtonsFeature.register()
        RGCustomReactions.register()
        RGMessageMenuOrder.register()
        RGIconPackResolver.shared.register()
        RGIconPackStorage.shared.migrateLegacyPacksIfNeeded()
        RGIslandBadge.shared.register()
        // Handlers of points that request R4/R9 add to RGHooks (Sources/Pending).
        RGInterfacePending.register()

        InterfaceMenu.register()
    }
}
