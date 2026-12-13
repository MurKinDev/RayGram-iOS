import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ItemListUI
import PresentationDataUtils
import AlertUI
import RGCore
import RGSettingsMenu
import RGFeaturesShared

extension RGMenuTabID {
    static let rayActivities = RGMenuTabID("rayMode.activities")
}

extension RGMenuSectionID {
    static let rayActivitiesMain = RGMenuSectionID("rayMode.activities.main")
    static let rayExceptionTypes = RGMenuSectionID("rayMode.exceptions.types")
}

/// Rows of the «Приватность» category (PLAN §2.1): preview, the ray-mode group and its rows, the
/// exceptions and send-delay tabs, «Следы»; plus «Скрыть сообщения заблокированных» in the
/// «Сообщения › Чаты» section where PLAN §2.2 puts it.
enum RGRayMenu {
    static func register() {
        RGRayPreview.register()
        RGRayMenu.registerRaySection()
        RGRayMenu.registerActivitiesTab()
        RGRayMenu.registerExceptionsTab()
        RGRayMenu.registerSendDelayTab()
        RGRayMenu.registerTraces()
        RGRayMenu.registerChatsSection()
    }

    // MARK: Ray mode

    private static func registerRaySection() {
        let section = RGMenuSectionID.privacyRayMode

        RGMenuRegistry.register(RGMenuRow(
            id: "rayMode.group",
            section: section,
            order: 100,
            title: { RGAppStrings.RayMode.Menu.group },
            subtitle: { RGAppStrings.RayMode.Menu.groupInfo },
            kind: .expandableGroup(master: .account(RGRaySettings.isEnabled), children: [
                RGMenuRow(id: "rayMode.hideReadReceipts", section: section, order: 100, title: { RGAppStrings.RayMode.Menu.hideReadReceipts }, subtitle: { RGAppStrings.RayMode.Menu.hideReadReceiptsInfo }, kind: .toggle(.account(RGRaySettings.hideReadReceipts)), searchKeywords: { [RGAppStrings.RayMode.Menu.keywordRead] }),
                RGMenuRow(id: "rayMode.hideStoryViews", section: section, order: 200, title: { RGAppStrings.RayMode.Menu.hideStoryViews }, subtitle: { RGAppStrings.RayMode.Menu.hideStoryViewsInfo }, kind: .toggle(.account(RGRaySettings.hideStoryViews)), searchKeywords: { [RGAppStrings.RayMode.Menu.keywordStories] }),
                RGMenuRow(id: "rayMode.hideOnline", section: section, order: 300, title: { RGAppStrings.RayMode.Menu.hideOnline }, subtitle: { RGAppStrings.RayMode.Menu.hideOnlineInfo }, kind: .toggle(.account(RGRaySettings.hideOnline)), searchKeywords: { [RGAppStrings.RayMode.Menu.keywordOnline] }),
                RGMenuRow(id: "rayMode.hideTyping", section: section, order: 400, title: { RGAppStrings.RayMode.Menu.hideTyping }, subtitle: { RGAppStrings.RayMode.Menu.hideTypingInfo }, kind: .toggle(.account(RGRaySettings.hideTyping)), searchKeywords: { [RGAppStrings.RayMode.Menu.keywordTyping] })
            ]),
            searchKeywords: { [RGAppStrings.RayMode.Menu.keywordRay] }
        ))

        RGMenuRegistry.register(RGMenuRow(
            id: "rayMode.readOnAction",
            section: section,
            order: 300,
            title: { RGAppStrings.RayMode.Menu.readOnAction },
            subtitle: { RGAppStrings.RayMode.Menu.readOnActionInfo },
            kind: .toggle(.account(RGRaySettings.readOnAction)),
            isEnabled: { context in
                return RGRaySettings.isEnabled.value(for: context.accountID)
            }
        ))

        RGMenuRegistry.register(RGMenuRow(
            id: "rayMode.alwaysOnline",
            section: section,
            order: 400,
            title: { RGAppStrings.RayMode.Menu.alwaysOnline },
            subtitle: { RGAppStrings.RayMode.Menu.alwaysOnlineInfo },
            kind: .toggle(.account(RGRaySettings.alwaysOnline)),
            searchKeywords: { [RGAppStrings.RayMode.Menu.keywordOnline] },
            // Grey while ray mode hides "online": the switch must not look active when it is not.
            isEnabled: { context in
                return !RGRayPolicy.isFunctionOn(.online, account: context.accountID)
            }
        ))

        RGMenuRegistry.register(RGMenuRow(
            id: "rayMode.readLocally",
            section: section,
            order: 700,
            title: { RGAppStrings.RayMode.Menu.readLocally },
            subtitle: { RGAppStrings.RayMode.Menu.readLocallyInfo },
            icon: .bundle("Chat/Context Menu/ReadAll"),
            kind: .action({ context in
                RGRayMenu.confirm(context, title: RGAppStrings.RayMode.Menu.readLocallyConfirmTitle, text: RGAppStrings.RayMode.Menu.readLocallyConfirmText, action: RGAppStrings.RayMode.Menu.readLocally, perform: {
                    let accountContext = context.context
                    let _ = (RGRayReadAll.readLocally(context: accountContext)
                    |> deliverOnMainQueue).start(next: { count in
                        context.presentToast(RGAppStrings.RayMode.Menu.readLocallyDone(count: count))
                    })
                })
            }),
            searchKeywords: { [RGAppStrings.RayMode.Menu.keywordRead] },
            label: { context in
                let count = RGRayReadLedger.shared.localReadCount(account: context.accountID)
                return count > 0 ? "\(count)" : nil
            }
        ))

        RGMenuRegistry.register(RGMenuRow(
            id: "rayMode.readOnServer",
            section: section,
            order: 800,
            title: { RGAppStrings.RayMode.Menu.readOnServer },
            subtitle: { RGAppStrings.RayMode.Menu.readOnServerInfo },
            icon: .bundle("Chat/Context Menu/MarkAsRead"),
            kind: .action({ context in
                RGRayMenu.confirm(context, title: RGAppStrings.RayMode.Menu.readOnServerConfirmTitle, text: RGAppStrings.RayMode.Menu.readOnServerConfirmText, action: RGAppStrings.RayMode.Menu.readOnServer, perform: {
                    let accountContext = context.context
                    let _ = (RGRayReadAll.readOnServer(context: accountContext)
                    |> deliverOnMainQueue).start(next: { count in
                        context.presentToast(RGAppStrings.RayMode.Menu.readOnServerDone(count: count))
                    })
                })
            }),
            searchKeywords: { [RGAppStrings.RayMode.Menu.keywordRead] },
            label: { context in
                let pending = RGRayReadLedger.shared.pendingKeys(account: context.accountID)
                let count = pending.kept.count + pending.local.count
                return count > 0 ? "\(count)" : nil
            }
        ))
    }

    static func confirm(_ context: RGMenuContext, title: String, text: String, action: String, perform: @escaping () -> Void) {
        let presentationData = context.presentationData
        let alert = textAlertController(context: context.context, title: title, text: text, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: action, action: perform)
        ])
        context.present(alert)
    }

    // MARK: Activity statuses

    static func activityTitle(_ kind: RGRayActivityKind) -> String {
        switch kind {
        case .typingText:
            return RGAppStrings.RayMode.Activity.typingText
        case .recordingVoice:
            return RGAppStrings.RayMode.Activity.recordingVoice
        case .recordingInstantVideo:
            return RGAppStrings.RayMode.Activity.recordingInstantVideo
        case .uploadingInstantVideo:
            return RGAppStrings.RayMode.Activity.uploadingInstantVideo
        case .uploadingVideo:
            return RGAppStrings.RayMode.Activity.uploadingVideo
        case .uploadingPhoto:
            return RGAppStrings.RayMode.Activity.uploadingPhoto
        case .uploadingFile:
            return RGAppStrings.RayMode.Activity.uploadingFile
        case .choosingSticker:
            return RGAppStrings.RayMode.Activity.choosingSticker
        case .playingGame:
            return RGAppStrings.RayMode.Activity.playingGame
        case .speakingInGroupCall:
            return RGAppStrings.RayMode.Activity.speakingInGroupCall
        case .interactingWithEmoji:
            return RGAppStrings.RayMode.Activity.interactingWithEmoji
        case .seeingEmojiInteraction:
            return RGAppStrings.RayMode.Activity.seeingEmojiInteraction
        }
    }

    private static func registerActivitiesTab() {
        // Shown only while «Не отправлять «печатает»» is on: an empty tab has no link (no dead screen).
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: .rayActivities,
                parent: .category(.privacy),
                title: { RGAppStrings.RayMode.Menu.activities },
                topView: RGMenuTopView(content: .emoji("✍️"), text: { RGAppStrings.RayMode.Menu.activitiesInfo }),
                searchKeywords: { [RGAppStrings.RayMode.Menu.keywordTyping] }
            ),
            linkIn: .privacyRayMode,
            order: 200,
            subtitle: { RGAppStrings.RayMode.Menu.activitiesInfo },
            icon: .bundle("Chat/Context Menu/Edit"),
            label: { context in
                let account = context.accountID
                var shown = 0
                for kind in RGRayActivityKind.allCases where RGRaySettings.shownActivity(kind).value(for: account) {
                    shown += 1
                }
                return RGAppStrings.RayMode.Menu.activitiesShown(shown: "\(shown)", total: "\(RGRayActivityKind.allCases.count)")
            }
        )
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: .rayActivitiesMain,
            screen: .tab(.rayActivities),
            order: 200,
            header: { RGAppStrings.RayMode.Menu.activitiesHeader },
            footer: { _ in RGAppStrings.RayMode.Menu.activitiesFooter },
            isVisible: { context in
                return RGRaySettings.hideTyping.value(for: context.accountID)
            }
        ))
        var order = 100
        for kind in RGRayActivityKind.allCases {
            RGMenuRegistry.register(RGMenuRow(
                id: "rayMode.activityShown.\(kind.rawValue)",
                section: .rayActivitiesMain,
                order: order,
                title: { RGRayMenu.activityTitle(kind) },
                kind: .toggle(.account(RGRaySettings.shownActivity(kind)))
            ))
            order += 100
        }
    }

    // MARK: Exceptions

    /// PLAN §2.1: «Чаты / Папки / Типы» as a segment in the navbar of the skeleton's tab. Chats and
    /// folders are runtime rows of their sections (RGRayExceptionRows); the types are settings.
    private static func registerExceptionsTab() {
        let tab = RGMenuTabID.privacyRayExceptions
        RGMenuRegistry.register(segments: [
            RGMenuSegment(id: "chats", title: { RGAppStrings.RayMode.Exceptions.chats }),
            RGMenuSegment(id: "folders", title: { RGAppStrings.RayMode.Exceptions.folders }),
            RGMenuSegment(id: "types", title: { RGAppStrings.RayMode.Exceptions.typesSegment })
        ], for: tab)

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: RGRayExceptionRows.chatsSection,
            screen: .tab(tab),
            order: 300,
            segment: "chats",
            footer: { _ in RGAppStrings.RayMode.Exceptions.chatsInfo }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "rayMode.exceptions.add",
            section: RGRayExceptionRows.chatsSection,
            order: 100,
            title: { RGAppStrings.RayMode.Exceptions.add },
            icon: .bundle("Chat/Context Menu/AddUser"),
            kind: .action({ context in
                RGRayExceptionRows.presentPicker(context)
            }),
            searchKeywords: { [RGAppStrings.RayMode.Exceptions.chatsInfo] },
            label: { context in
                let count = RGRaySettings.exceptions.value(for: context.accountID).count
                return count > 0 ? "\(count)" : nil
            }
        ))
        RGMenuRegistry.register(dynamicRowsIn: RGRayExceptionRows.chatsSection, { context in
            return RGRayExceptionRows.chatRows(context)
        })

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: RGRayExceptionRows.foldersSection,
            screen: .tab(tab),
            order: 400,
            segment: "folders",
            header: { RGAppStrings.RayMode.Exceptions.foldersInfo },
            footer: { _ in RGAppStrings.RayMode.Exceptions.foldersFooter }
        ))
        RGMenuRegistry.register(dynamicRowsIn: RGRayExceptionRows.foldersSection, { context in
            return RGRayExceptionRows.folderRows(context)
        })

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: .rayExceptionTypes,
            screen: .tab(tab),
            order: 500,
            segment: "types",
            header: { RGAppStrings.RayMode.Exceptions.typesHeader },
            footer: { _ in RGAppStrings.RayMode.Exceptions.typesFooter }
        ))
        RGMenuRegistry.register(RGMenuRow(id: "rayMode.exceptAllChannels", section: .rayExceptionTypes, order: 100, title: { RGAppStrings.RayMode.Exceptions.allChannels }, kind: .toggle(.account(RGRaySettings.exceptAllChannels))))
        RGMenuRegistry.register(RGMenuRow(id: "rayMode.exceptAllGroups", section: .rayExceptionTypes, order: 200, title: { RGAppStrings.RayMode.Exceptions.allGroups }, kind: .toggle(.account(RGRaySettings.exceptAllGroups))))
    }

    // MARK: Send delay

    private static func registerSendDelayTab() {
        let main = RGMenuSectionID.main(of: .privacySendDelay)
        RGMenuRegistry.register(RGMenuRow(
            id: "sendDelay.isEnabled",
            section: main,
            order: 100,
            title: { RGAppStrings.RayMode.SendDelay.toggle },
            subtitle: { RGAppStrings.RayMode.SendDelay.toggleInfo },
            kind: .toggle(.account(RGRaySettings.sendDelayEnabled))
        ))
        // One delay for text and media since 2026-10-27 (were two sliders).
        RGMenuRegistry.register(RGMenuRow(
            id: "sendDelay.seconds",
            section: main,
            order: 200,
            title: { RGAppStrings.RayMode.SendDelay.delay },
            kind: .slider(.account(RGRaySettings.sendDelaySeconds), range: RGSendDelaySeconds.range, step: 1.0, format: { value in
                return RGAppStrings.RayMode.SendDelay.seconds(count: Int(value))
            }),
            isVisible: { context in
                return RGRaySettings.sendDelayEnabled.value(for: context.accountID)
            }
        ))
    }

    // MARK: Traces

    private static func registerTraces() {
        RGMenuRegistry.register(RGMenuRow(id: "rayMode.confirmCalls", section: .privacyTraces, order: 100, title: { RGAppStrings.RayMode.Traces.confirmCalls }, subtitle: { RGAppStrings.RayMode.Traces.confirmCallsInfo }, kind: .toggle(.global(RGRaySettings.confirmCalls))))
        RGMenuRegistry.register(RGMenuRow(id: "rayMode.warnBeforeStories", section: .privacyTraces, order: 200, title: { RGAppStrings.RayMode.Traces.warnBeforeStories }, subtitle: { RGAppStrings.RayMode.Traces.warnBeforeStoriesInfo }, kind: .toggle(.global(RGRaySettings.warnBeforeStories))))
        RGMenuRegistry.register(RGMenuRow(id: "rayMode.hidePhoneInSettings", section: .privacyTraces, order: 300, title: { RGAppStrings.RayMode.Traces.hidePhone }, subtitle: { RGAppStrings.RayMode.Traces.hidePhoneInfo }, kind: .toggle(.global(RGRaySettings.hidePhoneInSettings))))
    }

    // MARK: Messages › Chats

    private static func registerChatsSection() {
        RGMenuRegistry.register(RGMenuRow(
            id: "rayMode.hideBlockedMessages",
            section: .messagesChats,
            order: 450,
            title: { RGAppStrings.RayMode.Blocked.toggle },
            subtitle: { RGAppStrings.RayMode.Blocked.toggleInfo },
            kind: .toggle(.account(RGRaySettings.hideBlockedMessages))
        ))
    }
}
