import Foundation
import Display
import ItemListUI
import TelegramCore
import TelegramPresentationData
import RGCore
import RGSettingsMenu

/// The «Local Premium» tab of the RayGram menu (More): the master switch and the client-only switches
/// that live next to it. Profile rows and the actual behaviour are in the other files of the module.
enum RGLocalPremiumMenu {
    static let tab = RGMenuTabID("localPremium")
    private static let linkSection = RGMenuSectionID("more.localPremiumLink")
    private static let mainSection = RGMenuSectionID("localPremium.main")

    static func register() {
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(
            id: RGLocalPremiumMenu.tab,
            parent: .category(.more),
            title: { RGAppStrings.LocalPremium.title },
            searchKeywords: { [RGAppStrings.LocalPremium.subtitle] }
        ))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: RGLocalPremiumMenu.linkSection,
            screen: .category(.more),
            order: 450
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "localPremium.link",
            section: RGLocalPremiumMenu.linkSection,
            order: 100,
            title: { RGAppStrings.LocalPremium.title },
            subtitle: { RGAppStrings.LocalPremium.subtitle },
            icon: .system("star.fill"),
            kind: .tab(RGLocalPremiumMenu.tab),
            searchKeywords: { [RGAppStrings.LocalPremium.title, RGAppStrings.LocalPremium.subtitle] }
        ))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: RGLocalPremiumMenu.mainSection,
            screen: .tab(RGLocalPremiumMenu.tab),
            order: 100,
            footer: { _ in RGAppStrings.LocalPremium.masterInfo }
        ))

        RGMenuRegistry.register(RGMenuRow(
            id: "localPremium.master",
            section: RGLocalPremiumMenu.mainSection,
            order: 100,
            title: { RGAppStrings.LocalPremium.master },
            subtitle: { RGAppStrings.LocalPremium.masterInfo },
            kind: .custom({ context in
                return RGLocalPremiumMenu.switchItem(
                    context: context,
                    title: RGAppStrings.LocalPremium.master,
                    subtitle: RGAppStrings.LocalPremium.masterInfo,
                    value: RGLocalPremiumSettings.isEnabled,
                    updated: { value in
                        RGLocalPremiumSettings.isEnabled = value
                    }
                )
            })
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "localPremium.registrationDate",
            section: RGLocalPremiumMenu.mainSection,
            order: 200,
            title: { RGAppStrings.LocalPremium.registrationDate },
            subtitle: { RGAppStrings.LocalPremium.registrationDateInfo },
            kind: .custom({ context in
                return RGLocalPremiumMenu.switchItem(
                    context: context,
                    title: RGAppStrings.LocalPremium.registrationDate,
                    subtitle: RGAppStrings.LocalPremium.registrationDateInfo,
                    value: RGLocalPremiumSettings.showsAccountAge,
                    updated: { value in
                        RGLocalPremiumSettings.showsAccountAge = value
                    }
                )
            })
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "localPremium.dataCenter",
            section: RGLocalPremiumMenu.mainSection,
            order: 250,
            title: { RGAppStrings.LocalPremium.dataCenter },
            subtitle: { RGAppStrings.LocalPremium.dataCenterInfo },
            kind: .custom({ context in
                return RGLocalPremiumMenu.switchItem(
                    context: context,
                    title: RGAppStrings.LocalPremium.dataCenter,
                    subtitle: RGAppStrings.LocalPremium.dataCenterInfo,
                    value: RGLocalPremiumSettings.showsDataCenter,
                    updated: { value in
                        RGLocalPremiumSettings.showsDataCenter = value
                    }
                )
            })
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "localPremium.similarChannels",
            section: RGLocalPremiumMenu.mainSection,
            order: 300,
            title: { RGAppStrings.LocalPremium.similarChannels },
            subtitle: { RGAppStrings.LocalPremium.similarChannelsInfo },
            kind: .custom({ context in
                return RGLocalPremiumMenu.switchItem(
                    context: context,
                    title: RGAppStrings.LocalPremium.similarChannels,
                    subtitle: RGAppStrings.LocalPremium.similarChannelsInfo,
                    value: RGLocalPremiumSettings.hidesSimilarChannels,
                    updated: { value in
                        RGLocalPremiumSettings.hidesSimilarChannels = value
                    }
                )
            })
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "localPremium.highQualityStories",
            section: RGLocalPremiumMenu.mainSection,
            order: 400,
            title: { RGAppStrings.LocalPremium.highQualityStories },
            subtitle: { RGAppStrings.LocalPremium.highQualityStoriesInfo },
            kind: .custom({ context in
                return RGLocalPremiumMenu.switchItem(
                    context: context,
                    title: RGAppStrings.LocalPremium.highQualityStories,
                    subtitle: RGAppStrings.LocalPremium.highQualityStoriesInfo,
                    value: RGLocalPremiumSettings.highQualityStories,
                    updated: { value in
                        RGLocalPremiumSettings.highQualityStories = value
                    }
                )
            })
        ))
    }

    private static func switchItem(context: RGMenuContext, title: String, subtitle: String, value: Bool, updated: @escaping (Bool) -> Void) -> ListViewItem {
        return ItemListSwitchItem(
            presentationData: context.itemListPresentationData,
            systemStyle: .glass,
            title: title,
            text: subtitle,
            value: value,
            maximumNumberOfLines: 2,
            sectionId: context.sectionId,
            style: .blocks,
            updated: updated
        )
    }
}