import Foundation
import RayContracts
import RaySkills
import XCTest

final class RGRaySkillToolTests: XCTestCase {
    private struct Echo: RayTool {
        let definition = RayToolDefinition(name: "tg_unread", description: "", parameters: RayToolSchema(parameters: []), access: .owner)
        func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
            RayToolResult(callID: RayToolCallID("read"), name: definition.name, status: .ok,
                          output: arguments.objectValue?["folder"]?.stringValue ?? "", durationMilliseconds: 0)
        }
    }

    func testFolderCannotBeChangedByModelOrReadAfterRevocation() async throws {
        let tool = RGRaySkillTool(wrapped: Echo(), recipe: .unread, folder: "Работа")
        func run(_ fields: [String: RayJSONValue], transfer: Bool = true, list: Bool = true) async -> RayToolResult {
            let names: Set<String> = list ? ["tg_unread", "tg_list_chats"] : ["tg_unread"]
            let context = RayToolExecutionContext(accountID: RayAccountID("A"), sessionID: RaySessionID("S"),
                turnID: RayTurnID("T"), model: "test", messageCount: 1, iteration: 1,
                authorization: RayAuthorization(allowedToolNames: names, allowedOrigins: [.owner], allowNetwork: false),
                accessPolicy: RayAccessPolicy(allowedPeerIDs: [1], allowSearchOutsideCurrentChat: true,
                    allowContextTransfer: transfer, allowStorage: true, enabledTools: names),
                now: Date(), timeZone: .current, locale: .current)
            return await tool.execute(arguments: .object(fields), context: context)
        }
        let omitted = await run([:])
        let overridden = await run(["folder": .string("Другая")])
        let peer = await run(["peer_id": .string("1")])
        let revoked = await run([:], transfer: false)
        let restricted = await run([:], list: false)
        XCTAssertEqual(omitted.output, "Работа")
        XCTAssertEqual(overridden.output, "Работа")
        XCTAssertEqual(peer.status, .denied)
        XCTAssertEqual(revoked.status, .denied)
        XCTAssertEqual(restricted.status, .denied)
    }
}
