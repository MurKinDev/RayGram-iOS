import Foundation
import RayContracts
import RayTools

extension RayAgentRunner {
    // MARK: - RayApprovalResponding

    /// Applies an owner decision or an edit to a pending card. The first valid transition wins the
    /// optimistic CAS; a duplicate tap or a card from an older version is rejected.
    public func respond(to card: RayApprovalCard, input: RayApprovalInput) async throws -> RayApprovalDecisionOutcome {
        guard self.services != nil else {
            throw RayApprovalResponseError.unavailable
        }
        await self.approvalSerializer.acquire()
        do {
            let result = try await self.handleRespond(card: card, input: input)
            await self.approvalSerializer.release()
            return result
        } catch {
            await self.approvalSerializer.release()
            throw error
        }
    }

    private func handleRespond(card: RayApprovalCard, input: RayApprovalInput) async throws -> RayApprovalDecisionOutcome {
        guard let pending = self.approvalState.currentPending() else {
            if let services = self.services, let stored = try? await services.approvals.approval(id: card.id), stored.state != .pending {
                throw RayApprovalResponseError.alreadyDecided
            }
            throw RayApprovalResponseError.unknownCard
        }
        guard card.id == pending.cardID else {
            throw RayApprovalResponseError.unknownCard
        }
        if pending.record.state != .pending {
            throw RayApprovalResponseError.alreadyDecided
        }
        guard card.version == pending.record.version,
              card.binding == pending.binding,
              card.deadline == pending.record.deadline else {
            throw RayApprovalResponseError.staleCard
        }
        if let activeRun = self.approvalState.activeRun(), activeRun != pending.runID {
            throw RayApprovalResponseError.staleCard
        }
        switch input {
        case let .editText(text):
            return try await self.handleApprovalEdit(pending: pending, card: card, text: text)
        case let .decide(kind):
            return try await self.handleApprovalDecision(pending: pending, card: card, kind: kind)
        }
    }

    private func handleApprovalEdit(pending: RayPendingApproval, card: RayApprovalCard, text: String) async throws -> RayApprovalDecisionOutcome {
        guard let services = self.services else {
            throw RayApprovalResponseError.unavailable
        }
        guard pending.isEditable, card.isEditable else {
            throw RayApprovalResponseError.notEditable
        }
        let now = self.clock.now
        if now >= pending.record.deadline {
            return try await self.transitionLocked(
                pending: pending,
                state: .expired,
                decision: .expire,
                decidedBy: "timeout",
                outcome: .expired,
                reason: "deadline"
            )
        }
        do {
            try await self.requireValid(services)
        } catch {
            return try await self.transitionLocked(
                pending: pending,
                state: .withdrawn,
                decision: nil,
                decidedBy: "system",
                outcome: .withdrawn,
                reason: "invalidated"
            )
        }
        if !self.bindingStillValid(pending) {
            return try await self.transitionLocked(
                pending: pending,
                state: .withdrawn,
                decision: nil,
                decidedBy: "system",
                outcome: .withdrawn,
                reason: "binding changed"
            )
        }
        guard !text.isEmpty, var object = pending.arguments.objectValue, object["text"] != nil else {
            throw RayApprovalResponseError.invalidInput("text can not be edited")
        }
        object["text"] = .string(text)
        let newArguments = RayJSONValue.object(object)
        switch RayToolValidator.validateSchema(newArguments, definition: pending.definition, limits: self.limits) {
        case let .failure(failure):
            throw RayApprovalResponseError.invalidInput(failure.message)
        case .success:
            break
        }
        let digest: String
        do {
            digest = try RayArgumentDigest.make(newArguments)
        } catch {
            throw RayApprovalResponseError.invalidInput("the arguments could not be encoded")
        }
        guard let previewable = pending.tool as? RayPreviewableTool else {
            throw RayApprovalResponseError.invalidInput("the action can not be edited")
        }
        let newContext = self.makeToolContextFromPending(pending, now: now, approvedEffect: nil)
        guard let newPreview = await previewable.preview(arguments: newArguments, context: newContext) else {
            throw RayApprovalResponseError.invalidInput("the edited arguments have no safe preview")
        }
        guard !newPreview.targetBinding.isEmpty, newPreview.targetBinding == pending.targetBinding else {
            throw RayApprovalResponseError.invalidInput("editing the text can not change the target")
        }
        do {
            try Task.checkCancellation()
            try await self.requireValid(services)
        } catch {
            return try await self.transitionLocked(
                pending: pending,
                state: .withdrawn,
                decision: nil,
                decidedBy: "system",
                outcome: .withdrawn,
                reason: "invalidated"
            )
        }
        if !self.bindingStillValid(pending) {
            return try await self.transitionLocked(
                pending: pending,
                state: .withdrawn,
                decision: nil,
                decidedBy: "system",
                outcome: .withdrawn,
                reason: "binding changed"
            )
        }
        let binding = RayApprovalBinding(
            accountID: pending.binding.accountID,
            accountGeneration: pending.binding.accountGeneration,
            sessionID: pending.binding.sessionID,
            turnID: pending.binding.turnID,
            toolCallID: pending.binding.toolCallID,
            operationID: pending.binding.operationID,
            effectClass: pending.binding.effectClass,
            effectKind: pending.binding.effectKind,
            targetBinding: newPreview.targetBinding,
            argumentsDigest: digest,
            turnStateVersion: pending.binding.turnStateVersion
        )
        let contentAllowed = RayToolJournalSupport.canStoreContent(retention: self.trusted.retention, accessPolicy: self.trusted.accessPolicy)
        let subject = RayToolJournalSupport.subject(for: pending.definition, preview: newPreview, contentAllowed: contentAllowed)
        let oldRecord = pending.record
        let newRecord = RayApprovalRecord(
            id: oldRecord.id,
            binding: binding,
            subject: subject,
            preview: contentAllowed ? newPreview : nil,
            arguments: contentAllowed ? newArguments : nil,
            createdAt: oldRecord.createdAt,
            deadline: oldRecord.deadline,
            state: .pending,
            decision: nil,
            decidedBy: nil,
            decidedAt: nil,
            version: oldRecord.version + 1
        )
        let saved: Bool
        do {
            saved = try await services.approvals.saveApproval(newRecord, expectedVersion: oldRecord.version)
        } catch {
            throw RayApprovalResponseError.unavailable
        }
        guard saved else {
            throw RayApprovalResponseError.staleCard
        }
        self.approvalState.updatePending(cardID: pending.cardID) { value in
            value.arguments = newArguments
            value.argumentsDigest = digest
            value.preview = newPreview
            value.targetBinding = newPreview.targetBinding
            value.binding = binding
            value.record = newRecord
        }
        self.approvalState.emit(.approvalResolved(RayApprovalUpdate(cardID: pending.cardID, outcome: .edited)))
        let newCard = RayApprovalCard(
            id: newRecord.id,
            binding: binding,
            subject: subject,
            preview: newPreview,
            createdAt: newRecord.createdAt,
            deadline: newRecord.deadline,
            version: newRecord.version,
            isEditable: pending.isEditable
        )
        self.approvalState.emit(.approvalRequired(newCard))
        return .edited
    }

    private func handleApprovalDecision(pending: RayPendingApproval, card: RayApprovalCard, kind: RayApprovalDecisionKind) async throws -> RayApprovalDecisionOutcome {
        guard let services = self.services else {
            throw RayApprovalResponseError.unavailable
        }
        let now = self.clock.now
        if now >= pending.record.deadline {
            return try await self.transitionLocked(
                pending: pending,
                state: .expired,
                decision: .expire,
                decidedBy: "timeout",
                outcome: .expired,
                reason: "deadline"
            )
        }
        switch kind {
        case .approve:
            do {
                try await self.requireValid(services)
            } catch {
                return try await self.transitionLocked(
                    pending: pending,
                    state: .withdrawn,
                    decision: nil,
                    decidedBy: "system",
                    outcome: .withdrawn,
                    reason: "invalidated"
                )
            }
            guard self.bindingStillValid(pending) else {
                return try await self.transitionLocked(
                    pending: pending,
                    state: .withdrawn,
                    decision: nil,
                    decidedBy: "system",
                    outcome: .withdrawn,
                    reason: "binding changed"
                )
            }
            let digest = (try? RayArgumentDigest.make(pending.arguments)) ?? ""
            guard !digest.isEmpty, digest == pending.argumentsDigest, digest == pending.binding.argumentsDigest, pending.targetBinding == pending.binding.targetBinding else {
                throw RayApprovalResponseError.staleCard
            }
            if let previewable = pending.tool as? RayPreviewableTool {
                let context = self.makeToolContextFromPending(pending, now: now, approvedEffect: nil)
                guard let fresh = await previewable.preview(arguments: pending.arguments, context: context), !fresh.targetBinding.isEmpty, fresh.targetBinding == pending.targetBinding else {
                    return try await self.transitionLocked(
                        pending: pending,
                        state: .withdrawn,
                        decision: nil,
                        decidedBy: "system",
                        outcome: .withdrawn,
                        reason: "preview changed"
                    )
                }
            }
            do {
                try Task.checkCancellation()
                try await self.requireValid(services)
            } catch {
                return try await self.transitionLocked(
                    pending: pending,
                    state: .withdrawn,
                    decision: nil,
                    decidedBy: "system",
                    outcome: .withdrawn,
                    reason: "invalidated"
                )
            }
            if !self.bindingStillValid(pending) {
                return try await self.transitionLocked(
                    pending: pending,
                    state: .withdrawn,
                    decision: nil,
                    decidedBy: "system",
                    outcome: .withdrawn,
                    reason: "binding changed"
                )
            }
            return try await self.transitionLocked(
                pending: pending,
                state: .granted,
                decision: .approve,
                decidedBy: "owner",
                outcome: .approved,
                reason: nil
            )
        case .deny:
            return try await self.transitionLocked(
                pending: pending,
                state: .denied,
                decision: .deny,
                decidedBy: "owner",
                outcome: .denied,
                reason: nil
            )
        case .expire:
            return try await self.transitionLocked(
                pending: pending,
                state: .expired,
                decision: .expire,
                decidedBy: "owner",
                outcome: .expired,
                reason: nil
            )
        case .withdraw:
            return try await self.transitionLocked(
                pending: pending,
                state: .withdrawn,
                decision: .withdraw,
                decidedBy: "owner",
                outcome: .withdrawn,
                reason: nil
            )
        case .cancel:
            return try await self.transitionLocked(
                pending: pending,
                state: .cancelled,
                decision: .cancel,
                decidedBy: "owner",
                outcome: .cancelled,
                reason: nil
            )
        }
    }

    private func bindingStillValid(_ pending: RayPendingApproval) -> Bool {
        guard let services = self.services else { return false }
        let binding = pending.binding
        guard binding.accountID == self.trusted.accountID,
              binding.sessionID == pending.baseContext.sessionID,
              binding.turnID == pending.baseContext.turnID,
              binding.operationID == pending.operationID else {
            return false
        }
        if let snapshot = services.snapshot {
            guard snapshot.accountID == binding.accountID,
                  snapshot.capabilityGeneration == binding.accountGeneration else {
                return false
            }
        } else {
            guard binding.accountGeneration == self.trusted.capabilityGeneration else {
                return false
            }
        }
        guard let activeRun = self.approvalState.activeRun(), activeRun == pending.runID else {
            return false
        }
        return true
    }

    private func transitionLocked(
        pending: RayPendingApproval,
        state: RayApprovalState,
        decision: RayApprovalDecisionKind?,
        decidedBy: String,
        outcome: RayApprovalDecisionOutcome,
        reason: String?
    ) async throws -> RayApprovalDecisionOutcome {
        guard let services = self.services else {
            throw RayApprovalResponseError.unavailable
        }
        guard let current = self.approvalState.currentPending(), current.cardID == pending.cardID else {
            throw RayApprovalResponseError.unknownCard
        }
        if current.record.state != .pending {
            throw RayApprovalResponseError.alreadyDecided
        }
        guard current.record.version == pending.record.version else {
            throw RayApprovalResponseError.staleCard
        }
        var updated = current.record
        updated.state = state
        updated.decision = decision
        updated.decidedBy = decidedBy
        updated.decidedAt = self.clock.now
        updated.version = current.record.version + 1
        let saved: Bool
        do {
            saved = try await services.approvals.saveApproval(updated, expectedVersion: current.record.version)
        } catch {
            throw RayApprovalResponseError.unavailable
        }
        guard saved else {
            if let latest = self.approvalState.currentPending(), latest.cardID == pending.cardID, latest.record.state != .pending {
                throw RayApprovalResponseError.alreadyDecided
            }
            throw RayApprovalResponseError.staleCard
        }
        self.approvalState.updatePending(cardID: pending.cardID) { value in
            value.record = updated
        }
        self.approvalState.emit(.approvalResolved(RayApprovalUpdate(cardID: pending.cardID, outcome: outcome, reason: reason)))
        current.gate.resolve(.success(outcome))
        return outcome
    }

    // MARK: - Approval lifecycle (runner side)

    func beginAndWaitApproval(
        runID: UUID,
        call: RayToolCall,
        preflight: RayToolPreflight,
        tool: RayTool,
        baseContext: RayToolExecutionContext,
        turn: RayTurn,
        sessionID: RaySessionID,
        turnID: RayTurnID,
        operationID: RayOperationID,
        services: RayRunServices,
        trusted: RayTrustedContext,
        continuation: AsyncThrowingStream<RayRunEvent, Error>.Continuation
    ) async throws -> RayApprovalWaitOutcome {
        guard let preview = preflight.preview, let targetBinding = preflight.targetBinding, !targetBinding.isEmpty else {
            return .error("the action preview is unavailable")
        }
        let cardID = RayApprovalID("approval-\(turnID.rawValue)-\(call.id.rawValue)-\(UUID().uuidString.lowercased())")
        let contentAllowed = RayToolJournalSupport.canStoreContent(retention: trusted.retention, accessPolicy: trusted.accessPolicy)
        let subject = RayToolJournalSupport.subject(for: preflight.definition, preview: preview, contentAllowed: contentAllowed)
        let accountGeneration = services.snapshot?.capabilityGeneration ?? trusted.capabilityGeneration
        let binding = RayToolJournalSupport.approvalBinding(
            accountID: trusted.accountID,
            accountGeneration: accountGeneration,
            sessionID: sessionID,
            turnID: turnID,
            toolCallID: call.id,
            operationID: operationID,
            definition: preflight.definition,
            targetBinding: targetBinding,
            argumentsDigest: preflight.argumentsDigest,
            turnStateVersion: turn.stateVersion
        )
        let createdAt = self.clock.now
        let deadline = createdAt.addingTimeInterval(max(0, self.configuration.approvalTimeout))
        let record = RayToolJournalSupport.makeApprovalRecord(
            id: cardID,
            binding: binding,
            preview: preview,
            arguments: call.arguments,
            subject: subject,
            createdAt: createdAt,
            deadline: deadline,
            retention: trusted.retention,
            accessPolicy: trusted.accessPolicy
        )
        do {
            let saved = try await services.approvals.saveApproval(record, expectedVersion: nil)
            guard saved else {
                return .error("the approval card could not be saved")
            }
        } catch {
            return .error("the approval store is unavailable")
        }
        let gate = RayApprovalGate()
        let pending = RayPendingApproval(
            runID: runID,
            cardID: cardID,
            definition: preflight.definition,
            tool: tool,
            operationID: operationID,
            baseContext: baseContext,
            isEditable: preview.isEditable,
            gate: gate,
            arguments: call.arguments,
            argumentsDigest: preflight.argumentsDigest,
            preview: preview,
            targetBinding: targetBinding,
            binding: binding,
            record: record,
            timerTask: nil
        )
        guard self.approvalState.installPending(pending) else {
            return .error("another approval card is already pending")
        }
        let card = RayToolJournalSupport.approvalCard(from: record, preview: preview, isEditable: preview.isEditable)
        continuation.yield(.approvalRequired(card))
        let timer = self.makeApprovalTimer(runID: runID, cardID: cardID, deadline: deadline)
        if !self.approvalState.setTimer(cardID: cardID, task: timer) {
            timer.cancel()
        }
        do {
            let outcome = try await gate.wait(onCancel: { [weak self] in
                guard let self = self else { return }
                _ = Task {
                    await self.cancelPendingApproval(runID: runID, cardID: cardID)
                }
            })
            let snapshot = self.approvalState.removePending(cardID: cardID)
            switch outcome {
            case .approved:
                guard let snapshot = snapshot else {
                    return .error("the approval state was lost")
                }
                return .approved(RayApprovedAction(
                    cardID: cardID,
                    arguments: snapshot.arguments,
                    argumentsDigest: snapshot.argumentsDigest,
                    preview: snapshot.preview,
                    targetBinding: snapshot.targetBinding,
                    binding: snapshot.binding
                ))
            case .denied:
                return .denied("the action was denied by the owner")
            case .expired:
                return .expired("the approval expired")
            case .withdrawn:
                return .withdrawn("the approval was withdrawn")
            case .cancelled:
                return .cancelled("the approval was cancelled")
            case .edited:
                return .error("the approval was not resolved")
            }
        } catch {
            _ = self.approvalState.removePending(cardID: cardID)
            throw error
        }
    }

    func makeToolContextFromPending(_ pending: RayPendingApproval, now: Date, approvedEffect: RayEffectKey?) -> RayToolExecutionContext {
        let base = pending.baseContext
        return RayToolExecutionContext(
            accountID: base.accountID,
            sessionID: base.sessionID,
            turnID: base.turnID,
            operationID: base.operationID,
            model: base.model,
            messageCount: base.messageCount,
            iteration: base.iteration,
            authorization: base.authorization,
            accessPolicy: base.accessPolicy,
            clientContext: base.clientContext,
            approvedEffect: approvedEffect,
            now: now,
            timeZone: base.timeZone,
            locale: base.locale
        )
    }

    private func makeApprovalTimer(runID: UUID, cardID: RayApprovalID, deadline: Date) -> Task<Void, Never> {
        return Task { [weak self] in
            guard let self = self else { return }
            let remaining = deadline.timeIntervalSince(self.clock.now)
            if remaining > 0 {
                let clamped = min(remaining, 86_400)
                try? await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
            }
            if Task.isCancelled {
                return
            }
            await self.expirePendingApprovalIfDue(runID: runID, cardID: cardID)
        }
    }

    private func expirePendingApprovalIfDue(runID: UUID, cardID: RayApprovalID) async {
        await self.approvalSerializer.acquire()
        _ = await self.expirePendingLocked(runID: runID, cardID: cardID)
        await self.approvalSerializer.release()
    }

    private func expirePendingLocked(runID: UUID, cardID: RayApprovalID) async -> Bool {
        guard let services = self.services else { return false }
        guard let pending = self.approvalState.currentPending(), pending.runID == runID, pending.cardID == cardID else {
            return false
        }
        if pending.record.state != .pending {
            return false
        }
        let now = self.clock.now
        guard now >= pending.record.deadline else {
            return false
        }
        var updated = pending.record
        updated.state = .expired
        updated.decision = .expire
        updated.decidedBy = "timeout"
        updated.decidedAt = now
        updated.version = pending.record.version + 1
        do {
            let saved = try await services.approvals.saveApproval(updated, expectedVersion: pending.record.version)
            guard saved else { return false }
        } catch {
            return false
        }
        self.approvalState.updatePending(cardID: cardID) { value in
            value.record = updated
        }
        self.approvalState.emit(.approvalResolved(RayApprovalUpdate(cardID: cardID, outcome: .expired, reason: "deadline")))
        pending.gate.resolve(.success(.expired))
        return true
    }

    private func cancelPendingApproval(runID: UUID, cardID: RayApprovalID) async {
        await self.approvalSerializer.acquire()
        if let pending = self.approvalState.currentPending(), pending.runID == runID, pending.cardID == cardID {
            if pending.record.state == .pending {
                var updated = pending.record
                updated.state = .cancelled
                updated.decision = .cancel
                updated.decidedBy = "runtime"
                updated.decidedAt = self.clock.now
                updated.version = pending.record.version + 1
                var saved = false
                if let services = self.services {
                    saved = (try? await services.approvals.saveApproval(updated, expectedVersion: pending.record.version)) ?? false
                }
                if saved {
                    self.approvalState.updatePending(cardID: cardID) { value in
                        value.record = updated
                    }
                    self.approvalState.emit(.approvalResolved(RayApprovalUpdate(cardID: cardID, outcome: .cancelled, reason: "cancelled")))
                }
            }
            // A cancelled turn must never stay suspended on a card.
            pending.gate.resolve(.failure(CancellationError()))
        }
        await self.approvalSerializer.release()
    }
}
