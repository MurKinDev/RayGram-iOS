import Foundation
import RGCore
import RGAppearanceSettings

/// One-time move of the old RayGram's appearance settings (three stores: `FontCustomization.*` /
/// `RG.fontCustomization.*`, `RG.checkmark.*`, and the RayGram keys parked in SGSimpleSettings)
/// into the registry. Only values the user actually stored are moved: an absent key
/// leaves the new default (toggles off). Old «show …» toggles that were ON by default became
/// «hide …» toggles that are OFF by default.
///
/// Dead keys are not moved: `readStatusColor*` (no consumer), the `chatListGradient*` switches
/// (the gradient never painted; its color, size and strength only fill the one edge group when the
/// blur's are absent). The glass settings (`RG.liquidGlass*`) are not moved at all: the feature was
/// removed (owner 2026-10-27), its keys only go (`appearance.glass.removed.v1`).
enum RGAppearanceMigration {
    static func register() {
        RGMigrations.registerGlobal(id: "appearance.v1") { legacy in
            RGAppearanceMigration.moveBubbles(legacy)
            RGAppearanceMigration.moveCheckmarks(legacy)
            RGAppearanceMigration.moveMessages(legacy)
            RGAppearanceMigration.moveTheme(legacy)
            RGAppearanceMigration.moveEdges(legacy)
            RGAppearanceMigration.moveBackgrounds(legacy)
            RGAppearanceMigration.moveProfile(legacy)
        }
        // Older menus could still change these keys after appearance.v1. Keep non-default
        // registry choices when the two controls disagreed.
        RGMigrations.registerGlobal(id: "appearance.unifyMenu.v1") { legacy in
            if RGAppearanceSettings.profileShowDataCenter.isDefault {
                RGAppearanceMigration.bool(legacy, "showDC", to: RGAppearanceSettings.profileShowDataCenter)
            }
            if RGAppearanceSettings.profileShowDates.isDefault {
                RGAppearanceMigration.bool(legacy, "showCreationDate", to: RGAppearanceSettings.profileShowDates)
            }
            if RGAppearanceSettings.wideChannelPosts.isDefault {
                RGAppearanceMigration.bool(legacy, "wideChannelPosts", to: RGAppearanceSettings.wideChannelPosts)
            }
            // The slider wrote only to standard defaults. Ignore the registered fallback.
            if let bundleId = Bundle.main.bundleIdentifier,
               let value = UserDefaults.standard.persistentDomain(forName: bundleId)?["accountColorsSaturation"] as? NSNumber {
                RGAppearanceSettings.nameColorSaturation.set(min(100.0, max(0.0, value.doubleValue)))
                legacy.removeLegacyKey("accountColorsSaturation")
            }
        }
        RGMigrations.registerGlobal(id: "appearance.font.v2") { legacy in
            RGAppearanceMigration.dropRemovedFonts(legacy)
        }
        RGMigrations.registerGlobal(id: "appearance.merge.v1") { _ in
            RGAppearanceMigration.mergeRetiredSettings()
        }
        // «Стекло» (Liquid Glass) was removed by the owner on 2026-10-27, its upstream edits went back
        // to upstream. Whatever it stored goes once: the old client's keys and this app's
        // `appearance.glass.*` (build 185 and earlier).
        RGMigrations.registerGlobal(id: "appearance.glass.removed.v1") { legacy in
            for key in RGAppearanceMigration.removedGlassLegacyKeys {
                legacy.removeLegacyKey(key)
            }
            RGRetiredSettings.remove(prefixes: ["appearance.glass."])
        }
    }

    /// The old client's glass keys: its raw `UserDefaults` switches and the Swiftgram key of the system
    /// glass (`SGSimpleSettings.systemLiquidGlassEnabled` used the same name).
    static let removedGlassLegacyKeys: [String] = [
        "RG.liquidGlass", "RG.liquidGlassIntensity", "RG.liquidGlass.tintColor", "RG.liquidGlass.cornerRadius",
        "RG.liquidGlass.disableBlur", "RG.liquidGlass.disableShadow", "RG.liquidGlass.disableHighlight",
        "RG.liquidGlass.tabBar", "RG.liquidGlass.navBar", "RG.liquidGlass.search", "RG.liquidGlass.chatInput",
        "RG.liquidGlass.chatButtons", "RG.systemLiquidGlass.enabled"
    ]

    /// Builds ≤ 185 had two switches for hidden reactions, two for hidden formatting and nine rows
    /// of screen edges; since 2026-10-27 each is one setting (`RGAppearanceChoices.swift`). Their
    /// stored values are carried over once, then dropped from the settings file.
    static let retiredKeys: [String] = [
        "appearance.messages.hideReactionsInChats", "appearance.messages.hideReactionsInChannels",
        "appearance.messages.hideIncomingFormatting", "appearance.messages.hideOutgoingFormatting",
        "appearance.edges.blur", "appearance.edges.blurColor", "appearance.edges.blurSize", "appearance.edges.blurIntensity",
        "appearance.edges.gradient", "appearance.edges.gradientColor", "appearance.edges.gradientSize",
        "appearance.edges.gradientIntensity", "appearance.edges.gradientHideInChatList"
    ]

    private static func mergeRetiredSettings() {
        if let value = RGHiddenReactions.merged(inChats: RGRetiredSettings.value("appearance.messages.hideReactionsInChats", as: Bool.self), inChannels: RGRetiredSettings.value("appearance.messages.hideReactionsInChannels", as: Bool.self)) {
            RGAppearanceSettings.hideReactions.set(value.rawValue)
        }
        if let value = RGHiddenFormatting.merged(inIncoming: RGRetiredSettings.value("appearance.messages.hideIncomingFormatting", as: Bool.self), inOutgoing: RGRetiredSettings.value("appearance.messages.hideOutgoingFormatting", as: Bool.self)) {
            RGAppearanceSettings.hideFormatting.set(value.rawValue)
        }
        var old = RGEdgeMerge.Old()
        old.blur = RGRetiredSettings.value("appearance.edges.blur", as: Bool.self)
        old.blurColor = RGRetiredSettings.value("appearance.edges.blurColor", as: String.self)
        old.blurSize = RGRetiredSettings.value("appearance.edges.blurSize", as: Double.self)
        old.blurIntensity = RGRetiredSettings.value("appearance.edges.blurIntensity", as: Double.self)
        old.gradient = RGRetiredSettings.value("appearance.edges.gradient", as: Bool.self)
        old.gradientColor = RGRetiredSettings.value("appearance.edges.gradientColor", as: String.self)
        old.gradientSize = RGRetiredSettings.value("appearance.edges.gradientSize", as: Double.self)
        old.gradientIntensity = RGRetiredSettings.value("appearance.edges.gradientIntensity", as: Double.self)
        old.gradientHideInChatList = RGRetiredSettings.value("appearance.edges.gradientHideInChatList", as: Bool.self)
        if let merge = RGEdgeMerge.merged(old) {
            RGAppearanceMigration.apply(merge)
        }
        RGRetiredSettings.remove(keys: RGAppearanceMigration.retiredKeys)
    }

    private static func apply(_ merge: RGEdgeMerge) {
        if merge.style != .off {
            RGAppearanceSettings.edgeStyle.set(merge.style.rawValue)
        }
        if let color = merge.color, let rgb = rgAppearanceParseColor(color) {
            RGAppearanceSettings.edgeColor.set(rgAppearanceColorString(rgb))
        }
        if let size = merge.size {
            RGAppearanceSettings.edgeSize.set(size)
        }
        if let intensity = merge.intensity {
            RGAppearanceSettings.edgeIntensity.set(intensity)
        }
        if let hideInChatList = merge.hideInChatList {
            RGAppearanceSettings.edgeHideInChatList.set(hideInChatList)
        }
    }

    // MARK: Helpers

    private static func bool(_ legacy: RGLegacyDefaults, _ key: String, to setting: RGSetting<Bool>, inverted: Bool = false) {
        if let value = legacy.bool(key) {
            setting.set(inverted ? !value : value)
            legacy.removeLegacyKey(key)
        }
    }

    private static func double(_ legacy: RGLegacyDefaults, _ key: String, to setting: RGSetting<Double>, range: ClosedRange<Double>) {
        if let value = legacy.double(key) {
            setting.set(min(range.upperBound, max(range.lowerBound, value)))
            legacy.removeLegacyKey(key)
        }
    }

    /// The old checkmark colors were stored as `[r, g, b, a]` doubles.
    private static func rgbaColor(_ legacy: RGLegacyDefaults, _ key: String) -> String? {
        guard let components = legacy.object(key) as? [NSNumber], components.count >= 3 else {
            return nil
        }
        let r = UInt32(max(0.0, min(1.0, components[0].doubleValue)) * 255.0)
        let g = UInt32(max(0.0, min(1.0, components[1].doubleValue)) * 255.0)
        let b = UInt32(max(0.0, min(1.0, components[2].doubleValue)) * 255.0)
        return rgAppearanceColorString((r << 16) | (g << 8) | b)
    }

    /// The old code stored absolute paths, which break when iOS moves the app container: the same
    /// file name is looked up in Documents as well.
    static func legacyFile(_ path: String) -> URL? {
        if path.isEmpty {
            return nil
        }
        if FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        let name = (path as NSString).lastPathComponent
        guard !name.isEmpty, let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return nil
        }
        let candidate = documents.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    /// Deletes a leftover directory off the main thread (migrations run on it at launch).
    static func removeInBackground(_ url: URL) {
        DispatchQueue.global(qos: .utility).async {
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    // MARK: Groups

    /// Fonts are only the ones that ship with iOS (owner decision 2026-10-22), so no font value is
    /// carried over; whatever pointed at a removed font goes:
    /// - the old RayGram's keys (it offered only its bundled free fonts and an imported file; the
    ///   last one is its «show fonts» list state) and `Documents/Fonts`, where its import copied every
    ///   picked file and never deleted one;
    /// - a family stored by an earlier build of this app (a removed bundled font, «imported») → the
    ///   system font (the default), and that build's directory of imported fonts.
    private static func dropRemovedFonts(_ legacy: RGLegacyDefaults) {
        for key in ["FontCustomization.isEnabled", "FontCustomization.selectedFont", "FontCustomization.isCustomSelected", "FontCustomization.importedFontPath", "FontCustomization.importedFontName", "FontCustomizationController.fontsExpanded"] {
            legacy.removeLegacyKey(key)
        }
        if RGFontFamily(rawValue: RGAppearanceSettings.fontFamily.value) == nil && !RGCustomFonts.isCustomValue(RGAppearanceSettings.fontFamily.value) {
            RGAppearanceSettings.fontFamily.reset()
        }
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            RGAppearanceMigration.removeInBackground(documents.appendingPathComponent("Fonts", isDirectory: true))
        }
        if let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            RGAppearanceMigration.removeInBackground(applicationSupport.appendingPathComponent("raygram/appearance/fonts", isDirectory: true))
        }
    }

    private static func moveBubbles(_ legacy: RGLegacyDefaults) {
        RGAppearanceMigration.bool(legacy, "bubbleEditorEnabled", to: RGAppearanceSettings.bubbleEditor)
        RGAppearanceMigration.double(legacy, "bubbleIncomingRadius", to: RGAppearanceSettings.bubbleIncomingRadius, range: 0.0 ... 16.0)
        RGAppearanceMigration.double(legacy, "bubbleOutgoingRadius", to: RGAppearanceSettings.bubbleOutgoingRadius, range: 0.0 ... 16.0)
        RGAppearanceMigration.double(legacy, "bubblePadding", to: RGAppearanceSettings.bubblePadding, range: 0.0 ... 24.0)
        RGAppearanceMigration.double(legacy, "bubbleWidthPercent", to: RGAppearanceSettings.bubbleWidth, range: 40.0 ... 100.0)
        RGAppearanceMigration.double(legacy, "bubbleBackgroundOpacity", to: RGAppearanceSettings.bubbleBackgroundOpacity, range: 0.0 ... 100.0)
        RGAppearanceMigration.double(legacy, "bubbleOutlineOpacity", to: RGAppearanceSettings.bubbleOutlineOpacity, range: 0.0 ... 100.0)
        RGAppearanceMigration.bool(legacy, "bubbleHasTails", to: RGAppearanceSettings.bubbleHideTails, inverted: true)
    }

    private static func moveCheckmarks(_ legacy: RGLegacyDefaults) {
        if legacy.bool("RG.checkmark.useCustomReadColor") == true, let color = RGAppearanceMigration.rgbaColor(legacy, "RG.checkmark.readColor") {
            RGAppearanceSettings.readCheckColor.set(color)
        }
        if legacy.bool("RG.checkmark.useCustomUnreadColor") == true, let color = RGAppearanceMigration.rgbaColor(legacy, "RG.checkmark.unreadColor") {
            RGAppearanceSettings.unreadCheckColor.set(color)
        }
        RGAppearanceMigration.bool(legacy, "RG.checkmark.useReadColorForUnread", to: RGAppearanceSettings.unreadCheckSameAsRead)
        RGAppearanceMigration.bool(legacy, "RG.checkmark.applyInChatList", to: RGAppearanceSettings.checkColorsInChatList)
        for key in ["RG.checkmark.useCustomReadColor", "RG.checkmark.readColor", "RG.checkmark.useCustomUnreadColor", "RG.checkmark.unreadColor"] {
            legacy.removeLegacyKey(key)
        }
    }

    private static func moveMessages(_ legacy: RGLegacyDefaults) {
        RGAppearanceMigration.bool(legacy, "FontCustomization.showExactLastSeen", to: RGAppearanceSettings.exactLastSeen)
        // The old Swiftgram screen's keys (the section under «Деньги», removed 2026-11-27).
        RGAppearanceMigration.bool(legacy, "secondsInMessages", to: RGAppearanceSettings.secondsInTime)
        if legacy.bool("hideReactions") == true {
            RGAppearanceSettings.hideReactions.set(RGHiddenReactions.all.rawValue)
        }
        legacy.removeLegacyKey("hideReactions")
        // The old key stored «показывать» on stickers; the row stores «скрывать».
        RGAppearanceMigration.bool(legacy, "stickerTimestamp", to: RGAppearanceSettings.stickerHideTime, inverted: true)
        // Hidden formatting and hidden reactions are one choice each since 2026-10-27.
        if let value = RGHiddenFormatting.merged(inIncoming: legacy.bool("FontCustomization.hideIncomingTextFormatting"), inOutgoing: legacy.bool("FontCustomization.hideOutgoingTextFormatting")) {
            RGAppearanceSettings.hideFormatting.set(value.rawValue)
        }
        legacy.removeLegacyKey("FontCustomization.hideIncomingTextFormatting")
        legacy.removeLegacyKey("FontCustomization.hideOutgoingTextFormatting")
        RGAppearanceMigration.bool(legacy, "FontCustomization.hideChannelComments", to: RGAppearanceSettings.hideChannelComments)
        RGAppearanceMigration.bool(legacy, "FontCustomization.hideChannelViewCounts", to: RGAppearanceSettings.hideViewCounts)
        RGAppearanceMigration.bool(legacy, "FontCustomization.hideMessageTimestamps", to: RGAppearanceSettings.hideTime)
        RGAppearanceMigration.bool(legacy, "FontCustomization.hideEditedStatus", to: RGAppearanceSettings.hideEdited)
        RGAppearanceMigration.bool(legacy, "FontCustomization.chatAvatarOnlineIndicator", to: RGAppearanceSettings.authorOnlineIndicator)
        if let mode = legacy.string("RG.fontCustomization.tripleTapDeleteMode") {
            switch mode {
            case "local":
                RGAppearanceSettings.tripleTapDelete.set(RGTripleTapDelete.local.rawValue)
            case "everyone":
                RGAppearanceSettings.tripleTapDelete.set(RGTripleTapDelete.everyone.rawValue)
            default:
                break
            }
            legacy.removeLegacyKey("RG.fontCustomization.tripleTapDeleteMode")
        }
        RGAppearanceMigration.bool(legacy, "FontCustomization.showChatTopBarBackButton", to: RGAppearanceSettings.hideBackButton, inverted: true)
        RGAppearanceMigration.bool(legacy, "FontCustomization.showChatTopBarTitlePanel", to: RGAppearanceSettings.hideTitlePanel, inverted: true)
        RGAppearanceMigration.bool(legacy, "FontCustomization.showChatTopBarAvatar", to: RGAppearanceSettings.hideAvatar, inverted: true)
        RGAppearanceMigration.bool(legacy, "FontCustomization.showChatTopBarPinnedMessages", to: RGAppearanceSettings.hidePinnedMessages, inverted: true)
        RGAppearanceMigration.bool(legacy, "disableBlurOnMessageSelection", to: RGAppearanceSettings.noSelectionBlur)
        RGAppearanceMigration.bool(legacy, "wideChannelPosts", to: RGAppearanceSettings.wideChannelPosts)
        RGAppearanceMigration.bool(legacy, "secondsInMessages", to: RGAppearanceSettings.secondsInTime)
        // The old Swiftgram key meant both places; it is older, so the specific keys win.
        let hideEverywhere: Bool? = legacy.bool("hideReactions") == true ? true : nil
        if let value = RGHiddenReactions.merged(inChats: legacy.bool("hideReactionsInChats") ?? hideEverywhere, inChannels: legacy.bool("hideReactionsInChannels") ?? hideEverywhere) {
            RGAppearanceSettings.hideReactions.set(value.rawValue)
        }
        for key in ["hideReactions", "hideReactionsInChats", "hideReactionsInChannels"] {
            legacy.removeLegacyKey(key)
        }
        RGAppearanceMigration.double(legacy, "stickerSize", to: RGAppearanceSettings.stickerSize, range: 50.0 ... 200.0)
        RGAppearanceMigration.bool(legacy, "stickerTimestamp", to: RGAppearanceSettings.stickerHideTime, inverted: true)
    }

    private static func moveTheme(_ legacy: RGLegacyDefaults) {
        RGAppearanceMigration.bool(legacy, "RG.fontCustomization.amoledTrueBlack", to: RGAppearanceSettings.amoled)
        RGAppearanceMigration.bool(legacy, "RG.fontCustomization.amoledKeyboard", to: RGAppearanceSettings.amoledKeyboard)
        RGAppearanceMigration.bool(legacy, "RG.fontCustomization.hideCellSeparators", to: RGAppearanceSettings.hideSeparators)
        RGAppearanceMigration.double(legacy, "accountColorsSaturation", to: RGAppearanceSettings.nameColorSaturation, range: 0.0 ... 100.0)
        RGAppearanceMigration.bool(legacy, "RG.fontCustomization.snowflakes", to: RGAppearanceSettings.snow)
        RGAppearanceMigration.double(legacy, "RG.fontCustomization.snowflakesIntensity", to: RGAppearanceSettings.snowIntensity, range: 10.0 ... 100.0)
        RGAppearanceMigration.bool(legacy, "RG.fontCustomization.snowflakesInChat", to: RGAppearanceSettings.snowHideInChats, inverted: true)
        // Swiftgram's New Year effect needed its server to switch on; its style is kept.
        if let style = legacy.string("nyStyle") {
            if style == "lightning" {
                RGAppearanceSettings.snowStyle.set(RGSnowStyle.lightning.rawValue)
            }
            legacy.removeLegacyKey("nyStyle")
        }
    }

    /// The old switches are not carried over (the blur was on by default, the gradient never
    /// painted): only the values, into the one group «Затемнение краёв» — the blur's first.
    private static func moveEdges(_ legacy: RGLegacyDefaults) {
        var old = RGEdgeMerge.Old()
        old.blurColor = RGAppearanceMigration.legacyColor(legacy, "chatBlurColor", autoKey: "chatBlurAutoColor")
        old.blurSize = legacy.double("chatBlurSize")
        old.blurIntensity = legacy.double("chatBlurIntensity")
        old.gradientColor = RGAppearanceMigration.legacyColor(legacy, "chatListGradientColor", autoKey: "chatListGradientAutoColor")
        old.gradientSize = legacy.double("chatListGradientSize")
        old.gradientIntensity = legacy.double("chatListGradientIntensity")
        old.gradientHideInChatList = legacy.bool("chatListGradientInChatList").map { !$0 }
        if let merge = RGEdgeMerge.merged(old) {
            RGAppearanceMigration.apply(merge)
        }
        for key in ["displayBlurInChats", "chatBlurAutoColor", "chatBlurColor", "chatBlurSize", "chatBlurIntensity", "chatListGradientEnabled", "chatListGradientAutoColor", "chatListGradientColor", "chatListGradientSize", "chatListGradientIntensity", "chatListGradientInChatList"] {
            legacy.removeLegacyKey(key)
        }
    }

    /// An old color is used only when its «automatic» switch was off.
    private static func legacyColor(_ legacy: RGLegacyDefaults, _ key: String, autoKey: String) -> String? {
        guard legacy.bool(autoKey) == false, let value = legacy.string(key), let rgb = rgAppearanceParseColor(value) else {
            return nil
        }
        return rgAppearanceColorString(rgb)
    }

    private static func moveBackgrounds(_ legacy: RGLegacyDefaults) {
        RGAppearanceMigration.double(legacy, "gifWallpaperOpacity", to: RGAppearanceSettings.chatBackgroundOpacity, range: 5.0 ... 100.0)
        RGAppearanceMigration.double(legacy, "profileGifOpacity", to: RGAppearanceSettings.profileBackgroundOpacity, range: 5.0 ... 100.0)
        // Old files are converted in the background; the background switches on when ready.
        if legacy.bool("gifWallpaperEnabled") == true, let path = legacy.string("gifWallpaperPath"), let url = RGAppearanceMigration.legacyFile(path) {
            RGAnimatedBackgrounds.importFile(at: url, kind: .chat, completion: { _ in })
        }
        if legacy.bool("profileGifEnabled") == true, let path = legacy.string("profileGifPath"), let url = RGAppearanceMigration.legacyFile(path) {
            RGAnimatedBackgrounds.importFile(at: url, kind: .profile, completion: { _ in })
        }
        for key in ["gifWallpaperEnabled", "gifWallpaperPath", "profileGifEnabled", "profileGifPath"] {
            legacy.removeLegacyKey(key)
        }
    }

    private static func moveProfile(_ legacy: RGLegacyDefaults) {
        RGAppearanceMigration.bool(legacy, "showProfileId", to: RGAppearanceSettings.profileShowId)
        RGAppearanceMigration.bool(legacy, "showDC", to: RGAppearanceSettings.profileShowDataCenter)
        RGAppearanceMigration.bool(legacy, "showCreationDate", to: RGAppearanceSettings.profileShowDates)
        RGAppearanceMigration.bool(legacy, "RG.fontCustomization.hideProfileDescription", to: RGAppearanceSettings.profileHideDescription)
        RGAppearanceMigration.bool(legacy, "RG.fontCustomization.showPeerInfoShareButton", to: RGAppearanceSettings.profileHideShareButton, inverted: true)
        RGAppearanceMigration.bool(legacy, "RG.fontCustomization.hideStarRatingBadge", to: RGAppearanceSettings.profileHideStarRating)
    }
}
