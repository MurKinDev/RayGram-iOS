import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import RGCore
import RGHooks
import RGSettingsMenu
import RGExtrasHooks

enum RGTikTokSettings {
    /// «Скачивать видео из TikTok»: a TikTok link sent to a chat downloads the post without the
    /// watermark; a link in any message gets «Скачать без водяного знака» in its menu.
    static let isEnabled = RGSetting<Bool>("tikTok.isEnabled", default: false)
    /// A link sent from the composer is followed by the video itself, sent to the same chat as soon as it
    /// is downloaded (owner 2026-11-09: «скачивались сразу видео и отправлялись»).
    static let autoSend = RGSetting<Bool>("tikTok.autoSend", default: true)
    /// The downloaded post is also added to Photos (owner 2026-11-09: «и не отправлялись в фото»: off by
    /// default). «Скачать без водяного знака» from a link's menu always adds it: that is what it is for.
    static let saveToPhotos = RGSetting<Bool>("tikTok.saveToPhotos", default: false)

    static func declare() {
        let _ = RGTikTokSettings.isEnabled
        let _ = RGTikTokSettings.autoSend
        let _ = RGTikTokSettings.saveToPhotos
    }
}

/// Entry point of the RGTikTok feature module: downloading TikTok posts by link.
public enum RGTikTokModule {
    /// Declares settings, menu rows and hook handlers. Called once on the main thread from
    /// `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        assert(Thread.isMainThread)
        RGTikTokSettings.declare()
        RGTikTokMenu.register()
        RGTikTokDownloads.shared.removeStaleFiles()

        // A link sent from the composer. With «Отправлять видео в чат» the send is taken over (owner
        // 2026-11-09: «ссылка должна перехватываться и сразу отправляться видео»): the composer is cleared and
        // the video goes in the message's place, with the rest of its text as the caption and its reply; if
        // the post cannot be downloaded, the message goes as written. Without it the link is sent as usual and
        // the post only downloads. Edits are never touched. Early, so a feature that rewrites the text first
        // (translation) does not hide the link.
        RGChatScreenHooks.willSendText.register({ request, _ in
            guard RGTikTokSettings.isEnabled.value, !request.isEditing else {
                return false
            }
            let text = request.state.inputText.string
            if text.range(of: "tiktok", options: .caseInsensitive) == nil {
                return false
            }
            let links = RGTikTokLinks.links(in: text)
            if links.isEmpty {
                return false
            }
            guard RGTikTokSettings.autoSend.value, let peerId = request.chatLocation.peerId else {
                RGTikTokDownloads.shared.start(text: text, context: request.context, peerId: request.chatLocation.peerId, threadId: request.chatLocation.threadId)
                return false
            }
            let caption = RGTikTokLinks.removingLinks(from: text)
            request.replace(ChatTextInputState())
            request.clearReply()
            RGTikTokDownloads.shared.startInPlaceOfMessage(links: links, text: text, caption: caption, context: request.context, peerId: peerId, threadId: request.chatLocation.threadId, replyToMessageId: request.replyToMessageId)
            return true
        }, order: -1000)

        // Any link's long-press menu.
        RGExtrasUIHooks.linkActions.register({ link in
            guard RGTikTokSettings.isEnabled.value, let tikTokLink = RGTikTokLinks.link(fromString: link.url) else {
                return []
            }
            let context = link.context
            return [
                RGExtrasLinkAction(title: RGAppStrings.TikTok.Link.download, iconName: "Chat/Context Menu/Download", action: {
                    let chat = rgTikTokTopChat(context: context)
                    RGTikTokDownloads.shared.start(link: tikTokLink, context: context, peerId: chat?.peerId, threadId: chat?.threadId)
                })
            ]
        })

        // The strip under the chat's pinned panel.
        RGChatScreenHooks.overlays.register({ screen in
            guard RGTikTokSettings.isEnabled.value, !screen.isPreview, screen.chatLocation.peerId != nil else {
                return []
            }
            return [RGTikTokStrip(screen: screen)]
        }, order: 600)
    }
}

/// The chat on top of the account's stack (a link menu does not say which chat it was opened in).
func rgTikTokTopChat(context: AccountContext) -> ChatLocation? {
    guard let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
        return nil
    }
    for controller in navigationController.viewControllers.reversed() {
        if let chat = controller as? ChatController {
            return chat.chatLocation
        }
    }
    return nil
}

enum RGTikTokMenu {
    static let section = RGMenuSectionID("tikTok.main")

    static func register() {
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGTikTokMenu.section, screen: .tab(.mediaDownloads), order: 350, header: { RGAppStrings.TikTok.Menu.header }, footer: { _ in RGAppStrings.TikTok.Menu.footer }))
        RGMenuRegistry.register(RGMenuRow(
            id: "tikTok.isEnabled",
            section: RGTikTokMenu.section,
            order: 100,
            title: { RGAppStrings.TikTok.Menu.enable },
            subtitle: { RGAppStrings.TikTok.Menu.enableInfo },
            kind: .toggle(.global(RGTikTokSettings.isEnabled)),
            searchKeywords: { [RGAppStrings.TikTok.Menu.keywords] }
        ))
        let isEnabled: (RGMenuContext) -> Bool = { _ in RGTikTokSettings.isEnabled.value }
        RGMenuRegistry.register(RGMenuRow(
            id: "tikTok.autoSend",
            section: RGTikTokMenu.section,
            order: 200,
            title: { RGAppStrings.TikTok.Menu.autoSend },
            subtitle: { RGAppStrings.TikTok.Menu.autoSendInfo },
            kind: .toggle(.global(RGTikTokSettings.autoSend)),
            isVisible: isEnabled
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "tikTok.saveToPhotos",
            section: RGTikTokMenu.section,
            order: 300,
            title: { RGAppStrings.TikTok.Menu.saveToPhotos },
            subtitle: { RGAppStrings.TikTok.Menu.saveToPhotosInfo },
            kind: .toggle(.global(RGTikTokSettings.saveToPhotos)),
            isVisible: isEnabled
        ))
    }
}
