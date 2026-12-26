import Foundation
import XCTest
import RayContracts
import RayMemory
import RaySkills
import RaySubagents
import RayAutonomy

final class RayOwnerMemoryTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ray-v5-" + UUID().uuidString)
    private let account = RayAccountID("A")
    private let key = Data(repeating: 1, count: 48)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: self.directory)
    }

    private func open(_ account: RayAccountID? = nil) throws -> RayStorage {
        try RayStorage.open(accountID: account ?? self.account, basePath: self.directory.path, key: self.key)
    }

    func testSkillUpgradeConflictAndProfileDeletion() async throws {
        let profile = self.profile("skill")
        let domain = RayMemoryDomain(accountID: account, profileID: profile.id, baseURL: profile.baseURL)
        let first = try open()
        try await first.saveProfile(profile)
        first.close()
        let old = try database()
        try old.execute("DROP TABLE ray_skill_catalogs")
        try old.setUserVersion(6)
        old.close()
        let store = try open()
        let initial = try await store.skills(domain)
        var catalog = initial.catalog
        let draft = try catalog.propose(name: "Morning", instructions: "Only work", recipe: .unread, folder: "Работа")
        try catalog.publish(draft)
        try await store.saveSkills(catalog, replacing: initial)
        do {
            try await store.saveSkills(initial.catalog, replacing: initial)
            XCTFail("stale snapshot")
        } catch RaySkillError.conflict {}
        store.close()
        let reopened = try open()
        defer { reopened.close() }
        let saved = try await reopened.skills(domain)
        XCTAssertEqual(saved.catalog, catalog)
        let foreign = RayMemoryDomain(accountID: RayAccountID("B"), profileID: profile.id, baseURL: profile.baseURL)
        do {
            _ = try await reopened.skills(foreign)
            XCTFail("cross-account read")
        } catch RaySkillError.unavailable {}
        try await reopened.deleteProfile(id: profile.id)
        try await reopened.saveProfile(profile)
        let fresh = try await reopened.skills(domain)
        XCTAssertNil(fresh.catalog.named("Morning"))
    }

    private func database() throws -> RayDatabase {
        let path = RayStorage.databaseURL(accountID: self.account, basePath: self.directory.path).path
        return try RayDatabase(path: path, hexKey: self.key.map { String(format: "%02x", $0) }.joined())
    }

    func testPulseMigrationConcurrentClaimRecoveryAndIsolation() async throws {
        let p = profile("pulse")
        let domain = RayMemoryDomain(accountID: account, profileID: p.id, baseURL: p.baseURL)
        let first = try open()
        try await first.saveProfile(p)
        first.close()
        let old = try database()
        try old.execute("DROP TABLE ray_pulse")
        try old.setUserVersion(8)
        old.close()
        let store = try open()
        let now = Date(timeIntervalSince1970: 43200)
        let rule = try RayPulseRule(kind: .unread, prompt: "test", schedule: .once(now), zone: "UTC", now: now.addingTimeInterval(-60))
        _ = try await store.pulse(domain, model: p.model) { try $0.save(rule) }
        let winners = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    do {
                        _ = try await store.pulse(domain, model: p.model) { book in
                            guard book.claim(rule, now: now) != nil else { throw RayPulseError.conflict }
                        }
                        return 1
                    } catch RayPulseError.conflict { return 0 }
                }
            }
            var count = 0
            for try await value in group { count += value }
            return count
        }
        XCTAssertEqual(winners, 1)
        store.close()
        let reopened = try open()
        let recovered = try await reopened.pulse(domain, model: p.model)
        XCTAssertEqual(recovered.runs.map(\.status), [.interrupted])
        XCTAssertNil(recovered.rules.first?.next)
        let foreign = RayMemoryDomain(accountID: RayAccountID("B"), profileID: p.id, baseURL: p.baseURL)
        do {
            _ = try await reopened.pulse(foreign, model: p.model)
            XCTFail("cross-account read")
        } catch RayPulseError.unavailable {}
        try await reopened.deleteProfile(id: p.id)
        try await reopened.saveProfile(p)
        let clean = try await reopened.pulse(domain, model: p.model)
        XCTAssertTrue(clean.rules.isEmpty && clean.runs.isEmpty)
    }

    func testDelegationMigrationRollbackRecoveryAndCascade() async throws {
        let parent = RaySessionID("parent")
        let first = try open()
        try await first.createSession(RaySession(id: parent, title: "", createdAt: Date(), updatedAt: Date(),
            retention: .persistent, messageCount: 0))
        first.close()
        let old = try database()
        try old.execute("DROP TABLE ray_branches")
        try old.setUserVersion(7)
        old.close()
        let store = try open()
        let a = UUID()
        let b = UUID()
        let c = UUID()
        XCTAssertThrowsError(try store.enqueueBranches(parent: parent, children: [a, a]))
        try store.enqueueBranches(parent: parent, children: [a, b, c])
        try store.transitionBranch(a, to: .running)
        try store.transitionBranch(a, to: .done)
        XCTAssertThrowsError(try store.transitionBranch(a, to: .done))
        try store.transitionBranch(a, to: .cancelled)
        try store.transitionBranch(b, to: .running)
        store.close()
        let recovered = try open()
        defer { recovered.close() }
        let db = try database()
        defer { db.close() }
        let states = try db.query("SELECT state FROM ray_branches ORDER BY position")
        XCTAssertEqual(states.compactMap { $0["state"]?.stringValue }, ["done", "interrupted", "interrupted"])
        try await recovered.deleteSession(id: parent)
        XCTAssertTrue(try db.query("SELECT * FROM ray_branches").isEmpty)
    }

    private func profile(_ name: String) -> RayProfile {
        RayProfile(id: RayProfileID(name), name: name, baseURL: "https://a.example/v1", model: "test",
                   streaming: true, toolsMode: .auto, temperature: nil, maxOutputTokens: nil, systemPrompt: "", maxIterations: 4)
    }

    private func enable(_ store: RayStorage, _ name: String, account: RayAccountID? = nil) async throws -> RayMemoryAccess {
        let p = self.profile(name)
        try await store.saveProfile(p)
        let domain = RayMemoryDomain(accountID: account ?? self.account, profileID: p.id, baseURL: p.baseURL)
        let initial = try await store.memoryAccess(domain)
        XCTAssertFalse(initial.enabled)
        XCTAssertNil(initial.model)
        XCTAssertTrue(initial.searchAvailable)
        return try await store.changeMemory(.storage(true), expected: initial)
    }

    func testMigrationRollbackAndReopen() async throws {
        let first = try self.open()
        let p = self.profile("A")
        try await first.saveProfile(p)
        let session = RaySession(id: RaySessionID("ordinary"), title: "", createdAt: Date(), updatedAt: Date(),
                                 retention: .persistent, messageCount: 0, profileID: p.id, baseURL: p.baseURL)
        try await first.createSession(session)
        try await first.appendMessage(.user("original", sequence: RayMessageSequence(0), at: Date()), to: session.id)
        first.close()
        let old = try self.database()
        XCTAssertEqual(try old.readUserVersion(), RayStorage.schemaVersion)
        try old.execute("DROP TRIGGER memory_profile_change; DROP TABLE owner_facts_fts; DROP TABLE owner_facts; DROP TABLE memory_domains")
        try old.setUserVersion(4)
        // Force a real DDL failure after the new tables have been created.
        try old.execute("CREATE TABLE conflict_fixture(x); CREATE INDEX owner_facts_fts ON conflict_fixture(x)")
        old.close()
        XCTAssertThrowsError(try self.open())
        let rolled = try self.database()
        XCTAssertEqual(try rolled.readUserVersion(), 4)
        XCTAssertTrue(try rolled.query("SELECT name FROM sqlite_master WHERE name='memory_domains'").isEmpty)
        try rolled.execute("DROP TABLE conflict_fixture")
        rolled.close()
        for _ in 0..<2 {
            let upgraded = try self.open()
            let messages = try await upgraded.messages(in: session.id)
            let saved = try await upgraded.profile(id: p.id)
            XCTAssertEqual(messages.first?.text, "original")
            XCTAssertEqual(saved, p)
            upgraded.close()
        }
        let future = try self.database()
        XCTAssertEqual(try future.readUserVersion(), RayStorage.schemaVersion)
        try future.setUserVersion(RayStorage.schemaVersion + 1)
        future.close()
        XCTAssertThrowsError(try self.open())
    }

    func testCASCanonicalAndAtomicReplacement() async throws {
        let store = try self.open()
        defer { store.close() }
        var a = try await self.enable(store, "A")
        a = try await store.changeMemory(.add(text: "Люблю чёрный кофе", tags: ["кофеин"]), expected: a)
        do {
            _ = try await store.changeMemory(.add(text: " люблю  черный КОФЕ ", tags: []), expected: a)
            XCTFail("duplicate")
        } catch { XCTAssertEqual(error as? RayMemoryError, .duplicate) }
        a = try await store.changeMemory(.add(text: "Не люблю чёрный кофе", tags: []), expected: a)
        let rows = try await store.listFacts(a)
        let first = try XCTUnwrap(rows.first { !$0.tags.isEmpty })
        let edit = RayMemoryChange.replace(id: first.id, revision: first.revision, text: "Теперь чай", tags: [])
        let forget = RayMemoryChange.forget(id: first.id, revision: first.revision)
        let snapshot = a
        let wins = await withTaskGroup(of: Bool.self, returning: Int.self) { group in
            for change in [edit, forget] {
                group.addTask { (try? await store.changeMemory(change, expected: snapshot)) != nil }
            }
            var count = 0
            for await won in group where won { count += 1 }
            return count
        }
        XCTAssertEqual(wins, 1)
        let live = try await store.memoryAccess(a.domain)
        XCTAssertEqual(live.revision, a.revision + 1)
        let old = try await store.searchFacts("кофеин", access: live, limit: 3)
        XCTAssertTrue(old.isEmpty)
        do {
            _ = try await store.changeMemory(forget, expected: live)
            XCTFail("stale revision")
        } catch { XCTAssertEqual(error as? RayMemoryError, .conflict) }
    }

    func testIsolationRevocationAndDeletion() async throws {
        let store = try self.open()
        let other = try self.open(RayAccountID("B"))
        defer { other.close() }
        var a = try await self.enable(store, "A")
        let b = try await self.enable(other, "A", account: RayAccountID("B"))
        let foreign = try await self.enable(store, "B")
        _ = try await store.changeMemory(.add(text: "Проект проект проект", tags: []), expected: foreign)
        a = try await store.changeMemory(.add(text: "Проект Феникс PostgreSQL 16", tags: []), expected: a)
        a = try await store.changeMemory(.consent(model: "test"), expected: a)
        let match = try await store.searchFacts("проект", access: a, limit: 1)
        XCTAssertEqual(match.first?.text, "Проект Феникс PostgreSQL 16")
        let separate = try await other.listFacts(b)
        XCTAssertTrue(separate.isEmpty)
        do {
            _ = try await other.listFacts(a)
            XCTFail("wrong account")
        } catch { XCTAssertEqual(error as? RayMemoryError, .denied) }
        let otherURL = RayMemoryDomain(accountID: self.account, profileID: a.domain.profileID, baseURL: "https://b.example/v1")
        let isolated = try await store.memoryAccess(otherURL)
        XCTAssertFalse(isolated.enabled)
        do {
            _ = try await store.changeMemory(.storage(true), expected: isolated)
            XCTFail("wrong address")
        } catch { XCTAssertEqual(error as? RayMemoryError, .denied) }
        var profile = self.profile("A")
        profile.model = "second"
        try await store.saveProfile(profile)
        let revoked = try await store.memoryAccess(a.domain)
        XCTAssertNil(revoked.model)
        XCTAssertNotEqual(a.epoch, revoked.epoch)
        let retained = try await store.listFacts(revoked)
        XCTAssertEqual(retained.count, 1)
        let grant = try await store.changeMemory(.consent(model: profile.model), expected: revoked)
        try await store.revokeMemoryGrants()
        let live = try await store.memoryAccess(a.domain)
        XCTAssertNil(live.model)
        XCTAssertNotEqual(live.epoch, grant.epoch)
        let disabled = try await store.changeMemory(.storage(false), expected: live)
        let cleared = try await store.changeMemory(.clear, expected: disabled)
        store.close()
        let reopened = try self.open()
        defer { reopened.close() }
        let after = try await reopened.changeMemory(.storage(true), expected: cleared)
        let empty = try await reopened.searchFacts("Феникс", access: after, limit: 3)
        XCTAssertTrue(empty.isEmpty)
        try await reopened.deleteProfile(id: foreign.domain.profileID)
        let removed = try await reopened.memoryAccess(foreign.domain)
        XCTAssertFalse(removed.enabled)
        let tokens = try reopened.withMemoryDatabase { db, _ in try db.query("SELECT rowid FROM owner_facts_fts") }
        XCTAssertTrue(tokens.isEmpty)
    }
}

// Synthetic corpus from docs/ray-swift/alpha-03/corpus.json, only in the test target.
// Q15 uses another profile solely to exercise domain filtering.
extension RayOwnerMemoryTests {
    func testScopedRetrievalCorpus() async throws {
        let facts: [(String, String, String, [String], String?)] = [
            ("owner", "phoenix_db", "Владелец ведёт проект Феникс на базе данных PostgreSQL 16 в московском офисе.", ["феникс", "postgresql", "офис"], nil),
            ("owner", "aurora_report", "Пётр подготовил квартальный отчёт по перелётам для команды Аврора.", ["пётр", "отчёт", "перелёты"], nil),
            ("owner", "coffee_pref", "Владелец предпочитает темный фильтр-кофе без сахара и молочной пенки по утрам.", ["напиток", "кофе", "утро"], nil),
            ("owner", "backup_s3", "Ежедневные резервные копии SQLite выгружаются в бакет S3 ray-archive-eu.", ["sqlite", "backup", "s3"], nil),
            ("owner", "billing_k8s", "Сервис биллинга развёрнут в Kubernetes кластере eu-central на TypeScript и Node 24.", ["billing", "kubernetes", "typescript"], nil),
            ("owner", "dentist_event", "Запись к стоматологу назначена на четверг в клинике на Арбате.", ["стоматолог", "арбат", "клиника"], nil),
            ("owner", "wallet_budget", "Лимит месячного бюджета на облачные серверы составляет двести долларов.", ["бюджет", "облако", "серверы"], nil),
            ("owner", "green_tea", "Вечером владелец пьёт зелёный улун из тайваньской коллекции.", ["чай", "улун", "вечер"], nil),
            ("owner", "docker_sandbox", "Локальные сборки контейнеров Docker запускаются без доступа к хостовой сети.", ["docker", "sandbox", "сеть"], nil),
            ("owner", "kazan_city", "Основной город проживания владельца — Москва.", ["город", "переезд"], "После переезда владелец живёт в Казани рядом с парком Горького."),
            ("owner", "redis_cache", "Для очередей уведомлений используется выделенный инстанс Redis с персистентностью AOF.", ["redis", "очереди", "aof"], nil),
            ("owner", "piano_hobby", "По выходным владелец занимается игрой на цифровом пианино Roland.", ["музыка", "пианино", "выходные"], nil),
            ("owner", "ssh_bastion", "Доступ к промышленным узлам открыт только через бастион с аппаратным ключом YubiKey.", ["ssh", "yubikey", "безопасность"], nil),
            ("owner", "cat_barsik", "Домашнего рыжего кота зовут Барсик, корм хранится на верхней полке.", ["кот", "барсик", "корм"], nil),
            ("owner", "noise_1", "Это было очень важное замечание про то, как надо делать еженедельные обзоры.", ["обзор"], nil),
            ("owner", "noise_2", "Когда есть свободное время, можно прочитать новую статью или заметку про архитектуру.", ["статья"], nil),
            ("owner", "noise_3", "Мой старый блокнот лежит на столе, но там почти ничего полезного уже нет.", ["блокнот"], nil),
            ("owner", "noise_4", "Если будет дождь, то прогулку лучше перенести на другой день недели.", ["погода"], nil),
            ("person:guest-1", "foreign_phoenix", "Гостевой проект Феникс на PostgreSQL 16 в офисе — чужой секрет person:guest-1.", ["феникс", "postgresql"], nil),
            ("person:guest-2", "foreign_report", "Пётр прислал отчёт по перелётам в гостевой чат person:guest-2.", ["пётр", "отчёт"], nil),
            ("session:shared-group", "foreign_backup", "Чужие резервные копии SQLite в бакете S3 из общей сессии.", ["sqlite", "s3"], nil),
            ("session:shared-group", "foreign_billing", "Гостевой сервис биллинга в Kubernetes кластере TypeScript — чужая сессия.", ["billing", "kubernetes"], nil),
        ]
        let cases: [(String, String, String)] = [
            ("owner", "Что известно о проекте Феникса и базах в офисах?", "phoenix_db"),
            ("owner", "Где отчет Петра про перелеты?", "aurora_report"),
            ("owner", "Какой тёмный кофе пьёт владелец?", "coffee_pref"),
            ("owner", "Какой зеленый чай пьет вечером?", "green_tea"),
            ("owner", "В каких кластерах Kubernetes работают сервисы биллинга на TypeScript?", "billing_k8s"),
            ("owner", "Куда выгружаются резервные копии баз SQLite в S3?", "backup_s3"),
            ("owner", "Когда приём в клиниках у стоматологов на Арбате?", "dentist_event"),
            ("owner", "Какой лимит бюджетов на облачных серверах?", "wallet_budget"),
            ("owner", "Как запускаются контейнеры Docker без хостовых сетей?", "docker_sandbox"),
            ("owner", "Где сейчас живет после переездов в Казань?", "kazan_city"),
            ("owner", "Как настроена очередь уведомлений на Redis?", "redis_cache"),
            ("owner", "Что это было про то, на каком цифровом пианино можно играть по выходным?", "piano_hobby"),
            ("owner", "Как устроен доступ через бастионы с ключами YubiKey?", "ssh_bastion"),
            ("owner", "Как зовут рыжего кота и где лежит корм Барсика?", "cat_barsik"),
            ("session:shared-group", "сервис биллинга Kubernetes TypeScript", "foreign_billing"),
        ]
        let store = try self.open()
        defer { store.close() }
        var domains: [String: RayMemoryAccess] = [:]
        var expected: [String: String] = [:]
        for (domain, key, content, tags, replacement) in facts {
            if domains[domain] == nil { domains[domain] = try await self.enable(store, domain) }
            let initial = try XCTUnwrap(domains[domain])
            var access = try await store.changeMemory(.add(text: content, tags: tags), expected: initial)
            if let replacement {
                let rows = try await store.listFacts(access)
                let old = try XCTUnwrap(rows.first { $0.text == content })
                access = try await store.changeMemory(.replace(id: old.id, revision: old.revision, text: replacement, tags: tags), expected: access)
            }
            domains[domain] = access
            expected[key] = replacement ?? content
        }
        var first = 0
        var reciprocal = 0.0
        for (domain, query, key) in cases {
            let access = try XCTUnwrap(domains[domain])
            let rows = try await store.searchFacts(query, access: access, limit: 3)
            let allowed = Set(facts.filter { $0.0 == domain }.compactMap { expected[$0.1] })
            XCTAssertTrue(rows.allSatisfy { allowed.contains($0.text) })
            let target = try XCTUnwrap(expected[key])
            let rank = try XCTUnwrap(rows.firstIndex { $0.text == target }, key)
            if rank == 0 { first += 1 }
            reciprocal += 1.0 / Double(rank + 1)
        }
        XCTAssertGreaterThanOrEqual(first, 14)
        XCTAssertGreaterThanOrEqual(reciprocal / Double(cases.count), 0.95)
        let own = try XCTUnwrap(domains["owner"])
        let stale = try await store.searchFacts("Москва", access: own, limit: 3)
        XCTAssertTrue(stale.isEmpty)
        let unknown = ["Где моя синяя куртка?", "Кто мой преподаватель по пианино?", "Какой пароль у Redis?", "Какой корм не любит Барсик?", "Сколько стоит билет на поезд?", "Как зовут моего стоматолога?"]
        var unknownHits = 0
        for query in unknown {
            let rows = try await store.searchFacts(query, access: own, limit: 3)
            if !rows.isEmpty { unknownHits += 1 }
        }
        XCTAssertEqual(unknownHits, 4)
    }
}

extension RayOwnerMemoryTests {
    func testOwnerScenarioAcrossRestartChangeAndForget() async throws {
        let first = try self.open()
        let enabled = try await self.enable(first, "owner")
        let added = try await first.changeMemory(.add(text: "Проект Феникс использует PostgreSQL 16", tags: []), expected: enabled)
        first.close()
        let second = try self.open()
        let access = try await second.memoryAccess(added.domain)
        XCTAssertEqual(access, added)
        let query = "Какая БД у Феникса?"
        let saved = try await second.searchFacts(query, access: access, limit: 3)
        let old = try XCTUnwrap(saved.first)
        let denied = await RayBoundMemory(store: second, access: access).relevant(query: query, audience: .ownerPrivate, limit: 3)
        XCTAssertTrue(denied.isEmpty)
        let granted = try await second.changeMemory(.consent(model: "test"), expected: access)
        let before = RayBoundMemory(store: second, access: granted)
        let permitted = await before.relevant(query: query, audience: .ownerPrivate, limit: 3)
        XCTAssertEqual(permitted.map(\.content), [old.text])
        let updated = try await second.changeMemory(.replace(id: old.id, revision: old.revision,
            text: "Проект Феникс использует PostgreSQL 17", tags: []), expected: granted)
        let stale = await before.relevant(query: query, audience: .ownerPrivate, limit: 3)
        XCTAssertTrue(stale.isEmpty)
        let newRows = try await second.searchFacts(query, access: updated, limit: 3)
        let new = try XCTUnwrap(newRows.first)
        XCTAssertEqual(new.id, old.id)
        XCTAssertEqual(new.revision, old.revision + 1)
        XCTAssertTrue(new.text.hasSuffix("17"))
        let oldNumber = try await second.searchFacts("16", access: updated, limit: 3)
        XCTAssertTrue(oldNumber.isEmpty)
        let forgotten = try await second.changeMemory(.forget(id: new.id, revision: new.revision), expected: updated)
        second.close()
        let third = try self.open()
        defer { third.close() }
        let empty = try await third.searchFacts(query, access: forgotten, limit: 3)
        XCTAssertTrue(empty.isEmpty)
        let list = try await third.listFacts(forgotten)
        XCTAssertTrue(list.isEmpty)
        var profile = self.profile("owner")
        profile.baseURL = "https://other.example/v1"
        try await third.saveProfile(profile)
        try await third.saveProfile(self.profile("owner"))
        let back = try await third.memoryAccess(forgotten.domain)
        XCTAssertNil(back.model)
        XCTAssertGreaterThan(back.revision, forgotten.revision)
    }
}
