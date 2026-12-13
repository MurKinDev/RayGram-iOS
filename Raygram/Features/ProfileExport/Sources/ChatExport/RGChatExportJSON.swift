import Foundation
import Postbox
import TelegramCore

// `result.json` in Telegram Desktop's format, written as a stream: the file only ever grows by
// committed pages, and a resumed job first cuts it back to the last committed length. Nothing of
// the history is held in memory beyond one page.

/// Appends to one file; can cut it back to a committed length.
final class RGChatExportStream {
    private let handle: FileHandle

    /// Opens (creating if needed) and truncates the file to `length`.
    init(url: URL, length: UInt64) throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil)
        }
        self.handle = try FileHandle(forWritingTo: url)
        try self.handle.truncate(atOffset: length)
        try self.handle.seekToEnd()
    }

    func append(_ text: String) throws {
        try self.handle.write(contentsOf: Data(text.utf8))
    }

    /// Flushes to disk and returns the length now committed.
    func commit() throws -> UInt64 {
        try self.handle.synchronize()
        return try self.handle.offset()
    }

    func close() {
        try? self.handle.close()
    }
}

enum RGChatExportJSON {
    /// Telegram Desktop's placeholders for files that are not in the export.
    static let notIncluded = "(File not included. Change data exporting settings to download.)"
    static let tooLarge = "(File exceeds maximum size. Change data exporting settings to download.)"
    static let unavailable = "(File unavailable, please try again later)"

    static func string(_ value: String) -> String {
        return RGChatExportEscape.json(value)
    }

    /// `{"name":…,"type":…,"id":…,"messages":[` — the start of a chat object.
    static func chatHeader(name: String, type: String, peerId: PeerId) -> String {
        return "{\"name\":\(RGChatExportJSON.string(name)),\"type\":\(RGChatExportJSON.string(type)),\"id\":\(peerId.id._internalGetInt64Value()),\"messages\":["
    }

    static let chatFooter = "\n]}"

    private static func mediaPath(_ media: RGChatExportMedia, chatDirectory: String) -> String {
        switch media.state {
        case let .saved(path):
            return chatDirectory.isEmpty ? path : chatDirectory + "/" + path
        case .notIncluded:
            return RGChatExportJSON.notIncluded
        case .tooLarge:
            return RGChatExportJSON.tooLarge
        case .unavailable, .pending:
            return RGChatExportJSON.unavailable
        }
    }

    /// One message object. `chatDirectory` prefixes file paths (paths are relative to the export root).
    static func message(_ item: RGChatExportItem, chatDirectory: String, format: RGChatExportFormat) -> String {
        var fields: [String] = []
        fields.append("\"id\":\(item.index.id.id)")
        fields.append("\"type\":\(item.isService ? "\"service\"" : "\"message\"")")
        fields.append("\"date\":\(RGChatExportJSON.string(format.iso(item.timestamp)))")
        fields.append("\"date_unixtime\":\(RGChatExportJSON.string("\(item.timestamp)"))")
        if let edited = item.editedTimestamp {
            fields.append("\"edited\":\(RGChatExportJSON.string(format.iso(edited)))")
            fields.append("\"edited_unixtime\":\(RGChatExportJSON.string("\(edited)"))")
        }
        if item.isService {
            fields.append("\"actor\":\(RGChatExportJSON.string(item.authorName))")
            if let authorId = item.authorId {
                fields.append("\"actor_id\":\(RGChatExportJSON.string(authorId))")
            }
            fields.append("\"action\":\"other\"")
            fields.append(RGChatExportText.jsonFields(text: item.serviceText ?? "", entities: []))
            return "{" + fields.joined(separator: ",") + "}"
        }
        fields.append("\"from\":\(RGChatExportJSON.string(item.authorName))")
        if let authorId = item.authorId {
            fields.append("\"from_id\":\(RGChatExportJSON.string(authorId))")
        }
        if let forwardedFrom = item.forwardedFrom {
            fields.append("\"forwarded_from\":\(RGChatExportJSON.string(forwardedFrom))")
        }
        if let replyToId = item.replyToId {
            fields.append("\"reply_to_message_id\":\(replyToId)")
        }
        if let media = item.media {
            let path = RGChatExportJSON.mediaPath(media, chatDirectory: chatDirectory)
            if media.kind == .photo {
                fields.append("\"photo\":\(RGChatExportJSON.string(path))")
                if let size = media.size {
                    fields.append("\"photo_file_size\":\(size)")
                }
            } else {
                fields.append("\"file\":\(RGChatExportJSON.string(path))")
                if let fileName = media.fileName {
                    fields.append("\"file_name\":\(RGChatExportJSON.string(fileName))")
                }
                if let size = media.size {
                    fields.append("\"file_size\":\(size)")
                }
                if let mediaType = media.kind.jsonMediaType {
                    fields.append("\"media_type\":\(RGChatExportJSON.string(mediaType))")
                }
                if let stickerEmoji = media.stickerEmoji {
                    fields.append("\"sticker_emoji\":\(RGChatExportJSON.string(stickerEmoji))")
                }
                if let mimeType = media.mimeType {
                    fields.append("\"mime_type\":\(RGChatExportJSON.string(mimeType))")
                }
                if let duration = media.duration {
                    fields.append("\"duration_seconds\":\(duration)")
                }
            }
            if let width = media.width, let height = media.height {
                fields.append("\"width\":\(width)")
                fields.append("\"height\":\(height)")
            }
        }
        if let contact = item.contact {
            fields.append("\"contact_information\":{\"first_name\":\(RGChatExportJSON.string(contact.firstName)),\"last_name\":\(RGChatExportJSON.string(contact.lastName)),\"phone_number\":\(RGChatExportJSON.string(contact.phone))}")
        }
        if let location = item.location {
            fields.append("\"location_information\":{\"latitude\":\(location.latitude),\"longitude\":\(location.longitude)}")
            if let title = location.title {
                fields.append("\"place_name\":\(RGChatExportJSON.string(title))")
            }
        }
        if let poll = item.poll {
            let answers = poll.answers.map { answer in
                return "{\"text\":\(RGChatExportJSON.string(answer.text)),\"voters\":\(answer.voters),\"chosen\":\(answer.chosen ? "true" : "false")}"
            }
            fields.append("\"poll\":{\"question\":\(RGChatExportJSON.string(poll.question)),\"closed\":\(poll.isClosed ? "true" : "false"),\"total_voters\":\(poll.totalVoters),\"answers\":[\(answers.joined(separator: ","))]}")
        }
        fields.append(RGChatExportText.jsonFields(text: item.text, entities: item.entities))
        return "{" + fields.joined(separator: ",") + "}"
    }

    /// `{"about":…,"list":[…]}` from prepared objects.
    static func section(about: String, objects: [String]) -> String {
        return "{\"about\":\(RGChatExportJSON.string(about)),\"list\":[" + objects.joined(separator: ",\n") + "]}"
    }

    static func object(_ pairs: [(String, String?)]) -> String {
        var fields: [String] = []
        for (key, value) in pairs {
            if let value = value {
                fields.append("\(RGChatExportJSON.string(key)):\(value)")
            }
        }
        return "{" + fields.joined(separator: ",") + "}"
    }
}
