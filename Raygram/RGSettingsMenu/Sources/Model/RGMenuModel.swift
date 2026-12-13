import Foundation
import UIKit
import Display
import TelegramPresentationData
import RGCore

// Declarative menu model: category → tab → section → row.
// Features register rows into existing sections (and may add deeper tabs); the screens are
// generated from the registry. Order is always the declared sparse `order`, never array position.

public enum RGMenuCategory: String, CaseIterable {
    case privacy
    case messages
    case media
    case appearance
    case security
    case more
}

public struct RGMenuTabID: Hashable, RawRepresentable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct RGMenuSectionID: Hashable, RawRepresentable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

/// A screen of the menu: the root, a category or a tab.
public enum RGMenuScreenID: Hashable {
    case root
    case category(RGMenuCategory)
    case tab(RGMenuTabID)
}

/// Menu row icon. Always rendered as a 24 pt template glyph tinted with `rgMenuIconColor(theme:)`.
public enum RGMenuIcon: Equatable {
    /// A glyph from the app asset catalog (Telegram's own glyphs, e.g. "Chat/Context Menu/Eye").
    case bundle(String)
    /// An SF Symbol available on iOS 15.
    case system(String)
    /// The RayGram ray from this module's assets.
    case ray
}

public struct RGMenuChoiceOption {
    public let value: String
    public let title: () -> String

    public init(value: String, title: @escaping () -> String) {
        self.value = value
        self.title = title
    }
}

public struct RGMenuCardOption {
    public let value: String
    public let title: () -> String
    /// Drawn inside the card; called with the current theme, keep it cheap or cache it.
    public let image: (PresentationTheme) -> UIImage?

    public init(value: String, title: @escaping () -> String, image: @escaping (PresentationTheme) -> UIImage?) {
        self.value = value
        self.title = title
        self.image = image
    }
}

/// Binds a row to a RGSetting or to a RGAccountSetting of the account the menu is open for.
public struct RGMenuBinding<Value: RGSettingValue> {
    public let key: String
    public let requiresRestart: Bool
    let read: (RGAccountID) -> Value
    let write: (Value, RGAccountID) -> Void
    let isDefaultValue: (RGAccountID) -> Bool
    let resetValue: (RGAccountID) -> Void

    /// A binding over a store RGCore does not own (the Swiftgram legacy settings). The key must
    /// stay unique across the menu: it identifies the row for the navbar reset and search.
    public init(key: String, requiresRestart: Bool = false, read: @escaping (RGAccountID) -> Value, write: @escaping (Value, RGAccountID) -> Void, isDefaultValue: @escaping (RGAccountID) -> Bool, resetValue: @escaping (RGAccountID) -> Void) {
        self.key = key
        self.requiresRestart = requiresRestart
        self.read = read
        self.write = write
        self.isDefaultValue = isDefaultValue
        self.resetValue = resetValue
    }

    public static func global(_ setting: RGSetting<Value>) -> RGMenuBinding<Value> {
        return RGMenuBinding<Value>(
            key: setting.key,
            requiresRestart: setting.flags.contains(.requiresRestart),
            read: { _ in
                return setting.value
            },
            write: { value, _ in
                setting.set(value)
            },
            isDefaultValue: { _ in
                return setting.isDefault
            },
            resetValue: { _ in
                setting.reset()
            }
        )
    }

    public static func account(_ setting: RGAccountSetting<Value>) -> RGMenuBinding<Value> {
        return RGMenuBinding<Value>(
            key: setting.key,
            requiresRestart: setting.flags.contains(.requiresRestart),
            read: { account in
                return setting.value(for: account)
            },
            write: { value, account in
                setting.set(value, for: account)
            },
            isDefaultValue: { account in
                return setting.isDefault(for: account)
            },
            resetValue: { account in
                setting.reset(for: account)
            }
        )
    }

    public func value(in context: RGMenuContext) -> Value {
        return self.read(context.accountID)
    }

    /// Writes through the registry; the menu rebuilds from `RGSettingsStore.shared.revision`.
    public func set(_ value: Value, in context: RGMenuContext) {
        if self.requiresRestart {
            let current = self.read(context.accountID)
            RGMenuRestartTracker.shared.noteBeforeChange(key: self.key, launchValue: current)
        }
        self.write(value, context.accountID)
    }

    public func isDefault(in context: RGMenuContext) -> Bool {
        return self.isDefaultValue(context.accountID)
    }

    public func reset(in context: RGMenuContext) {
        if self.requiresRestart {
            let current = self.read(context.accountID)
            RGMenuRestartTracker.shared.noteBeforeChange(key: self.key, launchValue: current)
        }
        self.resetValue(context.accountID)
    }

    func isPendingRestart(in context: RGMenuContext) -> Bool {
        guard self.requiresRestart else {
            return false
        }
        return RGMenuRestartTracker.shared.differsFromLaunch(key: self.key, current: self.read(context.accountID))
    }
}

/// Type-erased view of a binding, used for the navbar reset button, «Нужен перезапуск» and duplicate checks.
struct RGMenuAnyBinding {
    let key: String
    let isDefault: (RGMenuContext) -> Bool
    let reset: (RGMenuContext) -> Void
    let isPendingRestart: (RGMenuContext) -> Bool

    init<Value>(_ binding: RGMenuBinding<Value>) {
        self.key = binding.key
        self.isDefault = { context in
            return binding.isDefault(in: context)
        }
        self.reset = { context in
            binding.reset(in: context)
        }
        self.isPendingRestart = { context in
            return binding.isPendingRestart(in: context)
        }
    }
}

public enum RGMenuRowKind {
    case toggle(RGMenuBinding<Bool>)
    /// ≤ 6 options → action sheet, more → a list screen. The current value is shown in accent color.
    case choice(RGMenuBinding<String>, options: [RGMenuChoiceOption])
    /// Ticks update only the previews of the screen; the setting is written on release.
    case slider(RGMenuBinding<Double>, range: ClosedRange<Double>, step: Double, format: (Double) -> String)
    /// «Кнопка с подписью»: icon + title + grey subtitle, no chevron.
    case tab(RGMenuTabID)
    case action((RGMenuContext) -> Void)
    /// Master switch with an «N/M» counter; children must be `.toggle` rows.
    case expandableGroup(master: RGMenuBinding<Bool>, children: [RGMenuRow])
    /// The same block without a master switch (2026-10-27): the title, a summary on the right made by
    /// `summary` from the visible children (not called, and nothing shown, while none is on), a
    /// chevron; a tap opens the children in place. Children must be `.toggle` rows.
    case expandableList(children: [RGMenuRow], summary: (RGMenuGroupCount) -> String)
    case preview(RGMenuPreview)
    /// Escape hatch: build any list item. Use `context.sectionId` and `context.itemListPresentationData`.
    case custom((RGMenuContext) -> ListViewItem)
    /// Discrete slider with a label above every tick (2…6 options).
    case discreteChoice(RGMenuBinding<String>, options: [RGMenuChoiceOption])
    /// N cards with a picture, one selected.
    case cards(RGMenuBinding<String>, options: [RGMenuCardOption])
}

public struct RGMenuRow {
    /// Globally unique, "<feature>.<row>". Also the search target and the highlight tag.
    public let id: String
    public let section: RGMenuSectionID
    /// Sparse, step 100. The position on screen is `order`, never array arithmetic.
    public let order: Int
    /// RGAppStrings accessor, evaluated at display time.
    public let title: () -> String
    /// Grey subtitle; text examples «привет → ПРИВЕТ» go here.
    public let subtitle: (() -> String)?
    public let icon: RGMenuIcon?
    public let kind: RGMenuRowKind
    public let isVisible: ((RGMenuContext) -> Bool)?
    public let searchKeywords: () -> [String]
    /// Accent label on the right of `.tab` / `.action` rows. Must reflect the feature's own state.
    public let label: ((RGMenuContext) -> String?)?
    public let isEnabled: ((RGMenuContext) -> Bool)?
    /// Red action row (resets, deletions). Only meaningful for `.action`.
    public let isDestructive: Bool

    public init(
        id: String,
        section: RGMenuSectionID,
        order: Int,
        title: @escaping () -> String,
        subtitle: (() -> String)? = nil,
        icon: RGMenuIcon? = nil,
        kind: RGMenuRowKind,
        isVisible: ((RGMenuContext) -> Bool)? = nil,
        searchKeywords: @escaping () -> [String] = { [] },
        label: ((RGMenuContext) -> String?)? = nil,
        isEnabled: ((RGMenuContext) -> Bool)? = nil,
        isDestructive: Bool = false
    ) {
        self.id = id
        self.section = section
        self.order = order
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.kind = kind
        self.isVisible = isVisible
        self.searchKeywords = searchKeywords
        self.label = label
        self.isEnabled = isEnabled
        self.isDestructive = isDestructive
    }

    /// The children of an expandable row (with or without a master switch); nil for any other row.
    var groupChildren: [RGMenuRow]? {
        switch self.kind {
        case let .expandableGroup(_, children):
            return children
        case let .expandableList(children, _):
            return children
        default:
            return nil
        }
    }

    var isToggle: Bool {
        if case .toggle = self.kind {
            return true
        } else {
            return false
        }
    }

    var anyBindings: [RGMenuAnyBinding] {
        switch self.kind {
        case let .toggle(binding):
            return [RGMenuAnyBinding(binding)]
        case let .choice(binding, _):
            return [RGMenuAnyBinding(binding)]
        case let .slider(binding, _, _, _):
            return [RGMenuAnyBinding(binding)]
        case let .discreteChoice(binding, _):
            return [RGMenuAnyBinding(binding)]
        case let .cards(binding, _):
            return [RGMenuAnyBinding(binding)]
        case let .expandableGroup(master, children):
            var result = [RGMenuAnyBinding(master)]
            for child in children {
                result.append(contentsOf: child.anyBindings)
            }
            return result
        case let .expandableList(children, _):
            var result: [RGMenuAnyBinding] = []
            for child in children {
                result.append(contentsOf: child.anyBindings)
            }
            return result
        case .tab, .action, .preview, .custom:
            return []
        }
    }
}

/// Segment of a tab screen with parallel views («Чаты / Папки / Типы чатов»), shown in the navbar.
public struct RGMenuSegment {
    public let id: String
    public let title: () -> String

    public init(id: String, title: @escaping () -> String) {
        self.id = id
        self.title = title
    }
}

/// Header of a sub-screen: an emoji or a bundled animated sticker over a short text.
public struct RGMenuTopView {
    public enum Content: Equatable {
        case emoji(String)
        /// Name of a bundled `.tgs` (as `AnimatedStickerNodeLocalFileSource(name:)` expects).
        case animation(String)
    }

    public let content: Content
    public let text: () -> String

    public init(content: Content, text: @escaping () -> String) {
        self.content = content
        self.text = text
    }
}

public struct RGMenuTabDescriptor {
    public let id: RGMenuTabID
    /// The screen this tab is opened from (a category, or a tab for deeper feature tabs).
    public let parent: RGMenuScreenID
    public let title: () -> String
    public let topView: RGMenuTopView?
    public let segments: [RGMenuSegment]
    /// Optional fully custom screen (history lists, editors). `nil` = generated from sections.
    public let makeScreen: ((RGMenuContext) -> ViewController)?
    public let searchKeywords: () -> [String]

    public init(
        id: RGMenuTabID,
        parent: RGMenuScreenID,
        title: @escaping () -> String,
        topView: RGMenuTopView? = nil,
        segments: [RGMenuSegment] = [],
        makeScreen: ((RGMenuContext) -> ViewController)? = nil,
        searchKeywords: @escaping () -> [String] = { [] }
    ) {
        self.id = id
        self.parent = parent
        self.title = title
        self.topView = topView
        self.segments = segments
        self.makeScreen = makeScreen
        self.searchKeywords = searchKeywords
    }
}

public struct RGMenuSectionDescriptor {
    public let id: RGMenuSectionID
    public let screen: RGMenuScreenID
    /// Sparse, step 100.
    public let order: Int
    /// `nil` = shown in every segment of the screen.
    public let segment: String?
    public let header: (() -> String)?
    public let footer: ((RGMenuContext) -> String?)?
    public let isVisible: ((RGMenuContext) -> Bool)?

    public init(
        id: RGMenuSectionID,
        screen: RGMenuScreenID,
        order: Int,
        segment: String? = nil,
        header: (() -> String)? = nil,
        footer: ((RGMenuContext) -> String?)? = nil,
        isVisible: ((RGMenuContext) -> Bool)? = nil
    ) {
        self.id = id
        self.screen = screen
        self.order = order
        self.segment = segment
        self.header = header
        self.footer = footer
        self.isVisible = isVisible
    }
}
