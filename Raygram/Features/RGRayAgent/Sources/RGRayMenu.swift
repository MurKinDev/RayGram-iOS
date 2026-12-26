import Foundation
import RGCore
import RGSettingsMenu
import SwiftSignalKit

/// Use the same glass ItemList screens, navigation and search as the rest of RayGram.
enum RGRayMenu {
    static let main = RGMenuTabID("ray.main")
    static let connection = RGMenuTabID("ray.connection")
    static let responses = RGMenuTabID("ray.responses")
    static let access = RGMenuTabID("ray.access")

    enum Group: String {
        case start, profiles, credentials, model, check, delete, behavior, limits, web, transfer

        var id: RGMenuSectionID { RGMenuSectionID("ray.settings." + self.rawValue) }
    }

    static func register() {
        let home = RGMenuScreenID.tab(main)
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: main, parent: .category(.more), title: { RGAppStrings.Ray.title },
                searchKeywords: { [RGAppStrings.Ray.Settings.openChat, RGAppStrings.Ray.Entry.chatListA11y, "AI", "LLM"] }
            ), linkIn: .moreTabs, order: 50, subtitle: { RGAppStrings.Ray.Settings.menuInfo }, icon: .system("sparkles"))

        dynamic(.start, tab: main, order: 100)
        toggle(
            "enabled", group: Group.start.id, order: 10, setting: RGRaySettings.isEnabled,
            title: { RGAppStrings.Ray.Settings.enabled }, detail: { RGAppStrings.Ray.Settings.enabledInfo })

        RGMenuRegistry.register(RGMenuRow(
            id: "ray.showInChats", section: Group.start.id, order: 30, title: { RGAppStrings.Ray.Entry.showInChats },
            kind: .toggle(.account(RGRaySettings.showInChats))))
        let links = RGMenuSectionID("ray.settings.links")
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: links, screen: home, order: 200))
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: connection, parent: home, title: { RGAppStrings.Ray.Settings.profile },
                searchKeywords: {
                    [
                        RGAppStrings.Ray.Settings.apiKey, RGAppStrings.Ray.Settings.baseUrl, "Base URL",
                        RGAppStrings.Ray.Settings.model, RGAppStrings.Ray.Settings.models, RGAppStrings.Ray.Settings.check,
                        RGAppStrings.Ray.Settings.addProfile, RGAppStrings.Ray.Settings.deleteProfile,
                    ]
                }
            ), linkIn: links, order: 10, subtitle: { RGAppStrings.Ray.Settings.profileInfo }, icon: .system("network"))
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: responses, parent: home, title: { RGAppStrings.Ray.Settings.responses },
                searchKeywords: {
                    [
                        RGAppStrings.Ray.Settings.systemPrompt, RGAppStrings.Ray.Settings.toolsMode,
                        RGAppStrings.Ray.Settings.streaming, RGAppStrings.Ray.Settings.temperature,
                        RGAppStrings.Ray.Settings.maxTokens, RGAppStrings.Ray.Settings.maxIterations,
                        RGAppStrings.Ray.Web.title, RGAppStrings.Ray.Web.backend,
                    ]
                }
            ), linkIn: links, order: 20, subtitle: { RGAppStrings.Ray.Settings.responsesInfo }, icon: .system("slider.horizontal.3"))
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: access, parent: home, title: { RGAppStrings.Ray.Access.sectionTitle },
                searchKeywords: {
                    [
                        RGAppStrings.Ray.Access.transfer, RGAppStrings.Ray.Access.consentRevoke, RGAppStrings.Ray.Access.otherChats,
                        RGAppStrings.Ray.Access.tools,
                    ]
                }
            ), linkIn: links, order: 30, subtitle: { RGAppStrings.Ray.Access.summary }, icon: .system("hand.raised"))

        RGRayMemoryMenu.register(home: home, links: links)

        let history = RGMenuSectionID("ray.settings.history")
        RGMenuRegistry.register(
            section: RGMenuSectionDescriptor(
                id: history, screen: home, order: 300, footer: { _ in RGAppStrings.Ray.Settings.retentionInfo }))
        toggle(
            "history", group: history, order: 10, setting: RGRaySettings.keepHistory, title: { RGAppStrings.Ray.Settings.retention })

        dynamic(.profiles, tab: connection, order: 100, header: { RGAppStrings.Ray.Settings.connections })
        dynamic(.credentials, tab: connection, order: 200, header: { "API" })
        dynamic(.model, tab: connection, order: 300)
        dynamic(.check, tab: connection, order: 400, footer: { _ in RGAppStrings.Ray.Settings.checkInfo })
        dynamic(.delete, tab: connection, order: 500)
        dynamic(.behavior, tab: responses, order: 100, footer: { _ in RGAppStrings.Ray.Settings.toolsInfo })
        dynamic(.limits, tab: responses, order: 200, header: { RGAppStrings.Ray.Settings.limits })
        dynamic(.web, tab: responses, order: 300, header: { RGAppStrings.Ray.Web.title }, footer: { _ in RGAppStrings.Ray.Web.info })
        registerAccess()
    }

    private static func registerAccess() {
        let screen = RGMenuScreenID.tab(access)
        let reading = RGMenuSectionID("ray.settings.reading")
        RGMenuRegistry.register(
            section: RGMenuSectionDescriptor(id: reading, screen: screen, order: 100, header: { RGAppStrings.Ray.Access.reading },
                footer: { _ in RGAppStrings.Ray.Access.otherChatsInfo }))
        RGMenuRegistry.register(dynamicRowsIn: reading) { menu in
            RGRaySettings.excludedPeers.signal(for: menu.accountID)
            |> deliverOnMainQueue
            |> map { exclusions in
                [RGMenuRow(
                    id: "ray.settings.exclusions", section: reading, order: 10,
                    title: { RGAppStrings.Ray.Access.otherChats },
                    icon: .system("eye.slash"),
                    kind: .action { menu in MainActor.assumeIsolated { RGRayMenuEditor.chooseExclusions(in: menu) } },
                    label: { _ in exclusions.isEmpty ? RGAppStrings.Ray.Access.none : String(exclusions.count) }
                )]
            }
        }

        dynamic(.transfer, tab: access, order: 200, header: { RGAppStrings.Ray.Access.data })
        toggle(
            "storage", group: Group.transfer.id, order: 30, setting: RGRaySettings.allowStorage, resetAccess: true,
            title: { RGAppStrings.Ray.Access.storage }, detail: { RGAppStrings.Ray.Access.storageInfo })

        let actions = RGMenuSectionID("ray.settings.actions")
        RGMenuRegistry.register(
            section: RGMenuSectionDescriptor(
                id: actions, screen: screen, order: 300, footer: { _ in RGAppStrings.Ray.Access.changeResets }))
        toggle(
            "actions", group: actions, order: 10, setting: RGRaySettings.allowMutatingActions,
            title: { RGAppStrings.Ray.Access.actions }, detail: { RGAppStrings.Ray.Access.actionsInfo })
        RGMenuRegistry.register(
            RGMenuRow(
                id: "ray.settings.toolFilter", section: actions, order: 20, title: { RGAppStrings.Ray.Access.tools },
                kind: .action { menu in MainActor.assumeIsolated { RGRayMenuEditor.editTools(in: menu) } },
                label: { menu in
                    let count = RGRayAccessSettings.decodeToolNames(RGRaySettings.enabledTools.value(for: menu.accountID)).count
                    return count == 0 ? RGAppStrings.Ray.Access.all : String(count)
                }
            ))
    }

    private static func toggle(
        _ id: String, group: RGMenuSectionID, order: Int, setting: RGAccountSetting<Bool>, resetAccess: Bool = false,
        title: @escaping () -> String, detail: (() -> String)? = nil
    ) {
        let binding = RGMenuBinding<Bool>(
            key: setting.key,
            read: { setting.value(for: $0) },
            write: { value, account in
                guard setting.value(for: account) != value else { return }
                setting.set(value, for: account)
                RGRayRuntime.shared.invalidateAccess(accountID: account)
            },
            // The menu resets only registered bindings. Include exclusions, tools and consent
            // in the first access binding so resetting the screen also revokes those grants.
            isDefaultValue: { account in
                resetAccess ? RGRaySettings.accessSettings(for: account) == RGRayAccessSettings() : setting.isDefault(for: account)
            },
            resetValue: { account in
                if resetAccess {
                    guard RGRaySettings.accessSettings(for: account) != RGRayAccessSettings() else { return }
                    RGRaySettings.store(RGRayAccessSettings(), for: account)
                } else {
                    guard !setting.isDefault(for: account) else { return }
                    setting.reset(for: account)
                }
                RGRayRuntime.shared.invalidateAccess(accountID: account)
            }
        )
        RGMenuRegistry.register(
            RGMenuRow(id: "ray.toggle." + id, section: group, order: order, title: title, subtitle: detail, kind: .toggle(binding)))
    }

    private static func dynamic(
        _ group: Group, tab: RGMenuTabID, order: Int, header: (() -> String)? = nil, footer: ((RGMenuContext) -> String?)? = nil
    ) {
        RGMenuRegistry.register(
            section: RGMenuSectionDescriptor(id: group.id, screen: .tab(tab), order: order, header: header, footer: footer))
        RGMenuRegistry.register(dynamicRowsIn: group.id) { menu in
            MainActor.assumeIsolated {
                RGRayMenuSession.session(for: menu).rows(in: group)
            }
        }
    }
}
