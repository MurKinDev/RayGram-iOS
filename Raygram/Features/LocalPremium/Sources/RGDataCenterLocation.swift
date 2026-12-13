import Foundation
import TelegramCore
import AccountContext

/// Telegram keeps a profile photo on the datacenter that serves the peer; the account itself is
/// served by its master datacenter. The public Telegram datacenter locations are fixed.
public enum RGDataCenterLocation {
    public static func location(for datacenterId: Int32) -> String? {
        switch datacenterId {
        case 1, 3:
            return "Miami, US"
        case 2, 4:
            return "Amsterdam, NL"
        case 5:
            return "Singapore, SG"
        default:
            return nil
        }
    }

    public static func datacenterId(context: AccountContext, peer: EnginePeer, allowAccountFallback: Bool = true) -> Int32? {
        if let resource = peer.smallProfileImage?.resource as? CloudPeerPhotoSizeMediaResource {
            return Int32(clamping: resource.datacenterId)
        }
        if allowAccountFallback, peer.id == context.account.peerId {
            return Int32(clamping: context.account.network.datacenterId)
        }
        return nil
    }
}