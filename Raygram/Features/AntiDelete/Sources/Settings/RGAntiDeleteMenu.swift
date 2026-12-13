import Foundation
import UIKit
import Display
import TelegramCore
import AccountContext
import RGCore
import RGSettingsMenu
import RGFeaturesShared

// Menu rows of «Сообщения › Удалённые и изменённые», the «Сообщения» preview and the bookmark rows
// in «Меню и жесты». One place per setting; titles are computed at display time.

extension RGMenuTabID {
    static let antiDeleteHistory = RGMenuTabID("antiDelete.history")
    static let antiDeleteExclusions = RGMenuTabID("antiDelete.exclusions")
    static let bookmarksAll = RGMenuTabID("bookmarks.all")
}

extension RGMenuSectionID {
    static let antiDeleteEdits = RGMenuSectionID("antiDelete.edits")
    static let antiDeleteStorage = RGMenuSectionID("antiDelete.storage")
}

enum RGAntiDeleteMenu {
    private static var capturesAnything: Bool {
        return RGAntiDeleteSettings.enabled.value || RGAntiDeleteSettings.keepOwn.value || RGAntiDeleteSettings.keepSelfDestructing.value
    }

    private static func percent(_ value: Double) -> String {
        return RGAppStrings.AntiDelete.Menu.percent(value: "\(Int(value.rounded()))")
    }

    static func register() {
        let main = RGMenuSectionID.main(of: .messagesAntiDelete)

        // MARK: Previews

        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.categoryPreview",
            section: .messagesPreview,
            order: 100,
            title: { "" },
            kind: .preview(.miniChat(RGMiniChatConfiguration(scope: "antiDelete", height: 300.0, content: { context in
                return RGAntiDeleteMenu.previewContent(context)
            })))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.preview",
            section: .preview(of: .messagesAntiDelete),
            order: 100,
            title: { "" },
            kind: .preview(.miniChat(RGMiniChatConfiguration(scope: "antiDelete", height: 300.0, content: { context in
                return RGAntiDeleteMenu.previewContent(context)
            })))
        ))

        // MARK: Deleted messages

        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.enabled",
            section: main,
            order: 100,
            title: { RGAppStrings.AntiDelete.Menu.enabled },
            subtitle: { RGAppStrings.AntiDelete.Menu.enabledInfo },
            kind: .toggle(.global(RGAntiDeleteSettings.enabled)),
            searchKeywords: { [RGAppStrings.AntiDelete.Menu.keywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.keepOwn",
            section: main,
            order: 200,
            title: { RGAppStrings.AntiDelete.Menu.keepOwn },
            subtitle: { RGAppStrings.AntiDelete.Menu.keepOwnInfo },
            kind: .toggle(.global(RGAntiDeleteSettings.keepOwn))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.keepSelfDestructing",
            section: main,
            order: 300,
            title: { RGAppStrings.AntiDelete.Menu.keepSelfDestructing },
            subtitle: { RGAppStrings.AntiDelete.Menu.keepSelfDestructingInfo },
            kind: .toggle(.global(RGAntiDeleteSettings.keepSelfDestructing))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.secretChats",
            section: main,
            order: 400,
            title: { RGAppStrings.AntiDelete.Menu.secretChats },
            subtitle: { RGAppStrings.AntiDelete.Menu.secretChatsInfo },
            kind: .toggle(.global(RGAntiDeleteSettings.secretChats)),
            isVisible: { _ in RGAntiDeleteMenu.capturesAnything || RGAntiDeleteSettings.editHistory.value }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.keepMedia",
            section: main,
            order: 500,
            title: { RGAppStrings.AntiDelete.Menu.keepMedia },
            subtitle: { RGAppStrings.AntiDelete.Menu.keepMediaInfo },
            kind: .toggle(.global(RGAntiDeleteSettings.keepMedia)),
            isVisible: { _ in RGAntiDeleteMenu.capturesAnything }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.transparency",
            section: main,
            order: 600,
            title: { RGAppStrings.AntiDelete.Menu.transparency },
            kind: .slider(.global(RGAntiDeleteSettings.transparency), range: RGAntiDeleteSettings.transparencyRange, step: 5.0, format: { value in
                return RGAntiDeleteMenu.percent(value)
            })
        ))
        // A reply to a deleted message needs no setting: it always goes as AyuGram's pseudo-reply
        // (an ordinary message with the quote on top) — the preview and «Сохранять удалённые» say so.

        // MARK: Edits and local edits — one section (owner, 2026-10-27: «сожмём вкладку»)

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .antiDeleteEdits, screen: .tab(.messagesAntiDelete), order: 300, header: { RGAppStrings.AntiDelete.Menu.editsHeader }, footer: { _ in RGAppStrings.AntiDelete.Menu.editsFooter }))
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.editHistory",
            section: .antiDeleteEdits,
            order: 100,
            title: { RGAppStrings.AntiDelete.Menu.editHistory },
            subtitle: { RGAppStrings.AntiDelete.Menu.editHistoryInfo },
            kind: .toggle(.global(RGAntiDeleteSettings.editHistory)),
            searchKeywords: { [RGAppStrings.AntiDelete.Menu.editKeywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.editHistoryInline",
            section: .antiDeleteEdits,
            order: 200,
            title: { RGAppStrings.AntiDelete.Menu.editHistoryInline },
            subtitle: { RGAppStrings.AntiDelete.Menu.editHistoryInlineInfo },
            kind: .toggle(.global(RGAntiDeleteSettings.editHistoryInline)),
            isVisible: { _ in RGAntiDeleteSettings.editHistory.value }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.versionsTransparency",
            section: .antiDeleteEdits,
            order: 300,
            title: { RGAppStrings.AntiDelete.Menu.versionsTransparency },
            kind: .slider(.global(RGAntiDeleteSettings.versionsTransparency), range: RGAntiDeleteSettings.transparencyRange, step: 5.0, format: { value in
                return RGAntiDeleteMenu.percent(value)
            }),
            isVisible: { _ in RGAntiDeleteSettings.editHistory.value && RGAntiDeleteSettings.editHistoryInline.value }
        ))

        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.localEdit",
            section: .antiDeleteEdits,
            order: 500,
            title: { RGAppStrings.AntiDelete.Menu.localEdit },
            subtitle: { RGAppStrings.AntiDelete.Menu.localEditInfo },
            kind: .toggle(.global(RGAntiDeleteSettings.localEdit))
        ))

        // MARK: Storage

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .antiDeleteStorage, screen: .tab(.messagesAntiDelete), order: 600, header: { RGAppStrings.AntiDelete.Menu.storageHeader }, footer: { _ in RGAppStrings.AntiDelete.Menu.autoClearFooter }))
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: .antiDeleteHistory,
                parent: .tab(.messagesAntiDelete),
                title: { RGAppStrings.AntiDelete.History.title },
                makeScreen: { context in
                    return rgMakeAntiDeleteHistoryController(context: context.context, kind: .deleted)
                },
                searchKeywords: { [RGAppStrings.AntiDelete.Menu.historyKeywords] }
            ),
            linkIn: .antiDeleteStorage,
            order: 100,
            subtitle: { RGAppStrings.AntiDelete.Menu.historyInfo },
            icon: .bundle("Chat/Context Menu/Time"),
            label: { context in
                let deleted = RGAntiDeleteAccounts.shared.summary(account: context.context.account.id, kind: .deleted).totalCount
                let edited = RGAntiDeleteAccounts.shared.summary(account: context.context.account.id, kind: .edited).totalCount
                if deleted + edited == 0 {
                    return nil
                }
                return "\(deleted + edited)"
            }
        )
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: .antiDeleteExclusions,
                parent: .tab(.messagesAntiDelete),
                title: { RGAppStrings.AntiDelete.Exclusions.title },
                makeScreen: { context in
                    return rgMakeAntiDeleteExclusionsController(context: context.context)
                },
                searchKeywords: { [RGAppStrings.AntiDelete.Menu.exclusionsKeywords] }
            ),
            linkIn: .antiDeleteStorage,
            order: 200,
            subtitle: { RGAppStrings.AntiDelete.Menu.exclusionsInfo },
            icon: .bundle("Chat/Context Menu/Ban"),
            label: { context in
                let account = context.accountID
                var count = RGAntiDeleteSettings.excludedPeers.value(for: account).count + RGAntiDeleteSettings.excludedFolders.value(for: account).count
                for setting in [RGAntiDeleteSettings.excludeGroups, RGAntiDeleteSettings.excludeBots, RGAntiDeleteSettings.excludeChannels] where setting.value {
                    count += 1
                }
                return count == 0 ? nil : "\(count)"
            }
        )
        RGMenuRegistry.register(RGMenuRow(
            id: "antiDelete.autoClear",
            section: .antiDeleteStorage,
            order: 300,
            title: { RGAppStrings.AntiDelete.Menu.autoClear },
            icon: .bundle("Chat/Context Menu/Timer"),
            kind: .choice(.global(RGAntiDeleteSettings.autoClear), options: RGAntiDeleteRetention.allCases.map { retention in
                return RGMenuChoiceOption(value: retention.rawValue, title: { RGAntiDeleteMenu.retentionTitle(retention) })
            })
        ))

        // MARK: Bookmarks («Меню и жесты»)

        let gestures = RGMenuSectionID.main(of: .messagesMenuGestures)
        RGMenuRegistry.register(RGMenuRow(
            id: "bookmarks.enabled",
            section: gestures,
            order: 800,
            title: { RGAppStrings.Bookmarks.Menu.enabled },
            subtitle: { RGAppStrings.Bookmarks.Menu.enabledInfo },
            icon: .bundle("Chat/Context Menu/Tag"),
            kind: .toggle(.global(RGBookmarkSettings.enabled)),
            searchKeywords: { [RGAppStrings.Bookmarks.Menu.keywords] }
        ))
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: .bookmarksAll,
                parent: .tab(.messagesMenuGestures),
                title: { RGAppStrings.Bookmarks.All.title },
                makeScreen: { context in
                    return rgMakeBookmarksController(context: context.context, peerId: nil)
                },
                searchKeywords: { [RGAppStrings.Bookmarks.Menu.keywords] }
            ),
            linkIn: gestures,
            order: 900,
            subtitle: { RGAppStrings.Bookmarks.Menu.allInfo },
            icon: .bundle("Chat/Context Menu/ReadingList")
        )
    }

    static func retentionTitle(_ retention: RGAntiDeleteRetention) -> String {
        switch retention {
        case .never:
            return RGAppStrings.AntiDelete.AutoClear.never
        case .day:
            return RGAppStrings.AntiDelete.AutoClear.day
        case .week:
            return RGAppStrings.AntiDelete.AutoClear.week
        case .month:
            return RGAppStrings.AntiDelete.AutoClear.month
        case .quarter:
            return RGAppStrings.AntiDelete.AutoClear.quarter
        case .year:
            return RGAppStrings.AntiDelete.AutoClear.year
        }
    }

    /// The «Сообщения» preview, as the chat shows it with the current switches: while deleted
    /// messages are kept, a deleted one with the current transparency and a reply to it exactly as
    /// it is sent — AyuGram's pseudo-reply, the quote on top (no author line: a one-to-one chat with
    /// that author); with them off neither exists, as in Telegram. The edited message carries the
    /// history mark only while the history is kept.
    static func previewContent(_ context: RGMenuContext) -> RGMiniChatContent {
        let keepsDeleted = RGAntiDeleteSettings.enabled.value
        let deletedText = RGAppStrings.AntiDelete.Preview.deletedText
        let transparency = context.displayValue(.global(RGAntiDeleteSettings.transparency))
        var messages: [RGPreviewMessage] = []
        messages.append(RGPreviewMessage(id: 1, isOutgoing: false, text: RGAppStrings.AntiDelete.Preview.firstText, ageSeconds: 900))
        if keepsDeleted {
            messages.append(RGPreviewMessage(id: 2, isOutgoing: false, text: deletedText, alpha: RGAntiDeleteSettings.alpha(forTransparency: transparency), mark: RGPreviewMark(statusText: RGAntiDeleteDecorations.deletedMark), ageSeconds: 840))
        }
        let historyMark: RGPreviewMark? = RGAntiDeleteSettings.editHistory.value ? RGPreviewMark(statusText: RGAntiDeleteDecorations.historyMark(versionCount: 1)) : nil
        messages.append(RGPreviewMessage(id: 3, isOutgoing: false, text: RGAppStrings.AntiDelete.Preview.editedText, isEdited: true, mark: historyMark, ageSeconds: 600))
        if keepsDeleted {
            messages.append(RGPreviewMessage(id: 4, isOutgoing: true, text: RGAppStrings.AntiDelete.Preview.replyText, quote: deletedText, ageSeconds: 300))
        }
        return RGMiniChatContent(header: RGMiniChatContent.sampleHeader(), messages: messages)
    }
}
