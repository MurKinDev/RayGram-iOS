import Foundation
import UIKit
import Display
import ItemListUI
import TelegramPresentationData
import RGCore
import RGSettingsMenu
import RGAppearanceSettings

/// The appearance rows of the RayGram menu (PLAN §2.4): tabs «Сообщения», «Тема и фон» and the
/// «Профиль» part of «Профиль и Настройки». Every setting has exactly one row; titles are computed
/// at display time; sliders write once, on release (the preview follows the finger).
enum RGAppearanceMenu {
    // «Свои пузыри» (OWN1108: its own screen, after the owner's reference; was a section of «Сообщения»).
    static let bubblesTab = RGMenuTabID("appearance.bubbles")
    static let bubblesCard = RGMenuSectionID("appearance.bubbles.card")
    static let bubblesShape = RGMenuSectionID("appearance.bubbles.shape")
    static let bubblesPaint = RGMenuSectionID("appearance.bubbles.paint")
    static let bubblesReset = RGMenuSectionID("appearance.bubbles.resetSection")
    // «Жидкое стекло» (OWN1108).
    static let glassTab = RGMenuTabID("appearance.liquidGlass")
    static let glassCard = RGMenuSectionID("appearance.liquidGlass.card")
    static let glassTransparency = RGMenuSectionID("appearance.liquidGlass.transparencySection")
    static let glassLook = RGMenuSectionID("appearance.liquidGlass.lookSection")
    static let glassColor = RGMenuSectionID("appearance.liquidGlass.colorSection")
    static let glassShape = RGMenuSectionID("appearance.liquidGlass.shapeSection")
    static let glassBlur = RGMenuSectionID("appearance.liquidGlass.blurSection")
    static let glassReset = RGMenuSectionID("appearance.liquidGlass.resetSection")
    // Sections of «Сообщения».
    static let messagesChecks = RGMenuSectionID("appearance.messages.checkmarks")
    static let messagesStickers = RGMenuSectionID("appearance.messages.stickers")
    static let messagesInterface = RGMenuSectionID("appearance.messages.interface")
    static let messagesTopBar = RGMenuSectionID("appearance.messages.topBar")
    // Sections of «Тема и фон».
    static let themeEdges = RGMenuSectionID("appearance.themeBackground.edges")
    static let themeBackground = RGMenuSectionID("appearance.themeBackground.chatBackground")
    static let themeSnow = RGMenuSectionID("appearance.themeBackground.snow")
    // Sections of «Профиль и Настройки» (the «Настройки» part belongs to the interface feature).
    static let profileInfo = RGMenuSectionID("appearance.profileSettings.profile")
    static let profileBackground = RGMenuSectionID("appearance.profileSettings.profileBackground")
    // The font tab.
    static let fontTab = RGMenuTabID("appearance.font")
    static let fontSystem = RGMenuSectionID("appearance.font.systemDesigns")
    static let fontFamilies = RGMenuSectionID("appearance.font.families")
    static let fontCustom = RGMenuSectionID("appearance.font.custom")

    static func register() {
        RGAppearanceMenu.registerMessages()
        RGAppearanceMenu.registerBubbles()
        RGAppearanceMenu.registerGlass()
        RGAppearanceMenu.registerFont()
        RGAppearanceMenu.registerTheme()
        RGAppearanceMenu.registerProfile()
    }

    // MARK: Formats

    static func percent(_ value: Double) -> String {
        return RGAppStrings.Appearance.Common.percent(value: "\(Int(value.rounded()))")
    }

    static func points(_ value: Double) -> String {
        return RGAppStrings.Appearance.Common.points(value: "\(Int(value.rounded()))")
    }

    static func colorLabel(_ setting: RGSetting<String>) -> String {
        if let rgb = rgAppearanceParseColor(setting.value) {
            return "#" + rgAppearanceColorString(rgb)
        }
        return RGAppStrings.Appearance.Common.automatic
    }

    // MARK: «Сообщения»

    private static func registerMessages() {
        let tab = RGMenuTabID.appearanceMessages

        RGMenuRegistry.register(RGMenuRow(
            id: "appearance.messages.preview",
            section: .preview(of: tab),
            order: 100,
            title: { "" },
            // Live: bubbles follow the sliders of the bubble editor while dragged (U6); the top bar
            // follows «Скрыть в шапке чата» (U7).
            kind: .preview(.miniChat(RGAppearancePreview.configuration(scope: "appearance.messages", overlays: false, content: { _ in
                var content = RGAppearancePreview.sampleContent()
                if content.messages.count > 1 {
                    // Shows the «edited» label, the time and the checkmarks the options change.
                    content.messages[1].isEdited = true
                }
                return content
            })))
        ))

        // Font: its own tab with samples.
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(
            id: RGAppearanceMenu.fontTab,
            parent: .tab(tab),
            title: { RGAppStrings.Appearance.Font.title },
            topView: RGMenuTopView(content: .emoji("🔤"), text: { RGAppStrings.Appearance.Font.info }),
            searchKeywords: { [RGAppStrings.Appearance.Font.keywords] }
        ), linkIn: .main(of: tab), order: 100, subtitle: { RGAppStrings.Appearance.Font.subtitle }, icon: .bundle("Chat/Context Menu/FormatText"), label: { _ in
            return RGFonts.selectedDisplayName
        })

        // Bubbles: their own screen «Свои пузыри» (`registerBubbles`, OWN1108), linked from this tab.

        // Checkmarks.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.messagesChecks, screen: .tab(tab), order: 400, header: { RGAppStrings.Appearance.Checkmarks.header }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.checkmarks.readColor", section: RGAppearanceMenu.messagesChecks, order: 100, title: { RGAppStrings.Appearance.Checkmarks.readColor }, kind: .action({ context in
            RGColorPicker.present(context: context, setting: RGAppearanceSettings.readCheckColor, fallback: UIColor(rgb: 0x19c700))
        }), searchKeywords: { [RGAppStrings.Appearance.Checkmarks.keywords] }, label: { _ in RGAppearanceMenu.colorLabel(RGAppearanceSettings.readCheckColor) }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.checkmarks.unreadSameAsRead", section: RGAppearanceMenu.messagesChecks, order: 200, title: { RGAppStrings.Appearance.Checkmarks.unreadSameAsRead }, kind: .toggle(.global(RGAppearanceSettings.unreadCheckSameAsRead)), isVisible: { _ in !RGAppearanceSettings.readCheckColor.value.isEmpty }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.checkmarks.unreadColor", section: RGAppearanceMenu.messagesChecks, order: 300, title: { RGAppStrings.Appearance.Checkmarks.unreadColor }, kind: .action({ context in
            RGColorPicker.present(context: context, setting: RGAppearanceSettings.unreadCheckColor, fallback: UIColor(rgb: 0xa3a3a3))
        }), isVisible: { _ in !RGAppearanceSettings.unreadCheckSameAsRead.value || RGAppearanceSettings.readCheckColor.value.isEmpty }, label: { _ in RGAppearanceMenu.colorLabel(RGAppearanceSettings.unreadCheckColor) }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.checkmarks.inChatList", section: RGAppearanceMenu.messagesChecks, order: 400, title: { RGAppStrings.Appearance.Checkmarks.inChatList }, kind: .toggle(.global(RGAppearanceSettings.checkColorsInChatList)), isVisible: { _ in !RGAppearanceSettings.readCheckColor.value.isEmpty }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.checkmarks.reset", section: RGAppearanceMenu.messagesChecks, order: 500, title: { RGAppStrings.Appearance.Checkmarks.reset }, kind: .action({ _ in
            RGAppearanceSettings.readCheckColor.reset()
            RGAppearanceSettings.unreadCheckColor.reset()
        }), isVisible: { _ in !RGAppearanceSettings.readCheckColor.value.isEmpty || !RGAppearanceSettings.unreadCheckColor.value.isEmpty }, isDestructive: true))

        // Stickers.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.messagesStickers, screen: .tab(tab), order: 500, header: { RGAppStrings.Appearance.Stickers.header }))
        // Live: the emoji and the sticker follow the size slider while it is dragged (2026-11-02).
        RGMenuRegistry.register(RGMenuRow(id: "appearance.stickers.preview", section: RGAppearanceMenu.messagesStickers, order: 50, title: { "" }, kind: .preview(.custom(height: RGStickerSizePreviewView.height, make: { _ in
            return RGStickerSizePreviewView(frame: .zero)
        }))))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.stickers.size", section: RGAppearanceMenu.messagesStickers, order: 100, title: { RGAppStrings.Appearance.Stickers.size }, kind: .slider(.global(RGAppearanceSettings.stickerSize), range: 50.0 ... 200.0, step: 5.0, format: RGAppearanceMenu.percent)))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.stickers.hideTime", section: RGAppearanceMenu.messagesStickers, order: 200, title: { RGAppStrings.Appearance.Stickers.hideTime }, kind: .toggle(.global(RGAppearanceSettings.stickerHideTime))))

        // Message interface.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.messagesInterface, screen: .tab(tab), order: 600, header: { RGAppStrings.Appearance.Messages.header }))
        // «Скрыть в сообщениях» (2026-10-27): four switches in one row that opens in place.
        let hiddenInMessages: [(String, () -> String, RGSetting<Bool>)] = [
            ("appearance.messages.hideEdited", { RGAppStrings.Appearance.Messages.hiddenEdited }, RGAppearanceSettings.hideEdited),
            ("appearance.messages.hideTime", { RGAppStrings.Appearance.Messages.hiddenTime }, RGAppearanceSettings.hideTime),
            ("appearance.messages.hideViewCounts", { RGAppStrings.Appearance.Messages.hiddenViewCounts }, RGAppearanceSettings.hideViewCounts),
            ("appearance.messages.hideChannelComments", { RGAppStrings.Appearance.Messages.hiddenChannelComments }, RGAppearanceSettings.hideChannelComments)
        ]
        RGMenuRegistry.register(RGMenuRow(id: "appearance.messages.hidden", section: RGAppearanceMenu.messagesInterface, order: 100, title: { RGAppStrings.Appearance.Messages.hidden }, kind: .expandableList(children: RGAppearanceMenu.hiddenChildren(hiddenInMessages, section: RGAppearanceMenu.messagesInterface), summary: RGAppearanceMenu.hiddenSummary)))
        let toggles: [(String, Int, () -> String, (() -> String)?, RGSetting<Bool>)] = [
            ("appearance.messages.secondsInTime", 300, { RGAppStrings.Appearance.Messages.secondsInTime }, { RGAppStrings.Appearance.Messages.secondsInTimeInfo }, RGAppearanceSettings.secondsInTime),
            ("appearance.messages.exactLastSeen", 400, { RGAppStrings.Appearance.Messages.exactLastSeen }, { RGAppStrings.Appearance.Messages.exactLastSeenInfo }, RGAppearanceSettings.exactLastSeen),
            ("appearance.messages.wideChannelPosts", 900, { RGAppStrings.Appearance.Messages.wideChannelPosts }, nil, RGAppearanceSettings.wideChannelPosts),
            ("appearance.messages.authorOnline", 1000, { RGAppStrings.Appearance.Messages.authorOnline }, { RGAppStrings.Appearance.Messages.authorOnlineInfo }, RGAppearanceSettings.authorOnlineIndicator),
            ("appearance.messages.colorSwatches", 1100, { RGAppStrings.Appearance.Messages.colorSwatches }, { RGAppStrings.Appearance.Messages.colorSwatchesInfo }, RGAppearanceSettings.colorSwatches),
            ("appearance.messages.noSelectionBlur", 1200, { RGAppStrings.Appearance.Messages.noSelectionBlur }, nil, RGAppearanceSettings.noSelectionBlur)
        ]
        for (id, order, title, subtitle, setting) in toggles {
            RGMenuRegistry.register(RGMenuRow(id: id, section: RGAppearanceMenu.messagesInterface, order: order, title: title, subtitle: subtitle, kind: .toggle(.global(setting))))
        }
        // Two choices instead of four switches (2026-10-27): where reactions and formatting are hidden.
        RGMenuRegistry.register(RGMenuRow(id: "appearance.messages.hideReactions", section: RGAppearanceMenu.messagesInterface, order: 500, title: { RGAppStrings.Appearance.Messages.hideReactions }, kind: .choice(.global(RGAppearanceSettings.hideReactions), options: [
            RGMenuChoiceOption(value: RGHiddenReactions.off.rawValue, title: { RGAppStrings.Appearance.Messages.hiddenNowhere }),
            RGMenuChoiceOption(value: RGHiddenReactions.chats.rawValue, title: { RGAppStrings.Appearance.Messages.hideReactionsChats }),
            RGMenuChoiceOption(value: RGHiddenReactions.channels.rawValue, title: { RGAppStrings.Appearance.Messages.hideReactionsChannels }),
            RGMenuChoiceOption(value: RGHiddenReactions.all.rawValue, title: { RGAppStrings.Appearance.Messages.hiddenEverywhere })
        ])))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.messages.hideFormatting", section: RGAppearanceMenu.messagesInterface, order: 800, title: { RGAppStrings.Appearance.Messages.hideFormatting }, subtitle: { RGAppStrings.Appearance.Messages.hideFormattingInfo }, kind: .choice(.global(RGAppearanceSettings.hideFormatting), options: [
            RGMenuChoiceOption(value: RGHiddenFormatting.off.rawValue, title: { RGAppStrings.Appearance.Messages.hiddenNowhere }),
            RGMenuChoiceOption(value: RGHiddenFormatting.incoming.rawValue, title: { RGAppStrings.Appearance.Messages.hideFormattingIncoming }),
            RGMenuChoiceOption(value: RGHiddenFormatting.outgoing.rawValue, title: { RGAppStrings.Appearance.Messages.hideFormattingOutgoing }),
            RGMenuChoiceOption(value: RGHiddenFormatting.all.rawValue, title: { RGAppStrings.Appearance.Messages.hiddenEverywhere })
        ])))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.messages.tripleTapDelete", section: RGAppearanceMenu.messagesInterface, order: 1300, title: { RGAppStrings.Appearance.Messages.tripleTapDelete }, kind: .choice(.global(RGAppearanceSettings.tripleTapDelete), options: [
            RGMenuChoiceOption(value: RGTripleTapDelete.off.rawValue, title: { RGAppStrings.Appearance.Messages.tripleTapOff }),
            RGMenuChoiceOption(value: RGTripleTapDelete.local.rawValue, title: { RGAppStrings.Appearance.Messages.tripleTapLocal }),
            RGMenuChoiceOption(value: RGTripleTapDelete.everyone.rawValue, title: { RGAppStrings.Appearance.Messages.tripleTapEveryone })
        ])))

        // «Скрыть в шапке чата» (2026-10-27): the chat's top bar, four switches in one row. The
        // section keeps only its footer: the row's title says what it is.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.messagesTopBar, screen: .tab(tab), order: 700, footer: { _ in RGAppStrings.Appearance.TopBar.footer }))
        let hiddenInTopBar: [(String, () -> String, RGSetting<Bool>)] = [
            ("appearance.chatTopBar.hideBackButton", { RGAppStrings.Appearance.TopBar.backButton }, RGAppearanceSettings.hideBackButton),
            ("appearance.chatTopBar.hideTitle", { RGAppStrings.Appearance.TopBar.title }, RGAppearanceSettings.hideTitlePanel),
            ("appearance.chatTopBar.hideAvatar", { RGAppStrings.Appearance.TopBar.avatar }, RGAppearanceSettings.hideAvatar),
            ("appearance.chatTopBar.hidePinned", { RGAppStrings.Appearance.TopBar.pinned }, RGAppearanceSettings.hidePinnedMessages)
        ]
        RGMenuRegistry.register(RGMenuRow(id: "appearance.chatTopBar.hidden", section: RGAppearanceMenu.messagesTopBar, order: 100, title: { RGAppStrings.Appearance.TopBar.hidden }, kind: .expandableList(children: RGAppearanceMenu.hiddenChildren(hiddenInTopBar, section: RGAppearanceMenu.messagesTopBar), summary: RGAppearanceMenu.hiddenSummary), searchKeywords: { [RGAppStrings.Appearance.TopBar.keywords] }))
    }

    /// The switches of a «Скрыть в …» row, in the given order.
    private static func hiddenChildren(_ items: [(String, () -> String, RGSetting<Bool>)], section: RGMenuSectionID) -> [RGMenuRow] {
        var result: [RGMenuRow] = []
        var order = 100
        for (id, title, setting) in items {
            result.append(RGMenuRow(id: id, section: section, order: order, title: title, kind: .toggle(.global(setting))))
            order += 100
        }
        return result
    }

    /// «скрыто: 2 из 4» on the right of a «Скрыть в …» row (nothing while none is hidden).
    static func hiddenSummary(_ count: RGMenuGroupCount) -> String {
        return RGAppStrings.Appearance.Messages.hiddenCount(selected: "\(count.selected)", total: "\(count.total)")
    }

    // MARK: «Свои пузыри» (OWN1108)

    /// «0,5 pt», «1 pt»: the outline's width moves in halves.
    static func halfPoints(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 1
        let rounded = (value * 2.0).rounded() / 2.0
        let text = formatter.string(from: NSNumber(value: rounded)) ?? "\(rounded)"
        return RGAppStrings.Appearance.Common.points(value: text)
    }

    private static func bubbleStyleTitle() -> String {
        switch RGBubbleStyle(rawValue: RGAppearanceSettings.bubbleStyle.value) ?? .solid {
        case .solid:
            return RGAppStrings.Appearance.Bubbles.styleSolid
        case .glass:
            return RGAppStrings.Appearance.Bubbles.styleGlass
        }
    }

    /// A slider drawn in its own capsule with an icon at each end (the owner's reference, OWN1108).
    private static func registerCapsuleSlider(id: String, section: RGMenuSectionID, order: Int, title: @escaping () -> String, setting: RGSetting<Double>, range: ClosedRange<Double>, step: Double, format: @escaping (Double) -> String, icons: (left: RGMenuIcon, right: RGMenuIcon), hidesTitle: Bool = false, isVisible: ((RGMenuContext) -> Bool)? = nil) {
        RGMenuRegistry.register(RGMenuRow(id: id, section: section, order: order, title: title, kind: .slider(.global(setting), range: range, step: step, format: format), isVisible: isVisible))
        RGMenuRowStyle.register(capsuleSlider: RGMenuRowStyle.CapsuleSlider(leftIcon: icons.left, rightIcon: icons.right, hidesTitle: hidesTitle), forRow: id)
    }

    /// One screen for the bubbles, after the owner's reference: a card with the switch, the kind of
    /// bubble and the bubbles themselves on the wallpaper between the rows; below it the sliders, each
    /// in its capsule. The bubbles follow every slider while it is dragged; a slider writes on release.
    private static func registerBubbles() {
        let tab = RGAppearanceMenu.bubblesTab
        let editorOn: (RGMenuContext) -> Bool = { _ in RGAppearanceSettings.bubbleEditor.value }

        RGMenuRegistry.register(tab: RGMenuTabDescriptor(
            id: tab,
            parent: .tab(.appearanceMessages),
            title: { RGAppStrings.Appearance.Bubbles.title },
            searchKeywords: { [RGAppStrings.Appearance.Bubbles.keywords] }
        ), linkIn: .main(of: .appearanceMessages), order: 200, subtitle: { RGAppStrings.Appearance.Bubbles.subtitle }, icon: .bundle("Chat/Context Menu/MessageBubble"), label: { _ in
            return RGAppearanceSettings.bubbleEditor.value ? RGAppearanceMenu.bubbleStyleTitle() : nil
        })

        // The card: the switch, the kind of bubble, the bubbles themselves, the tails.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.bubblesCard, screen: .tab(tab), order: 100, header: { RGAppStrings.Appearance.Bubbles.header }, footer: { _ in RGAppStrings.Appearance.Bubbles.footer }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.bubbles.editor", section: RGAppearanceMenu.bubblesCard, order: 100, title: { RGAppStrings.Appearance.Bubbles.editor }, subtitle: { RGAppStrings.Appearance.Bubbles.editorInfo }, kind: .toggle(.global(RGAppearanceSettings.bubbleEditor)), searchKeywords: { [RGAppStrings.Appearance.Bubbles.keywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.bubbles.style", section: RGAppearanceMenu.bubblesCard, order: 200, title: { RGAppStrings.Appearance.Bubbles.style }, kind: .choice(.global(RGAppearanceSettings.bubbleStyle), options: [
            RGMenuChoiceOption(value: RGBubbleStyle.solid.rawValue, title: { RGAppStrings.Appearance.Bubbles.styleSolid }),
            RGMenuChoiceOption(value: RGBubbleStyle.glass.rawValue, title: { RGAppStrings.Appearance.Bubbles.styleGlass })
        ]), isVisible: editorOn, searchKeywords: { [RGAppStrings.Appearance.Bubbles.styleKeywords] }))
        RGMenuRowStyle.registerOptionArrows(forRow: "appearance.bubbles.style")
        // Live: the bubbles follow every slider of this screen while it is dragged (drafts → snapshot).
        RGMenuRegistry.register(RGMenuRow(id: "appearance.bubbles.preview", section: RGAppearanceMenu.bubblesCard, order: 300, title: { "" }, kind: .preview(.miniChat(RGAppearancePreview.configuration(scope: "appearance.bubbles", overlays: false, height: 132.0, content: { _ in
            return RGAppearancePreview.bubblesContent()
        })))))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.bubbles.hideTails", section: RGAppearanceMenu.bubblesCard, order: 400, title: { RGAppStrings.Appearance.Bubbles.hideTails }, subtitle: { RGAppStrings.Appearance.Bubbles.hideTailsInfo }, kind: .toggle(.global(RGAppearanceSettings.bubbleHideTails))))

        // Shape.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.bubblesShape, screen: .tab(tab), order: 200, header: { RGAppStrings.Appearance.Bubbles.shapeHeader }, isVisible: editorOn))
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.bubbles.incomingRadius", section: RGAppearanceMenu.bubblesShape, order: 100, title: { RGAppStrings.Appearance.Bubbles.incomingRadius }, setting: RGAppearanceSettings.bubbleIncomingRadius, range: 0.0 ... 16.0, step: 1.0, format: RGAppearanceMenu.points, icons: (left: .system("square"), right: .system("circle")))
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.bubbles.outgoingRadius", section: RGAppearanceMenu.bubblesShape, order: 200, title: { RGAppStrings.Appearance.Bubbles.outgoingRadius }, setting: RGAppearanceSettings.bubbleOutgoingRadius, range: 0.0 ... 16.0, step: 1.0, format: RGAppearanceMenu.points, icons: (left: .system("square"), right: .system("circle")))
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.bubbles.padding", section: RGAppearanceMenu.bubblesShape, order: 300, title: { RGAppStrings.Appearance.Bubbles.padding }, setting: RGAppearanceSettings.bubblePadding, range: 0.0 ... 24.0, step: 1.0, format: RGAppearanceMenu.points, icons: (left: .system("arrow.down.right.and.arrow.up.left"), right: .system("arrow.up.left.and.arrow.down.right")))
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.bubbles.width", section: RGAppearanceMenu.bubblesShape, order: 400, title: { RGAppStrings.Appearance.Bubbles.width }, setting: RGAppearanceSettings.bubbleWidth, range: 40.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent, icons: (left: .system("square"), right: .system("rectangle")))

        // Fill and outline.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.bubblesPaint, screen: .tab(tab), order: 300, header: { RGAppStrings.Appearance.Bubbles.paintHeader }, footer: { _ in RGAppStrings.Appearance.Bubbles.paintFooter }, isVisible: editorOn))
        let isGlass: (RGMenuContext) -> Bool = { _ in RGBubbleStyle(rawValue: RGAppearanceSettings.bubbleStyle.value) == .glass }
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.bubbles.backgroundOpacity", section: RGAppearanceMenu.bubblesPaint, order: 100, title: { RGAppStrings.Appearance.Bubbles.backgroundOpacity }, setting: RGAppearanceSettings.bubbleBackgroundOpacity, range: 0.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent, icons: (left: .system("circle"), right: .system("circle.fill")), isVisible: { context in !isGlass(context) })
        // Glass bubbles: their own transparency instead of the fill's opacity (2026-11-09).
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.bubbles.glassTransparency", section: RGAppearanceMenu.bubblesPaint, order: 150, title: { RGAppStrings.Appearance.Bubbles.glassTransparency }, setting: RGAppearanceSettings.bubbleGlassTransparency, range: 0.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent, icons: (left: .system("square.fill.on.square.fill"), right: .system("square.on.square")), isVisible: isGlass)
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.bubbles.outlineOpacity", section: RGAppearanceMenu.bubblesPaint, order: 200, title: { RGAppStrings.Appearance.Bubbles.outlineOpacity }, setting: RGAppearanceSettings.bubbleOutlineOpacity, range: 0.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent, icons: (left: .system("eye.slash"), right: .system("eye")))
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.bubbles.outlineWidth", section: RGAppearanceMenu.bubblesPaint, order: 300, title: { RGAppStrings.Appearance.Bubbles.outlineWidth }, setting: RGAppearanceSettings.bubbleOutlineWidth, range: 0.5 ... 3.0, step: 0.5, format: RGAppearanceMenu.halfPoints, icons: (left: .system("minus"), right: .system("plus")))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.bubbles.outlineColor", section: RGAppearanceMenu.bubblesPaint, order: 400, title: { RGAppStrings.Appearance.Bubbles.outlineColor }, kind: .action({ context in
            RGColorPicker.present(context: context, setting: RGAppearanceSettings.bubbleOutlineColor, fallback: context.presentationData.theme.chat.message.outgoing.primaryTextColor)
        }), label: { _ in
            if let rgb = rgAppearanceParseColor(RGAppearanceSettings.bubbleOutlineColor.value) {
                return "#" + rgAppearanceColorString(rgb)
            }
            return RGAppStrings.Appearance.Bubbles.outlineColorText
        }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.bubbles.resetOutlineColor", section: RGAppearanceMenu.bubblesPaint, order: 450, title: { RGAppStrings.Appearance.Bubbles.resetOutlineColor }, kind: .action({ _ in
            RGAppearanceSettings.bubbleOutlineColor.reset()
        }), isVisible: { _ in !RGAppearanceSettings.bubbleOutlineColor.value.isEmpty }, isDestructive: true))

        // Reset (the switch stays as it is).
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.bubblesReset, screen: .tab(tab), order: 400, isVisible: editorOn))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.bubbles.reset", section: RGAppearanceMenu.bubblesReset, order: 100, title: { RGAppStrings.Appearance.Bubbles.reset }, kind: .action({ _ in
            RGAppearanceSettings.bubbleStyle.reset()
            RGAppearanceSettings.bubbleIncomingRadius.reset()
            RGAppearanceSettings.bubbleOutgoingRadius.reset()
            RGAppearanceSettings.bubblePadding.reset()
            RGAppearanceSettings.bubbleWidth.reset()
            RGAppearanceSettings.bubbleBackgroundOpacity.reset()
            RGAppearanceSettings.bubbleGlassTransparency.reset()
            RGAppearanceSettings.bubbleOutlineOpacity.reset()
            RGAppearanceSettings.bubbleOutlineWidth.reset()
            RGAppearanceSettings.bubbleOutlineColor.reset()
        }), isDestructive: true))
    }

    // MARK: «Жидкое стекло» (OWN1108)

    /// The glass of Telegram's bars, buttons, tab bar and message field: Telegram's or the system's
    /// (iOS 26+), as the system shows it or at a transparency of one's own; a preview in the card.
    private static func registerGlass() {
        let tab = RGAppearanceMenu.glassTab
        let followsSystem: (RGMenuContext) -> Bool = { _ in RGAppearanceSettings.glassFollowSystem.value }

        RGMenuRegistry.register(tab: RGMenuTabDescriptor(
            id: tab,
            parent: .category(.appearance),
            title: { RGAppStrings.Appearance.LiquidGlass.title },
            searchKeywords: { [RGAppStrings.Appearance.LiquidGlass.keywords] }
        ), linkIn: .appearanceTabs, order: 450, subtitle: { RGAppStrings.Appearance.LiquidGlass.subtitle }, icon: .system("drop"))

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.glassCard, screen: .tab(tab), order: 100, header: { RGAppStrings.Appearance.LiquidGlass.title }, footer: { context in
            var parts: [String] = []
            if RGGlassRuntime.systemGlassIsAvailable {
                parts.append(RGAppStrings.Appearance.LiquidGlass.kindInfo)
            }
            if followsSystem(context) {
                // With the slider shown, this text goes under it (as on the reference).
                parts.append(RGAppStrings.Appearance.LiquidGlass.footer)
            }
            return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
        }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.liquidGlass.kind", section: RGAppearanceMenu.glassCard, order: 100, title: { RGAppStrings.Appearance.LiquidGlass.kind }, icon: .system("drop"), kind: .choice(.global(RGAppearanceSettings.glassKind), options: [
            RGMenuChoiceOption(value: RGGlassKind.system.rawValue, title: { RGAppStrings.Appearance.LiquidGlass.kindSystem }),
            RGMenuChoiceOption(value: RGGlassKind.telegram.rawValue, title: { RGAppStrings.Appearance.LiquidGlass.kindTelegram })
        ]), isVisible: { _ in RGGlassRuntime.systemGlassIsAvailable }, searchKeywords: { [RGAppStrings.Appearance.LiquidGlass.keywords] }))
        RGMenuRowStyle.registerOptionArrows(forRow: "appearance.liquidGlass.kind")
        // Live: real glass views over the wallpaper; the transparency follows the slider while dragged.
        RGMenuRegistry.register(RGMenuRow(id: "appearance.liquidGlass.preview", section: RGAppearanceMenu.glassCard, order: 200, title: { "" }, kind: .preview(.custom(height: RGGlassPreviewView.height, make: { _ in
            return RGGlassPreviewView(frame: .zero)
        }))))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.liquidGlass.followSystem", section: RGAppearanceMenu.glassCard, order: 300, title: { RGAppStrings.Appearance.LiquidGlass.followSystem }, kind: .toggle(.global(RGAppearanceSettings.glassFollowSystem))))

        let customizes: (RGMenuContext) -> Bool = { context in
            return !followsSystem(context)
        }

        // «Вид»: the material and the press (2026-11-09).
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.glassLook, screen: .tab(tab), order: 150, header: { RGAppStrings.Appearance.LiquidGlass.lookHeader }, footer: { _ in RGAppStrings.Appearance.LiquidGlass.lookFooter }, isVisible: customizes))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.liquidGlass.style", section: RGAppearanceMenu.glassLook, order: 100, title: { RGAppStrings.Appearance.LiquidGlass.style }, kind: .choice(.global(RGAppearanceSettings.glassStyle), options: [
            RGMenuChoiceOption(value: RGGlassStyle.regular.rawValue, title: { RGAppStrings.Appearance.LiquidGlass.styleRegular }),
            RGMenuChoiceOption(value: RGGlassStyle.clear.rawValue, title: { RGAppStrings.Appearance.LiquidGlass.styleClear })
        ]), searchKeywords: { [RGAppStrings.Appearance.LiquidGlass.keywords] }))
        RGMenuRowStyle.registerOptionArrows(forRow: "appearance.liquidGlass.style")
        RGMenuRegistry.register(RGMenuRow(id: "appearance.liquidGlass.interactive", section: RGAppearanceMenu.glassLook, order: 200, title: { RGAppStrings.Appearance.LiquidGlass.interactive }, subtitle: { RGAppStrings.Appearance.LiquidGlass.interactiveInfo }, kind: .toggle(.global(RGAppearanceSettings.glassInteractive))))

        // The transparency: a capsule of its own, as on the reference.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.glassTransparency, screen: .tab(tab), order: 200, header: { RGAppStrings.Appearance.LiquidGlass.transparency }, footer: { _ in RGAppStrings.Appearance.LiquidGlass.transparencyFooter }, isVisible: customizes))
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.liquidGlass.transparency", section: RGAppearanceMenu.glassTransparency, order: 100, title: { RGAppStrings.Appearance.LiquidGlass.transparency }, setting: RGAppearanceSettings.glassTransparency, range: 0.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent, icons: (left: .system("square.fill.on.square.fill"), right: .system("square.on.square")), hidesTitle: true)

        // «Цвет»: a colour of one's own and how strongly it tints.
        let hasColor: (RGMenuContext) -> Bool = { _ in rgAppearanceParseColor(RGAppearanceSettings.glassTintColor.value) != nil }
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.glassColor, screen: .tab(tab), order: 300, header: { RGAppStrings.Appearance.LiquidGlass.colorHeader }, footer: { _ in RGAppStrings.Appearance.LiquidGlass.colorFooter }, isVisible: customizes))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.liquidGlass.tintColor", section: RGAppearanceMenu.glassColor, order: 100, title: { RGAppStrings.Appearance.LiquidGlass.color }, kind: .action({ context in
            RGColorPicker.present(context: context, setting: RGAppearanceSettings.glassTintColor, fallback: context.presentationData.theme.list.itemAccentColor)
        }), searchKeywords: { [RGAppStrings.Appearance.LiquidGlass.keywords] }, label: { _ in
            if let rgb = rgAppearanceParseColor(RGAppearanceSettings.glassTintColor.value) {
                return "#" + rgAppearanceColorString(rgb)
            }
            return RGAppStrings.Appearance.LiquidGlass.colorNone
        }))
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.liquidGlass.tintIntensity", section: RGAppearanceMenu.glassColor, order: 200, title: { RGAppStrings.Appearance.LiquidGlass.colorIntensity }, setting: RGAppearanceSettings.glassTintIntensity, range: 0.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent, icons: (left: .system("drop"), right: .system("drop.fill")), isVisible: hasColor)
        RGMenuRegistry.register(RGMenuRow(id: "appearance.liquidGlass.resetColor", section: RGAppearanceMenu.glassColor, order: 300, title: { RGAppStrings.Appearance.LiquidGlass.colorReset }, kind: .action({ _ in
            RGAppearanceSettings.glassTintColor.reset()
        }), isVisible: hasColor, isDestructive: true))

        // «Форма»: the rounding of every glass view.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.glassShape, screen: .tab(tab), order: 400, header: { RGAppStrings.Appearance.LiquidGlass.cornerRadius }, footer: { _ in RGAppStrings.Appearance.LiquidGlass.cornerRadiusFooter }, isVisible: customizes))
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.liquidGlass.cornerRadius", section: RGAppearanceMenu.glassShape, order: 100, title: { RGAppStrings.Appearance.LiquidGlass.cornerRadius }, setting: RGAppearanceSettings.glassCornerRadius, range: 0.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent, icons: (left: .system("square"), right: .system("capsule")), hidesTitle: true)

        // «Размытие»: only the system's glass has a blur radius to set.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.glassBlur, screen: .tab(tab), order: 500, header: { RGAppStrings.Appearance.LiquidGlass.blur }, footer: { _ in RGAppStrings.Appearance.LiquidGlass.blurFooter }, isVisible: { context in
            return customizes(context) && RGGlassRuntime.systemGlassIsAvailable && RGGlassKind(rawValue: RGAppearanceSettings.glassKind.value) != .telegram
        }))
        RGAppearanceMenu.registerCapsuleSlider(id: "appearance.liquidGlass.blur", section: RGAppearanceMenu.glassBlur, order: 100, title: { RGAppStrings.Appearance.LiquidGlass.blur }, setting: RGAppearanceSettings.glassBlur, range: 0.0 ... 20.0, step: 1.0, format: { value in
            if value < 0.5 {
                return RGAppStrings.Appearance.LiquidGlass.blurSystem
            }
            return RGAppearanceMenu.points(value)
        }, icons: (left: .system("circle.dotted"), right: .system("circle.fill")), hidesTitle: true)

        // Reset (the kind and «Как в системе» stay).
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.glassReset, screen: .tab(tab), order: 600, isVisible: customizes))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.liquidGlass.reset", section: RGAppearanceMenu.glassReset, order: 100, title: { RGAppStrings.Appearance.LiquidGlass.reset }, kind: .action({ _ in
            RGAppearanceSettings.glassTransparency.reset()
            RGAppearanceSettings.glassStyle.reset()
            RGAppearanceSettings.glassTintColor.reset()
            RGAppearanceSettings.glassTintIntensity.reset()
            RGAppearanceSettings.glassCornerRadius.reset()
            RGAppearanceSettings.glassBlur.reset()
            RGAppearanceSettings.glassInteractive.reset()
        }), isDestructive: true))
    }

    // MARK: Font tab

    /// The user's own fonts (owner 2026-10-27), then the system font and its designs, then the
    /// families preinstalled in iOS. Nothing bundled, no font licenses to list.
    private static func registerFont() {
        RGAppearanceMenu.registerCustomFonts()

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.fontSystem, screen: .tab(RGAppearanceMenu.fontTab), order: 300, header: { RGAppStrings.Appearance.Font.systemHeader }, footer: { _ in
            if RGFonts.needsRestart {
                return RGAppStrings.Core.requiresRestartFooter
            }
            return RGAppStrings.Appearance.Font.systemFooter
        }))
        var order = 100
        for family in [RGFontFamily.system] + RGFonts.designFamilies {
            RGAppearanceMenu.registerFontRow(family: family, section: RGAppearanceMenu.fontSystem, order: order)
            order += 100
        }

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.fontFamilies, screen: .tab(RGAppearanceMenu.fontTab), order: 400, header: { RGAppStrings.Appearance.Font.familiesHeader }, footer: { _ in RGAppStrings.Appearance.Font.familiesFooter }))
        order = 100
        for family in RGFonts.installedFamilies {
            RGAppearanceMenu.registerFontRow(family: family, section: RGAppearanceMenu.fontFamilies, order: order)
            order += 100
        }
    }

    private static func registerFontRow(family: RGFontFamily, section: RGMenuSectionID, order: Int) {
        // «SF Mono», «New York» find the rows of the system designs too.
        let properName = RGFonts.properName(family)
        RGMenuRegistry.register(RGMenuRow(id: "appearance.font.\(family.rawValue)", section: section, order: order, title: { RGFonts.displayName(family) }, kind: .custom({ context in
            return RGAppearanceMenu.fontItem(family: family, context: context)
        }), isVisible: { _ in RGFonts.isAvailable(family) }, searchKeywords: { properName.map { [$0] } ?? [] }))
    }

    /// «Свои шрифты»: a row per added font (fixed slots: the registry is static, the list is a
    /// setting), «Добавить шрифт…» and «Удалить шрифт…».
    private static func registerCustomFonts() {
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.fontCustom, screen: .tab(RGAppearanceMenu.fontTab), order: 200, header: { RGAppStrings.Appearance.Font.customHeader }, footer: { _ in
            if RGFonts.needsRestart && RGFonts.selectedCustomFont != nil {
                return RGAppStrings.Core.requiresRestartFooter
            }
            return RGAppStrings.Appearance.Font.customFooter
        }))
        for index in 0 ..< RGCustomFonts.maximumCount {
            let font: () -> RGCustomFont? = {
                let fonts = RGCustomFonts.fonts
                return index < fonts.count ? fonts[index] : nil
            }
            RGMenuRegistry.register(RGMenuRow(id: "appearance.font.custom.\(index)", section: RGAppearanceMenu.fontCustom, order: 100 + index * 10, title: { font()?.familyName ?? "" }, kind: .custom({ context in
                guard let customFont = font() else {
                    return RGAppearanceMenu.fontItem(family: .system, context: context)
                }
                return RGAppearanceMenu.customFontItem(customFont, context: context)
            }), isVisible: { _ in font() != nil }))
        }
        RGMenuRegistry.register(RGMenuRow(id: "appearance.font.add", section: RGAppearanceMenu.fontCustom, order: 500, title: { RGAppStrings.Appearance.Font.add }, kind: .action({ context in
            RGPickers.pickFont(context: context)
        }), searchKeywords: { [RGAppStrings.Appearance.Font.keywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.font.remove", section: RGAppearanceMenu.fontCustom, order: 600, title: { RGAppStrings.Appearance.Font.remove }, kind: .action({ context in
            RGAppearanceMenu.presentRemoveFont(context: context)
        }), isVisible: { _ in !RGCustomFonts.fonts.isEmpty }, isDestructive: true))
    }

    private static func customFontItem(_ customFont: RGCustomFont, context: RGMenuContext) -> ListViewItem {
        let presentationData = context.itemListPresentationData
        let sample = RGFonts.sampleImage(customFont: customFont, color: presentationData.theme.list.itemPrimaryTextColor)
        let detail: String? = RGFonts.hasCyrillic(customFont) ? nil : RGAppStrings.Appearance.Font.noCyrillic
        return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, icon: sample, iconSize: sample?.size, title: customFont.familyName, subtitle: detail, style: .right, checked: RGFonts.selectedCustomFont == customFont, zeroSeparatorInsets: false, sectionId: context.sectionId, action: {
            RGMenuBinding.global(RGAppearanceSettings.fontFamily).set(RGCustomFonts.settingValue(customFont), in: context)
        })
    }

    private static func presentRemoveFont(context: RGMenuContext) {
        let sheet = UIAlertController(title: RGAppStrings.Appearance.Font.removeTitle, message: nil, preferredStyle: .actionSheet)
        for customFont in RGCustomFonts.fonts {
            sheet.addAction(UIAlertAction(title: customFont.familyName, style: .destructive, handler: { _ in
                RGCustomFonts.remove(customFont)
            }))
        }
        sheet.addAction(UIAlertAction(title: context.presentationData.strings.Common_Cancel, style: .cancel, handler: nil))
        context.presentNative(sheet)
    }

    private static func fontItem(family: RGFontFamily, context: RGMenuContext) -> ListViewItem {
        let presentationData = context.itemListPresentationData
        let isSelected = RGFonts.selectedCustomFont == nil && RGFonts.selectedFamily == family
        let sample = RGFonts.sampleImage(family: family, color: presentationData.theme.list.itemPrimaryTextColor)
        return ItemListCheckboxItem(presentationData: presentationData, systemStyle: .glass, icon: sample, iconSize: sample?.size, title: RGFonts.displayName(family), subtitle: RGFonts.detail(family), style: .right, checked: isSelected, zeroSeparatorInsets: false, sectionId: context.sectionId, action: {
            RGMenuBinding.global(RGAppearanceSettings.fontFamily).set(family.rawValue, in: context)
        })
    }

    // MARK: «Тема и фон»

    private static func registerTheme() {
        let tab = RGMenuTabID.appearanceThemeBackground

        RGMenuRegistry.register(RGMenuRow(
            id: "appearance.theme.preview",
            section: .preview(of: tab),
            order: 100,
            title: { "" },
            // Live: the theme follows its sliders while dragged; the animated background, the snow
            // and the edge bands are shown as in a chat (U6, U7).
            kind: .preview(.miniChat(RGAppearancePreview.configuration(scope: "appearance.theme", overlays: true, content: { _ in
                return RGAppearancePreview.sampleContent()
            })))
        ))

        let main = RGMenuSectionID.main(of: tab)
        RGMenuRegistry.register(RGMenuRow(id: "appearance.theme.amoled", section: main, order: 100, title: { RGAppStrings.Appearance.Theme.amoled }, subtitle: { RGAppStrings.Appearance.Theme.amoledInfo }, kind: .toggle(.global(RGAppearanceSettings.amoled)), searchKeywords: { [RGAppStrings.Appearance.Theme.amoledKeywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.theme.amoledKeyboard", section: main, order: 200, title: { RGAppStrings.Appearance.Theme.amoledKeyboard }, subtitle: { RGAppStrings.Appearance.Theme.amoledKeyboardInfo }, kind: .toggle(.global(RGAppearanceSettings.amoledKeyboard))))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.theme.hideSeparators", section: main, order: 300, title: { RGAppStrings.Appearance.Theme.hideSeparators }, kind: .toggle(.global(RGAppearanceSettings.hideSeparators))))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.theme.nameSaturation", section: main, order: 400, title: { RGAppStrings.Appearance.Theme.nameSaturation }, subtitle: { RGAppStrings.Appearance.Theme.nameSaturationInfo }, kind: .slider(.global(RGAppearanceSettings.nameColorSaturation), range: 0.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent)))

        // «Затемнение краёв» (one group since 2026-10-27): the kind of band, then only what it uses.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.themeEdges, screen: .tab(tab), order: 400, header: { RGAppStrings.Appearance.Edges.header }, footer: { _ in RGAppStrings.Appearance.Edges.footer }))
        let edgeStyle: () -> RGEdgeStyle = { RGEdgeStyle(rawValue: RGAppearanceSettings.edgeStyle.value) ?? .off }
        let edgesOn: (RGMenuContext) -> Bool = { _ in edgeStyle() != .off }
        RGMenuRegistry.register(RGMenuRow(id: "appearance.edges.style", section: RGAppearanceMenu.themeEdges, order: 100, title: { RGAppStrings.Appearance.Edges.header }, kind: .discreteChoice(.global(RGAppearanceSettings.edgeStyle), options: [
            RGMenuChoiceOption(value: RGEdgeStyle.off.rawValue, title: { RGAppStrings.Appearance.Edges.styleOff }),
            RGMenuChoiceOption(value: RGEdgeStyle.blur.rawValue, title: { RGAppStrings.Appearance.Edges.styleBlur }),
            RGMenuChoiceOption(value: RGEdgeStyle.gradient.rawValue, title: { RGAppStrings.Appearance.Edges.styleGradient })
        ]), searchKeywords: { [RGAppStrings.Appearance.Edges.keywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.edges.intensity", section: RGAppearanceMenu.themeEdges, order: 200, title: { RGAppStrings.Appearance.Edges.intensity }, kind: .slider(.global(RGAppearanceSettings.edgeIntensity), range: 0.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent), isVisible: edgesOn))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.edges.size", section: RGAppearanceMenu.themeEdges, order: 300, title: { RGAppStrings.Appearance.Edges.size }, kind: .slider(.global(RGAppearanceSettings.edgeSize), range: RGEdgeStyle.sizeRange, step: 4.0, format: RGAppearanceMenu.points), isVisible: edgesOn))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.edges.color", section: RGAppearanceMenu.themeEdges, order: 400, title: { RGAppStrings.Appearance.Edges.color }, kind: .action({ context in
            // The picker starts where the old rows did: the bar's color for the blur, the accent for the gradient.
            let fallback = edgeStyle() == .gradient ? context.presentationData.theme.list.itemAccentColor : context.presentationData.theme.rootController.navigationBar.opaqueBackgroundColor
            RGColorPicker.present(context: context, setting: RGAppearanceSettings.edgeColor, fallback: fallback)
        }), isVisible: edgesOn, label: { _ in RGAppearanceMenu.colorLabel(RGAppearanceSettings.edgeColor) }))
        // Back to «Automatic» (the bar's color, following the theme) once a color was chosen.
        RGMenuRegistry.register(RGMenuRow(id: "appearance.edges.resetColor", section: RGAppearanceMenu.themeEdges, order: 450, title: { RGAppStrings.Appearance.Edges.resetColor }, kind: .action({ _ in
            RGAppearanceSettings.edgeColor.reset()
        }), isVisible: { context in edgesOn(context) && !RGAppearanceSettings.edgeColor.value.isEmpty }, isDestructive: true))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.edges.hideInChatList", section: RGAppearanceMenu.themeEdges, order: 500, title: { RGAppStrings.Appearance.Edges.hideInChatList }, kind: .toggle(.global(RGAppearanceSettings.edgeHideInChatList)), isVisible: { _ in edgeStyle() == .gradient }))

        // Animated chat background.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.themeBackground, screen: .tab(tab), order: 500, header: { RGAppStrings.Appearance.Background.chatHeader }, footer: { _ in RGAppStrings.Appearance.Background.footer }))
        RGAppearanceMenu.registerBackgroundRows(kind: .chat, section: RGAppearanceMenu.themeBackground, idPrefix: "appearance.chatBackground")

        // Snowfall.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.themeSnow, screen: .tab(tab), order: 600, header: { RGAppStrings.Appearance.Snow.header }, footer: { _ in
            // Says so when the system is what stops the snow right now (the switch alone looked broken).
            if RGAppearanceSettings.snow.value && RGSystemState.current {
                return RGAppStrings.Appearance.Snow.footer + "\n\n" + RGAppStrings.Appearance.Snow.pausedNow
            }
            return RGAppStrings.Appearance.Snow.footer
        }))
        let snowOn: (RGMenuContext) -> Bool = { _ in RGAppearanceSettings.snow.value }
        RGMenuRegistry.register(RGMenuRow(id: "appearance.snow.enabled", section: RGAppearanceMenu.themeSnow, order: 100, title: { RGAppStrings.Appearance.Snow.enabled }, kind: .toggle(.global(RGAppearanceSettings.snow)), searchKeywords: { [RGAppStrings.Appearance.Snow.keywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.snow.style", section: RGAppearanceMenu.themeSnow, order: 200, title: { RGAppStrings.Appearance.Snow.style }, kind: .choice(.global(RGAppearanceSettings.snowStyle), options: [
            RGMenuChoiceOption(value: RGSnowStyle.snow.rawValue, title: { RGAppStrings.Appearance.Snow.styleSnow }),
            RGMenuChoiceOption(value: RGSnowStyle.lightning.rawValue, title: { RGAppStrings.Appearance.Snow.styleLightning })
        ]), isVisible: snowOn))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.snow.intensity", section: RGAppearanceMenu.themeSnow, order: 300, title: { RGAppStrings.Appearance.Snow.intensity }, kind: .slider(.global(RGAppearanceSettings.snowIntensity), range: 10.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent), isVisible: snowOn))
        RGMenuRegistry.register(RGMenuRow(id: "appearance.snow.hideInChats", section: RGAppearanceMenu.themeSnow, order: 400, title: { RGAppStrings.Appearance.Snow.hideInChats }, kind: .toggle(.global(RGAppearanceSettings.snowHideInChats)), isVisible: snowOn))
    }

    /// Rows of an animated background: on/off (once a file exists), pick, opacity, delete.
    private static func registerBackgroundRows(kind: RGAnimatedBackgroundKind, section: RGMenuSectionID, idPrefix: String) {
        let hasFile: (RGMenuContext) -> Bool = { _ in kind.versionSetting.value != 0 }
        RGMenuRegistry.register(RGMenuRow(id: "\(idPrefix).enabled", section: section, order: 100, title: { RGAppStrings.Appearance.Background.enabled }, kind: .toggle(.global(kind.enabledSetting)), isVisible: hasFile))
        RGMenuRegistry.register(RGMenuRow(id: "\(idPrefix).pick", section: section, order: 200, title: { RGAppStrings.Appearance.Background.pick }, subtitle: { RGAppStrings.Appearance.Background.pickInfo }, kind: .action({ context in
            RGPickers.pickBackground(context: context, kind: kind)
        }), searchKeywords: { [RGAppStrings.Appearance.Background.keywords] }, label: { _ in
            return kind.versionSetting.value != 0 ? RGAppStrings.Appearance.Background.isSet : RGAppStrings.Appearance.Background.notSet
        }))
        RGMenuRegistry.register(RGMenuRow(id: "\(idPrefix).opacity", section: section, order: 300, title: { RGAppStrings.Appearance.Background.opacity }, kind: .slider(.global(kind.opacitySetting), range: 5.0 ... 100.0, step: 5.0, format: RGAppearanceMenu.percent), isVisible: hasFile))
        RGMenuRegistry.register(RGMenuRow(id: "\(idPrefix).remove", section: section, order: 400, title: { RGAppStrings.Appearance.Background.remove }, kind: .action({ _ in
            RGAnimatedBackgrounds.remove(kind)
        }), isVisible: hasFile, isDestructive: true))
    }

    // MARK: «Профиль»

    private static func registerProfile() {
        let tab = RGMenuTabID.appearanceProfileSettings
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.profileInfo, screen: .tab(tab), order: 300, header: { RGAppStrings.Appearance.Profile.header }, footer: { _ in RGAppStrings.Appearance.Profile.footer }))
        let rows: [(String, () -> String, (() -> String)?, RGSetting<Bool>)] = [
            ("appearance.profile.showId", { RGAppStrings.Appearance.Profile.showId }, nil, RGAppearanceSettings.profileShowId),
            ("appearance.profile.showDataCenter", { RGAppStrings.Appearance.Profile.showDataCenter }, { RGAppStrings.Appearance.Profile.showDataCenterInfo }, RGAppearanceSettings.profileShowDataCenter),
            ("appearance.profile.showDates", { RGAppStrings.Appearance.Profile.showDates }, { RGAppStrings.Appearance.Profile.showDatesInfo }, RGAppearanceSettings.profileShowDates),
            ("appearance.profile.hideDescription", { RGAppStrings.Appearance.Profile.hideDescription }, nil, RGAppearanceSettings.profileHideDescription),
            ("appearance.profile.hideShareButton", { RGAppStrings.Appearance.Profile.hideShareButton }, nil, RGAppearanceSettings.profileHideShareButton),
            ("appearance.profile.hideStarRating", { RGAppStrings.Appearance.Profile.hideStarRating }, nil, RGAppearanceSettings.profileHideStarRating)
        ]
        var order = 100
        for (id, title, subtitle, setting) in rows {
            RGMenuRegistry.register(RGMenuRow(id: id, section: RGAppearanceMenu.profileInfo, order: order, title: title, subtitle: subtitle, kind: .toggle(.global(setting))))
            order += 100
        }

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGAppearanceMenu.profileBackground, screen: .tab(tab), order: 400, header: { RGAppStrings.Appearance.Background.profileHeader }, footer: { _ in RGAppStrings.Appearance.Background.profileFooter }))
        RGAppearanceMenu.registerBackgroundRows(kind: .profile, section: RGAppearanceMenu.profileBackground, idPrefix: "appearance.profileBackground")
    }
}
