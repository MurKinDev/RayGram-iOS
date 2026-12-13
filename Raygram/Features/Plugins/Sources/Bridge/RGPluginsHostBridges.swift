import Foundation
import UIKit
import AccountContext
import Display
import Postbox
import RGHooks
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TextFormat
import UndoUI

/// An account-bound host. The runtime checks the operation's permission before invoking it;
/// neither plugin-provided arguments nor a controller can select a different account here.
final class RGPluginsHost: RGPluginRuntimeHost {
    private typealias Reply = (Result<RGJSONValue, Error>) -> Void
    private typealias Object = [String: RGJSONValue]
    private typealias PeerData = TelegramEngine.EngineData.Item.Peer
    private typealias MessageData = TelegramEngine.EngineData.Item.Messages

    private let context: AccountContext
    private let pluginName: String
    private let currentChat: () -> ChatController?
    private let isCurrentAccount: () -> Bool
    private let reloadSettings: (() -> Void)?
    private let transport = RGPluginHTTPTransportImpl()

    init(context: AccountContext, pluginName: String, currentChat: @escaping () -> ChatController?, isCurrentAccount: @escaping () -> Bool, reloadSettings: (() -> Void)? = nil) {
        self.context = context
        self.pluginName = Self.displayLabel(pluginName, limit: 80, fallback: "Unnamed plugin")
        self.currentChat = currentChat
        self.isCurrentAccount = isCurrentAccount
        self.reloadSettings = reloadSettings
    }

    func invoke(_ operation: String, arguments: [RGJSONValue], isActive: @escaping () -> Bool, completion: @escaping (Result<RGJSONValue, Error>) -> Void) {
        DispatchQueue.main.async {
            let allowed = { isActive() && self.isCurrentAccount() }
            let reply: Reply = { result in
                completion(allowed() ? result : .failure(RGPluginHostError.inactive))
            }
            guard allowed() else {
                completion(.failure(RGPluginHostError.inactive))
                return
            }
            do {
                try self.execute(operation, args: arguments, allowed: allowed, reply: reply)
            } catch {
                reply(.failure(error))
            }
        }
    }

    func parseMarkdown(_ text: String) -> RGJSONValue {
        guard text.utf16.count <= 16_384 else { return .null }
        let attributed = convertMarkdownToAttributes(NSAttributedString(string: text))
        return .object(["text": .string(attributed.string), "entities": .array(generateChatInputTextEntities(attributed).compactMap(Self.entityJSON))])
    }

    private func execute(_ operation: String, args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        switch operation {
        case "ui.bulletin":
            let text = try Self.text(args.first, limit: 512)
            guard let window = self.context.sharedContext.mainWindow else { throw RGPluginHostError.unavailable }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            window.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: text, timeout: nil, customUndoText: nil), elevatedLayout: false, action: { _ in false }), on: .root)
            reply(.success(.null))
        case "ui.alert", "ui.actionSheet":
            try self.showChoices(try Self.object(args.first), sheet: operation == "ui.actionSheet", reply: reply)
        case "ui.prompt":
            try self.showPrompt(try Self.object(args.first), reply: reply)
        case "ui.copyToClipboard":
            UIPasteboard.general.string = try Self.text(args.first, limit: 32_768)
            reply(.success(.null))
        case "ui.openURL":
            let url = try Self.text(args.first, limit: 2048)
            guard let components = URLComponents(string: url), components.scheme?.lowercased() == "https",
                  let host = components.host, !host.isEmpty, components.user == nil, components.password == nil,
                  let parsedURL = components.url else { throw RGPluginHostError.arguments }
            // Use the OS's external URL opener, never RayGram's internal route interpreter.
            self.context.sharedContext.applicationBindings.openUrl(parsedURL.absoluteString)
            reply(.success(.null))
        case "ui.openChat":
            let value = try Self.text(args.first, limit: 64)
            let signal: Signal<EnginePeer?, NoError>
            if Self.isDecimal(value) {
                signal = self.peer(try Self.peerId(.string(value)))
            } else {
                signal = try self.resolveUsername(.string(value))
            }
            self.observe(signal, allowed: allowed, reply: reply) { peer in
                guard let peer, let navigationController = self.context.sharedContext.mainWindow?.viewController as? NavigationController else {
                    reply(.failure(RGPluginHostError.unavailable))
                    return
                }
                self.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: self.context, chatLocation: .peer(peer)))
                reply(.success(.bool(true)))
            }
        case "ui.replaceComposerText":
            let text = try Self.text(args.first, limit: 4096)
            let mode = try Self.markdown(args.dropFirst().first)
            let content = Self.attributedText(text, markdown: mode)
            guard let chat = self.currentChat(), chat.viewIfLoaded?.window != nil,
                  let peerId = chat.chatLocation.peerId, peerId.namespace != Namespaces.Peer.SecretChat else {
                reply(.success(.bool(false)))
                return
            }
            reply(.success(.bool(RGChatScreenHooks.replaceComposerText(chat, text: content))))
        case "ui.redrawAllMessages":
            RGMessageDecorationHooks.redrawAll()
            reply(.success(.null))
        case "ui.redrawMessage":
            RGMessageDecorationHooks.redraw(messageIds: [try Self.messageId(args)])
            reply(.success(.null))
        case "ui.reloadSettings":
            self.reloadSettings?()
            reply(.success(.bool(self.reloadSettings != nil)))
        case "telegram.getSelf", "telegram.getPeer":
            let id = operation == "telegram.getSelf" ? self.context.account.peerId : try Self.peerId(args.first)
            self.observe(self.peer(id), allowed: allowed, reply: reply) { peer in
                reply(.success(peer.map(Self.peerJSON) ?? .null))
            }
        case "telegram.resolveUsername":
            let signal = try self.resolveUsername(args.first)
            self.observe(signal, allowed: allowed, reply: reply) { peer in
                reply(.success(peer.map(Self.peerJSON) ?? .null))
            }
        case "telegram.getMessage":
            let id = try Self.messageId(args)
            guard !Self.isServicePeer(id.peerId) else { throw RGPluginHostError.unavailable }
            self.observe(self.context.engine.data.get(MessageData.Message(id: id)), allowed: allowed, reply: reply) { message in
                reply(.success(message.flatMap(Self.messageJSON) ?? .null))
            }
        case "telegram.exportMessageLink":
            let id = try Self.cloudMessageId(Self.messageId(args))
            self.observe(self.context.engine.messages.exportMessageLink(peerId: id.peerId, messageId: id), allowed: allowed, reply: reply) { link in
                reply(.success(link.map(RGJSONValue.string) ?? .null))
            }
        case "telegram.sendMessage":
            try self.sendMessage(args, allowed: allowed, reply: reply)
        case "telegram.editMessage":
            try self.editMessage(args, allowed: allowed, reply: reply)
        case "telegram.deleteMessages":
            try self.deleteMessages(args, allowed: allowed, reply: reply)
        case "fetch":
            try self.fetch(args, allowed: allowed, reply: reply)
        default:
            throw RGPluginHostError.unsupported
        }
    }

    private func peer(_ id: PeerId) -> Signal<EnginePeer?, NoError> {
        return self.context.engine.data.get(PeerData.Peer(id: id))
    }

    private func resolveUsername(_ argument: RGJSONValue?) throws -> Signal<EnginePeer?, NoError> {
        let input = try Self.text(argument, limit: 33)
        let name = input.hasPrefix("@") ? String(input.dropFirst()) : input
        guard (1 ... 32).contains(name.utf8.count), name.utf8.allSatisfy({ (65 ... 90).contains($0) || (97 ... 122).contains($0) || (48 ... 57).contains($0) || $0 == 95 }) else {
            throw RGPluginHostError.arguments
        }
        return self.context.engine.peers.resolvePeerByName(name: name, referrer: nil)
        |> filter { if case .result = $0 { return true }; return false }
        |> map { if case let .result(peer) = $0 { return peer }; return nil }
    }

    private func observe<T, E>(_ signal: Signal<T, E>, allowed: @escaping () -> Bool, reply: @escaping Reply, next: @escaping (T) -> Void) {
        guard allowed() else { reply(.failure(RGPluginHostError.inactive)); return }
        var delivered = false
        let _ = (signal
        |> timeout(25, queue: Queue.mainQueue(), alternate: Signal<T, E>.complete())
        |> take(1)
        |> deliverOnMainQueue).start(next: { value in
            delivered = true
            guard allowed() else { reply(.failure(RGPluginHostError.inactive)); return }
            next(value)
        }, error: { _ in
            reply(.failure(RGPluginHostError.operationFailed))
        }, completed: {
            if !delivered { reply(.failure(RGPluginHostError.operationFailed)) }
        })
    }

    // MARK: Telegram mutations

    private func sendMessage(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        let id = try Self.peerId(args.first)
        let options = try Self.options(args.dropFirst(2).first, keys: ["parseMode", "silent", "silentPosting", "replyToMessageId"])
        let content = try Self.outgoingText(args.dropFirst().first, options: options)
        let silent = try Self.boolean(options["silentPosting"] ?? options["silent"], default: false)
        let replyTo = try Self.optionalMessageId(options["replyToMessageId"], peer: id).map { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }
        let data = self.context.engine.data.get(PeerData.Peer(id: id), PeerData.SendPaidMessageStars(id: id))
        self.observe(data, allowed: allowed, reply: reply) { data in
            guard let peer = data.0, data.1 == nil, !peer.isDeleted, !peer.isService else {
                reply(.failure(RGPluginHostError.unavailable))
                return
            }
            self.confirmMutation(action: "Send Message", peer: peer, detail: Self.displayLabel(content.text, limit: 180, fallback: "Text message"), destructive: false, allowed: allowed, reply: reply) {
                // Revalidate paid-message restrictions after the user has approved the request.
                self.observe(self.context.engine.data.get(PeerData.SendPaidMessageStars(id: id)), allowed: allowed, reply: reply) { price in
                    guard price == nil, UIApplication.shared.applicationState == .active else { reply(.failure(RGPluginHostError.unavailable)); return }
                    let signal = self.context.engine.messages.enqueueOutgoingMessage(to: id, replyTo: replyTo, content: .text(content.text, content.entities), silentPosting: silent, isPluginOrigin: true)
                    self.observe(signal, allowed: allowed, reply: reply) { ids in
                        let ids = ids.compactMap { $0 }
                        guard !ids.isEmpty else { reply(.failure(RGPluginHostError.operationFailed)); return }
                        reply(.success(.array(ids.map { .object(Self.messageIdJSON($0)) })))
                    }
                }
            }
        }
    }

    private func editMessage(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        let id = try Self.cloudMessageId(Self.messageId(args))
        let options = try Self.options(args.dropFirst(4).first, keys: ["parseMode", "disableUrlPreview", "disableLinkPreview"])
        let content = try Self.outgoingText(args.dropFirst(3).first, options: options)
        let disablePreview = try Self.boolean(options["disableUrlPreview"] ?? options["disableLinkPreview"], default: false)
        let data = self.context.engine.data.get(PeerData.Peer(id: id.peerId), MessageData.Message(id: id))
        self.observe(data, allowed: allowed, reply: reply) { data in
            guard let peer = data.0, let message = data.1, !peer.isService, !message.flags.contains(.Incoming), !message.containsSecretMedia else {
                reply(.failure(RGPluginHostError.unavailable))
                return
            }
            self.confirmMutation(action: "Edit Message", peer: peer, detail: "Message #\(id.id)\n\(Self.displayLabel(content.text, limit: 180, fallback: "Text message"))", destructive: false, allowed: allowed, reply: reply) {
                let signal = self.context.engine.messages.requestEditMessage(messageId: id, text: content.text, media: .keep, entities: TextEntitiesMessageAttribute(entities: content.entities), richText: nil, inlineStickers: [:], disableUrlPreview: disablePreview)
                |> filter { if case .done = $0 { return true }; return false }
                self.observe(signal, allowed: allowed, reply: reply) { result in
                    if case let .done(didEdit) = result { reply(.success(.bool(didEdit))) }
                }
            }
        }
    }

    private func deleteMessages(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        let peerId = try Self.peerId(args.first)
        guard let argument = args.dropFirst().first, case let .array(values) = argument, (1 ... 20).contains(values.count) else { throw RGPluginHostError.arguments }
        let ids = try values.map { value -> MessageId in
            guard let id = try Self.optionalMessageId(value, peer: peerId) else { throw RGPluginHostError.arguments }
            return id
        }
        guard Set(ids).count == ids.count else { throw RGPluginHostError.arguments }
        let forEveryone = try Self.boolean(args.dropFirst(2).first, default: false)
        // Channels have no local delete. The engine may delete globally even if requested otherwise.
        guard forEveryone || peerId.namespace != Namespaces.Peer.CloudChannel else { throw RGPluginHostError.unavailable }
        let existing = self.context.account.postbox.transaction { transaction in
            ids.allSatisfy { transaction.getMessage($0) != nil }
        }
        let data = combineLatest(self.peer(peerId), existing)
        self.observe(data, allowed: allowed, reply: reply) { data in
            guard let peer = data.0, data.1, !peer.isService else { reply(.failure(RGPluginHostError.unavailable)); return }
            let detail = "\(forEveryone ? "For everyone" : "For this account") • \(ids.count) message(s)\n\(ids.map { String($0.id) }.joined(separator: ", "))"
            self.confirmMutation(action: "Delete Messages", peer: peer, detail: detail, destructive: true, allowed: allowed, reply: reply) {
                // Local IDs verify that Telegram's global cloud deletion cannot target another chat.
                self.observe(existing, allowed: allowed, reply: reply) { stillExists in
                    guard stillExists, UIApplication.shared.applicationState == .active else { reply(.failure(RGPluginHostError.unavailable)); return }
                    let signal = self.context.engine.messages.deleteMessagesInteractively(messageIds: ids, type: forEveryone ? .forEveryone : .forLocalPeer)
                    // Regular cloud deletions enqueue the work then complete without emitting.
                    self.observe(signal |> then(.single(())), allowed: allowed, reply: reply) { _ in reply(.success(.bool(true))) }
                }
            }
        }
    }

    private func confirmMutation(action: String, peer: EnginePeer, detail: String, destructive: Bool, allowed: @escaping () -> Bool, reply: @escaping Reply, confirmed: @escaping () -> Void) {
        guard allowed() else { reply(.failure(RGPluginHostError.inactive)); return }
        let peerName = Self.displayLabel(peer.debugDisplayTitle, limit: 80, fallback: "Chat")
        let handle = peer.addressName.map { " @\(Self.displayLabel($0, limit: 32, fallback: ""))" } ?? ""
        let message = "Plugin: \(self.pluginName)\nChat: \(peerName)\(handle) (\(peer.id.toInt64()))\n\n\(detail)"
        let alert = UIAlertController(title: "Plugin Request: \(action)", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in reply(.failure(RGPluginHostError.cancelled)) })
        alert.addAction(UIAlertAction(title: action, style: destructive ? .destructive : .default) { _ in
            guard allowed(), UIApplication.shared.applicationState == .active else {
                reply(.failure(RGPluginHostError.inactive))
                return
            }
            confirmed()
        })
        do { try self.present(alert) } catch { reply(.failure(error)) }
    }

    // MARK: Native UI

    private func present(_ alert: UIAlertController) throws {
        guard UIApplication.shared.applicationState == .active,
              var presenter = self.context.sharedContext.mainWindow?.viewController?.view.window?.rootViewController else {
            throw RGPluginHostError.unavailable
        }
        while let presented = presenter.presentedViewController { presenter = presented }
        guard !(presenter is UIAlertController), presenter.viewIfLoaded?.window != nil, !presenter.isBeingDismissed else {
            throw RGPluginHostError.unavailable
        }
        presenter.present(alert, animated: true)
    }

    private func showChoices(_ options: Object, sheet: Bool, reply: @escaping Reply) throws {
        let title = try Self.optionalText(options["title"], limit: 120)
        let message = try Self.optionalText(options["message"], limit: 1024)
        let subtitle = [title, message].compactMap { $0 }.joined(separator: "\n\n")
        var entries: [RGPluginAlertButton] = []
        if let argument = options[sheet ? "items" : "buttons"], argument != .null {
            guard case let .array(buttons) = argument, (1 ... 10).contains(buttons.count) else { throw RGPluginHostError.arguments }
            var ids = Set<String>()
            var hasCancel = false
            for button in buttons {
                let descriptor = try Self.object(button)
                let id = try Self.text(descriptor["id"], limit: 64)
                let title = try Self.text(descriptor["title"], limit: 80)
                let style = try Self.optionalText(descriptor["style"], limit: 16) ?? "default"
                guard !id.isEmpty, !title.isEmpty, ids.insert(id).inserted,
                      ["default", "destructive", "cancel"].contains(style), !(hasCancel && style == "cancel") else { throw RGPluginHostError.arguments }
                hasCancel = hasCancel || style == "cancel"
                entries.append(RGPluginAlertButton(id: id, title: title, style: style))
            }
        } else {
            entries.append(RGPluginAlertButton(id: "ok", title: "OK"))
        }
        if sheet {
            guard UIApplication.shared.applicationState == .active,
                  let window = self.context.sharedContext.mainWindow else { throw RGPluginHostError.unavailable }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let sheet = ActionSheetController(presentationData: presentationData)
            var items: [ActionSheetItem] = [ActionSheetTextItem(title: [self.pluginName, subtitle].filter { !$0.isEmpty }.joined(separator: "\n\n"), parseMarkdown: false)]
            var choice: RGJSONValue = .null
            var cancel: RGPluginAlertButton?
            for entry in entries {
                if entry.style == "cancel" {
                    cancel = entry
                } else {
                    items.append(ActionSheetButtonItem(title: entry.title, color: entry.style == "destructive" ? .destructive : .accent, action: { [weak sheet] in
                        choice = .string(entry.id)
                        sheet?.dismissAnimated()
                    }))
                }
            }
            let cancelValue = cancel.map { RGJSONValue.string($0.id) } ?? .null
            sheet.setItemGroups([
                ActionSheetItemGroup(items: items),
                ActionSheetItemGroup(items: [ActionSheetButtonItem(title: cancel?.title ?? presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak sheet] in
                    choice = cancelValue
                    sheet?.dismissAnimated()
                })])
            ])
            sheet.dismissed = { _ in reply(.success(choice)) }
            window.present(sheet, on: .root)
        } else {
            let alert = UIAlertController(title: self.pluginName, message: subtitle, preferredStyle: .alert)
            for entry in entries {
                let style: UIAlertAction.Style = entry.style == "destructive" ? .destructive : (entry.style == "cancel" ? .cancel : .default)
                alert.addAction(UIAlertAction(title: entry.title, style: style) { _ in reply(.success(.string(entry.id))) })
            }
            try self.present(alert)
        }
    }

    private func showPrompt(_ options: Object, reply: @escaping Reply) throws {
        let title = try Self.optionalText(options["title"], limit: 120)
        let message = try Self.optionalText(options["message"], limit: 1024)
        let value = try Self.optionalText(options["defaultValue"], limit: 4096)
        let placeholder = try Self.optionalText(options["placeholder"], limit: 120)
        let confirmText = try Self.optionalText(options["confirmText"], limit: 80) ?? "OK"
        let cancelText = try Self.optionalText(options["cancelText"], limit: 80) ?? "Cancel"
        let alert = UIAlertController(title: self.pluginName, message: [title, message].compactMap { $0 }.joined(separator: "\n\n"), preferredStyle: .alert)
        alert.addTextField { field in
            field.text = value
            field.placeholder = placeholder
        }
        alert.addAction(UIAlertAction(title: cancelText, style: .cancel) { _ in reply(.success(.null)) })
        alert.addAction(UIAlertAction(title: confirmText, style: .default) { [weak alert] _ in
            guard let text = alert?.textFields?.first?.text, text.utf16.count <= 4096 else {
                reply(.failure(RGPluginHostError.arguments))
                return
            }
            reply(.success(.string(text)))
        })
        try self.present(alert)
    }

    private func fetch(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        let urlString = try Self.text(args.first, limit: 4096)
        guard let url = URL(string: urlString), let timeout = args.dropFirst(4).first?.doubleValue else { throw RGPluginHostError.arguments }
        let method = try Self.text(args.dropFirst().first, limit: 12)
        let headers = try Self.object(args.dropFirst(2).first).mapValues { try Self.text($0, limit: 4096) }
        let body = try Self.optionalText(args.dropFirst(3).first, limit: RGPluginHTTPTransportImpl.maxRequestBytes)
        guard (body?.utf8.count ?? 0) <= RGPluginHTTPTransportImpl.maxRequestBytes else { throw RGPluginHostError.arguments }
        self.transport.send(RGPluginHTTPRequest(url: url, method: method, headers: headers, body: body.map { Data($0.utf8) }, timeoutSeconds: timeout), isActive: allowed) { result in
            reply(result.flatMap { response in
                guard let body = String(data: response.body, encoding: .utf8) else { return .failure(RGPluginHostError.encoding) }
                return .success(.object(["status": .number(Double(response.status)), "statusText": .string(response.statusText), "headers": .object(response.headers.mapValues(RGJSONValue.string)), "body": .string(body)]))
            })
        }
    }

    // MARK: Validation and projection

    private static func text(_ value: RGJSONValue?, limit: Int) throws -> String {
        guard let text = value?.stringValue, text.utf16.count <= limit else { throw RGPluginHostError.arguments }
        return text
    }

    private static func optionalText(_ value: RGJSONValue?, limit: Int) throws -> String? {
        guard let value, value != .null else { return nil }
        return try Self.text(value, limit: limit)
    }

    private static func object(_ value: RGJSONValue?) throws -> Object {
        guard let value, case let .object(object) = value, object.count <= 32 else { throw RGPluginHostError.arguments }
        return object
    }

    private static func options(_ value: RGJSONValue?, keys: Set<String>) throws -> Object {
        guard let value, value != .null else { return [:] }
        let options = try Self.object(value)
        guard options.keys.allSatisfy(keys.contains) else { throw RGPluginHostError.arguments }
        return options
    }

    private static func boolean(_ value: RGJSONValue?, default defaultValue: Bool) throws -> Bool {
        guard let value, value != .null else { return defaultValue }
        guard let bool = value.boolValue else { throw RGPluginHostError.arguments }
        return bool
    }

    private static func isDecimal(_ string: String) -> Bool {
        return !string.isEmpty && string.utf8.allSatisfy { (48 ... 57).contains($0) }
    }

    private static func peerId(_ value: RGJSONValue?) throws -> PeerId {
        let text = try Self.text(value, limit: 20)
        guard Self.isDecimal(text), let value = Int64(text), value > 0 else { throw RGPluginHostError.arguments }
        // PeerId(_:) asserts on noncanonical/oversized bit patterns. Validate the packed bit
        // layout first, then accept only the three cloud namespaces; never accept secret chats.
        let bits = UInt64(value)
        guard (bits >> 32) & 7 <= 2, (bits >> 35) <= 0x00ff_ffff else { throw RGPluginHostError.arguments }
        let id = PeerId(value)
        guard id.id._internalGetInt64Value() > 0 else { throw RGPluginHostError.arguments }
        return id
    }

    private static func int32(_ value: RGJSONValue?) throws -> Int32 {
        guard let number = value?.doubleValue, let result = Int32(exactly: number) else { throw RGPluginHostError.arguments }
        return result
    }

    private static func messageId(_ args: [RGJSONValue]) throws -> MessageId {
        let peer = try Self.peerId(args.first)
        let namespace = try Self.int32(args.dropFirst().first)
        let id = try Self.int32(args.dropFirst(2).first)
        guard namespace >= 0, id > 0 else { throw RGPluginHostError.arguments }
        return MessageId(peerId: peer, namespace: namespace, id: id)
    }

    private static func cloudMessageId(_ id: MessageId) throws -> MessageId {
        guard id.namespace == Namespaces.Message.Cloud, id.id > 0 else { throw RGPluginHostError.arguments }
        return id
    }

    private static func optionalMessageId(_ value: RGJSONValue?, peer: PeerId) throws -> MessageId? {
        guard let value, value != .null else { return nil }
        let id: MessageId
        if case .number = value {
            id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: try Self.int32(value))
        } else {
            let fields = try Self.object(value)
            if let explicitPeer = fields["peerId"], try Self.peerId(explicitPeer) != peer { throw RGPluginHostError.arguments }
            id = MessageId(peerId: peer, namespace: try Self.int32(fields["namespace"] ?? .number(Double(Namespaces.Message.Cloud))), id: try Self.int32(fields["id"]))
        }
        return try Self.cloudMessageId(id)
    }

    private static func markdown(_ value: RGJSONValue?) throws -> Bool {
        switch try Self.optionalText(value, limit: 16)?.lowercased() {
        case nil, "plain", "text": return false
        case "markdown", "md": return true
        default: throw RGPluginHostError.arguments
        }
    }

    private static func attributedText(_ text: String, markdown: Bool) -> NSAttributedString {
        let text = NSAttributedString(string: text)
        return markdown ? convertMarkdownToAttributes(text) : text
    }

    private static func outgoingText(_ argument: RGJSONValue?, options: Object) throws -> (text: String, entities: [MessageTextEntity]) {
        let text = try Self.text(argument, limit: 4096)
        let attributed = Self.attributedText(text, markdown: try Self.markdown(options["parseMode"]))
        guard !attributed.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RGPluginHostError.arguments }
        let entities = generateChatInputTextEntities(attributed)
        guard entities.count <= 100 else { throw RGPluginHostError.arguments }
        return (attributed.string, entities)
    }

    private static func displayLabel(_ text: String, limit: Int, fallback: String) -> String {
        let stripped = String(String.UnicodeScalarView(text.unicodeScalars.prefix(limit).map { scalar in
            if CharacterSet.controlCharacters.contains(scalar) || scalar.properties.generalCategory == .format || CharacterSet.whitespacesAndNewlines.contains(scalar) { return Unicode.Scalar(32) }
            return scalar
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? fallback : stripped
    }

    private static func isServicePeer(_ peer: PeerId) -> Bool {
        return peer.isVerificationCodes || (peer.namespace == Namespaces.Peer.CloudUser && [777000, 333000].contains(peer.id._internalGetInt64Value()))
    }

    private static func peerJSON(_ peer: EnginePeer) -> RGJSONValue {
        let kind: String
        switch peer {
        case .user: kind = "user"
        case .legacyGroup: kind = "group"
        case .channel: kind = "channel"
        case .community: kind = "community"
        case .secretChat: return .null
        }
        return .object([
            "id": .string(String(peer.id.toInt64())), "type": .string(kind), "title": .string(peer.debugDisplayTitle),
            "username": peer.addressName.map(RGJSONValue.string) ?? .null,
            "isVerified": .bool(peer.isVerified)
        ])
    }

    private static func messageIdJSON(_ id: MessageId) -> Object {
        return ["peerId": .string(String(id.peerId.toInt64())), "namespace": .number(Double(id.namespace)), "id": .number(Double(id.id))]
    }

    private static func messageJSON(_ message: EngineMessage) -> RGJSONValue? {
        guard !message.containsSecretMedia, !message._asMessage().isCopyProtected(),
              message.author.map({ !Self.isServicePeer($0.id) }) ?? true else { return nil }
        var result = Self.messageIdJSON(message.id)
        result["text"] = .string(message.text)
        result["timestamp"] = .number(Double(message.timestamp))
        result["authorId"] = message.author.map { .string(String($0.id.toInt64())) } ?? .null
        result["isOutgoing"] = .bool(!message.flags.contains(.Incoming))
        if let attribute = message.attributes.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute {
            result["entities"] = .array(attribute.entities.compactMap(Self.entityJSON))
        }
        return .object(result)
    }

    private static func entityJSON(_ entity: MessageTextEntity) -> RGJSONValue? {
        var fields: Object = ["start": .number(Double(entity.range.lowerBound)), "end": .number(Double(entity.range.upperBound))]
        let type: String
        switch entity.type {
        case .Bold: type = "bold"
        case .Italic: type = "italic"
        case .Code: type = "code"
        case let .Pre(language): type = "pre"; fields["language"] = language.map(RGJSONValue.string)
        case .Underline: type = "underline"
        case .Strikethrough: type = "strikethrough"
        case .Spoiler: type = "spoiler"
        case let .BlockQuote(collapsed): type = "blockquote"; fields["collapsed"] = .bool(collapsed)
        case .Url: type = "url"
        case let .TextUrl(url): type = "textUrl"; fields["url"] = .string(url)
        case .Mention: type = "mention"
        case let .TextMention(id): type = "textMention"; fields["userId"] = .string(String(id.toInt64()))
        case .Hashtag: type = "hashtag"
        case .BotCommand: type = "botCommand"
        case .Email: type = "email"
        case .PhoneNumber: type = "phoneNumber"
        case let .CustomEmoji(_, id): type = "customEmoji"; fields["fileId"] = .string(String(id))
        case .Unknown, .BankCard, .TonAddress, .FormattedDate, .Custom: return nil
        }
        fields["type"] = .string(type)
        return .object(fields)
    }
}

private enum RGPluginHostError: LocalizedError {
    case inactive, arguments, unsupported, unavailable, cancelled, operationFailed, encoding

    var errorDescription: String? {
        switch self {
        case .inactive: return "The plugin or its account is no longer active."
        case .arguments: return "Invalid or oversized plugin arguments."
        case .unsupported: return "This plugin operation is not supported."
        case .unavailable: return "The requested operation is unavailable."
        case .cancelled: return "The user declined this plugin request."
        case .operationFailed: return "The Telegram operation failed or timed out."
        case .encoding: return "The response body is not valid UTF-8."
        }
    }
}
