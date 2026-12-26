import Foundation
import XCTest
import RayContracts

final class RayArchiveTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ray-archive-" + UUID().uuidString, isDirectory: true)
    private let account = RayAccountID("A")
    private let key = Data(repeating: 7, count: 48)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.directory)
    }

    private func open() throws -> RayStorage {
        return try RayStorage.open(accountID: self.account, basePath: self.directory.path, key: self.key)
    }

    private func profile(_ id: String, _ baseURL: String) -> RayProfile {
        return RayProfile(id: RayProfileID(id), name: id, baseURL: baseURL, model: "test",
                          streaming: true, toolsMode: .auto, temperature: nil, maxOutputTokens: nil, systemPrompt: "", maxIterations: 4)
    }

    private func session(_ id: String, profile: RayProfile) -> RaySession {
        return RaySession(id: RaySessionID(id), title: "Dialog " + id, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                          updatedAt: Date(timeIntervalSince1970: 1_700_000_000), retention: .persistent, messageCount: 0,
                          profileID: profile.id, baseURL: profile.baseURL)
    }

    private func compact(_ storage: RayStorage, sessionID: String, texts: [String], summary: String) async throws {
        let id = RaySessionID(sessionID)
        for (index, text) in texts.enumerated() {
            let message = RayMessage.user(text, sequence: RayMessageSequence(Int64(index)), at: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)))
            try await storage.appendMessage(message, to: id)
        }
        let original = try await storage.messages(in: id)
        let archive = Array(original.prefix(texts.count))
        let summaryText = summary
        let summaryMessage = RayMessage.assistant(
            text: "[conversation summary]\n" + summaryText,
            toolCalls: [],
            reasoning: nil,
            sequence: RayMessageSequence(Int64(texts.count)),
            at: Date(timeIntervalSince1970: 1_700_001_000)
        )
        let commit = RayCompactionCommit(
            sessionID: id,
            expectedActiveCount: original.count,
            compactedThrough: RayMessageSequence(Int64(texts.count - 1)),
            archiveMessages: archive,
            summaryMessage: summaryMessage,
            summaryText: summaryText
        )
        let committed = try await storage.applyCompaction(commit)
        XCTAssertTrue(committed)
    }

    private func seed(_ storage: RayStorage) async throws -> (RayProfile, RayProfile) {
        let a = self.profile("A", "https://a.example/v1")
        let b = self.profile("B", "https://b.example/v1")
        try await storage.saveProfile(a)
        try await storage.saveProfile(b)
        try await storage.createSession(self.session("panel-v2-aaaa-1", profile: a))
        try await storage.createSession(self.session("panel-v2-bbbb-2", profile: a))
        try await storage.createSession(self.session("panel-v2-aaaa-3", profile: b))
        try await storage.createSession(self.session("ordinary", profile: a))
        try await self.compact(storage, sessionID: "panel-v2-aaaa-1",
                               texts: ["Проект Феникс использует PostgreSQL 16", "Встреча с Сашей в пятницу"],
                               summary: "Сводка: Феникс, PostgreSQL 16 и пятница")
        try await self.compact(storage, sessionID: "panel-v2-bbbb-2",
                               texts: ["Феникс в другом разрешённом префиксе"], summary: "Феникс summary")
        try await self.compact(storage, sessionID: "panel-v2-aaaa-3",
                               texts: ["Феникс в другом профиле"], summary: "Феникс profile")
        try await self.compact(storage, sessionID: "ordinary",
                               texts: ["Феникс вне префикса"], summary: "Феникс legacy")
        return (a, b)
    }

    func testScopedSearchIsolatesProfileAddressAndPrefix() async throws {
        let storage = try self.open()
        defer { storage.close() }
        let (a, b) = try await self.seed(storage)
        let scope = RayArchiveScope(accountID: self.account, profileID: a.id, baseURL: "https://a.example/v1", sessionPrefix: "panel-v2-aaaa-")
        let hits = try await storage.searchRayArchive(query: "Какая БД у Феникса?", scope: scope, limit: 8)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.allSatisfy { $0.reference.sessionID == RaySessionID("panel-v2-aaaa-1") })
        XCTAssertTrue(hits.contains(where: { $0.role == .user && $0.snippet.contains("PostgreSQL 16") }))
        XCTAssertTrue(hits.contains(where: { $0.reference.sequence == RayMessageSequence(2) && $0.snippet.contains("Сводка") }))
        let morphHits = try await storage.searchRayArchive(query: "Феникса", scope: scope, limit: 1)
        XCTAssertEqual(morphHits.count, 1)
        let blankHits = try await storage.searchRayArchive(query: "   ", scope: scope, limit: 8)
        XCTAssertTrue(blankHits.isEmpty)
        let punctuationHits = try await storage.searchRayArchive(query: "!!!", scope: scope, limit: 8)
        XCTAssertTrue(punctuationHits.isEmpty)

        let otherPrefix = RayArchiveScope(accountID: self.account, profileID: a.id, baseURL: "https://a.example/v1", sessionPrefix: "panel-v2-bbbb-")
        let otherHits = try await storage.searchRayArchive(query: "Феникс", scope: otherPrefix, limit: 8)
        XCTAssertFalse(otherHits.isEmpty)
        XCTAssertTrue(otherHits.allSatisfy { $0.reference.sessionID == RaySessionID("panel-v2-bbbb-2") })

        let otherProfile = RayArchiveScope(accountID: self.account, profileID: b.id, baseURL: "https://b.example/v1", sessionPrefix: "panel-v2-aaaa-")
        let profileHits = try await storage.searchRayArchive(query: "Феникс", scope: otherProfile, limit: 8)
        XCTAssertTrue(profileHits.allSatisfy { $0.reference.sessionID == RaySessionID("panel-v2-aaaa-3") })

        for bad in [
            RayArchiveScope(accountID: RayAccountID("B"), profileID: a.id, baseURL: "https://a.example/v1", sessionPrefix: "panel-v2-aaaa-"),
            RayArchiveScope(accountID: self.account, profileID: a.id, baseURL: "https://other.example/v1", sessionPrefix: "panel-v2-aaaa-"),
            RayArchiveScope(accountID: self.account, profileID: a.id, baseURL: "https://a.example/v1", sessionPrefix: "")
        ] {
            do {
                _ = try await storage.searchRayArchive(query: "Феникс", scope: bad, limit: 8)
                XCTFail("scope must be rejected")
            } catch {
                XCTAssertEqual(error as? RayArchiveError, .denied)
            }
        }
        let empty = try await storage.searchRayArchive(query: "Феникс", scope: RayArchiveScope(accountID: self.account, profileID: a.id, baseURL: "https://a.example/v1", sessionPrefix: "panel-v2-zzzz-"), limit: 8)
        XCTAssertTrue(empty.isEmpty)
    }

    func testDeleteDerivativesKeepsDialogsAndFactsAndScopesDeletion() async throws {
        let storage = try self.open()
        defer { storage.close() }
        let (a, _) = try await self.seed(storage)
        let domain = RayMemoryDomain(accountID: self.account, profileID: a.id, baseURL: "https://a.example/v1")
        var access = try await storage.memoryAccess(domain)
        access = try await storage.changeMemory(.storage(true), expected: access)
        access = try await storage.changeMemory(.add(text: "Личный факт", tags: []), expected: access)

        let before = try await storage.messages(in: RaySessionID("panel-v2-aaaa-1"))
        XCTAssertFalse(before.isEmpty)
        let narrow = RayArchiveScope(accountID: self.account, profileID: a.id, baseURL: "https://a.example/v1", sessionPrefix: "panel-v2-aaaa-")
        let ref = RayArchiveReference(sessionID: RaySessionID("panel-v2-aaaa-1"), sequence: RayMessageSequence(0))
        let present = try await storage.containsArchiveReference(ref, scope: narrow)
        XCTAssertTrue(present)
        try await storage.deleteRayArchiveDerivatives(scope: narrow)
        let stale = try await storage.containsArchiveReference(ref, scope: narrow)
        XCTAssertFalse(stale)
        let narrowHits = try await storage.searchRayArchive(query: "Феникс", scope: narrow, limit: 8)
        XCTAssertTrue(narrowHits.isEmpty)
        let legacySearch = try await storage.searchArchive(sessionID: RaySessionID("panel-v2-aaaa-1"), query: "Феникс", limit: 8)
        XCTAssertTrue(legacySearch.isEmpty)
        let afterNarrow = try await storage.messages(in: RaySessionID("panel-v2-aaaa-1"))
        XCTAssertEqual(afterNarrow.count, before.count)
        let factsAfterNarrow = try await storage.listFacts(access)
        XCTAssertFalse(factsAfterNarrow.isEmpty)
        let other = RayArchiveScope(accountID: self.account, profileID: a.id, baseURL: "https://a.example/v1", sessionPrefix: "panel-v2-bbbb-")
        let otherHits = try await storage.searchRayArchive(query: "Феникс", scope: other, limit: 8)
        XCTAssertFalse(otherHits.isEmpty)

        let wide = RayArchiveScope(accountID: self.account, profileID: a.id, baseURL: "https://a.example/v1", sessionPrefix: "")
        try await storage.deleteRayArchiveDerivatives(scope: wide)
        let otherAfterWide = try await storage.searchRayArchive(query: "Феникс", scope: other, limit: 8)
        XCTAssertTrue(otherAfterWide.isEmpty)
        let profile = RayArchiveScope(accountID: self.account, profileID: RayProfileID("B"), baseURL: "https://b.example/v1", sessionPrefix: "panel-v2-aaaa-")
        let profileHits = try await storage.searchRayArchive(query: "Феникс", scope: profile, limit: 8)
        XCTAssertFalse(profileHits.isEmpty)
        let otherMessages = try await storage.messages(in: RaySessionID("panel-v2-bbbb-2"))
        XCTAssertFalse(otherMessages.isEmpty)
        let factsAfterWide = try await storage.listFacts(access)
        XCTAssertEqual(factsAfterWide.count, 1)
    }

    func testSearchUsesFallbackWhenFTS5TableIsPlain() async throws {
        let first = try self.open()
        let (a, _) = try await self.seed(first)
        let path = RayStorage.databaseURL(accountID: self.account, basePath: self.directory.path).path
        first.close()
        let database = try RayDatabase(path: path, hexKey: self.key.map { String(format: "%02x", $0) }.joined())
        try database.execute("DROP TABLE message_archive_fts")
        try database.execute("CREATE TABLE message_archive_fts(session_id TEXT, seq INTEGER, content TEXT)")
        database.close()
        let reopened = try self.open()
        defer { reopened.close() }
        let scope = RayArchiveScope(accountID: self.account, profileID: a.id, baseURL: "https://a.example/v1", sessionPrefix: "panel-v2-aaaa-")
        let hits = try await reopened.searchRayArchive(query: "Феникса", scope: scope, limit: 8)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.allSatisfy { $0.reference.sessionID == RaySessionID("panel-v2-aaaa-1") })
    }

    func testRealPhrasingCorpus() async throws {
        let storage = try self.open()
        defer { storage.close() }
        let profile = self.profile("A", "https://a.example/v1")
        try await storage.saveProfile(profile)
        try await storage.createSession(self.session("panel-v2-aaaa-1", profile: profile))
        try await self.compact(storage, sessionID: "panel-v2-aaaa-1", texts: [
            "Проект Феникс использует PostgreSQL 16",
            "Созвон по проекту перенесли на пятницу в 15:00",
            "Саша любит зелёный чай без сахара",
            "Ремонт кухни запланирован на март"
        ], summary: "Сводка: обсудили детали")
        let scope = RayArchiveScope(accountID: self.account, profileID: profile.id, baseURL: "https://a.example/v1", sessionPrefix: "panel-v2-aaaa-")
        let cases: [(String, Int64)] = [
            ("Какая база данных используется в проекте Феникс?", 0),
            ("Когда перенесли созвон?", 1),
            ("Что любит Саша?", 2),
            ("На какое время запланирован ремонт кухни?", 3),
            ("кухня ремонт", 3),
            ("PostgreSQL версия", 0)
        ]
        for (query, expected) in cases {
            let hits = try await storage.searchRayArchive(query: query, scope: scope, limit: 8)
            XCTAssertTrue(hits.contains(where: { $0.reference.sequence.value == expected }), "expected seq \(expected) for \(query)")
        }
        let miss = try await storage.searchRayArchive(query: "Сколько стоит билет на Марс?", scope: scope, limit: 8)
        XCTAssertTrue(miss.isEmpty)
    }
}
