import Foundation
import UIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import AccountContext
import ContextUI
import TextFormat
import RGHooks

/// Static hook registrations never change after launch. Registrations inside each live JavaScript
/// instance are read from its snapshot; none of the synchronous hooks run JavaScript inline.
enum RGPluginsHookRouter {
    private typealias Payload = [String: RGJSONValue]
    private static let observerQueue = DispatchQueue(label: "org.raygram.plugins.observers", qos: .utility)
    private static let workerQueue = DispatchQueue(label: "org.raygram.plugins.presentation", qos: .utility)
    private static let pendingWork = Atomic(value: 0)
    private static var pendingSends: [ObjectIdentifier: UUID] = [:] // main only

    private struct DecorationKey: Hashable {
        let generation: UInt64
        let revision: UInt64
        let id: MessageId
        let version: UInt32
    }

    private enum CacheEntry<Value> {
        case pending
        case ready(Value)
    }

    private struct DecorationPatch {
        var alpha: CGFloat?
        var status: String?
        var text: RGMessageTextOverride?
        var footnote: RGMessageFootnote?
        var revealsSpoilers: Bool?
        var hidesViaBot: Bool?
    }

    private struct MenuKey: Hashable {
        let generation: UInt64
        let runtime: ObjectIdentifier
        let itemId: String
        let anchor: MenuAnchor
    }

    private enum MenuAnchor: Hashable {
        case messages([MessageId], [UInt32])
        case peer(PeerId)
        case compose(PeerId, Int)
        case system(RGPluginMenuLocation)
    }

    private static let decorations = Atomic(value: [DecorationKey: CacheEntry<[DecorationPatch]>]())
    private static let menuConditions = Atomic(value: [MenuKey: CacheEntry<Bool>]())
    /// Bumped when a plugin changes its storage: decorations computed before the change stay in the
    /// dictionary under the old key and are simply never read again.
    private static let decorationRevision = Atomic(value: UInt64(0))

    static func invalidateCaches(before generation: UInt64) {
        let _ = Self.decorations.modify { $0.filter { $0.key.generation >= generation } }
        let _ = Self.menuConditions.modify { $0.filter { $0.key.generation >= generation } }
    }

    /// A plugin changed its storage or settings: every cached decision it influenced is stale.
    /// Menu conditions depend on plugin state by definition, and a decoration that reads storage
    /// must be recomputed — otherwise `ui.redrawMessage` re-reads the old cached patch and the
    /// bubble never changes.
    static func invalidatePluginStateCaches(runtime: RGPluginJSRuntime) {
        let runtimeId = ObjectIdentifier(runtime)
        let _ = Self.menuConditions.modify { entries in
            var entries = entries
            for key in entries.keys where key.runtime == runtimeId {
                entries.removeValue(forKey: key)
            }
            return entries
        }
        let _ = Self.decorationRevision.modify { $0 &+ 1 }
    }

    static func register() {
        let manager = RGPluginsManager.shared
        RGLifecycleHooks.rootControllersDidLoad.register { context, _ in manager.activate(context: context) }
        RGLifecycleHooks.applicationDidBecomeActive.register { manager.appEvent(.active) }
        RGLifecycleHooks.applicationWillResignActive.register { manager.appEvent(.resignActive) }
        RGLifecycleHooks.applicationDidEnterBackground.register { manager.appEvent(.background) }
        _ = NotificationCenter.default.addObserver(forName: UIApplication.userDidTakeScreenshotNotification, object: nil, queue: .main) { _ in
            manager.screenshot()
        }
        RGLifecycleHooks.openURL.register { url, context, _ in
            if url.isFileURL && RGPluginFileFormats.isAutoDetectedChatFileName(url.lastPathComponent) {
                rgPresentPluginFile(url: url, fileName: url.lastPathComponent, context: context, presenter: nil)
                return true
            }
            if let scheme = url.scheme?.lowercased(), (scheme == "raygram" || scheme == "rg"), url.host?.lowercased() == "plugins" {
                var pluginID: String?
                if let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                    if let queryID = components.queryItems?.first(where: { $0.name == "id" })?.value {
                        pluginID = queryID
                    } else {
                        let pathID = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                        if !pathID.isEmpty {
                            pluginID = pathID
                        }
                    }
                }
                rgOpenPlugins(context: context, pluginID: pluginID)
                return true
            }
            return false
        }
        RGChatScreenHooks.lifecycle.register { event, screen in manager.handleChatLifecycle(event, screen: screen) }
        RGChatScreenHooks.openDocument.register { request in
            guard RGPluginFileFormats.isAutoDetectedChatFileName(request.fileName) else { return false }
            rgPresentPluginFile(url: URL(fileURLWithPath: request.path), fileName: request.fileName, context: request.context, presenter: request.controller)
            return true
        }
        // Let the existing translation gate run first, then use its updated, still-current draft.
        RGChatScreenHooks.willSendText.register({ request, proceed in
            Self.intercept(request, proceed: proceed)
        }, order: 100)
        RGOutgoingHooks.didEnqueue.register { context, ids in
            let current = manager.routingSnapshot()
            guard !context.isPluginOrigin, current.account == ObjectIdentifier(context.account), Self.isOrdinaryPeer(context.peerId) else { return }
            let routes = Self.routes(current, for: .sendMessage, permission: .messages)
            guard !routes.isEmpty else { return }
            let payloads = ids.prefix(128).compactMap { id -> Payload? in
                guard let id else { return nil }
                return Self.idPayload(id)
            }
            Self.deliver(.sendMessage, payloads: payloads, routes: routes)
        }
        RGUpdateHooks.messagesWillBeStored.register { request in
            guard case .UpperHistoryBlock = request.location, let source = request.transaction.transactionSourceIdentity else { return }
            let snapshot = manager.routingSnapshot()
            guard snapshot.postboxIdentity == source else { return }
            let routes = Self.routes(snapshot, for: .incomingMessage, permission: .messages)
            guard !routes.isEmpty else { return }
            var payloads: [Payload] = []
            for message in request.messages.prefix(128) {
                guard case let .Id(id) = message.id, id.namespace == Namespaces.Message.Cloud,
                      message.flags.contains(.Incoming), !message.flags.contains(.CopyProtected),
                      message.authorId.map(Self.isOrdinaryPeer) ?? true,
                      Self.isOrdinaryPeer(id.peerId), !Self.isCopyProtected(request.transaction.getPeer(id.peerId)),
                      !request.transaction.messageExists(id: id),
                      !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) else { continue }
                payloads.append(Self.messagePayload(id: id, text: message.text, authorId: message.authorId, timestamp: message.timestamp,
                    outgoing: false, hasMedia: !message.media.isEmpty, attributes: message.attributes))
            }
            if !payloads.isEmpty {
                let events = payloads
                request.transaction.afterCommit { Self.deliver(.incomingMessage, payloads: events, routes: routes) }
            }
        }
        RGUpdateHooks.messageWillBeEdited.register { request, attributes in
            let snapshot = manager.routingSnapshot()
            guard let source = request.transaction.transactionSourceIdentity, snapshot.postboxIdentity == source else { return attributes }
            let routes = Self.routes(snapshot, for: .messageEdited, permission: .messages)
            let previous = request.previous
            guard !routes.isEmpty, Self.allows(previous), !Self.isCopyProtected(request.transaction.getPeer(previous.id.peerId)),
                  !attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute }) else { return attributes }
            let payload = Self.messagePayload(id: previous.id, text: request.updatedText, authorId: previous.author?.id, timestamp: previous.timestamp,
                outgoing: !previous.flags.contains(.Incoming), hasMedia: !request.updatedMedia.isEmpty, attributes: attributes)
            request.transaction.afterCommit { Self.deliver(.messageEdited, payloads: [payload], routes: routes) }
            return attributes
        }
        RGUpdateHooks.messagesWillBeDeleted.register { request in
            guard let source = request.transaction.transactionSourceIdentity, request.source != .secretChat, request.source != .autoremoveTimer else { return [] }
            let snapshot = manager.routingSnapshot()
            guard snapshot.postboxIdentity == source else { return [] }
            let routes = Self.routes(snapshot, for: .messageDeleted, permission: .messages)
            guard !routes.isEmpty else { return [] }
            let payloads = request.ids.prefix(128).compactMap { id -> Payload? in
                guard Self.isOrdinaryPeer(id.peerId), !Self.isCopyProtected(request.transaction.getPeer(id.peerId)),
                      let message = request.transaction.getMessage(id), Self.allows(message) else { return nil }
                return Self.idPayload(id)
            }
            if !payloads.isEmpty {
                request.transaction.afterCommit { Self.deliver(.messageDeleted, payloads: payloads, routes: routes) }
            }
            return []
        }
        RGMessageDecorationHooks.decorations.register { decoration, context in
            Self.decorate(&decoration, context: context)
        }
        RGMessageMenuHooks.items.register { request in
            let current = manager.routingSnapshot()
            guard current.context == ObjectIdentifier(request.context), !request.isCopyProtectionEnabled,
                  request.chatLocation.peerId.map(Self.isOrdinaryPeer) == true,
                  let first = request.messages.first, request.messages.allSatisfy(Self.allows) else { return [] }
            let messages = Array(request.messages.prefix(16))
            let anchor = MenuAnchor.messages(messages.map(\.id), messages.map(\.stableVersion))
            return Self.menuItems(.messageContextMenu, routes: current, anchor: anchor) { grants in
                var payload = Self.menuMessage(first, includeContent: grants.contains(.messages))
                payload["messages"] = .array(messages.map { .object(Self.menuMessage($0, includeContent: grants.contains(.messages))) })
                payload["dialogId"] = Self.dialogValue(first.id.peerId)
                return payload
            }.map { descriptor, item in
                let position: RGMessageMenuEntry.Position
                switch descriptor.position {
                case .top: position = .top
                case .bottom: position = .bottom
                case .submenu: position = .submenu
                }
                return RGMessageMenuEntry(position: position, item: item)
            }
        }
        RGPeerInfoHooks.menuItems.register { request in
            let current = manager.routingSnapshot()
            let peerId = (request.chatPeer ?? request.peer).id
            guard !request.isSettings, current.context == ObjectIdentifier(request.context), Self.isOrdinaryPeer(peerId),
                  request.sourceChatPeerId.map(Self.isOrdinaryPeer) ?? true else { return [] }
            return Self.menuItems(.chatActionMenu, routes: current, anchor: .peer(peerId)) { _ in
                ["peerId": Self.peerValue(peerId), "dialogId": Self.dialogValue(peerId)]
            }.map { $0.1 }
        }
        RGChatScreenHooks.sendMenuItems.register { request in
            let current = manager.routingSnapshot()
            guard current.context == ObjectIdentifier(request.context), Self.isOrdinaryPeer(request.peerId), !request.isCopyProtected else { return [] }
            let text = Self.boundedText(request.inputText.string, max: 4096)
            return Self.menuItems(.sendMenu, routes: current, anchor: .compose(request.peerId, text.hashValue), dismiss: request.dismiss) { grants in
                var payload: Payload = ["peerId": Self.peerValue(request.peerId), "dialogId": Self.dialogValue(request.peerId)]
                if grants.contains(.composer) { payload["text"] = .string(text) }
                return payload
            }.map { $0.1 }
        }
    }

    static func systemMenuEntries(context: AccountContext, locations: [RGPluginMenuLocation]) -> [(pluginId: String, descriptor: RGPluginMenuItemDescriptor)] {
        let current = RGPluginsManager.shared.routingSnapshot()
        guard current.context == ObjectIdentifier(context) else { return [] }
        var result: [(String, RGPluginMenuItemDescriptor)] = []
        for entry in current.entries where entry.grants.contains(.menus) && entry.runtime.isActive {
            for descriptor in entry.runtime.snapshot.menuItems where locations.contains(descriptor.location) {
                result.append((descriptor.pluginId, descriptor))
            }
        }
        result.sort { lhs, rhs in
            if lhs.1.priority != rhs.1.priority { return lhs.1.priority > rhs.1.priority }
            if lhs.0 != rhs.0 { return lhs.0 < rhs.0 }
            return lhs.1.itemId < rhs.1.itemId
        }
        return Array(result.prefix(32))
    }

    static func invokeSystemMenu(context: AccountContext, pluginId: String, itemId: String) {
        let current = RGPluginsManager.shared.routingSnapshot()
        guard current.context == ObjectIdentifier(context),
              let route = current.entries.first(where: { $0.runtime.isActive && $0.runtime.record.metadata.id == pluginId }),
              let descriptor = route.runtime.snapshot.menuItems.first(where: { $0.itemId == itemId }) else { return }
        let payload: Payload = [:]
        let invoke = {
            guard RGPluginsManager.shared.routingSnapshot().selection == current.selection, route.runtime.isActive else { return }
            route.runtime.invokeMenuItem(itemId, payload: payload)
        }
        if descriptor.hasCondition {
            route.runtime.evaluateMenuCondition(itemId, payload: payload) { allowed in
                if allowed { invoke() }
            }
        } else {
            invoke()
        }
    }

    private static func routes(_ snapshot: RGPluginsManager.Routes, for hook: RGPluginHookKind, permission: RGPluginPermission) -> [RGPluginRoute] {
        return snapshot.entries.filter { $0.grants.contains(permission) && $0.runtime.snapshot.hookKinds.contains(hook) }
    }

    private static func deliver(_ hook: RGPluginHookKind, payloads: [Payload], routes: [RGPluginRoute]) {
        guard !payloads.isEmpty, !routes.isEmpty else { return }
        let accepted = Self.pendingWork.with { $0 < 64 }
        guard accepted else { return }
        let count = Self.pendingWork.modify { $0 + 1 }
        guard count <= 64 else {
            let _ = Self.pendingWork.modify { $0 - 1 }
            return
        }
        Self.observerQueue.async {
            defer { let _ = Self.pendingWork.modify { $0 - 1 } }
            for route in routes where route.runtime.isActive {
                for payload in payloads { route.runtime.invoke(hook, payload: payload) }
            }
        }
    }

    private static func intercept(_ request: RGComposedTextRequest, proceed: @escaping () -> Void) -> Bool {
        let current = RGPluginsManager.shared.routingSnapshot()
        guard current.context == ObjectIdentifier(request.context), let peerId = request.chatLocation.peerId,
              Self.isOrdinaryPeer(peerId), !request.isCopyProtected, request.isCurrent else { return false }
        let routes = Self.routes(current, for: .willSendText, permission: .composer)
        guard !routes.isEmpty else { return false }
        let input = request.state.inputText
        guard input.length <= 4096, !input.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              chatInputContent(from: input) == request.state.content else { return false }
        if Self.pendingSends[request.owner] != nil { return true }
        let token = UUID()
        Self.pendingSends[request.owner] = token
        let original = RGOutgoingText(text: input.string, entities: generateChatInputTextEntities(input))
        let deadline = DispatchTime.now() + .milliseconds(900)

        func finish(_ value: RGOutgoingText, contributors: [RGPluginJSRuntime], cancel: Bool) {
            guard Self.pendingSends[request.owner] == token else { return }
            Self.pendingSends.removeValue(forKey: request.owner)
            let latest = RGPluginsManager.shared.routingSnapshot()
            guard latest.selection == current.selection, latest.context == current.context, request.isCurrent else { return }
            if contributors.allSatisfy(\.isActive) {
                if cancel { return }
                if value != original {
                    let updated = chatInputStateStringWithAppliedEntities(value.text, entities: value.entities)
                    request.replace(ChatTextInputState(inputText: updated))
                }
            }
            proceed()
        }
        func run(_ index: Int, value: RGOutgoingText, contributors: [RGPluginJSRuntime]) {
            guard Self.pendingSends[request.owner] == token else { return }
            guard request.isCurrent, RGPluginsManager.shared.routingSnapshot().selection == current.selection else {
                Self.pendingSends.removeValue(forKey: request.owner)
                return
            }
            guard index < routes.count else { finish(value, contributors: contributors, cancel: false); return }
            let route = routes[index]
            guard route.runtime.isActive else { run(index + 1, value: value, contributors: contributors); return }
            guard contributors.allSatisfy(\.isActive) else { finish(original, contributors: [], cancel: false); return }
            var payload: Payload = ["text": .string(value.text), "peerId": Self.peerValue(peerId), "entities": Self.entities(value.entities)]
            if route.runtime.record.metadata.isPython {
                // exteraGram's text params use Android dialog IDs, not packed Postbox IDs.
                let rawId = peerId.id._internalGetInt64Value()
                payload["dialogId"] = .string(String(peerId.namespace == Namespaces.Peer.CloudUser ? rawId : -rawId))
            }
            if let threadId = request.chatLocation.threadId { payload["threadId"] = .string(String(threadId)) }
            route.runtime.invoke(.willSendText, payload: payload) { response in
                DispatchQueue.main.async {
                    guard Self.pendingSends[request.owner] == token else { return }
                    if DispatchTime.now() >= deadline || !route.runtime.isActive {
                        finish(original, contributors: [], cancel: false)
                    } else if let response, case let .object(fields) = response {
                        if fields["cancel"]?.boolValue == true {
                            finish(value, contributors: contributors + [route.runtime], cancel: true)
                        } else if let replaced = Self.outgoingResult(fields, current: value), replaced != value {
                            run(index + 1, value: replaced, contributors: contributors + [route.runtime])
                        } else {
                            run(index + 1, value: value, contributors: contributors)
                        }
                    } else {
                        run(index + 1, value: value, contributors: contributors)
                    }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: deadline) { finish(original, contributors: [], cancel: false) }
        run(0, value: original, contributors: [])
        return true
    }

    private static func outgoingResult(_ fields: Payload, current: RGOutgoingText) -> RGOutgoingText? {
        let text = fields["text"]?.stringValue ?? current.text
        guard text.utf16.count <= 4096, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if let mode = fields["parseMode"]?.stringValue, mode.lowercased() != "plain" {
            guard mode.lowercased() == "markdown", fields["entities"] == nil else { return nil }
            let parsed = convertMarkdownToAttributes(NSAttributedString(string: text))
            let entities = generateChatInputTextEntities(parsed)
            guard entities.count <= 100, !parsed.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return RGOutgoingText(text: parsed.string, entities: entities)
        }
        let entities: [MessageTextEntity]
        if let value = fields["entities"] {
            guard let parsed = Self.parseEntities(value, text: text) else { return nil }
            entities = parsed
        } else {
            entities = text == current.text ? current.entities : []
        }
        return RGOutgoingText(text: text, entities: entities)
    }

    private static func decorate(_ decoration: inout RGMessageDecoration, context: RGMessageDecorationContext) {
        let message = context.message
        let current = RGPluginsManager.shared.routingSnapshot()
        guard current.context == ObjectIdentifier(context.context), Self.allows(message) else { return }
        let routes = Self.routes(current, for: .messageDecoration, permission: .decorations)
        guard !routes.isEmpty else { return }
        let key = DecorationKey(generation: current.generation, revision: Self.decorationRevision.with { $0 }, id: message.id, version: message.stableVersion)
        let action = Self.decorations.with { $0[key] }
        switch action {
        case let .ready(patches):
            for patch in patches {
                if let alpha = patch.alpha { decoration.alpha = min(decoration.alpha, alpha) }
                if let status = patch.status, !status.isEmpty { decoration.statusPrefix = (decoration.statusPrefix ?? "") + status }
                if let text = patch.text { decoration.textOverride = text }
                if let footnote = patch.footnote { decoration.footnote = footnote }
                if patch.revealsSpoilers == true { decoration.revealsSpoilers = true }
                if patch.hidesViaBot == true { decoration.hidesViaBot = true }
            }
        case .pending: break
        case nil:
            var accepted = false
            let _ = Self.decorations.modify { entries in
                guard entries[key] == nil else { return entries }
                var entries = entries.filter { $0.key.generation >= key.generation }
                if entries.count >= 512 {
                    guard let old = entries.first(where: { if case .ready = $0.value { return true }; return false })?.key else { return entries }
                    entries.removeValue(forKey: old)
                }
                entries[key] = .pending
                accepted = true
                return entries
            }
            if accepted {
                let payload = Self.menuMessage(message, includeContent: true)
                Self.workerQueue.async {
                    Self.loadDecoration(key: key, routes: routes, payload: payload)
                }
            }
        }
    }

    private static func loadDecoration(key: DecorationKey, routes: [RGPluginRoute], payload: Payload) {
        guard RGPluginsManager.shared.routingSnapshot().generation == key.generation else { return }
        let group = DispatchGroup()
        let patches = Atomic(value: [Int: DecorationPatch]())
        for (index, route) in routes.enumerated() {
            group.enter()
            route.runtime.invoke(.messageDecoration, payload: payload) { value in
                if route.runtime.isActive, let value, let patch = Self.makePatch(value) {
                    let _ = patches.modify { current in
                        var updated = current
                        updated[index] = patch
                        return updated
                    }
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            guard RGPluginsManager.shared.routingSnapshot().generation == key.generation else { return }
            let resolved = patches.with { $0 }
            let result = routes.indices.compactMap { index in routes[index].runtime.isActive ? resolved[index] : nil }
            let _ = Self.decorations.modify { entries in
                var updated = entries
                updated[key] = .ready(result)
                return updated
            }
            if !result.isEmpty { RGMessageDecorationHooks.redraw(messageIds: [key.id]) }
        }
    }

    private static func makePatch(_ value: RGJSONValue) -> DecorationPatch? {
        guard case let .object(fields) = value else { return nil }
        var result = DecorationPatch()
        if let alpha = fields["alpha"]?.doubleValue, alpha.isFinite { result.alpha = CGFloat(min(1, max(0, alpha))) }
        result.status = fields["statusPrefix"]?.stringValue.map { Self.boundedText($0, max: 64) }
        if let text = fields["textOverride"]?.stringValue, text.utf16.count <= 4096 {
            result.text = RGMessageTextOverride(text: text, entities: [])
        }
        if let text = fields["footnote"]?.stringValue, text.utf16.count <= 1024 {
            let alpha = fields["footnoteAlpha"]?.doubleValue ?? 1
            result.footnote = RGMessageFootnote(text: text, entities: [], alpha: alpha.isFinite ? CGFloat(min(1, max(0, alpha))) : 1)
        }
        result.revealsSpoilers = fields["revealsSpoilers"]?.boolValue
        result.hidesViaBot = fields["hidesViaBot"]?.boolValue
        return result
    }

    private static func menuItems(_ location: RGPluginMenuLocation, routes: RGPluginsManager.Routes, anchor: MenuAnchor,
                                  dismiss: (() -> Void)? = nil, payload: (Set<RGPluginPermission>) -> Payload) -> [(RGPluginMenuItemDescriptor, ContextMenuItem)] {
        var result: [(RGPluginMenuItemDescriptor, ContextMenuItem)] = []
        for route in routes.entries where route.grants.contains(.menus) && route.runtime.isActive {
            let items = route.runtime.snapshot.menuItems.filter { $0.location == location }
            guard !items.isEmpty else { continue }
            let value = payload(route.grants)
            for descriptor in items.prefix(24) {
                let key = MenuKey(generation: routes.generation, runtime: ObjectIdentifier(route.runtime), itemId: descriptor.itemId, anchor: anchor)
                if descriptor.hasCondition && !Self.cachedCondition(key, route: route, payload: value) { continue }
                let layout: ContextMenuActionItemTextLayout = descriptor.subtext.map { .secondLineWithValue(Self.boundedText($0, max: 120)) } ?? .singleLine
                let item = ContextMenuItem.action(ContextMenuActionItem(
                    text: Self.boundedText(descriptor.text, max: 120),
                    textColor: descriptor.destructive ? .destructive : .primary,
                    textLayout: layout,
                    icon: { _ in descriptor.icon.flatMap { UIImage(systemName: $0) } },
                    action: { _, completion in
                        completion(.default)
                        dismiss?()
                        guard RGPluginsManager.shared.routingSnapshot().selection == routes.selection, route.runtime.isActive else { return }
                        if descriptor.hasCondition {
                            route.runtime.evaluateMenuCondition(descriptor.itemId, payload: value) { allowed in
                                if allowed { route.runtime.invokeMenuItem(descriptor.itemId, payload: value) }
                            }
                        } else {
                            route.runtime.invokeMenuItem(descriptor.itemId, payload: value)
                        }
                    }
                ))
                result.append((descriptor, item))
            }
        }
        result.sort { lhs, rhs in
            let lhs = lhs.0, rhs = rhs.0
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.pluginId != rhs.pluginId { return lhs.pluginId < rhs.pluginId }
            return lhs.itemId < rhs.itemId
        }
        return Array(result.prefix(24))
    }

    /// Context menus are built synchronously. A cached condition decides visibility; a cache miss
    /// shows the item and starts the evaluation for the next menu. The tap path always re-evaluates
    /// the condition before invoking the handler.
    private static func cachedCondition(_ key: MenuKey, route: RGPluginRoute, payload: Payload) -> Bool {
        // On a cache miss the item is shown optimistically while the condition is evaluated in the
        // background: the menu is built before JavaScript can answer. The click path re-evaluates
        // the condition before invoking the handler, so an item whose condition is false does
        // nothing. Hiding it here made every conditional item disappear on the first open for a
        // given message — exactly once, then it worked, which looks like a random missing item.
        var ready = true
        var evaluate = false
        let _ = Self.menuConditions.modify { entries in
            if case let .ready(result)? = entries[key] {
                ready = result
                return entries
            }
            guard entries[key] == nil else { return entries }
            var entries = entries.filter { $0.key.generation >= key.generation }
            if entries.count >= 256 {
                guard let old = entries.first(where: { if case .ready = $0.value { return true }; return false })?.key else { return entries }
                entries.removeValue(forKey: old)
            }
            entries[key] = .pending
            evaluate = true
            return entries
        }
        if evaluate {
            route.runtime.evaluateMenuCondition(key.itemId, payload: payload) { allowed in
                guard RGPluginsManager.shared.routingSnapshot().generation == key.generation else { return }
                let _ = Self.menuConditions.modify { entries in
                    var result = entries
                    result[key] = .ready(allowed && route.runtime.isActive)
                    return result
                }
            }
        }
        return ready
    }

    private static func isOrdinaryPeer(_ id: PeerId) -> Bool {
        switch id.namespace {
        case Namespaces.Peer.CloudUser:
            return !id.isVerificationCodes && ![777000, 333000].contains(id.id._internalGetInt64Value())
        case Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel:
            return true
        default:
            return false
        }
    }

    private static func isCopyProtected(_ peer: Peer?) -> Bool {
        if let peer = peer as? TelegramGroup { return peer.flags.contains(.copyProtectionEnabled) }
        if let peer = peer as? TelegramChannel { return peer.flags.contains(.copyProtectionEnabled) }
        return false
    }

    private static func allows(_ message: Message) -> Bool {
        return Self.isOrdinaryPeer(message.id.peerId) && (message.author.map { Self.isOrdinaryPeer($0.id) } ?? true)
            && !message.isCopyProtected() && !message.containsSecretMedia
            && !message.attributes.contains(where: { $0 is AutoremoveTimeoutMessageAttribute || $0 is AutoclearTimeoutMessageAttribute })
    }

    private static func peerValue(_ id: PeerId) -> RGJSONValue { .string(String(id.toInt64())) }

    private static func dialogValue(_ id: PeerId) -> RGJSONValue {
        let rawId = id.id._internalGetInt64Value()
        return .string(String(id.namespace == Namespaces.Peer.CloudUser ? rawId : -rawId))
    }

    private static func idPayload(_ id: MessageId) -> Payload {
        ["peerId": Self.peerValue(id.peerId), "namespace": .number(Double(id.namespace)), "id": .number(Double(id.id))]
    }

    private static func menuMessage(_ message: Message, includeContent: Bool) -> Payload {
        guard includeContent else { return Self.idPayload(message.id) }
        return Self.messagePayload(id: message.id, text: message.text, authorId: message.author?.id, timestamp: message.timestamp,
            outgoing: !message.flags.contains(.Incoming), hasMedia: !message.media.isEmpty, attributes: message.attributes)
    }

    private static func messagePayload(id: MessageId, text: String, authorId: PeerId?, timestamp: Int32,
                                       outgoing: Bool, hasMedia: Bool, attributes: [MessageAttribute]) -> Payload {
        var result = Self.idPayload(id)
        result["text"] = .string(Self.boundedText(text, max: 4096))
        result["authorId"] = authorId.map(Self.peerValue) ?? .null
        result["timestamp"] = .number(Double(timestamp))
        result["isOutgoing"] = .bool(outgoing)
        result["hasMedia"] = .bool(hasMedia)
        Self.addCounters(attributes, to: &result)
        if text.utf16.count <= 4096, let attribute = attributes.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute {
            result["entities"] = Self.entities(attribute.entities)
        }
        return result
    }

    static func addCounters(_ attributes: [MessageAttribute], to result: inout [String: RGJSONValue]) {
        // A missing Telegram counter is unknown, not zero.
        for attribute in attributes {
            if let forwards = attribute as? ForwardCountMessageAttribute {
                result["forwardCount"] = .number(Double(forwards.count))
            } else if let views = attribute as? ViewCountMessageAttribute {
                result["viewCount"] = .number(Double(views.count))
            }
        }
    }

    private static func boundedText(_ value: String, max: Int) -> String {
        let end = value.utf16.index(value.utf16.startIndex, offsetBy: max, limitedBy: value.utf16.endIndex) ?? value.utf16.endIndex
        return String(decoding: value.utf16[..<end], as: UTF16.self)
    }

    private static func entities(_ values: [MessageTextEntity]) -> RGJSONValue {
        return .array(values.prefix(100).compactMap { entity in
            var fields: Payload = ["start": .number(Double(entity.range.lowerBound)), "end": .number(Double(entity.range.upperBound))]
            let type: String
            switch entity.type {
            case .Bold: type = "bold"
            case .Italic: type = "italic"
            case .Underline: type = "underline"
            case .Strikethrough: type = "strikethrough"
            case .Code: type = "code"
            case let .Pre(language): type = "pre"; fields["language"] = language.map(RGJSONValue.string)
            case .Spoiler: type = "spoiler"
            case let .BlockQuote(collapsed): type = "blockquote"; fields["collapsed"] = .bool(collapsed)
            case .Url: type = "url"
            case let .TextUrl(url): type = "textUrl"; fields["url"] = .string(Self.boundedText(url, max: 2048))
            case .Mention: type = "mention"
            case let .TextMention(peerId): type = "textMention"; fields["userId"] = Self.peerValue(peerId)
            case .Hashtag: type = "hashtag"
            case .BotCommand: type = "botCommand"
            case .Email: type = "email"
            case .PhoneNumber: type = "phoneNumber"
            case let .CustomEmoji(_, fileId): type = "customEmoji"; fields["fileId"] = .string(String(fileId))
            case .Unknown, .BankCard, .TonAddress, .FormattedDate, .Custom: return nil
            }
            fields["type"] = .string(type)
            return .object(fields)
        })
    }

    private static func parseEntities(_ value: RGJSONValue, text: String) -> [MessageTextEntity]? {
        guard case let .array(values) = value, values.count <= 100 else { return nil }
        let length = text.utf16.count
        var result: [MessageTextEntity] = []
        for value in values {
            guard case let .object(fields) = value, let start = fields["start"]?.doubleValue, let end = fields["end"]?.doubleValue,
                  let start = Int(exactly: start), let end = Int(exactly: end), start >= 0, end > start, end <= length,
                  Range(NSRange(location: start, length: end - start), in: text) != nil,
                  let name = fields["type"]?.stringValue else { return nil }
            let type: MessageTextEntityType
            switch name.lowercased() {
            case "bold": type = .Bold
            case "italic": type = .Italic
            case "underline": type = .Underline
            case "strikethrough": type = .Strikethrough
            case "code": type = .Code
            case "pre": type = .Pre(language: fields["language"]?.stringValue.map { Self.boundedText($0, max: 64) })
            case "spoiler": type = .Spoiler
            case "blockquote": type = .BlockQuote(isCollapsed: fields["collapsed"]?.boolValue ?? false)
            case "url": type = .Url
            case "texturl":
                guard let url = fields["url"]?.stringValue, url.utf16.count <= 2048, let parsed = URLComponents(string: url),
                      let scheme = parsed.scheme?.lowercased(), ["https", "http"].contains(scheme), parsed.host != nil else { return nil }
                type = .TextUrl(url: url)
            case "mention": type = .Mention
            case "textmention":
                guard let raw = fields["userId"]?.stringValue.flatMap(Int64.init), raw > 0 else { return nil }
                let peerId = PeerId(raw)
                guard peerId.namespace == Namespaces.Peer.CloudUser else { return nil }
                type = .TextMention(peerId: peerId)
            case "hashtag": type = .Hashtag
            case "botcommand": type = .BotCommand
            case "email": type = .Email
            case "phonenumber": type = .PhoneNumber
            case "customemoji":
                guard let fileId = fields["fileId"]?.stringValue.flatMap(Int64.init), fileId != 0 else { return nil }
                type = .CustomEmoji(stickerPack: nil, fileId: fileId)
            default: return nil
            }
            result.append(MessageTextEntity(range: start ..< end, type: type))
        }
        return result
    }
}
