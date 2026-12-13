import Foundation
import UIKit
import Display
import TelegramPresentationData
import ItemListUI
import RGCore
import RGSettingsMenu

// Demo registration of the menu skeleton. NOT part of the normal launch: it exists so the
// orchestrator can check every row type and every preview in the simulator before wave 2.
// Enable it by adding `//RayGram/RGSettingsMenu:RGSettingsMenuDemo` to the deps of RGFeatures and
// calling `RGSettingsMenuDemo.register()` right after `RGSettingsMenu.register()` (see USAGE.md).

enum RGSettingsMenuDemoSettings {
    static let toggle = RGSetting<Bool>("menuDemo.toggle", default: false)
    static let choice = RGSetting<String>("menuDemo.choice", default: "a")
    static let longChoice = RGSetting<String>("menuDemo.longChoice", default: "1")
    static let slider = RGSetting<Double>("menuDemo.slider", default: 50.0)
    static let discrete = RGSetting<String>("menuDemo.discrete", default: "medium")
    static let cards = RGSetting<String>("menuDemo.cards", default: "round")
    static let group = RGSetting<Bool>("menuDemo.group", default: false)
    static let groupFirst = RGSetting<Bool>("menuDemo.groupFirst", default: true)
    static let groupSecond = RGSetting<Bool>("menuDemo.groupSecond", default: false)
    static let groupThird = RGSetting<Bool>("menuDemo.groupThird", default: false)
    static let listFirst = RGSetting<Bool>("menuDemo.listFirst", default: true)
    static let listSecond = RGSetting<Bool>("menuDemo.listSecond", default: false)
    static let listThird = RGSetting<Bool>("menuDemo.listThird", default: false)
    static let restart = RGSetting<Bool>("menuDemo.restart", default: false, flags: [.requiresRestart])
    static let accountToggle = RGAccountSetting<Bool>("menuDemo.accountToggle", default: false)
    static let transparency = RGSetting<Double>("menuDemo.transparency", default: 50.0)
    static let segmentToggle = RGSetting<Bool>("menuDemo.segmentToggle", default: false)

    static func touchAll() {
        let _ = toggle
        let _ = choice
        let _ = longChoice
        let _ = slider
        let _ = discrete
        let _ = cards
        let _ = group
        let _ = groupFirst
        let _ = groupSecond
        let _ = groupThird
        let _ = listFirst
        let _ = listSecond
        let _ = listThird
        let _ = restart
        let _ = accountToggle
        let _ = transparency
        let _ = segmentToggle
    }
}

/// A custom preview: a rounded square whose corner radius follows the demo slider while it is
/// dragged (draft), then the stored value.
private final class RGDemoPreviewView: UIView, RGMenuPreviewView {
    private let shapeView = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.shapeView)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func update(context: RGMenuContext) {
        let theme = context.presentationData.theme
        self.backgroundColor = rgPreviewBackgroundColor(theme: theme)
        self.shapeView.backgroundColor = theme.list.itemAccentColor
        let value = context.displayValue(.global(RGSettingsMenuDemoSettings.slider))
        self.shapeView.layer.cornerRadius = CGFloat(value) / 100.0 * 30.0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side: CGFloat = 60.0
        self.shapeView.frame = CGRect(x: floor((self.bounds.width - side) / 2.0), y: floor((self.bounds.height - side) / 2.0), width: side, height: side)
    }
}

private func rgDemoCardImage(_ kind: String, theme: PresentationTheme) -> UIImage? {
    let size = CGSize(width: 40.0, height: 40.0)
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { _ in
        theme.list.itemAccentColor.setFill()
        let rect = CGRect(origin: CGPoint(), size: size)
        switch kind {
        case "round":
            UIBezierPath(ovalIn: rect).fill()
        case "squircle":
            UIBezierPath(roundedRect: rect, cornerRadius: 12.0).fill()
        default:
            UIBezierPath(rect: rect).fill()
        }
    }
}

public enum RGSettingsMenuDemo {
    public static let tabId = RGMenuTabID("menuDemo.tab")

    public static func register() {
        assert(Thread.isMainThread)
        RGSettingsMenuDemoSettings.touchAll()
        RGSettingsMenu.showsEmptyScreens = true

        let tabId = RGSettingsMenuDemo.tabId
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: tabId,
                parent: .category(.more),
                title: { RGAppStrings.Menu.Demo.title },
                topView: RGMenuTopView(content: .animation("ChatListFolders"), text: { RGAppStrings.Menu.Demo.topText }),
                segments: [
                    RGMenuSegment(id: "first", title: { RGAppStrings.Menu.Demo.segmentFirst }),
                    RGMenuSegment(id: "second", title: { RGAppStrings.Menu.Demo.segmentSecond })
                ]
            ),
            linkIn: .moreTabs,
            order: 900,
            subtitle: { RGAppStrings.Menu.Demo.subtitle },
            icon: .system("hammer"),
            label: { _ in
                return RGSettingsMenuDemoSettings.toggle.value ? RGAppStrings.Menu.Demo.on : nil
            }
        )

        let previews = RGMenuSectionID("menuDemo.previews")
        let rows = RGMenuSectionID("menuDemo.rows")
        let more = RGMenuSectionID("menuDemo.more")
        let second = RGMenuSectionID("menuDemo.second")
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: previews, screen: .tab(tabId), order: 100, segment: "first", header: { RGAppStrings.Menu.Demo.previewsHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: rows, screen: .tab(tabId), order: 200, segment: "first", header: { RGAppStrings.Menu.Demo.rowsHeader }, footer: { _ in RGAppStrings.Menu.Demo.rowsFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: more, screen: .tab(tabId), order: 300, segment: "first"))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: second, screen: .tab(tabId), order: 400, segment: "second", header: { RGAppStrings.Menu.Demo.secondHeader }))

        // Previews.
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.miniChat", section: previews, order: 100, title: { "" }, kind: .preview(.miniChat(RGMiniChatConfiguration(scope: "menuDemo", height: 236.0, content: { _ in
            var content = RGMiniChatContent.sample(header: RGMiniChatContent.sampleHeader())
            content.messages.append(RGPreviewMessage(id: 3, isOutgoing: true, text: RGAppStrings.Menu.Preview.pendingText, isPending: true, ageSeconds: 60))
            return content
        })))))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.transparency", section: previews, order: 200, title: { RGAppStrings.Menu.Demo.transparency }, kind: .slider(.global(RGSettingsMenuDemoSettings.transparency), range: 0.0 ... 100.0, step: 5.0, format: { value in
            return "\(Int(value)) %"
        })))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.miniChatList", section: previews, order: 300, title: { "" }, kind: .preview(.miniChatList(RGMiniChatListConfiguration(scope: "menuDemo", height: 228.0, rows: { _ in
            return RGPreviewChatListRow.samples()
        })))))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.customPreview", section: previews, order: 400, title: { "" }, kind: .preview(.custom(height: 120.0, make: { _ in
            return RGDemoPreviewView(frame: CGRect())
        }))))

        // Modifiers: the second demo message follows the transparency slider (draft while dragging)
        // and is marked «edited»; the first chat row gets typing while the demo toggle is on.
        RGPreviewModifiers.registerChatModifier(id: "menuDemo.transparency", order: 100) { messages, context in
            guard context.previewScope == "menuDemo" else {
                return
            }
            let transparency = context.displayValue(.global(RGSettingsMenuDemoSettings.transparency))
            for i in 0 ..< messages.count where messages[i].id == 2 {
                messages[i].alpha = CGFloat(max(0.15, 1.0 - transparency / 100.0))
                messages[i].isEdited = true
                messages[i].mark = RGPreviewMark(icon: .bundle("Chat/Context Menu/Delete"))
            }
        }
        RGPreviewModifiers.registerChatListModifier(id: "menuDemo.typing", order: 100) { rows, context in
            guard context.previewScope == "menuDemo", RGSettingsMenuDemoSettings.toggle.value, !rows.isEmpty else {
                return
            }
            rows[0].isTyping = true
        }

        // One row of every kind.
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.toggle", section: rows, order: 100, title: { RGAppStrings.Menu.Demo.toggle }, subtitle: { RGAppStrings.Menu.Demo.toggleExample }, kind: .toggle(.global(RGSettingsMenuDemoSettings.toggle)), searchKeywords: { [RGAppStrings.Menu.Demo.keywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.choice", section: rows, order: 200, title: { RGAppStrings.Menu.Demo.choice }, icon: .bundle("Chat/Context Menu/Customize"), kind: .choice(.global(RGSettingsMenuDemoSettings.choice), options: [
            RGMenuChoiceOption(value: "a", title: { RGAppStrings.Menu.Demo.optionA }),
            RGMenuChoiceOption(value: "b", title: { RGAppStrings.Menu.Demo.optionB }),
            RGMenuChoiceOption(value: "c", title: { RGAppStrings.Menu.Demo.optionC })
        ])))
        var longOptions: [RGMenuChoiceOption] = []
        for index in 1 ... 9 {
            longOptions.append(RGMenuChoiceOption(value: "\(index)", title: { RGAppStrings.Menu.Demo.optionNumber(number: "\(index)") }))
        }
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.longChoice", section: rows, order: 300, title: { RGAppStrings.Menu.Demo.longChoice }, icon: .bundle("Chat/Context Menu/List"), kind: .choice(.global(RGSettingsMenuDemoSettings.longChoice), options: longOptions)))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.slider", section: rows, order: 400, title: { RGAppStrings.Menu.Demo.slider }, kind: .slider(.global(RGSettingsMenuDemoSettings.slider), range: 0.0 ... 100.0, step: 1.0, format: { value in
            return "\(Int(value))"
        })))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.discrete", section: rows, order: 500, title: { RGAppStrings.Menu.Demo.discrete }, kind: .discreteChoice(.global(RGSettingsMenuDemoSettings.discrete), options: [
            RGMenuChoiceOption(value: "off", title: { RGAppStrings.Menu.Demo.levelOff }),
            RGMenuChoiceOption(value: "medium", title: { RGAppStrings.Menu.Demo.levelMedium }),
            RGMenuChoiceOption(value: "high", title: { RGAppStrings.Menu.Demo.levelHigh })
        ])))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.cards", section: rows, order: 600, title: { RGAppStrings.Menu.Demo.cards }, kind: .cards(.global(RGSettingsMenuDemoSettings.cards), options: [
            RGMenuCardOption(value: "round", title: { RGAppStrings.Menu.Demo.shapeRound }, image: { theme in rgDemoCardImage("round", theme: theme) }),
            RGMenuCardOption(value: "squircle", title: { RGAppStrings.Menu.Demo.shapeSquircle }, image: { theme in rgDemoCardImage("squircle", theme: theme) }),
            RGMenuCardOption(value: "square", title: { RGAppStrings.Menu.Demo.shapeSquare }, image: { theme in rgDemoCardImage("square", theme: theme) })
        ])))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.group", section: rows, order: 700, title: { RGAppStrings.Menu.Demo.group }, kind: .expandableGroup(master: .global(RGSettingsMenuDemoSettings.group), children: [
            RGMenuRow(id: "menuDemo.groupFirst", section: rows, order: 100, title: { RGAppStrings.Menu.Demo.groupFirst }, kind: .toggle(.global(RGSettingsMenuDemoSettings.groupFirst))),
            RGMenuRow(id: "menuDemo.groupSecond", section: rows, order: 200, title: { RGAppStrings.Menu.Demo.groupSecond }, kind: .toggle(.global(RGSettingsMenuDemoSettings.groupSecond))),
            RGMenuRow(id: "menuDemo.groupThird", section: rows, order: 300, title: { RGAppStrings.Menu.Demo.groupThird }, kind: .toggle(.global(RGSettingsMenuDemoSettings.groupThird)))
        ])))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.list", section: rows, order: 750, title: { RGAppStrings.Menu.Demo.list }, kind: .expandableList(children: [
            RGMenuRow(id: "menuDemo.listFirst", section: rows, order: 100, title: { RGAppStrings.Menu.Demo.groupFirst }, kind: .toggle(.global(RGSettingsMenuDemoSettings.listFirst))),
            RGMenuRow(id: "menuDemo.listSecond", section: rows, order: 200, title: { RGAppStrings.Menu.Demo.groupSecond }, kind: .toggle(.global(RGSettingsMenuDemoSettings.listSecond))),
            RGMenuRow(id: "menuDemo.listThird", section: rows, order: 300, title: { RGAppStrings.Menu.Demo.groupThird }, kind: .toggle(.global(RGSettingsMenuDemoSettings.listThird)))
        ], summary: { count in
            return RGAppStrings.Menu.Demo.listCount(selected: "\(count.selected)", total: "\(count.total)")
        })))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.action", section: rows, order: 800, title: { RGAppStrings.Menu.Demo.action }, icon: .bundle("Chat/Context Menu/Info"), kind: .action({ context in
            context.presentToast(RGAppStrings.Menu.Demo.actionDone)
        })))

        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.restart", section: more, order: 100, title: { RGAppStrings.Menu.Demo.restart }, kind: .toggle(.global(RGSettingsMenuDemoSettings.restart))))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.accountToggle", section: more, order: 200, title: { RGAppStrings.Menu.Demo.accountToggle }, subtitle: { RGAppStrings.Menu.Demo.accountToggleInfo }, kind: .toggle(.account(RGSettingsMenuDemoSettings.accountToggle))))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.dependent", section: more, order: 300, title: { RGAppStrings.Menu.Demo.dependent }, kind: .action({ context in
            context.presentToast(RGAppStrings.Menu.Demo.actionDone)
        }), isVisible: { _ in
            return RGSettingsMenuDemoSettings.toggle.value
        }))
        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.custom", section: more, order: 400, title: { RGAppStrings.Menu.Demo.custom }, kind: .custom({ context in
            return ItemListTextItem(presentationData: context.itemListPresentationData, text: .plain(RGAppStrings.Menu.Demo.custom), sectionId: context.sectionId)
        })))

        RGMenuRegistry.register(RGMenuRow(id: "menuDemo.segmentToggle", section: second, order: 100, title: { RGAppStrings.Menu.Demo.segmentToggle }, kind: .toggle(.global(RGSettingsMenuDemoSettings.segmentToggle))))
    }
}
