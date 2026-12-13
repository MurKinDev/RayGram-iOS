import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import RGCore

/// The anti-delete index inside the account's own Postbox (ItemCache): encrypted like the rest of
/// the account, removed together with it, readable reactively through `combinedView`.
/// Collection ids 120–124 belong to RayGram (upstream uses 0…59, `Namespaces.CachedItemCollection`).
public enum RGAntiDeleteIndexStore {
    static let deletedLogsCollection: Int8 = 120
    static let editedLogsCollection: Int8 = 121
    static let bookmarksCollection: Int8 = 122
    static let archivedCollection: Int8 = 123
    static let summariesCollection: Int8 = 124

    private static func logsCollection(_ kind: RGAntiDeleteLogKind) -> Int8 {
        switch kind {
        case .deleted:
            return RGAntiDeleteIndexStore.deletedLogsCollection
        case .edited:
            return RGAntiDeleteIndexStore.editedLogsCollection
        }
    }

    private static func peerKey(_ peerId: PeerId) -> ValueBoxKey {
        let key = peerId.rgKey
        let result = ValueBoxKey(length: 4 + 8)
        result.setInt32(0, value: key.namespace)
        result.setInt64(4, value: key.id)
        return result
    }

    private static func messageKey(_ id: MessageId) -> ValueBoxKey {
        let key = id.peerId.rgKey
        let result = ValueBoxKey(length: 4 + 8 + 4 + 4)
        result.setInt32(0, value: key.namespace)
        result.setInt64(4, value: key.id)
        result.setInt32(12, value: id.namespace)
        result.setInt32(16, value: id.id)
        return result
    }

    private static func singleKey(_ value: UInt8) -> ValueBoxKey {
        let result = ValueBoxKey(length: 1)
        result.setUInt8(0, value: value)
        return result
    }

    // MARK: Entry ids (also the keys of reactive views)

    public static func logEntryId(kind: RGAntiDeleteLogKind, peerId: PeerId) -> ItemCacheEntryId {
        return ItemCacheEntryId(collectionId: RGAntiDeleteIndexStore.logsCollection(kind), key: RGAntiDeleteIndexStore.peerKey(peerId))
    }

    public static func summaryEntryId(kind: RGAntiDeleteLogKind) -> ItemCacheEntryId {
        return ItemCacheEntryId(collectionId: RGAntiDeleteIndexStore.summariesCollection, key: RGAntiDeleteIndexStore.singleKey(kind.rawValue))
    }

    public static var bookmarksEntryId: ItemCacheEntryId {
        return ItemCacheEntryId(collectionId: RGAntiDeleteIndexStore.bookmarksCollection, key: RGAntiDeleteIndexStore.singleKey(0))
    }

    public static func archivedEntryId(_ id: MessageId) -> ItemCacheEntryId {
        return ItemCacheEntryId(collectionId: RGAntiDeleteIndexStore.archivedCollection, key: RGAntiDeleteIndexStore.messageKey(id))
    }

    // MARK: Read / write (inside a transaction)

    public static func readLog(_ transaction: Transaction, kind: RGAntiDeleteLogKind, peerId: PeerId) -> RGAntiDeletePeerLog {
        guard let entry = transaction.retrieveItemCacheEntry(id: RGAntiDeleteIndexStore.logEntryId(kind: kind, peerId: peerId)) else {
            return RGAntiDeletePeerLog()
        }
        return RGAntiDeletePeerLog(data: entry.data) ?? RGAntiDeletePeerLog()
    }

    static func writeLog(_ transaction: Transaction, kind: RGAntiDeleteLogKind, peerId: PeerId, log: RGAntiDeletePeerLog) {
        let id = RGAntiDeleteIndexStore.logEntryId(kind: kind, peerId: peerId)
        if log.isEmpty {
            transaction.removeItemCacheEntry(id: id)
        } else {
            transaction.putItemCacheEntry(id: id, entry: CodableEntry(data: log.encode()))
        }
    }

    public static func readSummary(_ transaction: Transaction, kind: RGAntiDeleteLogKind) -> RGAntiDeleteSummary {
        guard let entry = transaction.retrieveItemCacheEntry(id: RGAntiDeleteIndexStore.summaryEntryId(kind: kind)) else {
            return RGAntiDeleteSummary()
        }
        return RGAntiDeleteSummary(data: entry.data) ?? RGAntiDeleteSummary()
    }

    static func writeSummary(_ transaction: Transaction, kind: RGAntiDeleteLogKind, summary: RGAntiDeleteSummary) {
        let id = RGAntiDeleteIndexStore.summaryEntryId(kind: kind)
        if summary.peers.isEmpty {
            transaction.removeItemCacheEntry(id: id)
        } else {
            transaction.putItemCacheEntry(id: id, entry: CodableEntry(data: summary.encode()))
        }
    }

    public static func readBookmarks(_ transaction: Transaction) -> RGBookmarkList {
        guard let entry = transaction.retrieveItemCacheEntry(id: RGAntiDeleteIndexStore.bookmarksEntryId) else {
            return RGBookmarkList()
        }
        return RGBookmarkList(data: entry.data) ?? RGBookmarkList()
    }

    static func writeBookmarks(_ transaction: Transaction, list: RGBookmarkList) {
        if list.isEmpty {
            transaction.removeItemCacheEntry(id: RGAntiDeleteIndexStore.bookmarksEntryId)
        } else {
            transaction.putItemCacheEntry(id: RGAntiDeleteIndexStore.bookmarksEntryId, entry: CodableEntry(data: list.encode()))
        }
    }

    /// Bookmarks the list's cap pushed out lose their mark on the message too: a «🔖» that no list
    /// shows would be a bookmark the user can not find.
    static func deactivateBookmarks(_ transaction: Transaction, _ entries: [RGBookmarkEntry], now: Int32) {
        for entry in entries {
            transaction.updateMessage(MessageId(rgKey: entry.message), update: { current in
                let isActive = current.attributes.contains(where: { attribute in
                    return (attribute as? RGBookmarkMessageAttribute)?.isActive == true
                })
                if !isActive {
                    return .skip
                }
                return .update(rgStoreMessage(current, attributes: rgReplacingAttribute(current.attributes, with: RGBookmarkMessageAttribute(title: "", createdAt: now, isActive: false))))
            })
        }
    }

    public static func readArchived(_ transaction: Transaction, id: MessageId) -> RGAntiDeleteArchivedContent? {
        guard let entry = transaction.retrieveItemCacheEntry(id: RGAntiDeleteIndexStore.archivedEntryId(id)) else {
            return nil
        }
        return RGAntiDeleteArchivedContent(data: entry.data)
    }

    static func writeArchived(_ transaction: Transaction, id: MessageId, content: RGAntiDeleteArchivedContent?) {
        let entryId = RGAntiDeleteIndexStore.archivedEntryId(id)
        if let content {
            transaction.putItemCacheEntry(id: entryId, entry: CodableEntry(data: content.encode()))
        } else {
            transaction.removeItemCacheEntry(id: entryId)
        }
    }

    /// Adds entries of one chat and updates the summary. Returns the new summary and what the cap
    /// pushed out (their messages are deleted for real by the caller: nothing lists them anymore).
    @discardableResult
    static func apply(_ transaction: Transaction, kind: RGAntiDeleteLogKind, peerId: PeerId, entries: [RGAntiDeleteLogEntry], summary: inout RGAntiDeleteSummary) -> [RGAntiDeleteLogEntry] {
        var log = RGAntiDeleteIndexStore.readLog(transaction, kind: kind, peerId: peerId)
        let dropped = log.upsert(entries)
        RGAntiDeleteIndexStore.writeLog(transaction, kind: kind, peerId: peerId, log: log)
        summary.update(peer: peerId.rgKey, log: log)
        return dropped
    }

    /// Removes entries of one chat and updates the summary.
    static func remove(_ transaction: Transaction, kind: RGAntiDeleteLogKind, peerId: PeerId, refs: Set<RGAntiDeleteMessageRef>, summary: inout RGAntiDeleteSummary) {
        if refs.isEmpty {
            return
        }
        var log = RGAntiDeleteIndexStore.readLog(transaction, kind: kind, peerId: peerId)
        if log.remove(refs) == 0 {
            return
        }
        RGAntiDeleteIndexStore.writeLog(transaction, kind: kind, peerId: peerId, log: log)
        summary.update(peer: peerId.rgKey, log: log)
    }

    // MARK: Reactive reads (UI)

    public static func summarySignal(postbox: Postbox, kind: RGAntiDeleteLogKind) -> Signal<RGAntiDeleteSummary, NoError> {
        let key = PostboxViewKey.cachedItem(RGAntiDeleteIndexStore.summaryEntryId(kind: kind))
        return postbox.combinedView(keys: [key])
        |> map { views -> RGAntiDeleteSummary in
            guard let view = views.views[key] as? CachedItemView, let value = view.value else {
                return RGAntiDeleteSummary()
            }
            return RGAntiDeleteSummary(data: value.data) ?? RGAntiDeleteSummary()
        }
        |> distinctUntilChanged
    }

    public static func logSignal(postbox: Postbox, kind: RGAntiDeleteLogKind, peerId: PeerId) -> Signal<RGAntiDeletePeerLog, NoError> {
        let key = PostboxViewKey.cachedItem(RGAntiDeleteIndexStore.logEntryId(kind: kind, peerId: peerId))
        return postbox.combinedView(keys: [key])
        |> map { views -> RGAntiDeletePeerLog in
            guard let view = views.views[key] as? CachedItemView, let value = view.value else {
                return RGAntiDeletePeerLog()
            }
            return RGAntiDeletePeerLog(data: value.data) ?? RGAntiDeletePeerLog()
        }
        |> distinctUntilChanged
    }

    public static func bookmarksSignal(postbox: Postbox) -> Signal<RGBookmarkList, NoError> {
        let key = PostboxViewKey.cachedItem(RGAntiDeleteIndexStore.bookmarksEntryId)
        return postbox.combinedView(keys: [key])
        |> map { views -> RGBookmarkList in
            guard let view = views.views[key] as? CachedItemView, let value = view.value else {
                return RGBookmarkList()
            }
            return RGBookmarkList(data: value.data) ?? RGBookmarkList()
        }
        |> distinctUntilChanged
    }
}
