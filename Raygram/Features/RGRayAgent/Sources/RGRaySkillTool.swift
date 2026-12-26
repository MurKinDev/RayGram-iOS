import RayContracts
import RaySkills

/// A saved recipe can narrow a read but cannot widen it. The original handler
/// still performs the live account, topic, protection and transfer checks.
struct RGRaySkillTool: RayTool {
    let wrapped: RayTool
    let recipe: RaySkillRecipe
    let folder: String?
    var definition: RayToolDefinition { wrapped.definition }

    func execute(arguments: RayJSONValue, context: RayToolExecutionContext) async -> RayToolResult {
        let denied = RayToolResult(callID: RayToolCallID(definition.name), name: definition.name,
            status: .denied, output: "Outside the selected skill's scope.", durationMilliseconds: 0)
        guard definition.effectClass == .localRead, recipe.tools.contains(definition.name),
              context.accessPolicy.allowContextTransfer, context.accessPolicy.allowStorage,
              var fields = arguments.objectValue else { return denied }
        if let folder {
            guard recipe.accountWide, context.accessPolicy.allowsTool("tg_list_chats") else { return denied }
            fields["folder"] = .string(folder)
        }
        switch recipe {
        case .text: return denied
        case .period, .pending:
            let mode = RayJSONValue.string(recipe == .pending ? "pending" : "activity")
            guard definition.name == "tg_search", context.accessPolicy.allowSearchOutsideCurrentChat,
                  fields["include_other_chats"] == .bool(true), fields["mode"] == mode else { return denied }
        case .unread:
            guard context.accessPolicy.allowSearchOutsideCurrentChat, fields["peer_id"] == nil else { return denied }
        case .summary, .reply, .agreements:
            guard let snapshot = context.clientContext, snapshot.accountID == context.accountID,
                  let peer = snapshot.currentChat?.peerID, context.accessPolicy.allowCurrentChat,
                  fields["include_other_chats"] != .bool(true),
                  fields["peer_id"] == nil || fields["peer_id"] == .string(String(peer)) else { return denied }
            if definition.name == "tg_message_context" {
                guard let ref = fields["ref"]?.stringValue, ref.hasPrefix("\(peer):") else { return denied }
            }
        }
        return await wrapped.execute(arguments: .object(fields), context: context)
    }
}
