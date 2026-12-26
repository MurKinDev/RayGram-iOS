import Foundation
import UIKit
import PDFKit
import Vision
import ImageIO
import SwiftSignalKit
import UniversalMediaPlayer
import RGVoiceTranscription
import RayContracts
import RGRayReads
import RaySubagents

enum RGRayMedia {
    static let unavailable = RayFailure(reason: .configuration, message: "mediaUnavailable")
    static let speechUnavailable = RayFailure(reason: .configuration, message: "speechUnavailable")

    struct Input {
        var excerpts: [RaySource] = []
        var checks: [RayValidityCheck] = []
        var media: RayMediaInput?
    }

    static func load(_ refs: [RayTelegramMessageRef], reader: RGRayReader, command: RGRaySourceCommand,
                     text: String, locale: Locale, model: String) async throws -> Input {
        guard (1...4).contains(refs.count), let options = command.options(text) else { throw unavailable }
        if command.sharesFile {
            let kind: RayMediaInput = command == .image ? .jpeg(Data()) : .wav(Data())
            guard refs.count == 1, kind.supported(by: model) else { throw unavailable }
        }
        var input = Input()
        var readable = 0
        var failure = unavailable
        for ref in refs {
            try Task.checkCancellation()
            let source = "[[tg:\(ref.modelReference)]]"
            do {
                guard let attachment = await reader.attachment(ref) else { throw unavailable }
                let result: String
                switch (attachment.kind, command) {
                case (.image, .image):
                    let image = try thumbnail(attachment.path)
                    guard let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.75), jpeg.count <= 2_000_000 else { throw unavailable }
                    input.media = .jpeg(jpeg)
                    result = "Attached image"
                case (.voice, .audio):
                    input.media = .wav(try audioClip(attachment.path, start: options.start))
                    result = "Attached voice excerpt, up to 30 seconds from \(options.start)s"
                case (.image, .media):
                    result = try recognize(try thumbnail(attachment.path))
                case (.pdf, .media):
                    result = try pdf(attachment.path, pages: options.pages)
                case (.voice, .media):
                    result = try await transcript(attachment.path, locale: locale)
                default: throw unavailable
                }
                guard await attachment.valid() else { throw CancellationError() }
                input.checks.append(attachment.valid)
                let limit = 12_000 / refs.count
                input.excerpts.append(RaySource(source: source, text: String(result.prefix(limit)) + (result.count > limit ? " [truncated]" : "")))
                readable += 1
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                let speech = (error as? RayFailure)?.message == speechUnavailable.message
                if speech { failure = speechUnavailable }
                input.excerpts.append(RaySource(source: source, text: speech ? "[skipped: on-device speech unavailable]" : "[skipped: file unavailable]"))
            }
        }
        try Task.checkCancellation()
        guard readable > 0 else { throw failure }
        return input
    }

    private static func thumbnail(_ path: String) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...16000).contains(width), (1...16000).contains(height), width * height <= 48_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600
              ] as CFDictionary) else { throw unavailable }
        return image
    }

    private static func recognize(_ image: CGImage) throws -> String {
        try Task.checkCancellation()
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        if #available(iOS 16.0, *) { request.automaticallyDetectsLanguage = true }
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let lines = request.results?.prefix(300).compactMap { $0.topCandidates(1).first?.string } ?? []
        guard !lines.isEmpty else { throw unavailable }
        return lines.joined(separator: "\n")
    }

    private static func pdf(_ path: String, pages: [Int]) throws -> String {
        guard let doc = PDFDocument(url: URL(fileURLWithPath: path)), !doc.isLocked, doc.allowsCopying,
              (1...500).contains(doc.pageCount) else { throw unavailable }
        let chosen = pages.isEmpty ? Array(1...min(6, doc.pageCount)) : pages
        var lines = ["Selected pages of \(doc.pageCount) total"]
        var read = false
        for number in chosen {
            try Task.checkCancellation()
            let text: String? = autoreleasepool {
                guard let page = doc.page(at: number - 1) else { return nil }
                if let value = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty { return value }
                let bounds = page.bounds(for: .mediaBox)
                guard bounds.width.isFinite, bounds.height.isFinite, bounds.width > 0, bounds.height > 0,
                      max(bounds.width, bounds.height) < 20_000,
                      let image = page.thumbnail(of: CGSize(width: 1000, height: 1000), for: .mediaBox).cgImage else { return nil }
                return try? recognize(image)
            }
            if let text {
                read = true
                lines.append("p.\(number): " + String(text.prefix(3000)) + (text.count > 3000 ? " [truncated]" : ""))
            } else { lines.append("p.\(number): [skipped]") }
        }
        guard read else { throw unavailable }
        return lines.joined(separator: "\n")
    }

    private static func transcript(_ path: String, locale: Locale) async throws -> String {
        let disposable = MetaDisposable()
        defer { disposable.dispose() }
        let stream = AsyncStream<String> { continuation in
            disposable.set(RGVoiceTranscription.localTranscript(path: path, locale: locale).start(next: {
                continuation.yield($0.text)
            }, error: { _ in continuation.finish() }, completed: { continuation.finish() }))
        }
        var iterator = stream.makeAsyncIterator()
        guard let text = await iterator.next() else { throw speechUnavailable }
        return text
    }

    // Only the chosen part of the existing 48 kHz mono voice message leaves the device.
    private static func audioClip(_ path: String, start: Int) throws -> Data {
        let audio = SoftwareAudioSource(path: path)
        guard audio.hasStream else { throw unavailable }
        var skip = start * 96_000
        var pcm = Data()
        while pcm.count < 2_880_000, let frame = audio.readFrame() {
            try Task.checkCancellation()
            guard !frame.isEmpty else { throw unavailable }
            let dropped = min(skip, frame.count)
            skip -= dropped
            pcm.append(frame.dropFirst(dropped).prefix(2_880_000 - pcm.count))
        }
        guard !pcm.isEmpty, pcm.count.isMultiple(of: 2) else { throw unavailable }
        var wav = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ number: T) {
            withUnsafeBytes(of: number.littleEndian) { wav.append(contentsOf: $0) }
        }
        append(UInt32(pcm.count + 36))
        wav.append(Data("WAVEfmt ".utf8))
        append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(48000)); append(UInt32(96000)); append(UInt16(2)); append(UInt16(16))
        wav.append(Data("data".utf8))
        append(UInt32(pcm.count))
        wav.append(pcm)
        return wav
    }
}
