import Foundation
import RayContracts

/// A snapshot for one invocation of startRun. Reused across tool steps and compaction retries.
public struct RayTurnMemory: Sendable {
    let access: RayMemoryAccess
    let sessionID: RaySessionID
    let items: [RayMemoryItem]

    public static func load(
        access: RayMemoryAccess, sessionID: RaySessionID, profile: RayProfile,
        trusted: RayTrustedContext, query: String, provider: any RayMemoryProviding,
        isValid: RayValidityCheck
    ) async throws -> RayTurnMemory? {
        guard self.allowed(access, sessionID, profile, trusted),
              !RayPromptBuilder.shouldSkipMemoryLookup(query) else { return nil }
        guard !Task.isCancelled, await isValid() else { throw CancellationError() }
        let items = await provider.relevant(query: query, audience: .ownerPrivate, limit: 3)
        guard !Task.isCancelled, await isValid() else { throw CancellationError() }
        let safe = items.prefix(3).filter { $0.audience == .ownerPrivate && $0.origin == .owner && !$0.content.isEmpty }
        return RayTurnMemory(access: access, sessionID: sessionID, items: safe)
    }

    static func allowed(_ access: RayMemoryAccess, _ session: RaySessionID, _ profile: RayProfile, _ trusted: RayTrustedContext) -> Bool {
        trusted.audience == .ownerPrivate && trusted.origin == .owner && trusted.retention == .persistent &&
        session.rawValue.hasPrefix(access.sessionPrefix) && !trusted.accessPolicy.allowContextTransfer &&
        trusted.accessPolicy.allowStorage && !trusted.authorization.allowedToolNames.contains(where: { $0.hasPrefix("tg_") }) &&
        access.permits(profile, accountID: trusted.accountID, normalizedURL: trusted.baseURL)
    }
}
