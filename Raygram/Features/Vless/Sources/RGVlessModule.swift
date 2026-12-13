import Foundation
import Display
import SwiftSignalKit
import AccountContext
import RGCore
import RGHooks
import RGSettingsMenu
import RGFeaturesShared

/// Entry point of the RGVless feature module («Ещё › VPN по подписке»). Owner: W3-5.
public enum RGVlessModule {
    static let serversTab = RGMenuTabID("vless.servers")
    static let mainSection = RGMenuSectionID("vless.main")
    static let optionsSection = RGMenuSectionID("vless.options")

    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        RGVlessSettings.declare()
        let _ = RGVlessLegacy.loopbackPort

        RGVlessModule.registerMenu()

        // «О приложении › Сторонние компоненты» (requests/W3-5.md R5): the core is Xray-core
        // (MPL-2.0) with its Go dependencies (BSD / MIT / Apache-2.0); listed only in builds that
        // carry the core.
        RGMenuRegistry.register(license: RGMenuLicense(
            id: "vless.xrayCore",
            name: "Xray-core",
            license: "MPL-2.0",
            url: "https://github.com/XTLS/Xray-core",
            note: { RGAppStrings.Vless.License.note },
            order: 100,
            isVisible: {
                return RGXrayCore.isBundled
            }
        ))

        RGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            RGVlessController.shared.attach(context: context)
        }, order: 0)

        // Telegram's proxy screen links here: with the VPN on, Telegram's proxy is the core's loopback
        // entry, which that screen does not list.
        RGVpnEntryPoint.makeScreen = { context in
            guard let context = context as? AccountContext else {
                return nil
            }
            return rgVlessMakeServersController(context: context)
        }
        RGVpnEntryPoint.stateText = {
            if !RGXrayCore.isBundled {
                return RGAppStrings.Vless.ProxyEntry.notBundled
            }
            return RGVlessSettings.enabled.value ? RGAppStrings.Vless.ProxyEntry.on : RGAppStrings.Vless.ProxyEntry.off
        }

        RGVlessLegacy.registerMigration()

        // Starts the core in the background if the VPN was on (nothing is loaded otherwise).
        RGVlessController.shared.setup()
    }

    private static func registerMenu() {
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: RGVlessModule.mainSection,
            screen: .tab(.moreVpn),
            order: 300,
            footer: { _ in
                return RGXrayCore.isBundled ? nil : RGAppStrings.Vless.Status.notBundled
            }
        ))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: RGVlessModule.optionsSection,
            screen: .tab(.moreVpn),
            order: 400,
            footer: { _ in RGAppStrings.Vless.Menu.footer }
        ))

        RGMenuRegistry.register(RGMenuRow(
            id: "vless.enabled",
            section: RGVlessModule.mainSection,
            order: 100,
            title: { RGAppStrings.Vless.Menu.enable },
            subtitle: { RGAppStrings.Vless.Menu.enableInfo },
            kind: .toggle(.global(RGVlessSettings.enabled)),
            searchKeywords: { [RGAppStrings.Vless.Menu.keywords] },
            isEnabled: { _ in
                // Switching on needs the core in this build and a chosen server; switching off is
                // always possible.
                if RGVlessSettings.enabled.value {
                    return true
                }
                return RGXrayCore.isBundled && !RGVlessSettings.selectedServer.value.isEmpty
            }
        ))

        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: RGVlessModule.serversTab,
                parent: .tab(.moreVpn),
                title: { RGAppStrings.Vless.Menu.servers },
                makeScreen: { context in
                    return rgVlessMakeServersController(context: context.context)
                },
                searchKeywords: { [RGAppStrings.Vless.Menu.keywords] }
            ),
            linkIn: RGVlessModule.mainSection,
            order: 200,
            subtitle: { RGAppStrings.Vless.Menu.serversInfo },
            icon: .bundle("Chat/Context Menu/Globe"),
            label: { _ in
                let id = RGVlessSettings.selectedServer.value
                if id.isEmpty {
                    return RGAppStrings.Vless.Menu.noServer
                }
                return RGVlessStore.shared.server(id: id)?.1.name
            }
        )

        RGMenuRegistry.register(RGMenuRow(
            id: "vless.proxyBypassOnVpn",
            section: RGVlessModule.optionsSection,
            order: 100,
            title: { RGAppStrings.Vless.Menu.bypass },
            subtitle: { RGAppStrings.Vless.Menu.bypassInfo },
            kind: .toggle(.global(RGNetworkSpoofSharedSettings.proxyBypassOnVpn))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "vless.sendHwid",
            section: RGVlessModule.optionsSection,
            order: 200,
            title: { RGAppStrings.Vless.Menu.hwid },
            subtitle: { RGAppStrings.Vless.Menu.hwidInfo },
            kind: .toggle(.global(RGVlessSettings.sendHwid))
        ))
    }
}
