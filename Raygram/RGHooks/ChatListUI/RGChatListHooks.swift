// Compiled into ChatListUI (filegroup //RayGram/RGHooks:ChatListUIHookSources). Chat list
// points live here because their types are ChatListUI's own (ChatListItemNode, the header's
// NavigationButtonComponent); features import ChatListUI to register.

import Foundation
import UIKit
import SwiftSignalKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import ChatListHeaderComponent
import ChatListTitleView
import NavigationBarComponent
import ChatListFilterTabContainerNode
import ItemListUI
import RGCore
import RGHooks
import RGSimpleSettings

public struct RGChatListRowContext {
    public let context: AccountContext
    public let peer: EnginePeer?
    public let messages: [EngineMessage]
    public let theme: PresentationTheme
    /// The «Archived Chats» row: `peer` and `messages` are the archived chat and message it shows.
    /// Asked by the preview points only (`previewText`, `hidesLastMessageAuthor`, `hidesMediaPreview`).
    public var isArchive: Bool = false
    /// The topic of a row in a forum's topic list; nil for a chat row.
    public var threadId: Int64? = nil
}

public struct RGChatListRowLayout {
    public let context: AccountContext
    public let peer: EnginePeer?
    /// The row node (ChatListItemNode). Add feature subviews to it; they are laid out here.
    public let node: ASDisplayNode
    public let titleFrame: CGRect
    public let avatarFrame: CGRect
    /// The topic of a row in a forum's topic list; nil for a chat row.
    public var threadId: Int64? = nil
}

public struct RGChatListHeaderContext {
    public let context: AccountContext
    public let location: ChatListControllerLocation

    public init(context: AccountContext, location: ChatListControllerLocation) {
        self.context = context
        self.location = location
    }
}

public enum RGChatListHooks {
    public static let headerAssistantVisible = RGHookPoint<(AccountContext) -> Signal<Bool, NoError>>("chatList.headerAssistantVisible")
    public static let assistantStatus = RGHookPoint<(AccountContext) -> Signal<String?, NoError>>("chatList.assistantStatus")
    public static let openAssistant = RGHookPoint<(AccountContext) -> Void>("chatList.openAssistant")
    /// Policy: the preview text of a row (chat lock hides it, download status replaces it).
    /// First non-nil wins. Layout path, possibly off the main thread: snapshot reads only.
    public static let previewText = RGHookPoint<(RGChatListRowContext) -> NSAttributedString?>("chatList.previewText")

    /// Observer after a row's layout is applied (main thread): badge after the title, avatar shape.
    public static let rowDidLayout = RGHookPoint<(RGChatListRowLayout) -> Void>("chatList.rowDidLayout")

    /// Provider (summed over handlers): room a feature's mark takes after the title and its icons
    /// (width + spacing, pt; 0 = none). The title is laid out that much narrower, so a long name is
    /// cut before the mark instead of the mark being dropped. Layout path, possibly off the main
    /// thread: answer from memory.
    public static let titleAccessoryWidth = RGHookPoint<(RGChatListRowContext) -> CGFloat>("chatList.titleAccessoryWidth")

    /// Transformer of the header's right buttons (account switcher, «read all», Android-style actions).
    public static let headerRightButtons = RGHookPoint<([NavigationBarComponent.Button], RGChatListHeaderContext) -> [NavigationBarComponent.Button]>("chatList.headerRightButtons")

    /// Transformer of a row's swipe actions (hide «Delete», all of them…). Asked for the right
    /// actions and for the left ones (pin, read) separately.
    public static let revealOptions = RGHookPoint<([ItemListRevealOption], RGChatListRowContext) -> [ItemListRevealOption]>("chatList.revealOptions")

    /// Policy (any `true`): the author line of a group row is hidden together with its preview
    /// (messages of blocked users). Layout path: answer from snapshots.
    public static let hidesLastMessageAuthor = RGHookPoint<(RGChatListRowContext) -> Bool>("chatList.hidesLastMessageAuthor")

    /// Policy (any `true`): the promoted chat of the proxy sponsor (or a PSA chat) is left out of
    /// the list. `isProxy` = the promotion comes from the MTProxy sponsor.
    public static let hidesPromoChat = RGHookPoint<(AccountContext, Bool) -> Bool>("chatList.hidesPromoChat")

    /// Transformer of the folder tabs shown above the list (hide «All chats», reorder). The list's
    /// own filters are not changed: a hidden tab only disappears from the tab strip.
    public static let filterTabs = RGHookPoint<([ChatListFilterTabEntry], AccountContext) -> [ChatListFilterTabEntry]>("chatList.filterTabs")

    /// Providers of a signal that emits whenever a `filterTabs` handler would answer differently (its
    /// setting changed): the tabs are rebuilt then, not only when the folders or their counters do.
    /// The signal should emit its current state first.
    public static let filterTabsChanges = RGHookPoint<(AccountContext) -> Signal<Void, NoError>>("chatList.filterTabsChanges")

    /// Transformer of the account's folders as every list the user sees shows them
    /// (`chatListFilterItems`: the tabs above the list, their pages — so no swipe leads into a
    /// removed folder —, the folder tabs of the forward picker; «Add to folder», the «Chats» tab's
    /// folder menu, Settings › Chat Folders, the folder tags of chat rows; RayGram's folder lists
    /// call `rgChatListFolders` too). Combine with your own state signal: the lists are rebuilt
    /// whenever it emits (a secret folder unlocked or locked again).
    public static let folders = RGHookPoint<(Signal<[ChatListFilter], NoError>, AccountContext) -> Signal<[ChatListFilter], NoError>>("chatList.folders")

    /// Policy (any `true`): a row shows no media thumbnails and no message-type icon (a locked chat;
    /// its text is replaced through `previewText`). Layout path, possibly off the main thread:
    /// answer from snapshots.
    public static let hidesMediaPreview = RGHookPoint<(RGChatListRowContext) -> Bool>("chatList.hidesMediaPreview")

    /// Policy (any `true`): a found message is left out of the chat list search (every tab of it —
    /// chats, media, links, files, music, voice). Called for every found message: answer from memory.
    public static let hidesSearchMessages = RGHookPoint<(AccountContext, EngineMessage) -> Bool>("chatList.hidesSearchMessages")

    /// Shared by the classic and V2 story strips and their camera buttons.
    public static let hideStories = RGHookPoint<() -> Signal<Bool, NoError>>("chatList.hideStories")

    /// Additional filters for the stories strip.
    public static let storySubscriptions = RGHookPoint<(Signal<EngineStorySubscriptions, NoError>, AccountContext) -> Signal<EngineStorySubscriptions, NoError>>("chatList.storySubscriptions")

    /// Provider (all handlers merged): chats whose rows a feature decorates in place of the preview
    /// (download status). Their rows re-lay out when the set changes; the set must change rarely
    /// (a download starts or ends), never on a progress tick — progress is drawn by the feature's own
    /// view (`rowDidLayout`). Subscribed once per root chat list (`.chatList` location).
    public static let accessoryPeers = RGHookPoint<(AccountContext) -> Signal<Set<EnginePeer.Id>, NoError>>("chatList.accessoryPeers")
}

// MARK: - Call-site helpers (ChatListUI internal)

/// The context the preview points see: a chat row, or the «Archived Chats» row with the archived chat
/// and message it previews (a locked chat must not show through there either).
private func rgChatListPreviewRowContext(item: ChatListItem) -> RGChatListRowContext? {
    switch item.content {
    case let .peer(peerData):
        return RGChatListRowContext(context: item.context, peer: peerData.peer.peer, messages: peerData.messages, theme: item.presentationData.theme, threadId: rgChatListThreadId(item))
    case let .groupReference(groupData):
        guard let message = groupData.message, let first = groupData.peers.first else {
            return nil
        }
        return RGChatListRowContext(context: item.context, peer: first.peer.peer, messages: [message], theme: item.presentationData.theme, isArchive: true)
    case .loading:
        return nil
    }
}

/// The topic of a forum topic list's row; nil for any other row.
private func rgChatListThreadId(_ item: ChatListItem) -> Int64? {
    if case let .forum(_, _, threadId, _, _) = item.index {
        return threadId
    }
    return nil
}

func rgChatListPreviewText(item: ChatListItem) -> NSAttributedString? {
    if RGChatListHooks.previewText.isEmpty {
        return nil
    }
    guard let rowContext = rgChatListPreviewRowContext(item: item) else {
        return nil
    }
    for handler in RGChatListHooks.previewText.handlers {
        if let value = handler(rowContext) {
            return value
        }
    }
    return nil
}

/// RAY hook target: `ChatListItem.asyncLayout` — the width the title may take (`titleRectWidth`),
/// less the room features reserve after it. Without handlers: `width` unchanged.
func rgChatListTitleRectWidth(_ width: CGFloat, item: ChatListItem) -> CGFloat {
    if RGChatListHooks.titleAccessoryWidth.isEmpty {
        return width
    }
    guard case let .peer(peerData) = item.content else {
        return width
    }
    let rowContext = RGChatListRowContext(context: item.context, peer: peerData.peer.peer, messages: peerData.messages, theme: item.presentationData.theme)
    var reserved: CGFloat = 0.0
    for handler in RGChatListHooks.titleAccessoryWidth.handlers {
        reserved += max(0.0, handler(rowContext))
    }
    if reserved <= 0.0 {
        return width
    }
    return max(10.0, width - reserved)
}

func rgChatListRowDidLayout(_ node: ChatListItemNode, item: ChatListItem, avatarFrame: CGRect) {
    if RGChatListHooks.rowDidLayout.isEmpty {
        return
    }
    var peer: EnginePeer?
    if case let .peer(peerData) = item.content {
        peer = peerData.peer.peer
    }
    let layout = RGChatListRowLayout(context: item.context, peer: peer, node: node, titleFrame: node.titleNode.frame, avatarFrame: avatarFrame, threadId: rgChatListThreadId(item))
    for handler in RGChatListHooks.rowDidLayout.handlers {
        handler(layout)
    }
}

func rgChatListHeaderRightButtons(_ buttons: [NavigationBarComponent.Button], context: AccountContext, location: ChatListControllerLocation) -> [NavigationBarComponent.Button] {
    if RGChatListHooks.headerRightButtons.isEmpty {
        return buttons
    }
    var result = buttons
    let headerContext = RGChatListHeaderContext(context: context, location: location)
    for handler in RGChatListHooks.headerRightButtons.handlers {
        result = handler(result, headerContext)
    }
    return result
}


public func rgChatListHideStories() -> Signal<Bool, NoError> {
    if let provider = RGChatListHooks.hideStories.handlers.first {
        return provider()
    }
    return sgSimpleSettingsBoolSignal(.hideStories, defaultValue: false)
}

public func rgChatListStorySubscriptions(_ signal: Signal<EngineStorySubscriptions, NoError>, context: AccountContext) -> Signal<EngineStorySubscriptions, NoError> {
    var result = signal
    for handler in RGChatListHooks.storySubscriptions.handlers {
        result = handler(result, context)
    }
    return combineLatest(result, rgChatListHideStories())
    |> map { subscriptions, hidden -> EngineStorySubscriptions in
        if hidden {
            return EngineStorySubscriptions(accountItem: nil, items: [], hasMoreToken: nil)
        }
        return subscriptions
    }
}

func rgChatListHidesLastMessageAuthor(item: ChatListItem) -> Bool {
    if RGChatListHooks.hidesLastMessageAuthor.isEmpty {
        return false
    }
    guard let rowContext = rgChatListPreviewRowContext(item: item) else {
        return false
    }
    for handler in RGChatListHooks.hidesLastMessageAuthor.handlers {
        if handler(rowContext) {
            return true
        }
    }
    return false
}

/// Spoilers of a row's preview (text and media thumbnail) shown uncovered: the message decoration
/// of the shown message (`RGMessageDecoration.revealsSpoilers`, anti-spoiler).
func rgChatListRevealsSpoilers(_ message: EngineMessage, context: AccountContext) -> Bool {
    if !RGMessageDecorationHooks.isActive {
        return false
    }
    return RGMessageDecorationHooks.decoration(for: message._asMessage(), context: context).revealsSpoilers
}

/// For ChatListNode (owner W3-3): the merged set of decorated chats, nil when nobody decorates rows
/// (the node then subscribes to nothing and its state stays upstream's).
func rgChatListAccessoryPeers(context: AccountContext) -> Signal<Set<EnginePeer.Id>, NoError>? {
    if RGChatListHooks.accessoryPeers.isEmpty {
        return nil
    }
    let signals = RGChatListHooks.accessoryPeers.handlers.map { $0(context) }
    return combineLatest(signals)
    |> map { sets -> Set<EnginePeer.Id> in
        var result = Set<EnginePeer.Id>()
        for set in sets {
            result.formUnion(set)
        }
        return result
    }
    |> distinctUntilChanged
}

/// For ChatListNodeEntries (owner W3-3): the promoted chat is left out of the list.
func rgChatListHidesPromoChat(context: AccountContext, isProxy: Bool) -> Bool {
    for handler in RGChatListHooks.hidesPromoChat.handlers {
        if handler(context, isProxy) {
            return true
        }
    }
    return false
}

func rgChatListRevealOptions(_ options: [ItemListRevealOption], item: ChatListItem) -> [ItemListRevealOption] {
    if RGChatListHooks.revealOptions.isEmpty {
        return options
    }
    guard case let .peer(peerData) = item.content else {
        return options
    }
    let rowContext = RGChatListRowContext(context: item.context, peer: peerData.peer.peer, messages: peerData.messages, theme: item.presentationData.theme)
    var result = options
    for handler in RGChatListHooks.revealOptions.handlers {
        result = handler(result, rowContext)
    }
    return result
}

func rgChatListFilterTabs(_ entries: [ChatListFilterTabEntry], context: AccountContext) -> [ChatListFilterTabEntry] {
    if RGChatListHooks.filterTabs.isEmpty {
        return entries
    }
    var result = entries
    for handler in RGChatListHooks.filterTabs.handlers {
        result = handler(result, context)
    }
    return result
}

/// RAY hook target: the folder items `reloadFilters` builds the tabs from — re-emitted whenever a
/// `filterTabsChanges` signal does. Without handlers: `signal` unchanged.
public func rgChatListFilterItemsWithTabChanges<T>(_ signal: Signal<T, NoError>, context: AccountContext) -> Signal<T, NoError> {
    if RGChatListHooks.filterTabsChanges.isEmpty {
        return signal
    }
    let changes = combineLatest(RGChatListHooks.filterTabsChanges.handlers.map { $0(context) })
    return combineLatest(signal, changes)
    |> map { value, _ -> T in
        return value
    }
}

// The tab the list opens on is chosen from the unfiltered folders (upstream falls back to
// «All chats»), so when a handler hid it the first tab that is still shown is taken instead.
func rgChatListSelectedFilterTab(_ selected: ChatListFilterTabEntryId, tabs: [ChatListFilterTabEntry]) -> ChatListFilterTabEntryId {
    if RGChatListHooks.filterTabs.isEmpty {
        return selected
    }
    if tabs.isEmpty || tabs.contains(where: { $0.id == selected }) {
        return selected
    }
    return tabs[0].id
}

/// RAY hook target: every list of folders the user sees — `chatListFilterItems(context:)` (tabs,
/// their pages, the forward picker), «Add to folder», the «Chats» tab's folder menu, Settings › Chat
/// Folders, the folder tags of chat rows, and the folder lists of RayGram's own screens. Code that
/// needs the real folders (a feature's own membership, exceptions by folder id) reads the engine.
/// Without handlers: `signal` unchanged.
public func rgChatListFolders(_ signal: Signal<[ChatListFilter], NoError>, context: AccountContext) -> Signal<[ChatListFilter], NoError> {
    if RGChatListHooks.folders.isEmpty {
        return signal
    }
    var result = signal
    for handler in RGChatListHooks.folders.handlers {
        result = handler(result, context)
    }
    return result
}

/// RAY hook target: `ChatListItem.asyncLayout`, after the media thumbnails of the preview are chosen.
func rgChatListHidesMediaPreview(item: ChatListItem) -> Bool {
    if RGChatListHooks.hidesMediaPreview.isEmpty {
        return false
    }
    guard let rowContext = rgChatListPreviewRowContext(item: item) else {
        return false
    }
    for handler in RGChatListHooks.hidesMediaPreview.handlers {
        if handler(rowContext) {
            return true
        }
    }
    return false
}

/// RAY hook target: the found messages of the chat list search, one by one.
func rgChatListHidesSearchMessage(_ message: EngineMessage, context: AccountContext) -> Bool {
    if RGChatListHooks.hidesSearchMessages.isEmpty {
        return false
    }
    for handler in RGChatListHooks.hidesSearchMessages.handlers {
        if handler(context, message) {
            return true
        }
    }
    return false
}


func rgAssistantRow(context: AccountContext, data: ChatListPresentationData, status: String) -> ListViewItem {
    return RGRayListItem(data: data, status: status) {
        RGChatListHooks.openAssistant.handlers.first?(context)
    }
}

/// A local conversation has no Telegram peer, read state, or server message preview.
private final class RGRayListItem: ListViewItem {
    let selectable = true
    var neighborDescriptor: AnyEquatable { AnyEquatable.noNeighborInfluence }
    let data: ChatListPresentationData
    let status: String
    let openChat: () -> Void

    init(data: ChatListPresentationData, status: String, openChat: @escaping () -> Void) {
        self.data = data
        self.status = status
        self.openChat = openChat
    }

    func selected(listView: ListView) {
        listView.clearHighlightAnimated(true)
        self.openChat()
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        Queue.mainQueue().async {
            let node = RGRayListNode()
            let layout = node.measure(self, params)
            node.contentSize = layout.contentSize
            node.insets = layout.insets
            completion(node, { (nil, { _ in node.configure(self, params, layout) }) })
        }
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        Queue.mainQueue().async {
            guard let row = node() as? RGRayListNode else { return }
            let layout = row.measure(self, params)
            completion(layout, { _ in row.configure(self, params, layout) })
        }
    }
}

private final class RGRayListNode: ListViewItemNode {
    private let portrait = UIImageView()
    private let nameLabel = UILabel()
    private let summaryLabel = UILabel()
    private let hairline = UIView()
    private var rowTheme: PresentationTheme?

    required init() {
        super.init(layerBacked: false)
        self.portrait.contentMode = .center
        self.portrait.tintColor = .white
        self.view.addSubview(self.portrait)
        self.view.addSubview(self.nameLabel)
        self.view.addSubview(self.summaryLabel)
        self.view.addSubview(self.hairline)
        self.view.isAccessibilityElement = true
        self.view.accessibilityTraits = .button
        self.view.accessibilityIdentifier = "ray.chatList.dialog"
    }

    override func layoutForParams(_ params: ListViewItemLayoutParams, item: ListViewItem, neighbors: ListViewItemNeighbors) {
        guard let item = item as? RGRayListItem else { return }
        let layout = self.measure(item, params)
        self.contentSize = layout.contentSize
        self.insets = layout.insets
        self.configure(item, params, layout)
    }

    func measure(_ item: RGRayListItem, _ params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        let font = UIFont.systemFont(ofSize: floor(item.data.fontSize.itemListBaseFontSize * 16 / 17), weight: .medium)
        let line = ceil(font.lineHeight)
        let style = item.data.rgRowStyle
        let base = (4 * line - 8) / (SGSimpleSettings.shared.compactChatList ? 1.5 : 1)
        let height = max(44, floor(base * style.heightScale) + style.previewLinesHeightDelta(lineHeight: line))
        return ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: height), insets: .zero)
    }

    func configure(_ item: RGRayListItem, _ params: ListViewItemLayoutParams, _ layout: ListViewItemNodeLayout) {
        let data = item.data
        self.rowTheme = data.theme
        self.backgroundColor = data.theme.chatList.itemBackgroundColor
        let compact = SGSimpleSettings.shared.compactChatList
        let divisor = SGCompactMessagePreviewLayout.avatarScaleDivisor(compactChatList: compact, compactMessagePreview: SGCompactMessagePreviewLayout.isEnabled())
        let height = layout.contentSize.height
        let diameter = min(height - 4, floor(min(60, floor(data.fontSize.baseDisplaySize * 60 / 17)) / divisor * data.rgRowStyle.avatarScale))
        let left = params.leftInset + 16
        self.portrait.frame = CGRect(x: left, y: floor((height - diameter) / 2), width: diameter, height: diameter)
        self.portrait.layer.cornerRadius = diameter / 2
        self.portrait.backgroundColor = data.theme.list.itemAccentColor
        self.portrait.image = UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: floor(diameter * 0.52), weight: .medium))
        let x = left + diameter + 8
        let width = max(0, params.width - params.rightInset - x - 16)
        let size = floor(data.fontSize.itemListBaseFontSize * 16 / 17)
        self.nameLabel.text = RGAppStrings.Ray.title
        self.nameLabel.font = .systemFont(ofSize: size, weight: .medium)
        self.nameLabel.textColor = data.theme.list.itemPrimaryTextColor
        self.summaryLabel.text = item.status
        self.summaryLabel.font = .systemFont(ofSize: size - 1)
        self.summaryLabel.textColor = data.theme.chatList.messageTextColor
        let titleHeight = ceil(self.nameLabel.font.lineHeight)
        let summaryHeight = ceil(self.summaryLabel.font.lineHeight)
        let y = floor((height - titleHeight - summaryHeight - 2) / 2)
        self.nameLabel.frame = CGRect(x: x, y: y, width: width, height: titleHeight)
        self.summaryLabel.frame = CGRect(x: x, y: self.nameLabel.frame.maxY + 2, width: width, height: summaryHeight)
        self.hairline.backgroundColor = data.theme.chatList.itemSeparatorColor
        self.hairline.frame = CGRect(x: x, y: height - UIScreenPixel, width: max(0, params.width - x), height: UIScreenPixel)
        self.view.accessibilityLabel = RGAppStrings.Ray.title + ", " + item.status
    }

    override func setHighlighted(_ highlighted: Bool, at point: CGPoint, animated: Bool) {
        super.setHighlighted(highlighted, at: point, animated: animated)
        guard let theme = self.rowTheme else { return }
        self.backgroundColor = highlighted ? theme.chatList.itemHighlightedBackgroundColor : theme.chatList.itemBackgroundColor
    }
}
