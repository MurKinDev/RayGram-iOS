import Foundation
import UIKit
import Display
import TelegramPresentationData
import AccountContext
import SettingsUI
import RGCore
import RGSettingsMenu
import RGFeaturesShared

/// The zone's part of the menu: «Оформление › Список чатов / Панели / Иконки» and the Settings
/// half of «Профиль и Настройки». Every setting has one row; every row applies at once except the
/// app icon (iOS asks itself) — nothing here restarts the app.
enum InterfaceMenu {
    private static let chatListStories = RGMenuSectionID("appearance.chatList.stories")
    private static let chatListPreviews = RGMenuSectionID("appearance.chatList.previews")
    private static let chatListAvatars = RGMenuSectionID("appearance.chatList.avatars")
    private static let chatListFolders = RGMenuSectionID("appearance.chatList.folders")
    private static let panelsTabBarPreview = RGMenuSectionID("appearance.panels.tabBarPreview")
    private static let panelsTabBar = RGMenuSectionID("appearance.panels.tabBar")
    private static let panelsInput = RGMenuSectionID("appearance.panels.input")
    private static let panelsInputPreview = RGMenuSectionID("appearance.panels.inputPreview")
    private static let panelsTyping = RGMenuSectionID("appearance.panels.typing")
    private static let panelsButtons = RGMenuSectionID("appearance.panels.buttons")
    private static let panelsReactions = RGMenuSectionID("appearance.panels.reactions")
    private static let iconsBadge = RGMenuSectionID("appearance.icons.badge")
    private static let settingsTab = RGMenuSectionID("appearance.profileSettings.settingsTab")

    static func register() {
        InterfaceMenu.registerChatList()
        InterfaceMenu.registerPanels()
        InterfaceMenu.registerIcons()
        InterfaceMenu.registerSettingsTab()
    }

    private static func percent(_ value: Double) -> String {
        return RGAppStrings.Interface.Menu.percent(value: "\(Int(value.rounded()))")
    }

    private static func points(_ value: Double) -> String {
        return RGAppStrings.Interface.Menu.points(value: "\(Int(value.rounded()))")
    }

    private static func options(_ values: [String], title: @escaping (String) -> String) -> [RGMenuChoiceOption] {
        return values.map { value in
            return RGMenuChoiceOption(value: value, title: { title(value) })
        }
    }

    // MARK: Список чатов

    private static func registerChatList() {
        let tab = RGMenuTabID.appearanceChatList
        let main = RGMenuSectionID.main(of: tab)

        RGMenuRegistry.register(RGMenuRow(
            id: "interface.chatList.preview",
            section: .preview(of: tab),
            order: 100,
            title: { "" },
            kind: .preview(.miniChatList(RGMiniChatListConfiguration(scope: "interface.chatList", height: 228.0, rows: { _ in
                return RGPreviewChatListRow.samples()
            })))
        ))
        // Hidden previews show in the mini list the way they do in the real one.
        RGPreviewModifiers.registerChatListModifier(id: "interface.hidePreview", order: 100, { rows, context in
            guard context.previewScope == "interface.chatList", InterfaceSettings.hidePreview.value, InterfaceSettings.hidePreviewScope.value == "all" else {
                return
            }
            for index in rows.indices {
                rows[index].text = ""
                rows[index].authorName = nil
            }
        })

        let toggles: [(String, Int, () -> String, (() -> String)?, RGSetting<Bool>, () -> [String])] = [
            ("interface.chatList.compact", 200, { RGAppStrings.Interface.Menu.compactList }, { RGAppStrings.Interface.Menu.compactListInfo }, InterfaceSettings.compactList, { [] }),
            ("interface.chatList.senderAvatars", 600, { RGAppStrings.Interface.Menu.senderAvatars }, { RGAppStrings.Interface.Menu.senderAvatarsInfo }, InterfaceSettings.senderAvatars, { [] }),
            ("interface.chatList.hideEmojiStatus", 700, { RGAppStrings.Interface.Menu.hideEmojiStatus }, nil, InterfaceSettings.hideEmojiStatus, { [] }),
            ("interface.chatList.hideSearchField", 800, { RGAppStrings.Interface.Menu.hideSearchField }, { RGAppStrings.Interface.Menu.hideSearchFieldInfo }, InterfaceSettings.hideSearchField, { [] }),
            ("interface.chatList.searchById", 900, { RGAppStrings.Interface.Menu.searchById }, { RGAppStrings.Interface.Menu.searchByIdInfo }, InterfaceSettings.searchById, { [] }),
            ("interface.chatList.hideConnectionText", 1000, { RGAppStrings.Interface.Menu.hideConnectionText }, { RGAppStrings.Interface.Menu.hideConnectionTextInfo }, InterfaceSettings.hideConnectionText, { [] }),
            ("interface.chatList.hideProxySponsor", 1200, { RGAppStrings.Interface.Menu.hideProxySponsor }, { RGAppStrings.Interface.Menu.hideProxySponsorInfo }, InterfaceSettings.hideProxySponsor, { [] })
        ]
        for (id, order, title, subtitle, setting, keywords) in toggles {
            RGMenuRegistry.register(RGMenuRow(id: id, section: main, order: order, title: title, subtitle: subtitle, kind: .toggle(.global(setting)), searchKeywords: keywords))
        }
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.previewLines", section: main, order: 300, title: { RGAppStrings.Interface.Menu.previewLines }, kind: .discreteChoice(.global(InterfaceSettings.previewLines), options: InterfaceMenu.options(["1", "2", "3"], title: { RGAppStrings.Interface.Menu.number(value: $0) }))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.rowScale", section: main, order: 400, title: { RGAppStrings.Interface.Menu.rowScale }, kind: .choice(.global(InterfaceSettings.rowScale), options: InterfaceMenu.options(RGChatListFeature.rowScaleOptions, title: { InterfaceMenu.percent(Double($0) ?? 100.0) }))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.avatarScale", section: main, order: 500, title: { RGAppStrings.Interface.Menu.avatarScale }, kind: .choice(.global(InterfaceSettings.avatarScale), options: InterfaceMenu.options(RGChatListFeature.avatarScaleOptions, title: { InterfaceMenu.percent(Double($0) ?? 100.0) }))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.swipeActions", section: main, order: 1100, title: { RGAppStrings.Interface.Menu.swipeActions }, kind: .choice(.global(InterfaceSettings.swipeActions), options: [
            RGMenuChoiceOption(value: "all", title: { RGAppStrings.Interface.Menu.swipeAll }),
            RGMenuChoiceOption(value: "noDelete", title: { RGAppStrings.Interface.Menu.swipeNoDelete }),
            RGMenuChoiceOption(value: "none", title: { RGAppStrings.Interface.Menu.swipeNone })
        ])))

        // Stories
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.chatListStories, screen: .tab(tab), order: 300, header: { RGAppStrings.Interface.Menu.storiesHeader }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.hideStories", section: InterfaceMenu.chatListStories, order: 100, title: { RGAppStrings.Interface.Menu.hideStories }, kind: .toggle(.global(InterfaceSettings.hideStories))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.hideStoryRings", section: InterfaceMenu.chatListStories, order: 200, title: { RGAppStrings.Interface.Menu.hideStoryRings }, kind: .toggle(.global(InterfaceSettings.hideStoryRings))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.disableStoryCameraSwipe", section: InterfaceMenu.chatListStories, order: 300, title: { RGAppStrings.Interface.Menu.disableStoryCameraSwipe }, subtitle: { RGAppStrings.Interface.Menu.disableStoryCameraSwipeInfo }, kind: .toggle(.global(InterfaceSettings.disableStoryCameraSwipe))))
        let ringColors: [(String, () -> String)] = [
            ("", { RGAppStrings.Interface.Menu.colorTheme }),
            ("3390EC", { RGAppStrings.Interface.Menu.colorBlue }),
            ("34C759", { RGAppStrings.Interface.Menu.colorGreen }),
            ("FF9500", { RGAppStrings.Interface.Menu.colorOrange }),
            ("FF2D55", { RGAppStrings.Interface.Menu.colorPink }),
            ("AF52DE", { RGAppStrings.Interface.Menu.colorPurple }),
            ("FFFFFF", { RGAppStrings.Interface.Menu.colorWhite }),
            ("8E8E93", { RGAppStrings.Interface.Menu.colorGray })
        ]
        RGMenuRegistry.register(RGMenuRow(id: "interface.avatars.storyRingColor", section: InterfaceMenu.chatListStories, order: 400, title: { RGAppStrings.Interface.Menu.storyRingColor }, kind: .choice(.global(InterfaceSettings.storyRingColor), options: ringColors.map { RGMenuChoiceOption(value: $0.0, title: $0.1) }), isVisible: { _ in !InterfaceSettings.hideStoryRings.value }))

        // Message previews
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.chatListPreviews, screen: .tab(tab), order: 400, header: { RGAppStrings.Interface.Menu.previewsHeader }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.hidePreview", section: InterfaceMenu.chatListPreviews, order: 100, title: { RGAppStrings.Interface.Menu.hidePreview }, subtitle: { RGAppStrings.Interface.Menu.hidePreviewInfo }, kind: .toggle(.global(InterfaceSettings.hidePreview))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.hidePreviewScope", section: InterfaceMenu.chatListPreviews, order: 200, title: { RGAppStrings.Interface.Menu.hidePreviewScope }, kind: .choice(.global(InterfaceSettings.hidePreviewScope), options: [
            RGMenuChoiceOption(value: "all", title: { RGAppStrings.Interface.Menu.scopeAll }),
            RGMenuChoiceOption(value: "selected", title: { RGAppStrings.Interface.Menu.scopeSelected })
        ]), isVisible: { _ in InterfaceSettings.hidePreview.value }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.chatList.hidePreviewPeers", section: InterfaceMenu.chatListPreviews, order: 300, title: { RGAppStrings.Interface.ChatList.hiddenPreviewChats }, kind: .action({ menu in
            menu.push(RGHiddenPreviewScreens.makeScreen(context: menu.context))
        }), isVisible: { _ in InterfaceSettings.hidePreview.value && InterfaceSettings.hidePreviewScope.value == "selected" }, label: { menu in
            let count = InterfaceSettings.hidePreviewPeers.value(for: menu.accountID).count
            return count == 0 ? nil : "\(count)"
        }))

        // Avatars
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.chatListAvatars, screen: .tab(tab), order: 500, header: { RGAppStrings.Interface.Menu.avatarsHeader }, footer: { _ in RGAppStrings.Interface.Menu.avatarsFooter }))
        // One row since 2026-10-27: the circle is the first stop, the square the last.
        RGMenuRegistry.register(RGMenuRow(id: "interface.avatars.corners", section: InterfaceMenu.chatListAvatars, order: 100, title: { RGAppStrings.Interface.Menu.squareness }, kind: .discreteChoice(.global(InterfaceSettings.avatarCorners), options: [
            RGMenuChoiceOption(value: RGAvatarCorners.round, title: { RGAppStrings.Interface.Menu.squarenessNone }),
            RGMenuChoiceOption(value: "25", title: { RGAppStrings.Interface.Menu.squarenessSlight }),
            RGMenuChoiceOption(value: "50", title: { RGAppStrings.Interface.Menu.squarenessMedium }),
            RGMenuChoiceOption(value: "75", title: { RGAppStrings.Interface.Menu.squarenessStrong }),
            RGMenuChoiceOption(value: "100", title: { RGAppStrings.Interface.Menu.squarenessFull })
        ]), searchKeywords: { [RGAppStrings.Interface.Menu.squarenessKeywords] }))
        // Forums are drawn as circles with any corner setting, so the switch is always shown.
        RGMenuRegistry.register(RGMenuRow(id: "interface.avatars.roundInForums", section: InterfaceMenu.chatListAvatars, order: 200, title: { RGAppStrings.Interface.Menu.roundInForums }, kind: .toggle(.global(InterfaceSettings.roundAvatarsInForums))))

        // Folders
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.chatListFolders, screen: .tab(tab), order: 600, header: { RGAppStrings.Interface.Menu.foldersHeader }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.folders.hideAllChats", section: InterfaceMenu.chatListFolders, order: 100, title: { RGAppStrings.Interface.Menu.hideAllChats }, subtitle: { RGAppStrings.Interface.Menu.hideAllChatsInfo }, kind: .toggle(.global(InterfaceSettings.hideAllChats))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.folders.allChatsTitle", section: InterfaceMenu.chatListFolders, order: 200, title: { RGAppStrings.Interface.Menu.allChatsTitle }, kind: .choice(.global(InterfaceSettings.allChatsTitle), options: [
            RGMenuChoiceOption(value: "default", title: { RGAppStrings.Interface.Menu.allChatsTitleDefault }),
            RGMenuChoiceOption(value: "long", title: { RGAppStrings.Interface.Menu.allChatsTitleLong })
        ]), isVisible: { _ in !InterfaceSettings.hideAllChats.value }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.folders.compactTabs", section: InterfaceMenu.chatListFolders, order: 300, title: { RGAppStrings.Interface.Menu.compactFolderTabs }, kind: .toggle(.global(InterfaceSettings.compactFolderTabs))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.folders.atBottom", section: InterfaceMenu.chatListFolders, order: 400, title: { RGAppStrings.Interface.Menu.foldersAtBottom }, subtitle: { RGAppStrings.Interface.Menu.foldersAtBottomInfo }, kind: .toggle(.global(InterfaceSettings.foldersAtBottom))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.folders.barHeightOffset", section: InterfaceMenu.chatListFolders, order: 500, title: { RGAppStrings.Interface.Menu.folderBarHeight }, kind: .slider(.global(InterfaceSettings.folderBarHeightOffset), range: 0.0 ... 24.0, step: 1.0, format: InterfaceMenu.points)))
        RGMenuRegistry.register(RGMenuRow(id: "interface.folders.rememberLast", section: InterfaceMenu.chatListFolders, order: 600, title: { RGAppStrings.Interface.Menu.rememberLastFolder }, subtitle: { RGAppStrings.Interface.Menu.rememberLastFolderInfo }, kind: .toggle(.global(InterfaceSettings.rememberLastFolder))))
    }

    // MARK: Панели

    private static func registerPanels() {
        let tab = RGMenuTabID.appearancePanels

        // Two previews, each under its section's header and over its rows (owner, builds 188–189): the
        // tab bar, the input field.
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.panelsTabBarPreview, screen: .tab(tab), order: 240, header: { RGAppStrings.Interface.Menu.tabBarHeader }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.panels.preview", section: InterfaceMenu.panelsTabBarPreview, order: 100, title: { "" }, kind: .preview(.custom(height: RGTabBarPreviewView.height, make: { _ in
            return RGTabBarPreviewView(frame: CGRect())
        }))))

        let main = InterfaceMenu.panelsTabBar
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: main, screen: .tab(tab), order: 250))
        RGMenuRegistry.register(RGMenuRow(id: "interface.tabBar.organizer", section: main, order: 100, title: { RGAppStrings.Interface.TabBar.organizerTitle }, subtitle: { RGAppStrings.Interface.Menu.tabOrganizerInfo }, kind: .action({ menu in
            menu.push(RGTabBarScreens.makeOrganizer(context: menu.context))
        }), searchKeywords: { [RGAppStrings.Interface.Menu.tabKeywords] }, label: { _ in
            let changed = !InterfaceSettings.tabOrder.isDefault || !InterfaceSettings.tabTitles.isDefault || !InterfaceSettings.hiddenTabs.isDefault || !InterfaceSettings.newsTabVisibility.isDefault
            return changed ? RGAppStrings.Interface.Menu.changedLabel : nil
        }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.tabBar.hideTitles", section: main, order: 200, title: { RGAppStrings.Interface.Menu.hideTabTitles }, subtitle: { RGAppStrings.Interface.Menu.hideTabTitlesInfo }, kind: .toggle(.global(InterfaceSettings.hideTabTitles))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.tabBar.wide", section: main, order: 300, title: { RGAppStrings.Interface.Menu.wideTabBar }, kind: .toggle(.global(InterfaceSettings.wideTabBar))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.tabBar.search", section: main, order: 350, title: { RGAppStrings.Interface.Menu.tabBarSearch }, subtitle: { RGAppStrings.Interface.Menu.tabBarSearchInfo }, kind: .toggle(.global(InterfaceSettings.tabBarSearch)), searchKeywords: { [RGAppStrings.Interface.Menu.tabKeywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.tabBar.hide", section: main, order: 400, title: { RGAppStrings.Interface.Menu.hideTabBar }, subtitle: { RGAppStrings.Interface.Menu.hideTabBarInfo }, kind: .toggle(.global(InterfaceSettings.hideTabBar))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.tabBar.heightOffset", section: main, order: 500, title: { RGAppStrings.Interface.Menu.tabBarHeight }, kind: .slider(.global(InterfaceSettings.tabBarHeightOffset), range: RGTabBarLayout.heightOffsetRange, step: 1.0, format: InterfaceMenu.points), isVisible: { _ in !InterfaceSettings.hideTabBar.value }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.tabBar.bottomOffset", section: main, order: 600, title: { RGAppStrings.Interface.Menu.tabBarLift }, kind: .slider(.global(InterfaceSettings.tabBarBottomOffset), range: RGTabBarLayout.bottomOffsetRange, step: 1.0, format: InterfaceMenu.points), isVisible: { _ in !InterfaceSettings.hideTabBar.value }))

        // Input field
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.panelsInputPreview, screen: .tab(tab), order: 290, header: { RGAppStrings.Interface.Menu.inputHeader }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.panels.inputPreview", section: InterfaceMenu.panelsInputPreview, order: 100, title: { "" }, kind: .preview(.custom(height: RGInputBarPreviewView.height, make: { _ in
            return RGInputBarPreviewView(frame: CGRect())
        }))))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.panelsInput, screen: .tab(tab), order: 300))
        RGMenuRegistry.register(RGMenuRow(id: "interface.inputBar.editor", section: InterfaceMenu.panelsInput, order: 100, title: { RGAppStrings.Interface.Menu.inputEditor }, subtitle: { RGAppStrings.Interface.Menu.inputEditorInfo }, kind: .action({ menu in
            RGInputBarEditor.start(context: menu.context, navigationController: menu.navigationController)
        }), label: { _ in
            return InterfaceSettings.inputBarGeometry.isDefault ? nil : RGAppStrings.Interface.Menu.changedLabel
        }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.inputBar.characterCounter", section: InterfaceMenu.panelsInput, order: 200, title: { RGAppStrings.Interface.Menu.characterCounter }, subtitle: { RGAppStrings.Interface.Menu.characterCounterInfo }, kind: .toggle(.global(InterfaceSettings.characterCounter))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.inputBar.formattingToolbar", section: InterfaceMenu.panelsInput, order: 300, title: { RGAppStrings.Interface.Menu.formattingToolbar }, subtitle: { RGAppStrings.Interface.Menu.formattingToolbarInfo }, kind: .toggle(.global(InterfaceSettings.formattingToolbar))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.inputBar.autoFormatting", section: InterfaceMenu.panelsInput, order: 400, title: { RGAppStrings.Interface.Menu.autoFormatting }, subtitle: { RGAppStrings.Interface.Menu.autoFormattingInfo }, kind: .toggle(.global(InterfaceSettings.autoFormatting))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.inputBar.autoFormattingStyle", section: InterfaceMenu.panelsInput, order: 500, title: { RGAppStrings.Interface.Menu.autoFormattingStyle }, kind: .choice(.global(InterfaceSettings.autoFormattingStyle), options: InterfaceMenu.options(RGAutoFormatting.styles, title: RGAutoFormatting.title)), isVisible: { _ in InterfaceSettings.autoFormatting.value }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.inputBar.emojiTabFirst", section: InterfaceMenu.panelsInput, order: 600, title: { RGAppStrings.Interface.Menu.emojiTabFirst }, kind: .toggle(.global(InterfaceSettings.emojiTabFirst))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.inputBar.standardEmojiFirst", section: InterfaceMenu.panelsInput, order: 700, title: { RGAppStrings.Interface.Menu.standardEmojiFirst }, kind: .toggle(.global(InterfaceSettings.standardEmojiFirst))))

        // Typing animation
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.panelsTyping, screen: .tab(tab), order: 400, header: { RGAppStrings.Interface.Menu.typingHeader }, footer: { _ in RGAppStrings.Interface.Menu.typingFooter }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.typingAnimation.enabled", section: InterfaceMenu.panelsTyping, order: 100, title: { RGAppStrings.Interface.Menu.typingAnimation }, kind: .toggle(.global(InterfaceSettings.typingAnimation))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.typingAnimation.preset", section: InterfaceMenu.panelsTyping, order: 200, title: { RGAppStrings.Interface.Menu.typingPreset }, kind: .choice(.global(InterfaceSettings.typingAnimationPreset), options: InterfaceMenu.options(RGTypingAnimationParameters.presets, title: InterfaceMenu.presetTitle)), isVisible: { _ in InterfaceSettings.typingAnimation.value }))
        let isCustom: (RGMenuContext) -> Bool = { _ in InterfaceSettings.typingAnimation.value && InterfaceSettings.typingAnimationPreset.value == "custom" }
        let sliders: [(String, Int, () -> String, RGSetting<Double>)] = [
            ("interface.typingAnimation.intensity", 300, { RGAppStrings.Interface.Menu.typingIntensity }, InterfaceSettings.typingAnimationIntensity),
            ("interface.typingAnimation.speed", 400, { RGAppStrings.Interface.Menu.typingSpeed }, InterfaceSettings.typingAnimationSpeed),
            ("interface.typingAnimation.scale", 500, { RGAppStrings.Interface.Menu.typingScale }, InterfaceSettings.typingAnimationScale),
            ("interface.typingAnimation.offset", 600, { RGAppStrings.Interface.Menu.typingOffset }, InterfaceSettings.typingAnimationOffset),
            ("interface.typingAnimation.glow", 700, { RGAppStrings.Interface.Menu.typingGlow }, InterfaceSettings.typingAnimationGlow)
        ]
        for (id, order, title, setting) in sliders {
            RGMenuRegistry.register(RGMenuRow(id: id, section: InterfaceMenu.panelsTyping, order: order, title: title, kind: .slider(.global(setting), range: 0.0 ... 100.0, step: 5.0, format: InterfaceMenu.percent), isVisible: isCustom))
        }

        // Quick buttons
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.panelsButtons, screen: .tab(tab), order: 500, header: { RGAppStrings.Interface.Menu.buttonsHeader }, footer: { _ in RGAppStrings.Interface.Menu.buttonsFooter }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.bindButtons.enabled", section: InterfaceMenu.panelsButtons, order: 100, title: { RGAppStrings.Interface.Menu.bindButtons }, kind: .toggle(.global(InterfaceSettings.bindButtons))))
        // The buttons on a full chat preview: dragged into place, width and height by sliders.
        RGMenuRegistry.register(RGMenuRow(id: "interface.bindButtons.layout", section: InterfaceMenu.panelsButtons, order: 150, title: { RGAppStrings.Interface.Binds.editorTitle }, kind: .action({ menu in
            menu.push(RGQuickButtonsEditorController(context: menu.context))
        }), isVisible: { _ in InterfaceSettings.bindButtons.value }, label: { _ in
            let size = RGQuickButtonsLayout.size()
            let defaultSide = CGFloat(RGQuickButtonsLayout.defaultSide)
            if size.width != defaultSide || size.height != defaultSide {
                return "\(Int(size.width))×\(Int(size.height))"
            }
            return InterfaceSettings.bindButtonsPositions.value.isEmpty ? nil : RGAppStrings.Interface.Binds.customLayout
        }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.bindButtons.hidden", section: InterfaceMenu.panelsButtons, order: 200, title: { RGAppStrings.Interface.Binds.buttonsTitle }, kind: .action({ menu in
            menu.push(RGQuickButtonScreens.makeScreen(context: menu.context))
        }), isVisible: { _ in InterfaceSettings.bindButtons.value }, label: { _ in
            let all = RGQuickActions.all.map { $0.id }
            let hidden = Set(InterfaceSettings.bindButtonsHidden.value)
            return "\(all.filter { !hidden.contains($0) }.count)/\(all.count)"
        }))

        // Reactions
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.panelsReactions, screen: .tab(tab), order: 600, header: { RGAppStrings.Interface.Menu.reactionsHeader }, footer: { _ in RGAppStrings.Interface.Menu.reactionsFooter }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.customReactions.enabled", section: InterfaceMenu.panelsReactions, order: 100, title: { RGAppStrings.Interface.Menu.customReactions }, kind: .toggle(.global(InterfaceSettings.customReactions))))
        RGMenuRegistry.register(RGMenuRow(id: "interface.customReactions.list", section: InterfaceMenu.panelsReactions, order: 200, title: { RGAppStrings.Interface.Reactions.editorTitle }, kind: .action({ menu in
            menu.push(RGReactionScreens.makeEditor(context: menu.context))
        }), isVisible: { _ in InterfaceSettings.customReactions.value }, label: { _ in
            return "\(InterfaceSettings.customReactionsList.value.count)"
        }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.customReactions.appendStandard", section: InterfaceMenu.panelsReactions, order: 300, title: { RGAppStrings.Interface.Menu.appendStandardReactions }, kind: .toggle(.global(InterfaceSettings.customReactionsAppendStandard)), isVisible: { _ in InterfaceSettings.customReactions.value }))
    }

    private static func presetTitle(_ preset: String) -> String {
        switch preset {
        case "pulse":
            return RGAppStrings.Interface.Menu.presetPulse
        case "wave":
            return RGAppStrings.Interface.Menu.presetWave
        case "panelWave":
            return RGAppStrings.Interface.Menu.presetPanelWave
        case "neon":
            return RGAppStrings.Interface.Menu.presetNeon
        case "shake":
            return RGAppStrings.Interface.Menu.presetShake
        default:
            return RGAppStrings.Interface.Menu.presetCustom
        }
    }

    // MARK: Иконки

    private static func registerIcons() {
        let tab = RGMenuTabID.appearanceIcons
        let main = RGMenuSectionID.main(of: tab)

        RGMenuRegistry.register(RGMenuRow(id: "interface.icons.preview", section: .preview(of: tab), order: 100, title: { "" }, kind: .preview(.custom(height: 176.0, make: { _ in
            return RGIconsPreviewView(frame: CGRect())
        }))))

        // No «Иконка приложения» row: RayGram ships one app icon, the ray (the duck was removed by
        // the owner, 2026-10-28), so there is nothing to choose.
        RGMenuRegistry.register(RGMenuRow(id: "interface.iconPacks", section: main, order: 200, title: { RGAppStrings.Interface.IconPacks.title }, subtitle: { RGAppStrings.Interface.Menu.iconPacksInfo }, icon: .bundle("Chat/Context Menu/Apps"), kind: .action({ menu in
            menu.push(RGIconPackScreens.makeListScreen(context: menu.context))
        }), searchKeywords: { [RGAppStrings.Interface.Menu.iconPacksKeywords] }, label: { _ in
            let count = InterfaceSettings.iconPacks.value.count
            return count == 0 ? RGAppStrings.Interface.Menu.offLabel : "\(count)"
        }))

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.iconsBadge, screen: .tab(tab), order: 300, header: { RGAppStrings.Interface.Menu.badgeHeader }, footer: { _ in
            return RGIslandBadgeGeometry.isSupported ? RGAppStrings.Interface.Menu.badgeFooter : RGAppStrings.Interface.Menu.badgeUnsupported
        }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.islandBadge.enabled", section: InterfaceMenu.iconsBadge, order: 100, title: { RGAppStrings.Interface.Menu.islandBadge }, kind: .toggle(.global(InterfaceSettings.islandBadge)), searchKeywords: { [RGAppStrings.Interface.Menu.badgeKeywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.islandBadge.selection", section: InterfaceMenu.iconsBadge, order: 200, title: { RGAppStrings.Interface.Badge.galleryTitle }, kind: .action({ menu in
            menu.push(RGBadgeGallery.makeScreen(context: menu.context))
        }), label: { _ in
            let selection = InterfaceSettings.islandBadgeSelection.value
            return RGBadgeStore.isValidId(selection) ? RGAppStrings.Interface.Menu.ownBadgeLabel : RGAppStrings.Interface.Badge.bundledName
        }))
    }

    // MARK: Вкладка «Настройки»

    private static func registerSettingsTab() {
        let tab = RGMenuTabID.appearanceProfileSettings
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: InterfaceMenu.settingsTab, screen: .tab(tab), order: 500, header: { RGAppStrings.Interface.Menu.settingsTabHeader }, footer: { _ in RGAppStrings.Interface.Menu.settingsTabFooter }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.settingsTab.items", section: InterfaceMenu.settingsTab, order: 100, title: { RGAppStrings.Interface.SettingsTab.itemsTitle }, subtitle: { RGAppStrings.Interface.Menu.settingsItemsInfo }, kind: .action({ menu in
            menu.push(RGSettingsTabScreens.makeScreen(context: menu.context))
        }), searchKeywords: { [RGAppStrings.Interface.Menu.settingsItemsKeywords] }, label: { _ in
            let count = InterfaceSettings.hiddenSettingsItems.value.count
            return count == 0 ? nil : RGAppStrings.Interface.Menu.hiddenCount(count: count)
        }))
        RGMenuRegistry.register(RGMenuRow(id: "interface.settingsTab.shortcuts", section: InterfaceMenu.settingsTab, order: 200, title: { RGAppStrings.Interface.Shortcuts.title }, subtitle: { RGAppStrings.Interface.Menu.shortcutsInfo }, kind: .action({ menu in
            menu.push(RGShortcutScreens.makeScreen(context: menu.context))
        }), searchKeywords: { [RGAppStrings.Interface.Menu.shortcutsKeywords] }, label: { menu in
            let count = InterfaceSettings.settingsShortcuts.value(for: menu.accountID).count
            return count == 0 ? nil : "\(count)"
        }))
    }
}
