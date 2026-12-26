import Foundation
import Postbox
import TelegramCore
import RGCore

public extension NotificationInfoMessageAttributeFlags {
    /// Local-only Ray origin bit kept in the standard NotificationInfo attribute. The standard
    /// outgoing/forward attribute filters preserve this attribute and its `muted` bit remains
    /// untouched; the wire serializers only inspect the known notification bits. The bit is carried
    /// over server updates by `RGRayOriginTracking` (and by the RayGram local-attribute carry-over).
    static let rayOrigin = NotificationInfoMessageAttributeFlags(rawValue: 1 << 30)
}

/// Marker stored on messages submitted by Ray so later history/trigger processing can recognize the
/// agent's own output and must not start a new chain from it (stage 07.2.3). It is deliberately
/// separate from `isPluginOrigin`, which stays reserved for the plugin host.
///
/// The class is also a RayGram local attribute, so the existing attribute carry-over keeps it when
/// Telegram stores the server version of the message again or edits it.
public final class RGRayOriginMessageAttribute: RGAntiDeleteLocalAttribute {
    /// The Ray turn that produced the message, when known. Nil for a Ray action without turn context
    /// (for example a forward); the marker itself still identifies the message as Ray origin.
    public let turnID: String?

    public init(turnID: String? = nil) {
        self.turnID = turnID.flatMap { $0.isEmpty ? nil : $0 }
    }

    public required init(decoder: PostboxDecoder) {
        let value = decoder.decodeStringForKey("turnID", orElse: "")
        self.turnID = value.isEmpty ? nil : value
    }

    public func encode(_ encoder: PostboxEncoder) {
        if let turnID {
            encoder.encodeString(turnID, forKey: "turnID")
        } else {
            encoder.encodeNil(forKey: "turnID")
        }
    }

    public static func isRayOrigin(in attributes: [MessageAttribute]) -> Bool {
        if attributes.contains(where: { $0 is RGRayOriginMessageAttribute }) {
            return true
        }
        return attributes.contains(where: { attribute in
            guard let notification = attribute as? NotificationInfoMessageAttribute else {
                return false
            }
            return notification.flags.contains(.rayOrigin)
        })
    }

    public static func originTurnID(in attributes: [MessageAttribute]) -> String? {
        for attribute in attributes {
            if let origin = attribute as? RGRayOriginMessageAttribute {
                return origin.turnID
            }
        }
        return nil
    }

    public static func isRayMessage(_ message: Message) -> Bool {
        return self.isRayOrigin(in: message.attributes)
    }
}

/// Registers the Ray origin attribute with Postbox and preserves it when Telegram stores a server
/// version of a message over the local one. Call `register()` from the feature registration before
/// `RGHookRegistry.freeze()` (the app and every extension that opens an account), so decoding works
/// before any Ray actor exists. Registered once by RGMessagesShared.
public enum RGRayOriginTracking {
    /// Attributes attached to a message created by Ray. Both are stored initially: the standard
    /// notification attribute survives the outgoing/forward whitelist immediately, and the custom
    /// attribute carries the turn id and is attached to the stored message right after enqueue.
    public static func originAttributes(turnID: String?) -> [MessageAttribute] {
        return [
            NotificationInfoMessageAttribute(flags: .rayOrigin),
            RGRayOriginMessageAttribute(turnID: turnID)
        ]
    }

    static func register() {
        RGMessageAttributeHooks.declareEncodables.register({
            declareEncodable(RGRayOriginMessageAttribute.self, f: { RGRayOriginMessageAttribute(decoder: $0) })
        })
        RGMessageAttributeHooks.mergeAttributes.register({ previous, updated in
            RGRayOriginTracking.mergeLocalAttributes(previous: previous, into: &updated)
        })
    }

    static func mergeLocalAttributes(previous: [MessageAttribute], into updated: inout [MessageAttribute]) {
        if !updated.contains(where: { $0 is RGRayOriginMessageAttribute }),
           let origin = previous.first(where: { $0 is RGRayOriginMessageAttribute }) {
            updated.append(origin)
        }
        let previousHasRayFlag = previous.contains(where: { attribute in
            guard let notification = attribute as? NotificationInfoMessageAttribute else {
                return false
            }
            return notification.flags.contains(.rayOrigin)
        })
        guard previousHasRayFlag else {
            return
        }
        if let index = updated.firstIndex(where: { $0 is NotificationInfoMessageAttribute }),
           let notification = updated[index] as? NotificationInfoMessageAttribute {
            if !notification.flags.contains(.rayOrigin) {
                let merged = NotificationInfoMessageAttributeFlags(rawValue: notification.flags.rawValue | NotificationInfoMessageAttributeFlags.rayOrigin.rawValue)
                updated[index] = NotificationInfoMessageAttribute(flags: merged)
            }
        } else {
            updated.append(NotificationInfoMessageAttribute(flags: .rayOrigin))
        }
    }

    /// Convenience for future trigger/history filtering without touching Postbox internals.
    public static func isRayOrigin(in attributes: [MessageAttribute]) -> Bool {
        return RGRayOriginMessageAttribute.isRayOrigin(in: attributes)
    }

    public static func isRayMessage(_ message: Message) -> Bool {
        return RGRayOriginMessageAttribute.isRayMessage(message)
    }

    public static func originTurnID(in attributes: [MessageAttribute]) -> String? {
        return RGRayOriginMessageAttribute.originTurnID(in: attributes)
    }
}
