import Foundation
import RayContracts
import XCTest

final class RayPeopleStoreTests: XCTestCase {
    func testUpgradeAuthorIsolationRevisionAndCascade() async throws {
        let account = RayAccountID("A")
        let scope = RayPeopleScope(accountID: account, allowedPeerIDs: [42])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = Data(repeating: 3, count: 48)
        func open() throws -> RayStorage {
            try RayStorage.open(accountID: account, basePath: directory.path, key: key)
        }
        let initial = try open()
        initial.close()
        let path = RayStorage.databaseURL(accountID: account, basePath: directory.path).path
        let old = try RayDatabase(path: path, hexKey: key.map { String(format: "%02x", $0) }.joined())
        try old.execute("DROP TABLE ray_observations; DROP TABLE ray_agreements; DROP TABLE ray_people")
        try old.setUserVersion(5)
        old.close()
        let store = try open()
        defer { store.close() }
        _ = try await store.upsertPerson(peerID: 42, displayName: "Саша", username: "old", scope: scope)
        _ = try await store.replaceAliases(peerID: 42, aliases: ["Саша с работы"], scope: scope)
        for forbidden in [RayPeopleScope(accountID: RayAccountID("B"), allowedPeerIDs: [42]),
                          RayPeopleScope(accountID: account, allowedPeerIDs: [43]),
                          RayPeopleScope(accountID: account, allowedPeerIDs: [])] {
            do {
                _ = try await store.person(peerID: 42, scope: forbidden)
                XCTFail("Unpermitted card")
            } catch RayPeopleError.denied {}
        }
        let ref = RayTelegramMessageRef(accountID: account, peerID: 42, messageID: 1)
        do {
            _ = try await store.addObservation(source: ref, text: "test", kind: .statement, scope: scope)
            XCTFail("Observation without consent")
        } catch RayPeopleError.denied {}
        try await store.setObservationsEnabled(true, peerID: 42, scope: scope)
        let note = try await store.addObservation(source: ref, text: "test", kind: .modelInference, scope: scope)
        try await store.correctObservation(XCTUnwrap(note), text: "corrected", scope: scope)
        let duplicate = try await store.addObservation(source: ref, text: "test", kind: .statement, scope: scope)
        XCTAssertNil(duplicate)
        try await store.setObservationsEnabled(false, peerID: 42, scope: scope)
        do {
            let next = RayTelegramMessageRef(accountID: account, peerID: 42, messageID: 2)
            _ = try await store.addObservation(source: next, text: "later", kind: .statement, scope: scope)
            XCTFail("Observation after revocation")
        } catch RayPeopleError.denied {}
        let corrected = try await store.observations(peerID: 42, scope: scope)
        XCTAssertEqual(corrected.first?.kind, .ownerCorrection)
        let own = try await store.addAgreement(text: "send", author: .owner, authorPeerID: nil, recipientPeerID: 42,
                                               dueAt: nil, source: ref, scope: scope)
        _ = try await store.addAgreement(text: "review", author: .other, authorPeerID: 42, recipientPeerID: nil,
                                         dueAt: nil, source: RayTelegramMessageRef(accountID: account, peerID: 42, messageID: 2), scope: scope)
        let renamed = try await store.upsertPerson(peerID: 42, displayName: "Александр", username: "new", scope: scope)
        XCTAssertEqual(renamed.aliases, ["Саша с работы"])
        let mine = try await store.agreements(scope: scope, author: .owner, status: .open, peerID: nil, limit: 1)
        XCTAssertEqual(mine.map(\.id), [own.id])
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        let updated = try await store.updateAgreement(id: own.id, revision: own.revision, text: "send draft", dueAt: due, status: .fulfilled, scope: scope)
        XCTAssertEqual(updated.source, ref)
        XCTAssertEqual(updated.dueAt, due)
        do {
            _ = try await store.updateAgreement(id: own.id, revision: own.revision, text: "stale", dueAt: nil, status: .open, scope: scope)
            XCTFail("Stale revision")
        } catch RayPeopleError.conflict {}
        try await store.deletePerson(peerID: 42, scope: scope)
        store.close()
        let reopened = try open()
        defer { reopened.close() }
        let cards = try await reopened.people(scope: scope, limit: 10)
        let items = try await reopened.agreements(scope: scope, author: nil, status: nil, peerID: nil, limit: 10)
        let notes = try await reopened.observations(peerID: 42, scope: scope)
        XCTAssertTrue(cards.isEmpty && items.isEmpty && notes.isEmpty)
    }
}
