import Foundation
import XCTest
import RayContracts

final class RayPeopleTests: XCTestCase {
    func testOnlyVerifiedDirectAuthors() {
        let account = RayAccountID("A")
        let scope = RayPeopleScope(accountID: account, allowedPeerIDs: [42])
        let ref = RayTelegramMessageRef(accountID: account, peerID: 42, messageID: 1)
        func author(_ id: Int64, own: Bool = false, forwarded: Bool? = false, type: RayTelegramChatType = .privateChat) -> RayAgreementAuthor? {
            let chat = RayTelegramChatInfo(peerID: 42, type: type, title: "Test")
            let message = RayTelegramMessage(ref: ref, authorID: id, authorName: nil, isOutgoing: own, isOwn: own,
                                             isForwarded: forwarded, date: Date(), kind: .text, text: "promise")
            return RayPersonResolver.author(of: message, in: chat, owner: 7, scope: scope)
        }
        XCTAssertEqual(author(7, own: true), .owner)
        XCTAssertEqual(author(42), .other)
        XCTAssertNil(author(7))
        XCTAssertNil(author(42, own: true))
        XCTAssertNil(author(42, forwarded: true))
        XCTAssertNil(author(42, forwarded: nil))
        XCTAssertNil(author(42, type: .group))
        XCTAssertNil(author(42, type: .channel))
        XCTAssertNil(author(41))
    }

    private func person(_ peerID: Int64, name: String?, username: String? = nil, aliases: [String] = []) -> RayPerson {
        return RayPerson(peerID: peerID, displayName: name, username: username, aliases: aliases, updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    func testTwoSameNamesAreAmbiguousInsteadOfAutoChosen() {
        let people = [
            self.person(200, name: "Саша", username: "sasha_work", aliases: ["Саша из работы"]),
            self.person(300, name: "Саша", username: "sasha_school")
        ]
        let candidates = RayPersonResolver.resolve(query: "Саша", people: people, allowedPeerIDs: [200, 300, 400])
        XCTAssertEqual(candidates.map(\.person.peerID), [200, 300])
        let dative = RayPersonResolver.resolve(query: "Саше", people: people, allowedPeerIDs: [200, 300])
        XCTAssertEqual(dative.map(\.person.peerID), [200, 300])
        let alias = RayPersonResolver.resolve(query: "саша из РАБОТЫ", people: people, allowedPeerIDs: [200, 300])
        XCTAssertEqual(alias.map(\.person.peerID), [200])
        XCTAssertEqual(alias.first?.match, .alias)
    }

    func testRankingPrefersIDThenAliasThenNameThenUsername() {
        let people = [
            self.person(101, name: "Иван", username: "ivan"),
            self.person(102, name: "Иван", aliases: ["Иван Петрович"]),
            self.person(103, name: "Пётр", username: "ivan_petrov")
        ]
        XCTAssertEqual(RayPersonResolver.resolve(query: "102", people: people, allowedPeerIDs: [101, 102, 103]).first?.person.peerID, 102)
        XCTAssertEqual(RayPersonResolver.resolve(query: "Иван Петрович", people: people, allowedPeerIDs: [101, 102]).first?.match, .alias)
        let byName = RayPersonResolver.resolve(query: "иван", people: people, allowedPeerIDs: [101, 102])
        XCTAssertEqual(byName.map(\.person.peerID), [101, 102])
        let byUsername = RayPersonResolver.resolve(query: "@ivan", people: people, allowedPeerIDs: [101])
        XCTAssertEqual(byUsername.first?.match, .username)
        XCTAssertTrue(RayPersonResolver.resolve(query: "Иван", people: people, allowedPeerIDs: []).isEmpty)
        XCTAssertTrue(RayPersonResolver.resolve(query: "Иван", people: people, allowedPeerIDs: [999]).isEmpty)
        XCTAssertTrue(RayPersonResolver.resolve(query: "   ", people: people, allowedPeerIDs: [101]).isEmpty)
    }

    func testUsernameChangeDoesNotChangeIdentity() {
        let before = self.person(200, name: "Саша", username: "sasha_old")
        var after = before
        after.username = "sasha_new"
        let first = RayPersonResolver.resolve(query: "sasha_old", people: [before], allowedPeerIDs: [200])
        let changed = RayPersonResolver.resolve(query: "sasha_old", people: [after], allowedPeerIDs: [200])
        XCTAssertEqual(first.first?.person.peerID, 200)
        XCTAssertTrue(changed.isEmpty, "the old username must not resolve to a different or cached person")
        let byID = RayPersonResolver.resolve(query: "200", people: [after], allowedPeerIDs: [200])
        XCTAssertEqual(byID.first?.person.peerID, 200)
    }
}
