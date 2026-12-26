import Foundation
import RayContracts

public enum RayToolPolicy {
    public static let telegramToolPrefix = "tg_"

    public static func isTelegramTool(_ name: String) -> Bool {
        return name.hasPrefix(self.telegramToolPrefix)
    }

    public static func isMutation(_ definition: RayToolDefinition) -> Bool {
        return definition.effectClass.isMutating || definition.requiresConfirmation
    }

    public static func isNetworkTool(_ definition: RayToolDefinition) -> Bool {
        return definition.category == "web" || definition.category == "network"
    }

    public static func requiresApproval(_ definition: RayToolDefinition) -> Bool {
        return self.isMutation(definition)
    }

    public static func telegramScopeGranted(_ policy: RayAccessPolicy) -> Bool {
        return policy.allowCurrentChat || !policy.allowedPeerIDs.isEmpty || policy.allowSearchOutsideCurrentChat
    }

    public static func canUseTelegramTools(_ policy: RayAccessPolicy, servicesAvailable: Bool) -> Bool {
        return servicesAvailable && self.telegramScopeGranted(policy) && policy.allowContextTransfer
    }

    public static func canUseMutations(_ policy: RayAccessPolicy, servicesAvailable: Bool) -> Bool {
        return servicesAvailable && policy.allowMutatingActions
    }

    public static func isOffered(_ definition: RayToolDefinition, authorization: RayAuthorization, accessPolicy: RayAccessPolicy, servicesAvailable: Bool) -> Bool {
        guard authorization.allows(tool: definition.name) else {
            return false
        }
        guard accessPolicy.allowsTool(definition.name) else {
            return false
        }
        if self.isNetworkTool(definition) && !authorization.allowNetwork {
            return false
        }
        if self.isTelegramTool(definition.name) && !self.canUseTelegramTools(accessPolicy, servicesAvailable: servicesAvailable) {
            return false
        }
        if self.isMutation(definition) && !self.canUseMutations(accessPolicy, servicesAvailable: servicesAvailable) {
            return false
        }
        return true
    }

    public static func offeredDefinitions(_ definitions: [RayToolDefinition], authorization: RayAuthorization, accessPolicy: RayAccessPolicy, servicesAvailable: Bool) -> [RayToolDefinition] {
        return definitions
            .filter { self.isOffered($0, authorization: authorization, accessPolicy: accessPolicy, servicesAvailable: servicesAvailable) }
            .sorted { $0.name < $1.name }
    }
}
