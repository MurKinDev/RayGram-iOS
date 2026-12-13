import RGSimpleSettings
import RGStrings
import CountrySelectionUI
import Foundation
import UIKit
import AccountContext
import PeerInfoData
import TelegramPresentationData
import TelegramCore
import TelegramStringFormatting

func sgPeerInfoProfileItems(nearestChatParticipant: (String?, Int32?), data: PeerInfoScreenData, context: AccountContext, presentationData: PresentationData, interaction: PeerInfoInteraction, isMyProfile: Bool, hasRGDataCenter: Bool) -> [PeerInfoScreenItem] {
    var items: [PeerInfoScreenItem] = []
    var itemId = 0
    var isMutualContact = false

    if case let .user(user) = data.peer {
        isMutualContact = user.flags.contains(.mutualContact)
    }

    if SGSimpleSettings.shared.showDC {
        var phoneCountryText = ""

        if let cachedData = data.cachedData as? CachedUserData, let phoneCountry = cachedData.peerStatusSettings?.phoneCountry {
            var countryName = ""
            let countriesConfiguration = context.currentCountriesConfiguration.with { $0 }
            if let country = countriesConfiguration.countries.first(where: { $0.id == phoneCountry }) {
                countryName = country.localizedName ?? country.name
            } else if phoneCountry == "FT" {
                countryName = presentationData.strings.Chat_NonContactUser_AnonymousNumber
            } else if phoneCountry == "TS" {
                countryName = "Test"
            }
            phoneCountryText = emojiFlagForISOCountryCode(phoneCountry) + " " + countryName
        }
        if hasRGDataCenter {
            if !phoneCountryText.isEmpty {
                items.append(PeerInfoScreenLabeledValueItem(id: itemId, context: context, label: presentationData.strings.Login_SelectCountry, text: phoneCountryText, textColor: .primary, action: nil, requestLayout: { _ in
                    interaction.requestLayout(false)
                }))
                itemId += 1
            }
        } else {
            let dcId = (data.peer?.smallProfileImage?.resource as? CloudPeerPhotoSizeMediaResource)?.datacenterId
            if dcId != nil || !phoneCountryText.isEmpty {
                let dcLabel = dcId.map { "dc: \($0)" } ?? "dc: ?"
                items.append(PeerInfoScreenLabeledValueItem(id: itemId, context: context, label: dcLabel, text: phoneCountryText, textColor: .primary, action: { node, _ in
                    interaction.openSgContextMenu(node, nil, .openURL(url: "https://core.telegram.org/api/datacenter", title: i18n("Chat.DataCenter.LearnMore", presentationData.strings.baseLanguageCode)))
                }, longTapAction: nil, contextAction: { node, gesture, _ in
                    interaction.openSgContextMenu(node, gesture, .openURL(url: "https://core.telegram.org/api/datacenter", title: i18n("Chat.DataCenter.LearnMore", presentationData.strings.baseLanguageCode)))
                }, requestLayout: { _ in
                    interaction.requestLayout(false)
                }))
                itemId += 1
            }
        }
    }

    if SGSimpleSettings.shared.showCreationDate, let channelCreationTimestamp = data.channelCreationTimestamp {
        let creationDateString = stringForDate(timestamp: channelCreationTimestamp, strings: presentationData.strings)
        items.append(PeerInfoScreenLabeledValueItem(id: itemId, context: context, label: i18n("Chat.Created.Label", presentationData.strings.baseLanguageCode), text: creationDateString, textColor: .primary, action: { node, _ in
            interaction.openSgContextMenu(node, nil, .copy(text: creationDateString, copyTitle: presentationData.strings.Chat_Context_Date_Copy, copiedTitle: i18n("Chat.Created.Copied", presentationData.strings.baseLanguageCode)))
        }, longTapAction: nil, contextAction: { node, gesture, _ in
            interaction.openSgContextMenu(node, gesture, .copy(text: creationDateString, copyTitle: presentationData.strings.Chat_Context_Date_Copy, copiedTitle: i18n("Chat.Created.Copied", presentationData.strings.baseLanguageCode)))
        }, requestLayout: { _ in
            interaction.requestLayout(false)
        }))
        itemId += 1
    }

    if SGSimpleSettings.shared.showCreationDate, let invitedAt = nearestChatParticipant.1 {
        let joinedDateString = stringForDate(timestamp: invitedAt, strings: presentationData.strings)
        items.append(PeerInfoScreenLabeledValueItem(id: itemId, context: context, label: i18n("Chat.JoinedDateTitle", presentationData.strings.baseLanguageCode, nearestChatParticipant.0 ?? "chat"), text: joinedDateString, textColor: .primary, action: { node, _ in
            interaction.openSgContextMenu(node, nil, .copy(text: joinedDateString, copyTitle: presentationData.strings.Chat_Context_Date_Copy, copiedTitle: i18n("Chat.JoinedDate.Copied", presentationData.strings.baseLanguageCode)))
        }, longTapAction: nil, contextAction: { node, gesture, _ in
            interaction.openSgContextMenu(node, gesture, .copy(text: joinedDateString, copyTitle: presentationData.strings.Chat_Context_Date_Copy, copiedTitle: i18n("Chat.JoinedDate.Copied", presentationData.strings.baseLanguageCode)))
        }, requestLayout: { _ in
            interaction.requestLayout(false)
        }))
        itemId += 1
    }
    if SGSimpleSettings.shared.showCreationDate && isMutualContact && !isMyProfile {
        items.append(PeerInfoScreenLabeledValueItem(id: itemId, label: i18n("MutualContact.Label", presentationData.strings.baseLanguageCode), text: "", action: nil, longTapAction: { _ in }, requestLayout: { _ in
            interaction.requestLayout(false)
        }))
    }

    return items
}

func sgPeerInfoSettingsProfileIdItems(data: PeerInfoScreenData, interaction: PeerInfoInteraction) -> [PeerInfoScreenItem] {
    let _ = data
    let _ = interaction
    return []
}
