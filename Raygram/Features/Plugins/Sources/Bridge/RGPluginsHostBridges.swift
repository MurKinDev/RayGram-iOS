import Foundation
import UIKit
import UniformTypeIdentifiers
import UserNotifications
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
    private let fileStore: RGPluginFileStore
    private let currentChat: () -> ChatController?
    private let isCurrentAccount: () -> Bool
    private let reloadSettings: (() -> Void)?
    private let transport = RGPluginHTTPTransportImpl()
    private var activeForm: RGPluginFormPresenter?
    private var activePicker: RGPluginDocumentPicker?
    private var activePeerPicker: PeerSelectionController?
    private let cachedLanguageCode: String

    init(context: AccountContext, pluginID: String, paths: RGPluginPaths, pluginName: String, currentChat: @escaping () -> ChatController?, isCurrentAccount: @escaping () -> Bool, reloadSettings: (() -> Void)? = nil) {
        self.context = context
        self.pluginName = Self.displayLabel(pluginName, limit: 80, fallback: "Unnamed plugin")
        self.fileStore = RGPluginFileStore(paths: paths, pluginId: pluginID)
        self.currentChat = currentChat
        self.isCurrentAccount = isCurrentAccount
        self.reloadSettings = reloadSettings
        let language = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode
        self.cachedLanguageCode = language.isEmpty ? "en" : language
    }

    func languageCode() -> String {
        return self.cachedLanguageCode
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
        case "ui.openProfile":
            try self.openProfile(args, allowed: allowed, reply: reply)
        case "ui.pickFile":
            try self.pickFile(args, allowed: allowed, reply: reply)
        case "ui.pickPeer":
            try self.pickPeer(args, allowed: allowed, reply: reply)
        case "ui.notify":
            try self.notify(args, allowed: allowed, reply: reply)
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
        case "telegram.searchMessages":
            try self.searchMessages(args, allowed: allowed, reply: reply)
        case "telegram.exportMessageLink":
            let id = try Self.cloudMessageId(Self.messageId(args))
            self.observe(self.context.engine.messages.exportMessageLink(peerId: id.peerId, messageId: id), allowed: allowed, reply: reply) { link in
                reply(.success(link.map(RGJSONValue.string) ?? .null))
            }
        case "telegram.sendMessage":
            try self.sendMessage(args, allowed: allowed, reply: reply)
        case "telegram.sendFile":
            try self.sendMedia(args, defaultMediaType: "document", allowed: allowed, reply: reply)
        case "telegram.sendMedia":
            try self.sendMedia(args, defaultMediaType: nil, allowed: allowed, reply: reply)
        case "telegram.forwardMessages":
            try self.forwardMessages(args, allowed: allowed, reply: reply)
        case "telegram.editMessage":
            try self.editMessage(args, allowed: allowed, reply: reply)
        case "telegram.deleteMessages":
            try self.deleteMessages(args, allowed: allowed, reply: reply)
        case "telegram.pinMessage":
            try self.pinMessage(args, allowed: allowed, reply: reply)
        case "telegram.archiveChat":
            try self.archiveChat(args, allowed: allowed, reply: reply)
        case "telegram.setMuted":
            try self.setMuted(args, allowed: allowed, reply: reply)
        case "telegram.markChatRead":
            try self.markChatRead(args, allowed: allowed, reply: reply)
        case "telegram.markAllChatsRead":
            try self.markAllChatsRead(args, allowed: allowed, reply: reply)
        case "ui.presentForm":
            try self.presentForm(args, allowed: allowed, reply: reply)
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

    private func resolveSendPeer(_ argument: RGJSONValue?, allowed: @escaping () -> Bool, reply: @escaping Reply, _ body: @escaping (PeerId) -> Void) throws {
        if let id = try? Self.peerId(argument) {
            body(id)
            return
        }
        // Portable client_utils compatibility: accept Android-style negative
        // dialog IDs and resolve them to the actual cloud group or channel.
        guard let input = try? Self.text(argument, limit: 20), input.hasPrefix("-"),
              let raw = Int64(input.dropFirst()), raw > 0 else { throw RGPluginHostError.arguments }
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(raw))
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(raw))
        self.observe(combineLatest(self.peer(groupId), self.peer(channelId)), allowed: allowed, reply: reply) { result in
            guard let peer = result.0 ?? result.1 else {
                reply(.failure(RGPluginHostError.unavailable))
                return
            }
            body(peer.id)
        }
    }

    private func sendMessage(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        let options = try Self.options(args.dropFirst(2).first, keys: ["parseMode", "silent", "silentPosting", "replyToMessageId"])
        let content = try Self.outgoingText(args.dropFirst().first, options: options)
        let silent = try Self.boolean(options["silentPosting"] ?? options["silent"], default: false)
        try self.resolveSendPeer(args.first, allowed: allowed, reply: reply) { id in
            var replyTo: EngineMessageReplySubject?
            if let raw = options["replyToMessageId"], raw != .null,
               let parsed = (try? Self.optionalMessageId(raw, peer: id)) ?? nil {
                replyTo = EngineMessageReplySubject(messageId: parsed, quote: nil, innerSubject: nil)
            }
            self.performSendMessage(to: id, content: content, silent: silent, replyTo: replyTo, allowed: allowed, reply: reply)
        }
    }

    private func sendMedia(_ args: [RGJSONValue], defaultMediaType: String?, allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.count == 2 || args.count == 3 else { throw RGPluginHostError.arguments }
        let path = try Self.text(args.dropFirst().first, limit: 512)
        let options = try Self.options(args.dropFirst(2).first, keys: [
            "mediaType", "fileName", "mimeType", "caption", "parseMode", "silent", "silentPosting",
            "replyToMessageId", "width", "height", "duration", "round", "isVoice", "title", "performer"
        ])
        guard let data = self.fileStore.readMediaData(path), !data.isEmpty else { throw RGPluginHostError.unavailable }
        let fallbackName = (path as NSString).lastPathComponent
        let fileName = try Self.optionalText(options["fileName"], limit: 120).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackName
        guard !fileName.isEmpty, fileName != ".", fileName != ".." else { throw RGPluginHostError.arguments }
        let mimeType = try Self.optionalText(options["mimeType"], limit: 100) ?? RGPluginPickedFile.mimeType(forFileName: fileName)
        var requestedType = try Self.optionalText(options["mediaType"], limit: 24)?.lowercased()
        var round = try Self.boolean(options["round"], default: false)
        let isVoice = try Self.boolean(options["isVoice"], default: false)
        if requestedType == "round" || requestedType == "roundvideo" || requestedType == "videonote" {
            requestedType = "video"
            round = true
        }
        let chosenType: String
        if let requestedType {
            guard ["photo", "video", "audio", "voice", "document"].contains(requestedType) else { throw RGPluginHostError.arguments }
            chosenType = requestedType == "voice" ? "audio" : requestedType
        } else if let defaultMediaType {
            chosenType = defaultMediaType
        } else {
            let inferred = RGPluginPickedFile.kind(forFileName: fileName, mimeType: mimeType)
            chosenType = round ? "video" : ((inferred == "document" && isVoice) ? "audio" : inferred)
        }
        let captionText = try Self.optionalText(options["caption"], limit: 4096) ?? ""
        let caption: (text: String, entities: [MessageTextEntity]) = try captionText.isEmpty ? (text: "", entities: []) : Self.outgoingText(.string(captionText), options: options)
        let silent = try Self.boolean(options["silentPosting"] ?? options["silent"], default: false)
        let width = try Self.optionalInt(options["width"], min: 0, max: 8192) ?? 0
        let height = try Self.optionalInt(options["height"], min: 0, max: 8192) ?? 0
        let duration = try Self.optionalDouble(options["duration"], min: 0, max: 86_400) ?? 0
        let title = try Self.optionalText(options["title"], limit: 120)
        let performer = try Self.optionalText(options["performer"], limit: 120)
        try self.resolveSendPeer(args.first, allowed: allowed, reply: reply) { id in
            var replyTo: EngineMessageReplySubject?
            if let raw = options["replyToMessageId"], raw != .null,
               let parsed = (try? Self.optionalMessageId(raw, peer: id)) ?? nil {
                replyTo = EngineMessageReplySubject(messageId: parsed, quote: nil, innerSubject: nil)
            }
            self.performSendMedia(
                to: id, data: data, fileName: fileName, mimeType: mimeType, mediaType: chosenType,
                round: round, isVoice: isVoice || requestedType == "voice", width: width, height: height,
                duration: duration, title: title, performer: performer, caption: caption, silent: silent,
                replyTo: replyTo, allowed: allowed, reply: reply
            )
        }
    }

    private func performSendMedia(to id: PeerId, data fileData: Data, fileName: String, mimeType: String, mediaType: String,
                                  round: Bool, isVoice: Bool, width: Int, height: Int, duration: Double,
                                  title: String?, performer: String?,
                                  caption: (text: String, entities: [MessageTextEntity]), silent: Bool,
                                  replyTo: EngineMessageReplySubject?, allowed: @escaping () -> Bool, reply: @escaping Reply) {
        let data = self.context.engine.data.get(PeerData.Peer(id: id), PeerData.SendPaidMessageStars(id: id))
        self.observe(data, allowed: allowed, reply: reply) { data in
            guard let peer = data.0, data.1 == nil, !peer.isDeleted, !peer.isService else {
                reply(.failure(RGPluginHostError.unavailable))
                return
            }
            let action = MediaActionLabel(mediaType: mediaType, round: round, isVoice: isVoice)
            var detail = "\(action.title): \(Self.displayLabel(fileName, limit: 100, fallback: "file")) • \(fileData.count) bytes"
            if width > 0 && height > 0 {
                detail += " • \(width)×\(height)"
            }
            if duration > 0 {
                detail += String(format: " • %.1fs", duration)
            }
            if !caption.text.isEmpty {
                detail += "\n\(Self.displayLabel(caption.text, limit: 180, fallback: ""))"
            }
            self.confirmMutation(action: action.title, peer: peer, detail: detail, destructive: false, allowed: allowed, reply: reply) {
                self.observe(self.context.engine.data.get(PeerData.SendPaidMessageStars(id: id)), allowed: allowed, reply: reply) { price in
                    guard price == nil, UIApplication.shared.applicationState == .active else {
                        reply(.failure(RGPluginHostError.unavailable))
                        return
                    }
                    let randomId = Int64.random(in: Int64.min ... Int64.max)
                    let media: Media
                    switch mediaType {
                    case "photo":
                        let measured = RGPluginPickedFile.imageDimensions(fileData)
                        let pixelWidth = width > 0 ? width : measured.width
                        let pixelHeight = height > 0 ? height : measured.height
                        guard pixelWidth > 0, pixelHeight > 0 else {
                            reply(.failure(RGPluginHostError.arguments))
                            return
                        }
                        let resource = LocalFileMediaResource(fileId: randomId, size: Int64(fileData.count), isSecretRelated: false)
                        self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: fileData, synchronous: true)
                        let representation = TelegramMediaImageRepresentation(
                            dimensions: PixelDimensions(width: Int32(clamping: pixelWidth), height: Int32(clamping: pixelHeight)),
                            resource: resource,
                            progressiveSizes: [],
                            immediateThumbnailData: nil
                        )
                        media = TelegramMediaImage(
                            imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: randomId),
                            representations: [representation],
                            immediateThumbnailData: nil,
                            reference: nil,
                            partialReference: nil,
                            flags: []
                        )
                    case "video":
                        let pixelWidth = max(1, width > 0 ? width : 640)
                        let pixelHeight = max(1, height > 0 ? height : (round ? pixelWidth : 640))
                        let resource = LocalFileMediaResource(fileId: randomId, size: Int64(fileData.count), isSecretRelated: false)
                        self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: fileData, synchronous: true)
                        var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: fileName)]
                        attributes.append(.Video(
                            duration: max(0, duration),
                            size: PixelDimensions(width: Int32(clamping: pixelWidth), height: Int32(clamping: pixelHeight)),
                            flags: round ? [.instantRoundVideo] : [],
                            preloadSize: nil,
                            coverTime: nil,
                            videoCodec: nil
                        ))
                        media = TelegramMediaFile(
                            fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: randomId),
                            partialReference: nil,
                            resource: resource,
                            previewRepresentations: [],
                            videoThumbnails: [],
                            immediateThumbnailData: nil,
                            mimeType: mimeType.isEmpty ? "video/mp4" : mimeType,
                            size: Int64(fileData.count),
                            attributes: attributes,
                            alternativeRepresentations: []
                        )
                    case "audio":
                        let resource = LocalFileMediaResource(fileId: randomId, size: Int64(fileData.count), isSecretRelated: false)
                        self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: fileData, synchronous: true)
                        let attributes: [TelegramMediaFileAttribute] = [
                            .FileName(fileName: fileName),
                            .Audio(isVoice: isVoice, duration: Int(max(0, duration)), title: title, performer: performer, waveform: nil)
                        ]
                        media = TelegramMediaFile(
                            fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: randomId),
                            partialReference: nil,
                            resource: resource,
                            previewRepresentations: [],
                            videoThumbnails: [],
                            immediateThumbnailData: nil,
                            mimeType: mimeType,
                            size: Int64(fileData.count),
                            attributes: attributes,
                            alternativeRepresentations: []
                        )
                    default:
                        let resource = LocalFileMediaResource(fileId: randomId, size: Int64(fileData.count), isSecretRelated: false)
                        self.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: fileData, synchronous: true)
                        media = TelegramMediaFile(
                            fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: randomId),
                            partialReference: nil,
                            resource: resource,
                            previewRepresentations: [],
                            videoThumbnails: [],
                            immediateThumbnailData: nil,
                            mimeType: mimeType,
                            size: Int64(fileData.count),
                            attributes: [.FileName(fileName: fileName)],
                            alternativeRepresentations: []
                        )
                    }
                    var attributes: [MessageAttribute] = []
                    if !caption.entities.isEmpty {
                        attributes.append(TextEntitiesMessageAttribute(entities: caption.entities))
                    }
                    if silent {
                        attributes.append(NotificationInfoMessageAttribute(flags: .muted))
                    }
                    let message = EnqueueMessage.message(
                        text: caption.text,
                        attributes: attributes,
                        inlineStickers: [:],
                        mediaReference: AnyMediaReference.standalone(media: media),
                        threadId: nil,
                        replyToMessageId: replyTo,
                        replyToStoryId: nil,
                        localGroupingKey: nil,
                        correlationId: nil,
                        bubbleUpEmojiOrStickersets: []
                    )
                    let signal = enqueueMessages(account: self.context.account, peerId: id, messages: [message], isPluginOrigin: true)
                    self.observe(signal, allowed: allowed, reply: reply) { ids in
                        let ids = ids.compactMap { $0 }
                        guard !ids.isEmpty else { reply(.failure(RGPluginHostError.operationFailed)); return }
                        reply(.success(.array(ids.map { .object(Self.messageIdJSON($0)) })))
                    }
                }
            }
        }
    }

    private struct MediaActionLabel {
        let title: String
        init(mediaType: String, round: Bool, isVoice: Bool) {
            switch mediaType {
            case "photo": self.title = "Send Photo"
            case "video": self.title = round ? "Send Round Video" : "Send Video"
            case "audio": self.title = isVoice ? "Send Voice Message" : "Send Audio"
            default: self.title = "Send File"
            }
        }
    }

    private func performSendMessage(to id: PeerId, content: (text: String, entities: [MessageTextEntity]), silent: Bool,
                                    replyTo: EngineMessageReplySubject?, allowed: @escaping () -> Bool, reply: @escaping Reply) {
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
        guard args.count == 2 || args.count == 3, let argument = args.dropFirst().first, case let .array(values) = argument, (1 ... 100).contains(values.count) else { throw RGPluginHostError.arguments }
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

    private func searchMessages(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.count == 1 || args.count == 2 else { throw RGPluginHostError.arguments }
        let options = try Self.options(args.dropFirst().first, keys: ["query", "fromSelf", "limit", "all", "minDate", "maxDate", "threadId"])
        let query = try Self.optionalText(options["query"], limit: 512) ?? ""
        let fromSelf = try Self.boolean(options["fromSelf"], default: false)
        let all = try Self.boolean(options["all"], default: false)
        let limit = try Self.optionalInt(options["limit"], min: 1, max: 100) ?? 50
        let minDate = try Self.optionalInt32(options["minDate"])
        let maxDate = try Self.optionalInt32(options["maxDate"])
        let threadId = try Self.optionalInt64(options["threadId"])
        try self.resolveSendPeer(args.first, allowed: allowed, reply: reply) { peerId in
            guard !Self.isServicePeer(peerId) else {
                reply(.failure(RGPluginHostError.unavailable))
                return
            }
            let fromId: PeerId? = fromSelf ? self.context.account.peerId : nil
            let location = SearchMessagesLocation.peer(
                peerId: peerId, fromId: fromId, tags: nil, reactions: nil,
                threadId: threadId, minDate: minDate, maxDate: maxDate
            )
            let maximum = all ? 1000 : limit
            func fetch(state: SearchMessagesState?, collected: [Message], lastId: Int32?) -> Signal<[Message], NoError> {
                let remaining = maximum - collected.count
                if remaining <= 0 {
                    return .single(Array(collected.prefix(maximum)))
                }
                let pageLimit = Int32(max(1, min(limit, min(remaining, 100))))
                return self.context.engine.messages.searchMessages(location: location, query: query, state: state, limit: pageLimit)
                |> mapToSignal { result -> Signal<[Message], NoError> in
                    let page = result.0.messages
                    let merged = Array((collected + page).prefix(maximum))
                    guard all, !result.0.completed, !page.isEmpty, merged.count < maximum else {
                        return .single(merged)
                    }
                    let newLastId = page.last?.id.id
                    if let lastId, let newLastId, newLastId >= lastId {
                        return .single(merged)
                    }
                    return fetch(state: result.1, collected: merged, lastId: newLastId)
                }
            }
            self.observe(fetch(state: nil, collected: [], lastId: nil), allowed: allowed, reply: reply) { messages in
                let encoded: [RGJSONValue] = messages.compactMap { message in
                    guard !message.containsSecretMedia, !message.isCopyProtected(),
                          message.author.map({ !Self.isServicePeer($0.id) }) ?? true else { return nil }
                    return Self.messageJSON(EngineMessage(message))
                }
                reply(.success(.array(encoded)))
            }
        }
    }

    private func forwardMessages(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.count == 3 || args.count == 4,
              let rawIDs = args.dropFirst().first, case let .array(values) = rawIDs,
              (1 ... 20).contains(values.count) else { throw RGPluginHostError.arguments }
        let options = try Self.options(args.dropFirst(3).first, keys: ["silent", "hideAuthors", "hideCaptions"])
        let silent = try Self.boolean(options["silent"], default: false)
        let hideAuthors = try Self.boolean(options["hideAuthors"], default: false)
        let hideCaptions = try Self.boolean(options["hideCaptions"], default: false)
        try self.resolveSendPeer(args.first, allowed: allowed, reply: reply) { fromId in
            do {
                var ids: [MessageId] = []
                for value in values {
                    guard let id = try Self.optionalMessageId(value, peer: fromId) else { throw RGPluginHostError.arguments }
                    ids.append(id)
                }
                guard Set(ids).count == ids.count else { throw RGPluginHostError.arguments }
                try self.resolveSendPeer(args.dropFirst(2).first, allowed: allowed, reply: reply) { toId in
                    let valid = self.context.account.postbox.transaction { transaction -> Bool in
                        ids.allSatisfy { id in
                            guard let message = transaction.getMessage(id) else { return false }
                            return !message.containsSecretMedia && !message.isCopyProtected()
                        }
                    }
                    let target = self.context.engine.data.get(PeerData.Peer(id: toId), PeerData.SendPaidMessageStars(id: toId))
                    self.observe(target, allowed: allowed, reply: reply) { targetData in
                        guard let peer = targetData.0, targetData.1 == nil, !peer.isDeleted, !peer.isService else {
                            reply(.failure(RGPluginHostError.unavailable))
                            return
                        }
                        self.observe(valid, allowed: allowed, reply: reply) { isValid in
                            guard isValid else { reply(.failure(RGPluginHostError.unavailable)); return }
                            let detail = "\(ids.count) message(s) from \(fromId.toInt64())"
                                + (hideAuthors ? " • hidden authors" : "") + (hideCaptions ? " • hidden captions" : "")
                                + (silent ? " • silent" : "")
                            self.confirmMutation(action: "Forward Messages", peer: peer, detail: detail, destructive: false, allowed: allowed, reply: reply) {
                                self.observe(self.context.engine.data.get(PeerData.SendPaidMessageStars(id: toId)), allowed: allowed, reply: reply) { price in
                                    guard price == nil, UIApplication.shared.applicationState == .active else {
                                        reply(.failure(RGPluginHostError.unavailable))
                                        return
                                    }
                                    var attributes: [MessageAttribute] = []
                                    if hideAuthors || hideCaptions {
                                        attributes.append(ForwardOptionsMessageAttribute(hideNames: hideAuthors, hideCaptions: hideCaptions))
                                    }
                                    if silent {
                                        attributes.append(NotificationInfoMessageAttribute(flags: .muted))
                                    }
                                    let messages: [EnqueueMessage] = ids.map { id in
                                        .forward(source: id, threadId: nil, grouping: .none, attributes: attributes, correlationId: nil)
                                    }
                                    let signal = enqueueMessages(account: self.context.account, peerId: toId, messages: messages, isPluginOrigin: true)
                                    self.observe(signal, allowed: allowed, reply: reply) { newIds in
                                        let newIds = newIds.compactMap { $0 }
                                        guard !newIds.isEmpty else { reply(.failure(RGPluginHostError.operationFailed)); return }
                                        reply(.success(.array(newIds.map { .object(Self.messageIdJSON($0)) })))
                                    }
                                }
                            }
                        }
                    }
                }
            } catch {
                reply(.failure(error))
            }
        }
    }

    private func pinMessage(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.count == 3 || args.count == 4 else { throw RGPluginHostError.arguments }
        let id = try Self.messageId(args)
        let options = try Self.options(args.dropFirst(3).first, keys: ["unpin", "silent"])
        let unpin = try Self.boolean(options["unpin"], default: false)
        let silent = try Self.boolean(options["silent"], default: false)
        let data = self.context.engine.data.get(PeerData.Peer(id: id.peerId), MessageData.Message(id: id))
        self.observe(data, allowed: allowed, reply: reply) { data in
            guard let peer = data.0, let message = data.1, !peer.isService, !message.containsSecretMedia, !message._asMessage().isCopyProtected() else {
                reply(.failure(RGPluginHostError.unavailable))
                return
            }
            let action = unpin ? "Unpin Message" : "Pin Message"
            let detail = "Message #\(id.id)" + (silent ? " • silent" : "")
            self.confirmMutation(action: action, peer: peer, detail: detail, destructive: false, allowed: allowed, reply: reply) {
                let update: PinnedMessageUpdate = unpin
                    ? .clear(id: id)
                    : .pin(id: id, silent: silent, forThisPeerOnlyIfPossible: false)
                let signal = self.context.engine.messages.requestUpdatePinnedMessage(peerId: id.peerId, update: update)
                self.observe(signal, allowed: allowed, reply: reply) { _ in
                    reply(.success(.bool(true)))
                }
            }
        }
    }

    private func archiveChat(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.count == 2 || args.count == 3 else { throw RGPluginHostError.arguments }
        let archived = try Self.boolean(args.dropFirst().first, default: false)
        try self.resolveSendPeer(args.first, allowed: allowed, reply: reply) { id in
            self.observe(self.peer(id), allowed: allowed, reply: reply) { peer in
                guard let peer else { reply(.failure(RGPluginHostError.unavailable)); return }
                let action = archived ? "Archive Chat" : "Unarchive Chat"
                self.confirmMutation(action: action, peer: peer, detail: archived ? "Move to Archive" : "Move to All Chats", destructive: false, allowed: allowed, reply: reply) {
                    let source = self.context.engine.peers.updatePeersGroupIdInteractively(peerIds: [id], groupId: archived ? .archive : .root)
                    let signal = Signal<Void, NoError> { subscriber in
                        return source.start(next: { _ in }, error: { _ in }, completed: {
                            subscriber.putNext(())
                            subscriber.putCompletion()
                        })
                    }
                    self.observe(signal, allowed: allowed, reply: reply) { _ in
                        reply(.success(.bool(true)))
                    }
                }
            }
        }
    }

    private func setMuted(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.count == 2 || args.count == 3 else { throw RGPluginHostError.arguments }
        let muted = try Self.boolean(args.dropFirst().first, default: false)
        try self.resolveSendPeer(args.first, allowed: allowed, reply: reply) { id in
            self.observe(self.peer(id), allowed: allowed, reply: reply) { peer in
                guard let peer else { reply(.failure(RGPluginHostError.unavailable)); return }
                let action = muted ? "Mute Chat" : "Unmute Chat"
                self.confirmMutation(action: action, peer: peer, detail: muted ? "Notifications muted" : "Notifications enabled", destructive: false, allowed: allowed, reply: reply) {
                    let signal = self.context.engine.peers.updatePeerMuteSetting(peerId: id, threadId: nil, muteInterval: muted ? Int32.max : nil)
                    self.observe(signal, allowed: allowed, reply: reply) { _ in
                        reply(.success(.bool(true)))
                    }
                }
            }
        }
    }

    private func markChatRead(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.count == 1 || args.count == 2 else { throw RGPluginHostError.arguments }
        try self.resolveSendPeer(args.first, allowed: allowed, reply: reply) { id in
            self.observe(self.peer(id), allowed: allowed, reply: reply) { peer in
                guard let peer else { reply(.failure(RGPluginHostError.unavailable)); return }
                self.confirmMutation(action: "Mark as Read", peer: peer, detail: "All messages in this chat", destructive: false, allowed: allowed, reply: reply) {
                    let signal = self.context.account.postbox.transaction { transaction -> MessageIndex? in
                        return transaction.getTopPeerMessageIndex(peerId: id, namespace: Namespaces.Message.Cloud)
                    }
                    |> mapToSignal { index -> Signal<Void, NoError> in
                        guard let index else { return .single(()) }
                        return self.context.engine.messages.applyMaxReadIndexInteractively(index: index)
                    }
                    self.observe(signal, allowed: allowed, reply: reply) { _ in
                        reply(.success(.bool(true)))
                    }
                }
            }
        }
    }

    private func markAllChatsRead(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.isEmpty else { throw RGPluginHostError.arguments }
        self.confirmAction(action: "Mark All Chats as Read", detail: "All chats in this account", destructive: false, allowed: allowed, reply: reply) {
            self.observe(self.context.engine.messages.markAllChatsAsRead(), allowed: allowed, reply: reply) { _ in
                reply(.success(.bool(true)))
            }
        }
    }

    private func confirmMutation(action: String, peer: EnginePeer, detail: String, destructive: Bool, allowed: @escaping () -> Bool, reply: @escaping Reply, confirmed: @escaping () -> Void) {
        let peerName = Self.displayLabel(peer.debugDisplayTitle, limit: 80, fallback: "Chat")
        let handle = peer.addressName.map { " @\(Self.displayLabel($0, limit: 32, fallback: ""))" } ?? ""
        let body = "Chat: \(peerName)\(handle) (\(peer.id.toInt64()))\n\n\(detail)"
        self.confirmAction(action: action, detail: body, destructive: destructive, allowed: allowed, reply: reply, confirmed: confirmed)
    }

    private func confirmAction(action: String, detail: String, destructive: Bool, allowed: @escaping () -> Bool, reply: @escaping Reply, confirmed: @escaping () -> Void) {
        guard allowed() else { reply(.failure(RGPluginHostError.inactive)); return }
        let message = "Plugin: \(self.pluginName)\n\n\(detail)"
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

    private func openProfile(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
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
            MainActor.assumeIsolated {
                self.context.sharedContext.pushPeerInfoController(context: self.context, peer: peer, source: nil, push: { controller in
                    guard allowed() else { return }
                    navigationController.pushViewController(controller)
                })
            }
            reply(.success(.bool(true)))
        }
    }

    private func pickFile(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.isEmpty || args.count == 1, self.activePicker == nil else { throw RGPluginHostError.unavailable }
        let options = try Self.options(args.first, keys: ["types", "maxBytes"])
        var names = ["any"]
        if let raw = options["types"], raw != .null {
            guard case let .array(values) = raw, (1 ... 8).contains(values.count) else { throw RGPluginHostError.arguments }
            names = try values.map { try Self.text($0, limit: 24).lowercased() }
        }
        var contentTypes: [UTType] = []
        for name in names {
            switch name {
            case "image", "photo": contentTypes.append(.image)
            case "video", "movie": contentTypes.append(.movie)
            case "audio", "voice": contentTypes.append(.audio)
            case "any", "document", "file": contentTypes.append(.item)
            default: throw RGPluginHostError.arguments
            }
        }
        let maxBytes = try Self.optionalInt(options["maxBytes"], min: 1, max: RGPluginFileStore.maxMediaBytes) ?? RGPluginFileStore.maxMediaBytes
        guard let presenter = try? self.topPresenter() else { throw RGPluginHostError.unavailable }
        let picker = RGPluginDocumentPicker(forOpeningContentTypes: contentTypes, asCopy: true)
        picker.delegate = picker
        picker.allowsMultipleSelection = false
        let fileStore = self.fileStore
        picker.onPick = { [weak self] url in
            guard let self else { return }
            self.activePicker = nil
            DispatchQueue.global(qos: .userInitiated).async {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let originalName = url.lastPathComponent
                let ext = (originalName as NSString).pathExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
                let relativePath = "picked/" + UUID().uuidString + (ext.isEmpty ? "" : "." + String(ext.prefix(12)))
                guard let size = fileStore.importFile(from: url, to: relativePath, maxBytes: maxBytes) else {
                    DispatchQueue.main.async { reply(.failure(RGPluginHostError.arguments)) }
                    return
                }
                let mimeType = RGPluginPickedFile.mimeType(forFileName: originalName)
                let kind = RGPluginPickedFile.kind(forFileName: originalName, mimeType: mimeType)
                let finish: (Int, Int, Double) -> Void = { width, height, duration in
                    DispatchQueue.main.async {
                        guard allowed() else { reply(.failure(RGPluginHostError.inactive)); return }
                        let info = RGPluginPickedFile(
                            relativePath: relativePath,
                            name: String(originalName.prefix(255)),
                            size: size,
                            mimeType: mimeType,
                            mediaType: kind,
                            width: width,
                            height: height,
                            duration: duration
                        )
                        reply(.success(info.json()))
                    }
                }
                if kind == "photo" {
                    let dimensions = fileStore.readMediaData(relativePath).map(RGPluginPickedFile.imageDimensions) ?? (0, 0)
                    finish(dimensions.0, dimensions.1, 0)
                } else if kind == "video", let sandboxURL = fileStore.fileURL(relativePath) {
                    RGPluginPickedFile.videoMetadata(url: sandboxURL) { width, height, duration in
                        finish(width, height, duration)
                    }
                } else {
                    finish(0, 0, 0)
                }
            }
        }
        picker.onCancel = { [weak self] in
            self?.activePicker = nil
            reply(.success(.null))
        }
        self.activePicker = picker
        presenter.present(picker, animated: true)
    }

    private func pickPeer(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.isEmpty || args.count == 1, self.activePeerPicker == nil else { throw RGPluginHostError.unavailable }
        let options = try Self.options(args.first, keys: ["title", "multiple", "filter", "excludeSelf"])
        let title = try Self.optionalText(options["title"], limit: 120)
        let multiple = try Self.boolean(options["multiple"], default: false)
        let excludeSelf = try Self.boolean(options["excludeSelf"], default: true)
        let filterName = try Self.optionalText(options["filter"], limit: 24)?.lowercased() ?? "any"
        var filter: ChatListNodePeersFilter = [.excludeDisabled, .doNotSearchMessages]
        switch filterName {
        case "any", "all": break
        case "users", "user": filter.insert(.onlyPrivateChats)
        case "groups", "group": filter.insert(.onlyGroups)
        case "channels", "channel": filter.insert(.onlyChannels)
        case "writeable", "send": filter.insert(.onlyWriteable)
        default: throw RGPluginHostError.arguments
        }
        let navigationController = self.context.sharedContext.mainWindow?.viewController as? NavigationController
        guard let navigationController else { throw RGPluginHostError.unavailable }
        let controller = self.context.sharedContext.makePeerSelectionController(PeerSelectionControllerParams(
            context: self.context,
            filter: filter,
            hasFilters: false,
            hasChatListSelector: true,
            hasContactSelector: true,
            hasGlobalSearch: true,
            title: title,
            multipleSelection: multiple,
            multipleSelectionLimit: multiple ? 64 : nil,
            excludedPeerIds: excludeSelf ? Set([self.context.account.peerId]) : []
        ))
        var finished = false
        let finish: (RGJSONValue) -> Void = { [weak self] value in
            if finished { return }
            finished = true
            self?.activePeerPicker = nil
            reply(.success(value))
        }
        if multiple {
            controller.multiplePeersSelected = { [weak controller] peers, _, _, _, _, _ in
                controller?.dismiss()
                finish(.array(peers.prefix(64).map(Self.peerJSON)))
            }
        } else {
            controller.peerSelected = { [weak controller] peer, _ in
                controller?.dismiss()
                finish(Self.peerJSON(peer))
            }
        }
        controller.customDismiss = { [weak controller] in
            controller?.dismiss()
            finish(.null)
        }
        self.activePeerPicker = controller
        navigationController.pushViewController(controller)
    }

    private func notify(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.count == 1 else { throw RGPluginHostError.arguments }
        let options = try Self.object(args.first)
        let title = try Self.optionalText(options["title"], limit: 120) ?? self.pluginName
        let body = try Self.optionalText(options["body"], limit: 1024) ?? ""
        guard !body.isEmpty else { throw RGPluginHostError.arguments }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: "org.raygram.plugin.\(UUID().uuidString)", content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        let add: () -> Void = {
            center.add(request) { error in
                DispatchQueue.main.async {
                    guard allowed() else { reply(.failure(RGPluginHostError.inactive)); return }
                    if error == nil {
                        reply(.success(.bool(true)))
                    } else {
                        reply(.failure(RGPluginHostError.operationFailed))
                    }
                }
            }
        }
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                add()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted {
                        add()
                    } else {
                        DispatchQueue.main.async {
                            guard allowed() else { reply(.failure(RGPluginHostError.inactive)); return }
                            reply(.failure(RGPluginHostError.cancelled))
                        }
                    }
                }
            default:
                DispatchQueue.main.async {
                    guard allowed() else { reply(.failure(RGPluginHostError.inactive)); return }
                    reply(.failure(RGPluginHostError.unavailable))
                }
            }
        }
    }

    private func presentForm(_ args: [RGJSONValue], allowed: @escaping () -> Bool, reply: @escaping Reply) throws {
        guard args.count == 1, allowed(), self.activeForm == nil else { throw RGPluginHostError.unavailable }
        let spec = try RGPluginFormSpec.parse(args.first)
        let presenter = MainActor.assumeIsolated {
            RGPluginFormPresenter.present(context: self.context, pluginName: self.pluginName, spec: spec, completion: { [weak self] result in
                DispatchQueue.main.async {
                    self?.activeForm = nil
                    reply(result)
                }
            })
        }
        guard let presenter else { throw RGPluginHostError.unavailable }
        self.activeForm = presenter
    }

    private func topPresenter() throws -> UIViewController {
        guard UIApplication.shared.applicationState == .active,
              var presenter = self.context.sharedContext.mainWindow?.viewController?.view.window?.rootViewController else {
            throw RGPluginHostError.unavailable
        }
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        guard !(presenter is UIAlertController), presenter.viewIfLoaded?.window != nil, !presenter.isBeingDismissed else {
            throw RGPluginHostError.unavailable
        }
        return presenter
    }

    private func present(_ alert: UIAlertController) throws {
        let presenter = try self.topPresenter()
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

    private static func optionalInt(_ value: RGJSONValue?, min: Int, max: Int) throws -> Int? {
        guard let value, value != .null else { return nil }
        guard let number = value.doubleValue, number.isFinite, number.rounded(.towardZero) == number,
              number >= Double(min), number <= Double(max) else { throw RGPluginHostError.arguments }
        return Int(number)
    }

    private static func optionalDouble(_ value: RGJSONValue?, min: Double, max: Double) throws -> Double? {
        guard let value, value != .null else { return nil }
        guard let number = value.doubleValue, number.isFinite, number >= min, number <= max else { throw RGPluginHostError.arguments }
        return number
    }

    private static func optionalInt32(_ value: RGJSONValue?) throws -> Int32? {
        guard let value, value != .null else { return nil }
        if let text = value.stringValue {
            guard let parsed = Int32(text) else { throw RGPluginHostError.arguments }
            return parsed
        }
        guard let number = value.doubleValue, number.isFinite, let parsed = Int32(exactly: number) else { throw RGPluginHostError.arguments }
        return parsed
    }

    private static func optionalInt64(_ value: RGJSONValue?) throws -> Int64? {
        guard let value, value != .null else { return nil }
        if let text = value.stringValue {
            guard let parsed = Int64(text) else { throw RGPluginHostError.arguments }
            return parsed
        }
        guard let number = value.doubleValue, number.isFinite, let parsed = Int64(exactly: number) else { throw RGPluginHostError.arguments }
        return parsed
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
        RGPluginsHookRouter.addCounters(message.attributes, to: &result)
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

private final class RGPluginDocumentPicker: UIDocumentPickerViewController, UIDocumentPickerDelegate {
    var onPick: ((URL) -> Void)?
    var onCancel: (() -> Void)?

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first {
            self.onPick?(url)
        } else {
            self.onCancel?()
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        self.onCancel?()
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
