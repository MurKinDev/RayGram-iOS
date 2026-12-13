import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import RGCore

/// User actions and maintenance over the kept data of one account. Every function returns a
/// signal that does its Postbox work in transactions sized by chat (never one transaction for
/// everything) and touches files only on the anti-delete queue.
public enum RGAntiDeleteOperations {
    private static func now() -> Int32 {
        return Int32(Date().timeIntervalSince1970)
    }

    /// Runs the signals one after another; completes after the last one.
    private static func sequence(_ signals: [Signal<Void, NoError>]) -> Signal<Never, NoError> {
        var result: Signal<Never, NoError> = .complete()
        for signal in signals {
            result = result |> then(signal |> ignoreValues)
        }
        return result
    }

    /// One value, computed when `work` completes.
    private static func value<T>(after work: Signal<Never, NoError>, _ make: @escaping () -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            return work.start(completed: {
                subscriber.putNext(make())
                subscriber.putCompletion()
            })
        }
    }

    // MARK: Bookmarks

    /// Sets (`title != nil`) or removes the bookmark of a message.
    public static func setBookmark(postbox: Postbox, accountId: AccountRecordId, messageId: MessageId, title: String?) -> Signal<Never, NoError> {
        let now = RGAntiDeleteOperations.now()
        return postbox.transaction { transaction -> Set<PeerId> in
            guard let message = transaction.getMessage(messageId) else {
                return Set(RGAntiDeleteIndexStore.readBookmarks(transaction).entries.map { PeerId(rgKey: $0.message.peer) })
            }
            let attribute = RGBookmarkMessageAttribute(title: title ?? "", createdAt: now, isActive: title != nil)
            transaction.updateMessage(messageId, update: { current in
                return .update(rgStoreMessage(current, attributes: rgReplacingAttribute(current.attributes, with: attribute)))
            })
            var list = RGAntiDeleteIndexStore.readBookmarks(transaction)
            if let title {
                let evicted = list.set(RGBookmarkEntry(message: messageId.rgKey, threadId: message.threadId, title: title, createdAt: now, messageDate: message.timestamp))
                RGAntiDeleteIndexStore.deactivateBookmarks(transaction, evicted, now: now)
            } else {
                list.remove([messageId.rgKey])
            }
            RGAntiDeleteIndexStore.writeBookmarks(transaction, list: list)
            return Set(list.entries.map { PeerId(rgKey: $0.message.peer) })
        }
        |> map { peers -> Void in
            RGAntiDeleteAccounts.shared.updateBookmarkPeers(account: accountId, peers: peers)
            return Void()
        }
        |> ignoreValues
    }

    /// Removes bookmark entries whose messages are gone (the list screen does it on open).
    public static func reconcileBookmarks(postbox: Postbox, accountId: AccountRecordId) -> Signal<Never, NoError> {
        return postbox.transaction { transaction -> Set<PeerId> in
            var list = RGAntiDeleteIndexStore.readBookmarks(transaction)
            let ids = Set(list.entries.map { MessageId(rgKey: $0.message) })
            let stored = transaction.filterStoredMessageIds(ids)
            let missing = ids.subtracting(stored)
            if !missing.isEmpty {
                list.remove(Set(missing.map(\.rgKey)))
                RGAntiDeleteIndexStore.writeBookmarks(transaction, list: list)
            }
            return Set(list.entries.map { PeerId(rgKey: $0.message.peer) })
        }
        |> map { peers -> Void in
            RGAntiDeleteAccounts.shared.updateBookmarkPeers(account: accountId, peers: peers)
            return Void()
        }
        |> ignoreValues
    }

    // MARK: Local edit

    /// Sets (`text != nil`) or resets the local edit of a message.
    public static func setLocalEdit(postbox: Postbox, messageId: MessageId, text: String?, entities: [MessageTextEntity]) -> Signal<Never, NoError> {
        let now = RGAntiDeleteOperations.now()
        return postbox.transaction { transaction -> Void in
            transaction.updateMessage(messageId, update: { current in
                let attribute = RGLocalEditMessageAttribute(text: text ?? "", entities: text == nil ? [] : entities, date: now, isActive: text != nil)
                return .update(rgStoreMessage(current, attributes: rgReplacingAttribute(current.attributes, with: attribute)))
            })
        }
        |> ignoreValues
    }

    // MARK: Deleted messages

    /// «Удалить у себя»: kept messages go for real (local only) and leave the index.
    public static func deleteKept(postbox: Postbox, accountId: AccountRecordId, messageIds: [MessageId]) -> Signal<Never, NoError> {
        let byPeer = Dictionary(grouping: messageIds, by: { $0.peerId })
        var signals: [Signal<Void, NoError>] = []
        for (peerId, ids) in byPeer {
            signals.append(postbox.transaction { transaction -> [RGAntiDeleteLogKind: RGAntiDeleteSummary] in
                rgDeleteKeptMessages(transaction, postbox: postbox, ids: ids)
                var summaries: [RGAntiDeleteLogKind: RGAntiDeleteSummary] = [:]
                let refs = Set(ids.map { RGAntiDeleteMessageRef(namespace: $0.namespace, id: $0.id) })
                for kind in RGAntiDeleteLogKind.allCases {
                    var summary = RGAntiDeleteIndexStore.readSummary(transaction, kind: kind)
                    RGAntiDeleteIndexStore.remove(transaction, kind: kind, peerId: peerId, refs: refs, summary: &summary)
                    RGAntiDeleteIndexStore.writeSummary(transaction, kind: kind, summary: summary)
                    summaries[kind] = summary
                }
                for id in ids {
                    RGAntiDeleteIndexStore.writeArchived(transaction, id: id, content: nil)
                }
                return summaries
            }
            |> map { summaries -> Void in
                RGAntiDeleteAccounts.shared.updateSummaries(account: accountId, summaries, flushedPeers: [])
                return Void()
            })
        }
        return RGAntiDeleteOperations.sequence(signals)
    }

    /// Drops the saved versions of some messages (their entries leave the edited history).
    public static func removeEditHistory(postbox: Postbox, accountId: AccountRecordId, messageIds: [MessageId]) -> Signal<Never, NoError> {
        let byPeer = Dictionary(grouping: messageIds, by: { $0.peerId })
        var signals: [Signal<Void, NoError>] = []
        for (peerId, ids) in byPeer {
            signals.append(postbox.transaction { transaction -> RGAntiDeleteSummary in
                for id in ids {
                    rgClearEditHistory(transaction, id: id)
                }
                var summary = RGAntiDeleteIndexStore.readSummary(transaction, kind: .edited)
                RGAntiDeleteIndexStore.remove(transaction, kind: .edited, peerId: peerId, refs: Set(ids.map { RGAntiDeleteMessageRef(namespace: $0.namespace, id: $0.id) }), summary: &summary)
                RGAntiDeleteIndexStore.writeSummary(transaction, kind: .edited, summary: summary)
                return summary
            }
            |> map { summary -> Void in
                RGAntiDeleteAccounts.shared.updateSummaries(account: accountId, [.edited: summary], flushedPeers: [])
                return Void()
            })
        }
        return RGAntiDeleteOperations.sequence(signals)
    }

    /// Clears a history: the deleted one deletes the kept messages for real; the edited one
    /// drops the saved versions (not the local edits, not the reactions). One transaction per chat.
    public static func clear(postbox: Postbox, accountId: AccountRecordId, kind: RGAntiDeleteLogKind, peerIds: [PeerId]? = nil) -> Signal<Never, NoError> {
        return postbox.transaction { transaction -> [PeerId] in
            if let peerIds {
                return peerIds
            }
            return RGAntiDeleteIndexStore.readSummary(transaction, kind: kind).peers.keys.map { PeerId(rgKey: $0) }
        }
        |> mapToSignal { peerIds -> Signal<Never, NoError> in
            var signals: [Signal<Void, NoError>] = []
            for peerId in peerIds {
                signals.append(postbox.transaction { transaction -> RGAntiDeleteSummary in
                    let log = RGAntiDeleteIndexStore.readLog(transaction, kind: kind, peerId: peerId)
                    RGAntiDeleteOperations.dropEntries(transaction, postbox: postbox, kind: kind, peerId: peerId, entries: log.entries)
                    RGAntiDeleteIndexStore.writeLog(transaction, kind: kind, peerId: peerId, log: RGAntiDeletePeerLog())
                    var summary = RGAntiDeleteIndexStore.readSummary(transaction, kind: kind)
                    summary.remove(peer: peerId.rgKey)
                    RGAntiDeleteIndexStore.writeSummary(transaction, kind: kind, summary: summary)
                    return summary
                }
                |> map { summary -> Void in
                    RGAntiDeleteAccounts.shared.updateSummaries(account: accountId, [kind: summary], flushedPeers: [peerId])
                    return Void()
                })
            }
            return RGAntiDeleteOperations.sequence(signals)
        }
    }

    /// What dropping index entries means for their messages.
    private static func dropEntries(_ transaction: Transaction, postbox: Postbox, kind: RGAntiDeleteLogKind, peerId: PeerId, entries: [RGAntiDeleteLogEntry]) {
        switch kind {
        case .deleted:
            var ids: [MessageId] = []
            for entry in entries {
                let id = MessageId(peerId: peerId, namespace: entry.namespace, id: entry.id)
                if entry.isArchiveOnly {
                    RGAntiDeleteIndexStore.writeArchived(transaction, id: id, content: nil)
                } else {
                    ids.append(id)
                }
            }
            rgDeleteKeptMessages(transaction, postbox: postbox, ids: ids)
        case .edited:
            for entry in entries {
                rgClearEditHistory(transaction, id: MessageId(peerId: peerId, namespace: entry.namespace, id: entry.id))
            }
        }
    }

    /// Drops index entries whose messages no longer exist (deleted by the user, chat removed).
    public static func reconcile(postbox: Postbox, accountId: AccountRecordId, kind: RGAntiDeleteLogKind, peerId: PeerId) -> Signal<Never, NoError> {
        return postbox.transaction { transaction -> RGAntiDeleteSummary? in
            var log = RGAntiDeleteIndexStore.readLog(transaction, kind: kind, peerId: peerId)
            var ids = Set<MessageId>()
            for entry in log.entries where !entry.isArchiveOnly {
                ids.insert(MessageId(peerId: peerId, namespace: entry.namespace, id: entry.id))
            }
            let missing = ids.subtracting(transaction.filterStoredMessageIds(ids))
            if missing.isEmpty {
                return nil
            }
            log.remove(Set(missing.map { RGAntiDeleteMessageRef(namespace: $0.namespace, id: $0.id) }))
            RGAntiDeleteIndexStore.writeLog(transaction, kind: kind, peerId: peerId, log: log)
            var summary = RGAntiDeleteIndexStore.readSummary(transaction, kind: kind)
            summary.update(peer: peerId.rgKey, log: log)
            RGAntiDeleteIndexStore.writeSummary(transaction, kind: kind, summary: summary)
            return summary
        }
        |> map { summary -> Void in
            if let summary {
                RGAntiDeleteAccounts.shared.updateSummaries(account: accountId, [kind: summary], flushedPeers: [])
            }
            return Void()
        }
        |> ignoreValues
    }

    /// Age limit («Автоочистка») for one account: entries older than `cutoff` go, chat by chat.
    public static func prune(postbox: Postbox, accountId: AccountRecordId, cutoff: Int32) -> Signal<Never, NoError> {
        var signals: [Signal<Void, NoError>] = []
        for kind in RGAntiDeleteLogKind.allCases {
            signals.append(postbox.transaction { transaction -> [PeerId] in
                let summary = RGAntiDeleteIndexStore.readSummary(transaction, kind: kind)
                return summary.peers.keys.map { PeerId(rgKey: $0) }
            }
            |> mapToSignal { peerIds -> Signal<Void, NoError> in
                var perPeer: [Signal<Void, NoError>] = []
                for peerId in peerIds {
                    perPeer.append(postbox.transaction { transaction -> RGAntiDeleteSummary? in
                        var log = RGAntiDeleteIndexStore.readLog(transaction, kind: kind, peerId: peerId)
                        let removed = log.prune(olderThan: cutoff)
                        if removed.isEmpty {
                            return nil
                        }
                        RGAntiDeleteOperations.dropEntries(transaction, postbox: postbox, kind: kind, peerId: peerId, entries: removed)
                        RGAntiDeleteIndexStore.writeLog(transaction, kind: kind, peerId: peerId, log: log)
                        var summary = RGAntiDeleteIndexStore.readSummary(transaction, kind: kind)
                        summary.update(peer: peerId.rgKey, log: log)
                        RGAntiDeleteIndexStore.writeSummary(transaction, kind: kind, summary: summary)
                        return summary
                    }
                    |> map { summary -> Void in
                        if let summary {
                            RGAntiDeleteAccounts.shared.updateSummaries(account: accountId, [kind: summary], flushedPeers: [])
                        }
                        return Void()
                    })
                }
                return RGAntiDeleteOperations.sequence(perPeer)
                |> map { _ -> Void in }
            })
        }
        return RGAntiDeleteOperations.sequence(signals)
    }

    /// The age limit for every running account (foreground task).
    public static func pruneAllAccounts() -> Signal<Never, NoError> {
        let retention = RGAntiDeleteRetention(settingValue: RGAntiDeleteSettings.autoClear.value)
        guard let cutoff = retention.cutoff(now: RGAntiDeleteOperations.now()) else {
            return .complete()
        }
        var result: Signal<Never, NoError> = .complete()
        for state in RGAntiDeleteAccounts.shared.allStates() {
            if let postbox = state.postbox {
                result = result |> then(RGAntiDeleteOperations.prune(postbox: postbox, accountId: state.id, cutoff: cutoff))
            }
        }
        return result
    }

    // MARK: Export / import

    /// What the export collects, chat by chat. One transaction per chat appends its whole batch; the
    /// transactions run one after another, so the arrays grow in place (no copy of everything
    /// collected so far on every record, which kept the Postbox queue busy on a big archive).
    private final class RGAntiDeleteExportAccumulator {
        var deleted: [RGAntiDeleteExportFile.Deleted] = []
        var edited: [RGAntiDeleteExportFile.Edited] = []
    }

    /// The histories of an account (secret chats excluded), built chat by chat.
    public static func export(postbox: Postbox, accountId: AccountRecordId) -> Signal<Data?, NoError> {
        let collected = Atomic<RGAntiDeleteExportAccumulator>(value: RGAntiDeleteExportAccumulator())
        let peersSignal = postbox.transaction { transaction -> [(RGAntiDeleteLogKind, PeerId)] in
            var result: [(RGAntiDeleteLogKind, PeerId)] = []
            for kind in RGAntiDeleteLogKind.allCases {
                for peer in RGAntiDeleteIndexStore.readSummary(transaction, kind: kind).peers.keys.sorted() where !RGAntiDeleteExportFile.isSecretChat(peer) {
                    result.append((kind, PeerId(rgKey: peer)))
                }
            }
            return result
        }
        return peersSignal
        |> mapToSignal { items -> Signal<Data?, NoError> in
            var signals: [Signal<Void, NoError>] = []
            for (kind, peerId) in items {
                signals.append(postbox.transaction { transaction -> Void in
                    let log = RGAntiDeleteIndexStore.readLog(transaction, kind: kind, peerId: peerId)
                    var deleted: [RGAntiDeleteExportFile.Deleted] = []
                    var edited: [RGAntiDeleteExportFile.Edited] = []
                    for entry in log.entries {
                        let id = MessageId(peerId: peerId, namespace: entry.namespace, id: entry.id)
                        switch kind {
                        case .deleted:
                            if let item = RGAntiDeleteOperations.exportDeleted(transaction, id: id, entry: entry) {
                                deleted.append(item)
                            }
                        case .edited:
                            if let message = transaction.getMessage(id), let history = RGAntiDeleteMessageState(attributes: message.attributes).history {
                                edited.append(RGAntiDeleteExportFile.Edited(message: id.rgKey, thread: message.threadId, author: message.author.flatMap { EnginePeer($0).debugDisplayTitle }, current: message.text, versions: history.versions.map { RGAntiDeleteExportFile.Version(text: $0.text, date: $0.date) }))
                            }
                        }
                    }
                    if !deleted.isEmpty || !edited.isEmpty {
                        collected.with { accumulator in
                            accumulator.deleted.append(contentsOf: deleted)
                            accumulator.edited.append(contentsOf: edited)
                        }
                    }
                })
            }
            return RGAntiDeleteOperations.value(after: RGAntiDeleteOperations.sequence(signals), {
                return collected.with { accumulator in
                    return (accumulator.deleted, accumulator.edited)
                }
            })
            // The file is encoded off the Postbox queue (the last transaction completes there).
            |> deliverOn(Queue.concurrentDefaultQueue())
            |> map { value -> Data? in
                let file = RGAntiDeleteExportFile(account: accountId.rg, exportedAt: RGAntiDeleteOperations.now(), deleted: value.0, edited: value.1)
                return file.encode()
            }
        }
    }

    private static func exportDeleted(_ transaction: Transaction, id: MessageId, entry: RGAntiDeleteLogEntry) -> RGAntiDeleteExportFile.Deleted? {
        if let message = transaction.getMessage(id) {
            var username: String?
            if let author = message.author {
                username = EnginePeer(author).addressName
            }
            return RGAntiDeleteExportFile.Deleted(message: id.rgKey, thread: message.threadId, date: message.timestamp, deletedAt: entry.time, author: message.author.flatMap { EnginePeer($0).debugDisplayTitle }, username: username, text: message.text, media: rgAntiDeleteMediaToken(message.media))
        }
        if let content = RGAntiDeleteIndexStore.readArchived(transaction, id: id) {
            return RGAntiDeleteExportFile.Deleted(message: id.rgKey, thread: entry.threadId, date: content.date, deletedAt: content.deletedAt, author: content.authorName, username: content.authorUsername, text: content.text, media: content.mediaDescription)
        }
        return nil
    }

    public struct ImportResult: Equatable {
        public var added: Int
        public var skipped: Int
    }

    /// Adds archive entries from an export file. A message that is still in the chat is never
    /// marked as deleted; versions are added only to the message the file describes (same text).
    public static func importFile(postbox: Postbox, accountId: AccountRecordId, file: RGAntiDeleteExportFile) -> Signal<ImportResult, NoError> {
        let result = Atomic<ImportResult>(value: ImportResult(added: 0, skipped: 0))
        var signals: [Signal<Void, NoError>] = []
        let deletedByPeer = Dictionary(grouping: file.deleted, by: { $0.message.peer })
        for (peer, items) in deletedByPeer {
            let peerId = PeerId(rgKey: peer)
            signals.append(postbox.transaction { transaction -> RGAntiDeleteSummary in
                var entries: [RGAntiDeleteLogEntry] = []
                var skipped = 0
                for item in items {
                    let id = MessageId(rgKey: item.message)
                    if transaction.getMessage(id) != nil || RGAntiDeleteIndexStore.readArchived(transaction, id: id) != nil {
                        skipped += 1
                        continue
                    }
                    RGAntiDeleteIndexStore.writeArchived(transaction, id: id, content: RGAntiDeleteArchivedContent(date: item.date, deletedAt: item.deletedAt, authorName: item.author, authorUsername: item.username, text: item.text, mediaDescription: item.media))
                    entries.append(RGAntiDeleteLogEntry(namespace: id.namespace, id: id.id, threadId: item.thread, time: item.deletedAt, source: RGAntiDeleteSource.imported.rawValue, isArchiveOnly: true))
                }
                var summary = RGAntiDeleteIndexStore.readSummary(transaction, kind: .deleted)
                RGAntiDeleteIndexStore.apply(transaction, kind: .deleted, peerId: peerId, entries: entries, summary: &summary)
                RGAntiDeleteIndexStore.writeSummary(transaction, kind: .deleted, summary: summary)
                let added = entries.count
                let _ = result.modify { value in
                    return ImportResult(added: value.added + added, skipped: value.skipped + skipped)
                }
                return summary
            }
            |> map { summary -> Void in
                RGAntiDeleteAccounts.shared.updateSummaries(account: accountId, [.deleted: summary], flushedPeers: [])
                return Void()
            })
        }
        let editedByPeer = Dictionary(grouping: file.edited, by: { $0.message.peer })
        for (peer, items) in editedByPeer {
            let peerId = PeerId(rgKey: peer)
            signals.append(postbox.transaction { transaction -> RGAntiDeleteSummary in
                var entries: [RGAntiDeleteLogEntry] = []
                var skipped = 0
                for item in items {
                    let id = MessageId(rgKey: item.message)
                    guard let message = transaction.getMessage(id), message.text == item.current, RGAntiDeleteMessageState(attributes: message.attributes).history == nil, !item.versions.isEmpty else {
                        skipped += 1
                        continue
                    }
                    let history = RGEditHistoryMessageAttribute(versions: item.versions.map { RGEditVersion(text: $0.text, entities: [], date: $0.date, mediaDescription: nil) })
                    transaction.updateMessage(id, update: { current in
                        return .update(rgStoreMessage(current, attributes: rgReplacingAttribute(current.attributes, with: history)))
                    })
                    entries.append(RGAntiDeleteLogEntry(namespace: id.namespace, id: id.id, threadId: message.threadId, time: item.versions.last?.date ?? message.timestamp, count: Int32(history.versions.count), isOutgoing: !message.flags.contains(.Incoming)))
                }
                var summary = RGAntiDeleteIndexStore.readSummary(transaction, kind: .edited)
                RGAntiDeleteIndexStore.apply(transaction, kind: .edited, peerId: peerId, entries: entries, summary: &summary)
                RGAntiDeleteIndexStore.writeSummary(transaction, kind: .edited, summary: summary)
                let added = entries.count
                let _ = result.modify { value in
                    return ImportResult(added: value.added + added, skipped: value.skipped + skipped)
                }
                return summary
            }
            |> map { summary -> Void in
                RGAntiDeleteAccounts.shared.updateSummaries(account: accountId, [.edited: summary], flushedPeers: [])
                return Void()
            })
        }
        return RGAntiDeleteOperations.value(after: RGAntiDeleteOperations.sequence(signals), {
            return result.with { $0 }
        })
    }
}
