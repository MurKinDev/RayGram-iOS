import Foundation
import UIKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import RGCore
import RGHooks
import RGSettingsMenu

/// Entry point of the RGNetworkSpoof feature module («Приватность › Подмены»). Owner: W3-5.
public enum RGNetworkSpoofModule {
    static let phoneTab = RGMenuTabID("networkSpoof.phone")
    static let profilesTab = RGMenuTabID("networkSpoof.profiles")

    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        RGNetworkSpoofSettings.declare()

        // Own number, on this device only. Hiding the number (W2-1, order 0) wins over replacing it.
        RGPeerInfoHooks.displayedPhoneNumber.register({ request in
            guard request.isAccountPeer else {
                return nil
            }
            let account = request.context.account.id.rg
            guard RGNetworkSpoofSettings.fakePhoneEnabled.value(for: account) else {
                return nil
            }
            let number = RGNetworkSpoofSettings.fakePhone.value(for: account)
            if number.isEmpty {
                return nil
            }
            return .replaced(number)
        }, order: 100)

        // Profile substitution: the whole target peer (namespace included) is opened, so the
        // profile's chat location, shared media and actions all belong to the target.
        RGPeerInfoHooks.redirectPeer.register({ context, peerId in
            if peerId == context.account.peerId {
                return nil
            }
            let account = context.account.id.rg
            guard RGNetworkSpoofSettings.profileRedirectEnabled.value(for: account) else {
                return nil
            }
            guard let target = RGNetworkSpoofSettings.profileRedirects.value(for: account)[peerId.rgKey.stringValue] else {
                return nil
            }
            let targetId = PeerId(rgKey: target)
            return targetId == peerId ? nil : targetId
        }, order: 0)

        RGNetworkSpoofModule.registerMenu()
        RGNetworkSpoofMigrations.register()
    }

    private static func registerMenu() {
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: RGNetworkSpoofModule.phoneTab,
                parent: .tab(.privacySpoofing),
                title: { RGAppStrings.NetworkSpoof.Phone.title },
                makeScreen: { context in
                    return rgSpoofMakePhoneController(context: context.context)
                },
                searchKeywords: { [RGAppStrings.NetworkSpoof.Phone.keywords] }
            ),
            linkIn: .main(of: .privacySpoofing),
            order: 200,
            subtitle: { RGAppStrings.NetworkSpoof.Phone.info },
            icon: .bundle("Chat/Context Menu/Call"),
            label: { context in
                return RGNetworkSpoofSettings.fakePhoneEnabled.value(for: context.accountID) ? RGAppStrings.NetworkSpoof.Menu.on : RGAppStrings.NetworkSpoof.Menu.off
            }
        )
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: RGNetworkSpoofModule.profilesTab,
                parent: .tab(.privacySpoofing),
                title: { RGAppStrings.NetworkSpoof.Profiles.title },
                makeScreen: { context in
                    return rgSpoofMakeProfilesController(context: context.context)
                },
                searchKeywords: { [RGAppStrings.NetworkSpoof.Profiles.keywords] }
            ),
            linkIn: .main(of: .privacySpoofing),
            order: 300,
            subtitle: { RGAppStrings.NetworkSpoof.Profiles.info },
            icon: .bundle("Chat/Context Menu/User"),
            label: { context in
                return RGNetworkSpoofSettings.profileRedirectEnabled.value(for: context.accountID) ? RGAppStrings.NetworkSpoof.Menu.on : RGAppStrings.NetworkSpoof.Menu.off
            }
        )
    }
}
