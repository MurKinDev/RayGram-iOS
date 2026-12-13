// Compiled into TelegramUI (filegroup //RayGram/RGHooks:TelegramUIHookSources): launch of
// RayGram in the app and the call-site helpers of the UI points that need TelegramUI's
// internal types (ChatControllerImpl, ChatControllerNode). No feature logic here.

import Foundation
import UIKit
import ObjectiveC
import AsyncDisplayKit
import Display
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramPresentationData
import AccountContext
import ContextUI
import ChatInterfaceState
import ChatPresentationInterfaceState
import SettingsUI
import UIKitRuntimeUtils
import RGCore
import RGHooks
import RGSettingsMenu
import RGFeatures

// MARK: - Launch and lifecycle (FOUNDATION_SPEC §2)

private var rgApplicationLaunched = false

/// RAY hook target: AppDelegate, as soon as the App Group path is known and before the
/// AccountManager and the accounts exist.
func rgApplicationDidLaunch(appGroupPath: String) {
    assert(Thread.isMainThread)
    if rgApplicationLaunched {
        return
    }
    rgApplicationLaunched = true
    RGCore.bootstrap(RGCoreEnvironment(appGroupPath: appGroupPath, process: .app))
    // Screens RGSettingsMenu can not link itself (it sits below SettingsUI).
    RGSettingsMenuEnvironment.shared.makeTelegramLanguageController = { context in
        return LocalizationListController(context: context)
    }
    // `raygram://settings` / `rg://settings` open the RayGram menu (features may claim other links).
    RGLifecycleHooks.openURL.register({ url, context, navigationController in
        guard let scheme = url.scheme?.lowercased(), scheme == "raygram" || scheme == "rg" else {
            return false
        }
        if url.host?.lowercased() == "settings" {
            navigationController.pushViewController(rgMakeSettingsController(context: context))
            return true
        }
        return false
    }, order: 1000)
    // A double tap that edits a message (RGMessageGestureHooks) reaches the chat's input panel.
    RGMessageGestureHooks.editMessage = { chatNode, messageId in
        guard let chatNode = chatNode as? ChatControllerNode, let interfaceInteraction = chatNode.interfaceInteraction else {
            return false
        }
        interfaceInteraction.setupEditMessage(messageId, { _ in })
        return true
    }
    // «В начало чата» of the quick buttons: the first message, not the newest one (performScrollToTop).
    RGChatScreenHooks.scrollToStartOfHistory = { controller in
        (controller as? ChatControllerImpl)?.scrollToStartOfHistory()
    }
    RGChatScreenHooks.composerTextReplacement = { controller, text in
        guard let controller = controller as? ChatControllerImpl, controller.isNodeLoaded,
              let peerId = controller.chatLocation.peerId, peerId.namespace != Namespaces.Peer.SecretChat,
              controller.presentationInterfaceState.interfaceState.editMessage == nil,
              !rgPluginInputIsProtected(controller.presentationInterfaceState),
              controller.chatDisplayNode.textInputPanelNode != nil,
              let interaction = controller.chatDisplayNode.interfaceInteraction else { return false }
        interaction.updateTextInputStateAndMode { _, mode in
            (ChatTextInputState(inputText: text), mode)
        }
        return true
    }
    RGFeatures.registerAll()
    RGCore.runGlobalMigrations()
    RGHookRegistry.freeze()
}

func rgApplicationDidBecomeActive() {
    RGForegroundTaskScheduler.shared.applicationDidBecomeActive()
    RGLifecycleHooks.notifyDidBecomeActive()
}

func rgApplicationWillResignActive() {
    RGForegroundTaskScheduler.shared.applicationWillResignActive()
    RGSettingsStore.shared.flush()
    RGLifecycleHooks.notifyWillResignActive()
}

func rgApplicationDidEnterBackground() {
    RGForegroundTaskScheduler.shared.applicationWillResignActive()
    RGSettingsStore.shared.flush()
    RGLifecycleHooks.notifyDidEnterBackground()
}

/// RAY hook target: SharedAccountContext, whenever the app's PresentationData strings change.
func rgTelegramLanguageDidChange(_ presentationData: PresentationData) {
    // A custom language pack has its own code; its base language decides then (not English).
    RGLocalization.shared.setTelegramLanguageCode(presentationData.strings.primaryComponent.languageCode, baseCode: presentationData.strings.baseLanguageCode)
}

// MARK: - Chat screen

func rgChatScreen(_ controller: ChatControllerImpl) -> RGChatScreen {
    var isPreview = false
    if case .standard(.previewing) = controller.presentationInterfaceState.mode {
        isPreview = true
    }
    return RGChatScreen(context: controller.context, chatLocation: controller.chatLocation, controller: controller, isPreview: isPreview)
}

private var rgChatOverlaysKey: UInt8 = 0

private final class RGChatOverlaysBox: NSObject {
    let overlays: [RGChatOverlay]

    init(overlays: [RGChatOverlay]) {
        self.overlays = overlays
    }
}

/// RAY hook target: ChatControllerNode.init, after the wallpaper and the history are added.
func rgInstallChatOverlays(_ node: ChatControllerNode, context: AccountContext, chatLocation: ChatLocation, controller: ChatControllerImpl?) {
    if RGChatScreenHooks.overlays.isEmpty {
        return
    }
    var isPreview = false
    if let controller, case .standard(.previewing) = controller.presentationInterfaceState.mode {
        isPreview = true
    }
    let overlays = RGChatScreenHooks.makeOverlays(RGChatScreen(context: context, chatLocation: chatLocation, controller: controller, isPreview: isPreview))
    if overlays.isEmpty {
        return
    }
    for overlay in overlays {
        switch overlay.placement {
        case .aboveWallpaper:
            node.backgroundNode.supernode?.insertSubnode(overlay.node, aboveSubnode: node.backgroundNode)
        case .aboveHistory:
            node.historyNodeContainer.supernode?.insertSubnode(overlay.node, aboveSubnode: node.historyNodeContainer)
        }
    }
    objc_setAssociatedObject(node, &rgChatOverlaysKey, RGChatOverlaysBox(overlays: overlays), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
}

/// RAY hook target: ChatControllerNode.containerLayoutUpdated, next to the wallpaper frame.
func rgLayoutChatOverlays(_ node: ChatControllerNode, bounds: CGRect, insets: UIEdgeInsets, transition: ContainedViewLayoutTransition) {
    guard let box = objc_getAssociatedObject(node, &rgChatOverlaysKey) as? RGChatOverlaysBox else {
        return
    }
    for overlay in box.overlays {
        transition.updateFrame(node: overlay.node, frame: bounds)
        overlay.updateLayout(bounds: bounds, insets: insets, transition: transition)
    }
}

private var rgChatChromeCaptureKey: UInt8 = 0

/// RAY hook target: ChatControllerNode.containerLayoutUpdated, after upstream's own capture
/// protection. Hides the chat's chrome (header, input panel, the panels over it, navigation buttons,
/// overlays above the history) from screenshots and recordings while a feature asks for it
/// (RGChatScreenHooks.hidesChromeFromCapture). The layers are only touched when the answer changes.
func rgUpdateChatChromeCaptureProtection(_ node: ChatControllerNode) {
    if RGChatScreenHooks.hidesChromeFromCapture.isEmpty {
        return
    }
    let hides = RGChatScreenHooks.hidesChromeFromCapture(context: node.context, chatLocation: node.chatLocation)
    let applied = (objc_getAssociatedObject(node, &rgChatChromeCaptureKey) as? NSNumber)?.boolValue ?? false
    if hides == applied {
        return
    }
    objc_setAssociatedObject(node, &rgChatChromeCaptureKey, NSNumber(value: hides), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    var layers: [CALayer] = [node.inputPanelContainerNode.layer, node.inputContextPanelContainer.layer, node.navigateButtons.layer]
    if let navigationBar = node.navigationBar {
        layers.append(navigationBar.layer)
    }
    if let box = objc_getAssociatedObject(node, &rgChatOverlaysKey) as? RGChatOverlaysBox {
        for overlay in box.overlays where overlay.placement == .aboveHistory {
            layers.append(overlay.node.layer)
        }
    }
    for layer in layers {
        setLayerDisableScreenshots(layer, hides)
    }
}

/// RAY hook target: ChatControllerNode.shouldAnimateMessageTransition — no send animation while the
/// chrome is hidden from capture (the animation carries the typed text through unprotected layers).
func rgChatChromeHiddenFromCapture(_ node: ChatControllerNode) -> Bool {
    return (objc_getAssociatedObject(node, &rgChatChromeCaptureKey) as? NSNumber)?.boolValue ?? false
}

/// The presentation value can be relaxed by other RayGram features. Also check the raw chat flags.
private func rgPluginInputIsProtected(_ state: ChatPresentationInterfaceState) -> Bool {
    if state.copyProtectionEnabled { return true }
    if let group = state.renderedPeer?.peer as? TelegramGroup { return group.flags.contains(.copyProtectionEnabled) }
    if let channel = state.renderedPeer?.peer as? TelegramChannel { return channel.flags.contains(.copyProtectionEnabled) }
    return false
}

/// RAY hook target: ChatControllerNode.sendCurrentMessage. `true` = a feature took over the send.
func rgInterceptSendCurrentMessage(_ node: ChatControllerNode, proceed: @escaping () -> Void) -> Bool {
    if RGChatScreenHooks.willSendText.isEmpty {
        return false
    }
    guard let panel = node.textInputPanelNode, node.interfaceInteraction != nil else { return false }
    let presentation = node.chatPresentationInterfaceState
    let chatLocation = node.chatLocation
    let state = panel.inputTextState
    let isCopyProtected = rgPluginInputIsProtected(presentation)
    var expectedContent = state.content
    let currentState: () -> ChatTextInputState? = { [weak node, weak panel] in
        guard let node, let panel, node.textInputPanelNode === panel, node.view.window != nil,
              node.chatLocation == chatLocation else { return nil }
        let current = node.chatPresentationInterfaceState
        guard current.subject == presentation.subject,
              current.inputMode == presentation.inputMode,
              rgPluginInputIsProtected(current) == isCopyProtected,
              current.interfaceState.editMessage == presentation.interfaceState.editMessage,
              current.interfaceState.replyMessageSubject == presentation.interfaceState.replyMessageSubject,
              current.interfaceState.forwardMessageIds == presentation.interfaceState.forwardMessageIds,
              current.interfaceState.forwardOptionsState == presentation.interfaceState.forwardOptionsState,
              current.interfaceState.sendMessageEffect == presentation.interfaceState.sendMessageEffect,
              current.interfaceState.silentPosting == presentation.interfaceState.silentPosting,
              current.interfaceState.postSuggestionState == presentation.interfaceState.postSuggestionState else { return nil }
        let input = panel.inputTextState
        return input.content == expectedContent ? input : nil
    }
    return RGChatScreenHooks.interceptSend(request: RGComposedTextRequest(
        context: node.context,
        chatLocation: chatLocation,
        state: state,
        owner: ObjectIdentifier(node),
        isCopyProtected: isCopyProtected,
        currentState: currentState,
        replace: { [weak node] state in
            guard currentState() != nil, let interaction = node?.interfaceInteraction else { return }
            expectedContent = state.content
            interaction.updateTextInputStateAndMode { _, mode in (state, mode) }
        },
        isEditing: presentation.interfaceState.editMessage != nil,
        replyToMessageId: presentation.interfaceState.replyMessageSubject?.messageId,
        clearReply: { [weak node] in
            node?.interfaceInteraction?.setupReplyMessage(nil, nil, { _, completion in
                completion()
            })
        }
    ), proceed: proceed)
}

/// RAY hook target: ChatMessageDisplaySendMessageOptions — features' items at the end of the
/// Send button's menu (RGChatScreenHooks.sendMenuItems).
func rgSendMenuItems(_ selfController: ChatControllerImpl) -> [ContextMenuItem] {
    guard let peerId = selfController.chatLocation.peerId else {
        return []
    }
    return RGChatScreenHooks.sendMenuItems(RGSendMenuContext(
        context: selfController.context,
        peerId: peerId,
        predictedLanguage: selfController.contentData?.state.translationState?.fromLang,
        inputText: selfController.presentationInterfaceState.interfaceState.effectiveInputState.inputText,
        isCopyProtected: rgPluginInputIsProtected(selfController.presentationInterfaceState),
        replaceInput: { [weak selfController] text in
            selfController?.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                return state.updatedInterfaceState { interfaceState in
                    return interfaceState.withUpdatedComposeInputState(ChatTextInputState(inputText: text))
                }
            })
        },
        dismiss: { [weak selfController] in
            selfController?.sendMessageActionsController?.dismiss()
        },
        present: { [weak selfController] controller in
            selfController?.present(controller, in: .window(.root))
        }
    ))
}

/// RAY hook target: OpenChatMessage — a downloaded document a feature may open itself
/// (RGChatScreenHooks.openDocument). nil when the file is not downloaded or has no name.
func rgOpenDocumentRequest(_ params: OpenChatMessageParams, file: TelegramMediaFile) -> RGOpenDocumentRequest? {
    guard let fileName = file.fileName, let path = params.context.account.postbox.mediaBox.completedResourcePath(file.resource) else {
        return nil
    }
    return RGOpenDocumentRequest(context: params.context, fileName: fileName, path: path, controller: params.navigationController?.topViewController as? ViewController)
}

// MARK: - Message decoration redraws

private var rgHistoryRedrawKey: UInt8 = 0

private final class RGHistoryRedrawSubscription {
    let disposable: Disposable

    init(disposable: Disposable) {
        self.disposable = disposable
    }

    deinit {
        self.disposable.dispose()
    }
}

/// RAY hook target: ChatHistoryListNodeImpl.init. Re-lays out the bubbles a feature asked for
/// with RGMessageDecorationHooks.redraw(messageIds:), and every visible bubble after a settings
/// change (a chat under the settings screen must not keep stale decorations until its history
/// updates). The subscriptions live as long as the node.
func rgObserveMessageDecorationRedraws(_ node: ChatHistoryListNodeImpl) {
    if !RGMessageDecorationHooks.needsRedraws {
        return
    }
    let disposables = DisposableSet()
    disposables.add((RGMessageDecorationHooks.redrawRequests
    |> deliverOnMainQueue).start(next: { [weak node] messageIds in
        guard let node else {
            return
        }
        for messageId in messageIds {
            node.requestMessageUpdate(messageId)
        }
    }))
    // The first value is the current revision (the node was just created): skip it. Bursts of
    // changes (a slider, an import, `redrawAll()`) re-lay out once, 0.3 s after the last one.
    let pendingRedraw = MetaDisposable()
    disposables.add(pendingRedraw)
    let scheduleRedrawOfVisibleMessages: () -> Void = { [weak node] in
        pendingRedraw.set((Signal<Void, NoError>.single(Void())
        |> delay(0.3, queue: Queue.mainQueue())).start(next: { _ in
            guard let node else {
                return
            }
            var messageIds: [EngineMessage.Id] = []
            node.forEachVisibleMessageItemNode { itemNode in
                if let item = itemNode.item {
                    messageIds.append(item.message.id)
                }
            }
            for messageId in messageIds {
                node.requestMessageUpdate(messageId)
            }
        }))
    }
    var isFirstRevision = true
    disposables.add((RGMessageDecorationHooks.settingsRevisions
    |> deliverOnMainQueue).start(next: { _ in
        if isFirstRevision {
            isFirstRevision = false
            return
        }
        scheduleRedrawOfVisibleMessages()
    }))
    disposables.add((RGMessageDecorationHooks.redrawAllRequests
    |> deliverOnMainQueue).start(next: { _ in
        scheduleRedrawOfVisibleMessages()
    }))
    objc_setAssociatedObject(node, &rgHistoryRedrawKey, RGHistoryRedrawSubscription(disposable: disposables), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
}
