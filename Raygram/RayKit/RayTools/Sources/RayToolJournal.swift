import Foundation
import RayContracts

public enum RayToolJournalSupport {
    public static func canStoreContent(retention: RayRetention, accessPolicy: RayAccessPolicy) -> Bool {
        return retention != .ephemeral && accessPolicy.allowStorage
    }

    public static func subject(for definition: RayToolDefinition, preview: RayToolPreview?, contentAllowed: Bool) -> String {
        guard contentAllowed, let preview = preview else {
            return definition.name
        }
        if let chatTitle = preview.chatTitle, !chatTitle.isEmpty {
            return "\(definition.name) → \(chatTitle)"
        }
        if let recipientName = preview.recipientName, !recipientName.isEmpty {
            return "\(definition.name) → \(recipientName)"
        }
        return definition.name
    }

    public static func effectKey(operationID: RayOperationID, definition: RayToolDefinition, targetBinding: String, argumentsDigest: String) -> RayEffectKey {
        return RayEffectKey(
            operationID: operationID,
            effectKind: definition.name,
            targetBinding: targetBinding,
            argumentsDigest: argumentsDigest
        )
    }

    public static func approvalBinding(accountID: RayAccountID, accountGeneration: Int, sessionID: RaySessionID, turnID: RayTurnID, toolCallID: RayToolCallID, operationID: RayOperationID, definition: RayToolDefinition, targetBinding: String, argumentsDigest: String, turnStateVersion: Int) -> RayApprovalBinding {
        return RayApprovalBinding(
            accountID: accountID,
            accountGeneration: accountGeneration,
            sessionID: sessionID,
            turnID: turnID,
            toolCallID: toolCallID,
            operationID: operationID,
            effectClass: definition.effectClass,
            effectKind: definition.name,
            targetBinding: targetBinding,
            argumentsDigest: argumentsDigest,
            turnStateVersion: turnStateVersion
        )
    }

    public static func makeApprovalRecord(id: RayApprovalID, binding: RayApprovalBinding, preview: RayToolPreview?, arguments: RayJSONValue, subject: String, createdAt: Date, deadline: Date, retention: RayRetention, accessPolicy: RayAccessPolicy) -> RayApprovalRecord {
        let contentAllowed = self.canStoreContent(retention: retention, accessPolicy: accessPolicy)
        let storedPreview: RayToolPreview? = contentAllowed ? preview : nil
        let storedArguments: RayJSONValue? = contentAllowed ? arguments : nil
        return RayApprovalRecord(
            id: id,
            binding: binding,
            subject: subject,
            preview: storedPreview,
            arguments: storedArguments,
            createdAt: createdAt,
            deadline: deadline,
            state: .pending,
            decision: nil,
            decidedBy: nil,
            decidedAt: nil,
            version: 1
        )
    }

    public static func approvalCard(from record: RayApprovalRecord, preview: RayToolPreview?, isEditable: Bool) -> RayApprovalCard {
        return RayApprovalCard(
            id: record.id,
            binding: record.binding,
            subject: record.subject,
            preview: preview,
            createdAt: record.createdAt,
            deadline: record.deadline,
            version: record.version,
            isEditable: isEditable
        )
    }

    public static func makeJournalEntry(callID: RayToolCallID, sessionID: RaySessionID, turnID: RayTurnID, iteration: Int, definition: RayToolDefinition, operationID: RayOperationID, argumentsDigest: String, effectKey: RayEffectKey?, status: RayToolJournalStatus, receipt: RayEffectReceipt?, approvalID: RayApprovalID?, startedAt: Date, finishedAt: Date?) -> RayToolJournalEntry {
        return RayToolJournalEntry(
            callID: callID,
            sessionID: sessionID,
            turnID: turnID,
            iteration: iteration,
            name: definition.name,
            operationID: operationID,
            argumentsDigest: argumentsDigest,
            effectClass: definition.effectClass,
            effectKey: effectKey,
            status: status,
            receipt: receipt,
            approvalID: approvalID,
            startedAt: startedAt,
            finishedAt: finishedAt
        )
    }

    public static func journalStatus(for status: RayToolResultStatus) -> RayToolJournalStatus {
        switch status {
        case .started:
            return .started
        case .ok:
            return .ok
        case .error:
            return .error
        case .timeout:
            return .timeout
        case .denied:
            return .denied
        case .unavailable:
            return .unavailable
        case .interrupted:
            return .interrupted
        }
    }

    public static func receipt(for status: RayToolResultStatus, effectClass: RayEffectClass, executed: Bool, output: String? = nil) -> RayEffectReceipt? {
        guard executed else {
            return .notStarted
        }
        let isMutation = effectClass.isMutating
        switch status {
        case .started:
            return nil
        case .ok:
            if isMutation {
                if let output = output, self.outputIndicatesUncertain(output) {
                    return .uncertain
                }
                return .mutationCommitted
            }
            return .readCompleted
        case .error, .timeout, .interrupted:
            return isMutation ? .uncertain : .failedNoEffect
        case .denied, .unavailable:
            return .failedNoEffect
        }
    }

    public static func outputIndicatesUncertain(_ output: String) -> Bool {
        guard let object = RayJSONValue.object(fromJSONString: output) else {
            return false
        }
        if let status = object["status"]?.stringValue, status == "unknown" {
            return true
        }
        if let uncertain = object["uncertain"]?.boolValue, uncertain {
            return true
        }
        return false
    }
}
