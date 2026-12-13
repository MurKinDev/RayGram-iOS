import Foundation
import RGCore

/// Every appearance setting of RayGram, declared once (FOUNDATION_SPEC §3.1). Kept in its own small
/// module (RGCore only) so the upstream modules that draw them — down to the bubble background, which
/// sits below TelegramCore — read the same registry the menu writes.
///
/// Cells and layout never read these one by one on their hot paths: they read the immutable
/// `RGAppearanceSnapshot.current`, rebuilt once per change.
public enum RGAppearanceSettings {
    // MARK: Font (applied at launch: upstream keeps fonts in file-scope constants)

    /// `RGFontFamily.rawValue`; "system" = Telegram's font. Or "custom:<file>" — a font the user
    /// added (owner 2026-10-27, `customFonts`). Any other value reads as "system".
    public static let fontFamily = RGSetting<String>("appearance.font.family", default: "system", flags: [.requiresRestart])
    /// Fonts the user added from Files, in the order added: "<file name>\t<family name>". The files
    /// live in the app's container (Application Support/raygram/appearance/userFonts).
    /// Not exported: the files stay on this device.
    public static let customFonts = RGSetting<[String]>("appearance.font.custom", default: [], flags: [.noExport])

    // MARK: Bubbles

    public static let bubbleEditor = RGSetting<Bool>("appearance.bubbles.editor", default: false)
    public static let bubbleIncomingRadius = RGSetting<Double>("appearance.bubbles.incomingRadius", default: 16.0)
    public static let bubbleOutgoingRadius = RGSetting<Double>("appearance.bubbles.outgoingRadius", default: 16.0)
    /// Horizontal text inset inside a bubble, pt.
    public static let bubblePadding = RGSetting<Double>("appearance.bubbles.padding", default: 11.0)
    /// Share of the upstream maximum bubble width, %.
    public static let bubbleWidth = RGSetting<Double>("appearance.bubbles.width", default: 100.0)
    public static let bubbleBackgroundOpacity = RGSetting<Double>("appearance.bubbles.backgroundOpacity", default: 100.0)
    public static let bubbleOutlineOpacity = RGSetting<Double>("appearance.bubbles.outlineOpacity", default: 0.0)
    /// pt, 0.5…3 in steps of 0.5 (OWN1108: the outline's thickness). 0.5 = Telegram's own hairline.
    public static let bubbleOutlineWidth = RGSetting<Double>("appearance.bubbles.outlineWidth", default: 0.5)
    /// "RRGGBB"; "" = the message's text color (as before OWN1108).
    public static let bubbleOutlineColor = RGSetting<String>("appearance.bubbles.outlineColor", default: "")
    /// `RGBubbleStyle.rawValue` (OWN1108): a solid fill, or liquid glass.
    public static let bubbleStyle = RGSetting<String>("appearance.bubbles.style", default: RGBubbleStyle.solid.rawValue)
    /// %, 0…100: how transparent liquid-glass bubbles are (owner 2026-11-09, «как тут крутая прозрачность»). 0 — frosted,
    /// coloured; 100 — clear glass with only a trace of the bubble's colour. From 70 the system's clear material.
    public static let bubbleGlassTransparency = RGSetting<Double>("appearance.bubbles.glassTransparency", default: 35.0)
    public static let bubbleHideTails = RGSetting<Bool>("appearance.bubbles.hideTails", default: false)

    // MARK: Checkmarks ("" = the theme's color)

    public static let readCheckColor = RGSetting<String>("appearance.checkmarks.readColor", default: "")
    public static let unreadCheckColor = RGSetting<String>("appearance.checkmarks.unreadColor", default: "")
    public static let unreadCheckSameAsRead = RGSetting<Bool>("appearance.checkmarks.unreadSameAsRead", default: false)
    public static let checkColorsInChatList = RGSetting<Bool>("appearance.checkmarks.inChatList", default: false)

    // MARK: Stickers

    /// %, 50…200 (bigger than 100 since 2026-10-27; a big sticker still fits the chat's width).
    public static let stickerSize = RGSetting<Double>("appearance.stickers.size", default: 100.0)
    public static let stickerHideTime = RGSetting<Bool>("appearance.stickers.hideTime", default: false)

    // MARK: Messages

    public static let wideChannelPosts = RGSetting<Bool>("appearance.messages.wideChannelPosts", default: false)
    public static let secondsInTime = RGSetting<Bool>("appearance.messages.secondsInTime", default: false)
    /// `RGHiddenReactions.rawValue` (one choice since 2026-10-27; replaced «…in chats» / «…in channels»).
    public static let hideReactions = RGSetting<String>("appearance.messages.hideReactions", default: RGHiddenReactions.off.rawValue)
    public static let hideEdited = RGSetting<Bool>("appearance.messages.hideEdited", default: false)
    public static let hideTime = RGSetting<Bool>("appearance.messages.hideTime", default: false)
    /// `RGHiddenFormatting.rawValue` (one choice since 2026-10-27; replaced «…incoming» / «…own»).
    public static let hideFormatting = RGSetting<String>("appearance.messages.hideFormatting", default: RGHiddenFormatting.off.rawValue)
    public static let hideChannelComments = RGSetting<Bool>("appearance.messages.hideChannelComments", default: false)
    public static let hideViewCounts = RGSetting<Bool>("appearance.messages.hideViewCounts", default: false)
    public static let colorSwatches = RGSetting<Bool>("appearance.messages.colorSwatches", default: false)
    public static let authorOnlineIndicator = RGSetting<Bool>("appearance.messages.authorOnline", default: false)
    public static let exactLastSeen = RGSetting<Bool>("appearance.messages.exactLastSeen", default: false)
    /// `RGTripleTapDelete.rawValue`.
    public static let tripleTapDelete = RGSetting<String>("appearance.messages.tripleTapDelete", default: "off")
    public static let noSelectionBlur = RGSetting<Bool>("appearance.messages.noSelectionBlur", default: false)

    // MARK: Chat top bar

    public static let hideBackButton = RGSetting<Bool>("appearance.chatTopBar.hideBackButton", default: false)
    public static let hideTitlePanel = RGSetting<Bool>("appearance.chatTopBar.hideTitle", default: false)
    public static let hideAvatar = RGSetting<Bool>("appearance.chatTopBar.hideAvatar", default: false)
    public static let hidePinnedMessages = RGSetting<Bool>("appearance.chatTopBar.hidePinned", default: false)

    // MARK: Theme

    public static let amoled = RGSetting<Bool>("appearance.theme.amoled", default: false)
    public static let amoledKeyboard = RGSetting<Bool>("appearance.theme.amoledKeyboard", default: false)
    public static let hideSeparators = RGSetting<Bool>("appearance.theme.hideSeparators", default: false)
    /// %, 0…100; 100 = the server's colors.
    public static let nameColorSaturation = RGSetting<Double>("appearance.theme.nameSaturation", default: 100.0)

    // MARK: Liquid Glass (OWN1108, back after 2026-10-27; a new prefix: `appearance.glass.*` is wiped by a migration)

    /// `RGGlassKind.rawValue`: the system's glass (iOS 26+) or Telegram's own. A glass view picks its
    /// implementation when it is made, so the change applies after a restart.
    public static let glassKind = RGSetting<String>("appearance.liquidGlass.kind", default: RGGlassKind.system.rawValue, flags: [.requiresRestart])
    /// On: the glass as the system draws it (Telegram's look). Off: `glassTransparency` applies.
    public static let glassFollowSystem = RGSetting<Bool>("appearance.liquidGlass.followSystem", default: true)
    /// %, 0…100; 50 = Telegram's own glass, 0 — nearly opaque, 100 — clear.
    public static let glassTransparency = RGSetting<Double>("appearance.liquidGlass.transparency", default: 50.0)
    // The rest of the glass (owner 2026-11-09: «полноценный цвет, закругление, абсолютно все»). All of it
    // applies only while «Как в системе» is off, to every glass view of the app (bars, buttons, the tab bar,
    // the message field), and at once: a glass view reads it on its next layout.
    /// `RGGlassStyle.rawValue`: the regular glass, or the clear one (iOS 26's `UIGlassEffect.Style.clear`).
    public static let glassStyle = RGSetting<String>("appearance.liquidGlass.style", default: RGGlassStyle.regular.rawValue)
    /// "RRGGBB"; "" = no colour of one's own.
    public static let glassTintColor = RGSetting<String>("appearance.liquidGlass.tintColor", default: "")
    /// %, 0…100: how strongly the colour tints the glass.
    public static let glassTintIntensity = RGSetting<Double>("appearance.liquidGlass.tintIntensity", default: 35.0)
    /// %, 0…100 of the rounding Telegram gives each glass view; 100 = as Telegram draws it, 0 = square corners.
    public static let glassCornerRadius = RGSetting<Double>("appearance.liquidGlass.cornerRadius", default: 100.0)
    /// pt, 0…20 (the system's glass only); 0 = the system's own blur.
    public static let glassBlur = RGSetting<Double>("appearance.liquidGlass.blur", default: 0.0)
    /// The glass answers a press (lifts and glows, `UIGlassEffect.isInteractive`).
    public static let glassInteractive = RGSetting<Bool>("appearance.liquidGlass.interactive", default: true)

    // MARK: Screen edges («Затемнение краёв»: one group since 2026-10-27 instead of blur + gradient)

    /// `RGEdgeStyle.rawValue`.
    public static let edgeStyle = RGSetting<String>("appearance.edges.style", default: RGEdgeStyle.off.rawValue)
    /// "" = automatic (the theme's background).
    public static let edgeColor = RGSetting<String>("appearance.edges.color", default: "")
    /// pt, `RGEdgeStyle.sizeRange`.
    public static let edgeSize = RGSetting<Double>("appearance.edges.size", default: RGEdgeStyle.defaultSize)
    /// %, 0…100.
    public static let edgeIntensity = RGSetting<Double>("appearance.edges.intensity", default: RGEdgeStyle.defaultIntensity)
    /// The gradient only (the blur is never drawn in the chat list).
    public static let edgeHideInChatList = RGSetting<Bool>("appearance.edges.hideInChatList", default: false)

    // MARK: Animated backgrounds (files live in the app container; settings keep only a version)

    public static let chatBackground = RGSetting<Bool>("appearance.chatBackground.enabled", default: false)
    public static let chatBackgroundOpacity = RGSetting<Double>("appearance.chatBackground.opacity", default: 30.0)
    /// Version of the converted file; 0 = none. Bumps on every new pick so players reload.
    public static let chatBackgroundVersion = RGSetting<Int>("appearance.chatBackground.version", default: 0, flags: [.noExport])
    public static let profileBackground = RGSetting<Bool>("appearance.profileBackground.enabled", default: false)
    public static let profileBackgroundOpacity = RGSetting<Double>("appearance.profileBackground.opacity", default: 50.0)
    public static let profileBackgroundVersion = RGSetting<Int>("appearance.profileBackground.version", default: 0, flags: [.noExport])

    // MARK: Snowfall (also the former «New Year» wallpaper effect)

    public static let snow = RGSetting<Bool>("appearance.snow.enabled", default: false)
    /// `RGSnowStyle.rawValue`.
    public static let snowStyle = RGSetting<String>("appearance.snow.style", default: "snow")
    /// %, 10…100.
    public static let snowIntensity = RGSetting<Double>("appearance.snow.intensity", default: 100.0)
    public static let snowHideInChats = RGSetting<Bool>("appearance.snow.hideInChats", default: false)

    // MARK: Profile

    /// On by default, as Swiftgram's `showProfileId` (W6-SGD, owner's decision 2026-10-29).
    public static let profileShowId = RGSetting<Bool>("appearance.profile.showId", default: true)
    public static let profileShowDataCenter = RGSetting<Bool>("appearance.profile.showDataCenter", default: false)
    /// On by default: Swiftgram's `showCreationDate` is on, and its «mutual contact» and «joined» rows
    /// have no switch at all (W6-SGD).
    public static let profileShowDates = RGSetting<Bool>("appearance.profile.showDates", default: true)
    public static let profileHideDescription = RGSetting<Bool>("appearance.profile.hideDescription", default: false)
    public static let profileHideShareButton = RGSetting<Bool>("appearance.profile.hideShareButton", default: false)
    public static let profileHideStarRating = RGSetting<Bool>("appearance.profile.hideStarRating", default: false)

    /// Touches every declaration so the registry knows them before export, search and migrations.
    public static func declare() {
        let _ = RGAppearanceSettings.fontFamily
        let _ = RGAppearanceSettings.customFonts
        let _ = RGAppearanceSettings.bubbleEditor
        let _ = RGAppearanceSettings.bubbleIncomingRadius
        let _ = RGAppearanceSettings.bubbleOutgoingRadius
        let _ = RGAppearanceSettings.bubblePadding
        let _ = RGAppearanceSettings.bubbleWidth
        let _ = RGAppearanceSettings.bubbleBackgroundOpacity
        let _ = RGAppearanceSettings.bubbleOutlineOpacity
        let _ = RGAppearanceSettings.bubbleOutlineWidth
        let _ = RGAppearanceSettings.bubbleOutlineColor
        let _ = RGAppearanceSettings.bubbleStyle
        let _ = RGAppearanceSettings.bubbleGlassTransparency
        let _ = RGAppearanceSettings.bubbleHideTails
        let _ = RGAppearanceSettings.readCheckColor
        let _ = RGAppearanceSettings.unreadCheckColor
        let _ = RGAppearanceSettings.unreadCheckSameAsRead
        let _ = RGAppearanceSettings.checkColorsInChatList
        let _ = RGAppearanceSettings.stickerSize
        let _ = RGAppearanceSettings.stickerHideTime
        let _ = RGAppearanceSettings.wideChannelPosts
        let _ = RGAppearanceSettings.secondsInTime
        let _ = RGAppearanceSettings.hideReactions
        let _ = RGAppearanceSettings.hideEdited
        let _ = RGAppearanceSettings.hideTime
        let _ = RGAppearanceSettings.hideFormatting
        let _ = RGAppearanceSettings.hideChannelComments
        let _ = RGAppearanceSettings.hideViewCounts
        let _ = RGAppearanceSettings.colorSwatches
        let _ = RGAppearanceSettings.authorOnlineIndicator
        let _ = RGAppearanceSettings.exactLastSeen
        let _ = RGAppearanceSettings.tripleTapDelete
        let _ = RGAppearanceSettings.noSelectionBlur
        let _ = RGAppearanceSettings.hideBackButton
        let _ = RGAppearanceSettings.hideTitlePanel
        let _ = RGAppearanceSettings.hideAvatar
        let _ = RGAppearanceSettings.hidePinnedMessages
        let _ = RGAppearanceSettings.amoled
        let _ = RGAppearanceSettings.amoledKeyboard
        let _ = RGAppearanceSettings.hideSeparators
        let _ = RGAppearanceSettings.nameColorSaturation
        let _ = RGAppearanceSettings.glassKind
        let _ = RGAppearanceSettings.glassFollowSystem
        let _ = RGAppearanceSettings.glassTransparency
        let _ = RGAppearanceSettings.glassStyle
        let _ = RGAppearanceSettings.glassTintColor
        let _ = RGAppearanceSettings.glassTintIntensity
        let _ = RGAppearanceSettings.glassCornerRadius
        let _ = RGAppearanceSettings.glassBlur
        let _ = RGAppearanceSettings.glassInteractive
        let _ = RGAppearanceSettings.edgeStyle
        let _ = RGAppearanceSettings.edgeColor
        let _ = RGAppearanceSettings.edgeSize
        let _ = RGAppearanceSettings.edgeIntensity
        let _ = RGAppearanceSettings.edgeHideInChatList
        let _ = RGAppearanceSettings.chatBackground
        let _ = RGAppearanceSettings.chatBackgroundOpacity
        let _ = RGAppearanceSettings.chatBackgroundVersion
        let _ = RGAppearanceSettings.profileBackground
        let _ = RGAppearanceSettings.profileBackgroundOpacity
        let _ = RGAppearanceSettings.profileBackgroundVersion
        let _ = RGAppearanceSettings.snow
        let _ = RGAppearanceSettings.snowStyle
        let _ = RGAppearanceSettings.snowIntensity
        let _ = RGAppearanceSettings.snowHideInChats
        let _ = RGAppearanceSettings.profileShowId
        let _ = RGAppearanceSettings.profileShowDataCenter
        let _ = RGAppearanceSettings.profileShowDates
        let _ = RGAppearanceSettings.profileHideDescription
        let _ = RGAppearanceSettings.profileHideShareButton
        let _ = RGAppearanceSettings.profileHideStarRating
    }
}

/// The fonts offered in the menu: the system font, its designs and families preinstalled in iOS 15+
/// (owner decision 2026-10-22: nothing bundled). Fonts the user adds are not cases here: they are
/// "custom:<file>" values of `appearance.font.family` (owner 2026-10-27). The raw values are stored in
/// `appearance.font.family`; the old RayGram's values (bundled free fonts, «imported») are not
/// among them and read as `.system`.
public enum RGFontFamily: String, CaseIterable {
    /// Telegram's font (SF Pro): no substitution at all.
    case system
    // Designs of the system font.
    case rounded
    case serif
    case monospaced
    // Families preinstalled in iOS; the menu lists them in this order (with Cyrillic first).
    case helveticaNeue
    case arial
    case avenirNext
    case gillSans
    case trebuchet
    case verdana
    case georgia
    case timesNewRoman
    case palatino
    case baskerville
    case charter
    case cochin
    case hoeflerText
    case iowanOldStyle
    case rockwell
    case americanTypewriter
    case markerFelt
    case noteworthy
    case chalkboard
    case menlo
    case courierNew
    case futura
    case optima
    case didot
    case bodoni

    /// The stored value as a family; anything unknown (a removed font) is the system font.
    public static func resolved(_ rawValue: String) -> RGFontFamily {
        return RGFontFamily(rawValue: rawValue) ?? .system
    }
}

public enum RGTripleTapDelete: String {
    case off
    case local
    case everyone
}

public enum RGSnowStyle: String {
    case snow
    case lightning
}

/// How the bubbles of the bubble editor are filled (OWN1108).
public enum RGBubbleStyle: String {
    case solid
    /// Translucent over a blurred copy of the wallpaper, with a light rim.
    case glass
}

/// Which Liquid Glass draws the bars, buttons and fields (OWN1108). Only iOS 26+ has the system's.
public enum RGGlassKind: String {
    case system
    case telegram
}

/// The glass material while «Как в системе» is off (2026-11-09).
public enum RGGlassStyle: String {
    case regular
    /// Clearer, for glass over media (`UIGlassEffect.Style.clear`; Telegram's glass draws its clear kind).
    case clear
}

/// "RRGGBB" / "#RRGGBB" → 0xRRGGBB; nil for "" and anything malformed.
public func rgAppearanceParseColor(_ value: String) -> UInt32? {
    var text = value.trimmingCharacters(in: .whitespaces)
    if text.hasPrefix("#") {
        text.removeFirst()
    }
    if text.count != 6 {
        return nil
    }
    return UInt32(text, radix: 16)
}

/// 0xRRGGBB → "RRGGBB".
public func rgAppearanceColorString(_ rgb: UInt32) -> String {
    return String(format: "%06X", Int(rgb & 0xffffff))
}
