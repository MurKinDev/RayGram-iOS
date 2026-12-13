import Foundation
import XCTest
import RGCore

final class RGAntiDeleteIndexTests: XCTestCase {
    private func entry(_ id: Int32, time: Int32, namespace: Int32 = 0, count: Int32 = 0, thread: Int64? = nil) -> RGAntiDeleteLogEntry {
        return RGAntiDeleteLogEntry(namespace: namespace, id: id, threadId: thread, time: time, source: RGAntiDeleteSource.remote.rawValue, count: count)
    }

    func testUpsertKeepsOneEntryPerMessageInTimeOrder() {
        var log = RGAntiDeletePeerLog()
        log.upsert([self.entry(3, time: 30), self.entry(1, time: 10)])
        log.upsert([self.entry(2, time: 20), self.entry(1, time: 40, count: 2)])
        XCTAssertEqual(log.entries.map(\.id), [2, 3, 1])
        XCTAssertEqual(log.entries.last?.count, 2)
        XCTAssertEqual(log.lastTime, 40)
        XCTAssertTrue(log.contains(RGAntiDeleteMessageRef(namespace: 0, id: 3)))
        XCTAssertFalse(log.contains(RGAntiDeleteMessageRef(namespace: 1, id: 3)))
    }

    func testNamespacesDoNotCollide() {
        // A secret chat has outgoing (Local) and incoming (SecretIncoming) messages with equal ids.
        var log = RGAntiDeletePeerLog()
        log.upsert([self.entry(5, time: 1, namespace: 1), self.entry(5, time: 2, namespace: 2)])
        XCTAssertEqual(log.count, 2)
        log.remove([RGAntiDeleteMessageRef(namespace: 1, id: 5)])
        XCTAssertEqual(log.entries.map(\.namespace), [2])
    }

    func testCapDropsTheOldestAndReportsThem() {
        var log = RGAntiDeletePeerLog()
        let dropped = log.upsert((1 ... 10).map { self.entry($0, time: $0) }, limit: 4)
        XCTAssertEqual(log.entries.map(\.id), [7, 8, 9, 10])
        XCTAssertEqual(dropped.map(\.id), [1, 2, 3, 4, 5, 6])
    }

    func testPruneRemovesOnlyOlderEntries() {
        var log = RGAntiDeletePeerLog(entries: (1 ... 5).map { self.entry($0, time: $0 * 100) })
        XCTAssertEqual(log.prune(olderThan: 100), [])
        let removed = log.prune(olderThan: 350)
        XCTAssertEqual(removed.map(\.id), [1, 2, 3])
        XCTAssertEqual(log.entries.map(\.id), [4, 5])
        XCTAssertEqual(log.prune(olderThan: 10_000).count, 2)
        XCTAssertTrue(log.isEmpty)
    }

    func testPagesAreNewestFirst() {
        let log = RGAntiDeletePeerLog(entries: (1 ... 7).map { self.entry($0, time: $0) })
        XCTAssertEqual(log.newestFirst(offset: 0, limit: 3).map(\.id), [7, 6, 5])
        XCTAssertEqual(log.newestFirst(offset: 3, limit: 3).map(\.id), [4, 3, 2])
        XCTAssertEqual(log.newestFirst(offset: 6, limit: 3).map(\.id), [1])
        XCTAssertEqual(log.newestFirst(offset: 9, limit: 3), [])
    }

    func testLogRoundTripAndDamagedData() {
        let log = RGAntiDeletePeerLog(entries: [
            self.entry(1, time: 10, thread: 77),
            RGAntiDeleteLogEntry(namespace: 2, id: -3, threadId: nil, time: 11, source: 6, count: 0, isOutgoing: true, isArchiveOnly: true),
            self.entry(9, time: 12, count: 4)
        ])
        let data = log.encode()
        XCTAssertEqual(RGAntiDeletePeerLog(data: data), log)
        XCTAssertNil(RGAntiDeletePeerLog(data: data.prefix(data.count - 3)))
        XCTAssertNil(RGAntiDeletePeerLog(data: Data([9, 0, 0, 0, 0])))
        XCTAssertNil(RGAntiDeletePeerLog(data: Data()))
    }

    func testSummaryFollowsLogs() {
        let peerA = RGPeerKey(namespace: 0, id: 100)!
        let peerB = RGPeerKey(namespace: 2, id: 200)!
        var summary = RGAntiDeleteSummary()
        summary.update(peer: peerA, log: RGAntiDeletePeerLog(entries: [self.entry(1, time: 50), self.entry(2, time: 60)]))
        summary.update(peer: peerB, log: RGAntiDeletePeerLog(entries: [self.entry(1, time: 70)]))
        XCTAssertEqual(summary.totalCount, 3)
        XCTAssertEqual(summary.count(for: peerA), 2)
        XCTAssertEqual(summary.sortedPeers.map { $0.peer }, [peerB, peerA])
        XCTAssertEqual(RGAntiDeleteSummary(data: summary.encode()), summary)
        summary.update(peer: peerB, log: RGAntiDeletePeerLog())
        XCTAssertEqual(summary.count(for: peerB), 0)
        XCTAssertEqual(summary.peers.count, 1)
    }

    func testArchivedContentRoundTrip() {
        let content = RGAntiDeleteArchivedContent(date: 1, deletedAt: 2, authorName: "Анна", authorUsername: nil, text: "привет 👋", mediaDescription: "photo")
        XCTAssertEqual(RGAntiDeleteArchivedContent(data: content.encode()), content)
    }

    func testBookmarkListOrderAndFilter() {
        let peer = RGPeerKey(namespace: 0, id: 1)!
        let other = RGPeerKey(namespace: 0, id: 2)!
        var list = RGBookmarkList()
        list.set(RGBookmarkEntry(message: RGMessageKey(peer: peer, namespace: 0, id: 20), threadId: nil, title: "b", createdAt: 1, messageDate: 200))
        list.set(RGBookmarkEntry(message: RGMessageKey(peer: peer, namespace: 0, id: 10), threadId: 5, title: "a", createdAt: 2, messageDate: 100))
        list.set(RGBookmarkEntry(message: RGMessageKey(peer: other, namespace: 0, id: 1), threadId: nil, title: "c", createdAt: 3, messageDate: 50))
        XCTAssertEqual(list.entries.map(\.title), ["c", "a", "b"])
        XCTAssertEqual(list.entries(peer: peer, threadId: nil).map(\.title), ["a", "b"])
        XCTAssertEqual(list.entries(peer: peer, threadId: 5).map(\.title), ["a"])
        // Setting again replaces, removing works by message.
        list.set(RGBookmarkEntry(message: RGMessageKey(peer: peer, namespace: 0, id: 20), threadId: nil, title: "b2", createdAt: 4, messageDate: 200))
        XCTAssertEqual(list.entries.count, 3)
        XCTAssertEqual(list.entries.first?.title, "b2")
        XCTAssertEqual(list.remove([RGMessageKey(peer: other, namespace: 0, id: 1)]), 1)
        XCTAssertEqual(RGBookmarkList(data: list.encode()), list)
    }

    func testBookmarkListReportsEvictedEntries() {
        let peer = RGPeerKey(namespace: 0, id: 1)!
        var list = RGBookmarkList()
        for id in 1 ... Int32(RGBookmarkList.maximumCount) {
            XCTAssertEqual(list.set(RGBookmarkEntry(message: RGMessageKey(peer: peer, namespace: 0, id: id), threadId: nil, title: "", createdAt: id, messageDate: id)), [])
        }
        // Re-setting one already in the list evicts nothing.
        XCTAssertEqual(list.set(RGBookmarkEntry(message: RGMessageKey(peer: peer, namespace: 0, id: 1), threadId: nil, title: "again", createdAt: 0, messageDate: 1)), [])
        // The next new one pushes out the oldest (now id 2) and says so.
        let evicted = list.set(RGBookmarkEntry(message: RGMessageKey(peer: peer, namespace: 0, id: 5000), threadId: nil, title: "", createdAt: 5000, messageDate: 5000))
        XCTAssertEqual(evicted.map(\.message.id), [2])
        XCTAssertEqual(list.entries.count, RGBookmarkList.maximumCount)
        XCTAssertNil(list.entry(for: RGMessageKey(peer: peer, namespace: 0, id: 2)))
    }

    func testInboxRecordRoundTrip() {
        let record = RGAntiDeleteInboxRecord(account: RGAccountID(rawValue: -42), kind: .edited, peer: RGPeerKey(namespace: 3, id: 99)!, entries: [self.entry(4, time: 9, namespace: 2, count: 3)])
        XCTAssertEqual(RGAntiDeleteInboxRecord(data: record.encode()), record)
        let empty = RGAntiDeleteInboxRecord(account: RGAccountID(rawValue: 1), kind: .deleted, peer: RGPeerKey(namespace: 3, id: 1)!, entries: [])
        XCTAssertEqual(RGAntiDeleteInboxRecord(data: empty.encode()), empty)
        XCTAssertNil(RGAntiDeleteInboxRecord(data: Data([2, 1, 2, 3])))
    }

    func testRetention() {
        XCTAssertNil(RGAntiDeleteRetention.never.cutoff(now: 1_000_000))
        XCTAssertEqual(RGAntiDeleteRetention.day.cutoff(now: 1_000_000), 1_000_000 - 86_400)
        XCTAssertEqual(RGAntiDeleteRetention(settingValue: "garbage"), .never)
        XCTAssertEqual(RGAntiDeleteRetention.fromLegacyHours(0), .never)
        XCTAssertEqual(RGAntiDeleteRetention.fromLegacyHours(6), .day)
        XCTAssertEqual(RGAntiDeleteRetention.fromLegacyHours(48), .week)
        XCTAssertEqual(RGAntiDeleteRetention.fromLegacyHours(168), .week)
    }
}
