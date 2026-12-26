import Foundation
import UIKit
import ImageIO
import AVFoundation
import UniformTypeIdentifiers

/// Describes a file picked by a plugin through the native document picker. The file itself is
/// copied into the plugin's sandbox by the host before this description is returned.
struct RGPluginPickedFile {
    let relativePath: String
    let name: String
    let size: Int
    let mimeType: String
    let mediaType: String
    let width: Int
    let height: Int
    let duration: Double

    func json() -> RGJSONValue {
        return .object([
            "path": .string(self.relativePath),
            "name": .string(self.name),
            "size": .number(Double(self.size)),
            "mimeType": .string(self.mimeType),
            "mediaType": .string(self.mediaType),
            "width": .number(Double(self.width)),
            "height": .number(Double(self.height)),
            "duration": .number(self.duration)
        ])
    }

    static func mimeType(forFileName fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if !ext.isEmpty, let type = UTType(filenameExtension: ext), let mime = type.preferredMIMEType {
            return mime
        }
        switch ext {
        case "jpg", "jpeg": return "image/jpeg"
        case "png": return "image/png"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "heic", "heif": return "image/heic"
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        case "webm": return "video/webm"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "ogg", "opus": return "audio/ogg"
        case "wav": return "audio/wav"
        case "pdf": return "application/pdf"
        case "txt": return "text/plain"
        case "json": return "application/json"
        case "zip": return "application/zip"
        default: return "application/octet-stream"
        }
    }

    static func kind(forFileName fileName: String, mimeType: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .image) && ext != "gif" { return "photo" }
            if type.conforms(to: .movie) || type.conforms(to: .video) { return "video" }
            if type.conforms(to: .audio) { return "audio" }
            if type.conforms(to: .image) { return "photo" }
        }
        if mimeType.hasPrefix("image/") { return "photo" }
        if mimeType.hasPrefix("video/") { return "video" }
        if mimeType.hasPrefix("audio/") { return "audio" }
        return "document"
    }

    static func imageDimensions(_ data: Data) -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else {
            return (0, 0)
        }
        return (max(0, width), max(0, height))
    }

    /// Reads video duration and display dimensions without blocking the main thread. Older system
    /// versions report zeroes; the plugin can still send the file with explicit options.
    static func videoMetadata(url: URL, completion: @escaping (Int, Int, Double) -> Void) {
        if #available(iOS 15.0, *) {
            Task {
                let asset = AVURLAsset(url: url)
                var duration = 0.0
                if let value = try? await asset.load(.duration) {
                    let seconds = CMTimeGetSeconds(value)
                    if seconds.isFinite && seconds > 0 {
                        duration = seconds
                    }
                }
                var width = 0
                var height = 0
                if let track = try? await asset.loadTracks(withMediaType: .video).first,
                   let size = try? await track.load(.naturalSize),
                   let transform = try? await track.load(.preferredTransform) {
                    let transformed = size.applying(transform)
                    width = Int(abs(transformed.width).rounded())
                    height = Int(abs(transformed.height).rounded())
                }
                DispatchQueue.main.async {
                    completion(max(0, width), max(0, height), duration)
                }
            }
        } else {
            completion(0, 0, 0)
        }
    }
}
