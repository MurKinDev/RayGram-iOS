import Foundation
import UIKit
import UniformTypeIdentifiers
import AccountContext
import Display
import ItemListUI
import RGCore
import SwiftSignalKit

private enum RGPluginImportUIError: LocalizedError {
    case fileType
    case unreadable
    case tooLarge
    case notUTF8
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .fileType: return RGPluginStrings.invalidFile
        case .unreadable: return RGPluginStrings.loadError
        case .tooLarge: return RGPluginStrings.tooLarge
        case .notUTF8: return RGPluginStrings.notUTF8
        case let .httpStatus(status): return "HTTP \(status)"
        }
    }
}

private func rgPluginImportError(_ error: Error, context: AccountContext, from presenter: ViewController?) {
    let message = (error as? RGPluginMetadataError)?.description ?? error.localizedDescription
    rgPluginError(context: context, from: presenter, title: RGPluginStrings.importError, text: message)
}

private func rgPluginDecodeSource(_ data: Data) throws -> String {
    guard data.count <= RGPluginMetadataParser.maxPluginBytes else { throw RGPluginImportUIError.tooLarge }
    guard let code = String(data: data, encoding: .utf8), !code.utf8.contains(0) else { throw RGPluginImportUIError.notUTF8 }
    return code
}

private func rgPluginReadSource(_ url: URL) throws -> String {
    var readResult: Result<String, Error> = .failure(RGPluginImportUIError.unreadable)
    var coordinationError: NSError?
    NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
        readResult = Result {
            let info = try coordinatedURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard info.isRegularFile == true else { throw RGPluginImportUIError.unreadable }
            if let bytes = info.fileSize, bytes > RGPluginMetadataParser.maxPluginBytes { throw RGPluginImportUIError.tooLarge }
            let handle = try FileHandle(forReadingFrom: coordinatedURL)
            defer { try? handle.close() }
            return try rgPluginDecodeSource(handle.read(upToCount: RGPluginMetadataParser.maxPluginBytes + 1) ?? Data())
        }
    }
    if let coordinationError { throw coordinationError }
    return try readResult.get()
}

func rgPresentPluginFile(url: URL, fileName: String, context: AccountContext, presenter: ViewController?) {
    assert(Thread.isMainThread)
    guard url.isFileURL, RGPluginFileFormats.isSupportedFileName(fileName) else {
        rgPluginImportError(RGPluginImportUIError.fileType, context: context, from: presenter)
        return
    }
    let manager = RGPluginsManager.shared
    manager.activate(context: context)
    // Generic .js files must explicitly declare plugin metadata; never derive their IDs from a name.
    let fallbackFileName = RGPluginFileFormats.isAutoDetectedChatFileName(fileName) ? fileName : nil
    let scoped = url.startAccessingSecurityScopedResource()
    DispatchQueue.global(qos: .userInitiated).async { [weak presenter] in
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let result = Result {
            let code = try rgPluginReadSource(url)
            return try manager.prepare(code: code, fileName: fallbackFileName, sourceURL: nil)
        }
        DispatchQueue.main.async {
            rgPluginShowImportResult(result, context: context, from: presenter)
        }
    }
}

private final class RGPluginDocumentPicker: UIDocumentPickerViewController, UIDocumentPickerDelegate {
    var completion: ((URL) -> Void)?

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first { self.completion?(url) }
    }
}

func rgPluginPickFile(context: AccountContext, from presenter: ViewController?) {
    guard let presenter else { return }
    let pluginType = UTType(exportedAs: "org.raygram.plugin", conformingTo: .plainText)
    let picker = RGPluginDocumentPicker(forOpeningContentTypes: [pluginType, .javaScript, .plainText, .data], asCopy: true)
    picker.delegate = picker
    picker.allowsMultipleSelection = false
    picker.completion = { [weak presenter] url in
        rgPresentPluginFile(url: url, fileName: url.lastPathComponent, context: context, presenter: presenter)
    }
    rgPluginPresentNative(picker, from: presenter)
}

func rgPluginImportClipboard(context: AccountContext, from presenter: ViewController?) {
    guard let source = UIPasteboard.general.string, !source.isEmpty else {
        rgPluginError(context: context, from: presenter, title: RGPluginStrings.importError, text: RGPluginStrings.emptyClipboard)
        return
    }
    let manager = RGPluginsManager.shared
    DispatchQueue.global(qos: .userInitiated).async { [weak presenter] in
        let result = Result { try manager.prepare(code: source, fileName: nil, sourceURL: nil) }
        DispatchQueue.main.async {
            guard let presenter else { return }
            rgPluginShowImportResult(result, context: context, from: presenter)
        }
    }
}

func rgPluginURLOrigin(_ url: URL) -> String? {
    guard let scheme = url.scheme, let host = url.host else { return nil }
    var origin = URLComponents()
    origin.scheme = scheme
    origin.host = host
    origin.port = url.port
    return origin.string
}

func rgPluginURLController(context: AccountContext) -> ItemListController {
    let handle = RGPluginScreenHandle()
    let draft = ValuePromise("", ignoreRepeated: true)
    let downloading = ValuePromise(false, ignoreRepeated: true)
    let manager = RGPluginsManager.shared
    let model = combineLatest(queue: .mainQueue(), draft.get(), downloading.get(), RGLocalization.shared.languageCodeSignal)
    |> map { value, busy, _ -> RGPluginListModel in
        var model = RGPluginListModel(title: RGPluginStrings.url)
        model.add("url", 0, .input(value: value, placeholder: "https://", limit: 4096, multiline: false, url: true))
        model.inputs["url"] = { draft.set($0) }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        model.add("download", 0, .action(title: busy ? RGPluginStrings.downloading : RGPluginStrings.download, enabled: !busy && !trimmed.isEmpty)) {
            guard var components = URLComponents(string: trimmed), components.scheme?.lowercased() == "https",
                  let host = components.host, !host.isEmpty, components.user == nil, components.password == nil else {
                rgPluginError(context: context, from: handle.controller, title: RGPluginStrings.importError, text: RGPluginStrings.invalidURL)
                return
            }
            components.fragment = nil
            guard let url = components.url else {
                rgPluginError(context: context, from: handle.controller, title: RGPluginStrings.importError, text: RGPluginStrings.invalidURL)
                return
            }
            // Query parameters can contain access tokens; do not persist them with the plugin.
            components.query = nil
            let sourceURL = components.url
            let remoteName = url.lastPathComponent
            let fileName = RGPluginFileFormats.isAutoDetectedChatFileName(remoteName) ? remoteName : nil
            downloading.set(true)
            handle.controller?.view.endEditing(true)
            RGPluginHTTPTransportImpl().send(RGPluginHTTPRequest(url: url)) { response in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = response.flatMap { response in
                        Result {
                            guard (200..<300).contains(response.status) else { throw RGPluginImportUIError.httpStatus(response.status) }
                            let code = try rgPluginDecodeSource(response.body)
                            return try manager.prepare(code: code, fileName: fileName, sourceURL: sourceURL)
                        }
                    }
                    DispatchQueue.main.async {
                        downloading.set(false)
                        guard let presenter = handle.controller, presenter.viewIfLoaded?.window != nil else { return }
                        rgPluginShowImportResult(result, context: context, from: presenter)
                    }
                }
            }
        }
        return model
    }
    return rgPluginList(context: context, handle: handle, model: model)
}

private func rgPluginShowImportResult(_ result: Result<RGPluginImport, Error>, context: AccountContext, from presenter: ViewController?) {
    switch result {
    case let .success(preview):
        rgPluginNavigation(context: context, from: presenter)?.pushViewController(rgPluginPreviewController(context: context, preview: preview))
    case let .failure(error):
        rgPluginImportError(error, context: context, from: presenter)
    }
}

private func rgPluginPreviewController(context: AccountContext, preview: RGPluginImport) -> ItemListController {
    let handle = RGPluginScreenHandle()
    let installing = ValuePromise(false, ignoreRepeated: true)
    let install = {
        installing.set(true)
        RGPluginsManager.shared.install(preview) { result in
            DispatchQueue.main.async {
                installing.set(false)
                guard let presenter = handle.controller else { return }
                if case let .failure(error) = result {
                    rgPluginImportError(error, context: context, from: presenter)
                } else {
                    handle.close()
                }
            }
        }
    }
    let model = combineLatest(queue: .mainQueue(), installing.get(), RGLocalization.shared.languageCodeSignal)
    |> map { busy, _ -> RGPluginListModel in
        var model = RGPluginListModel(title: RGPluginStrings.preview)
        rgPluginMetadataRows(preview.metadata, in: &model)
        if let source = preview.sourceURL.flatMap(rgPluginURLOrigin) {
            model.add("metadata.origin", 0, .disclosure(title: RGPluginStrings.sourceOrigin, value: source))
        }
        rgPluginPermissionRows(preview.metadata, in: &model, section: 1)
        model.add("warning", 2, .text(RGPluginStrings.previewNote))
        model.add("source", 2, .disclosure(title: RGPluginStrings.source)) {
            handle.push(RGPluginSourceController(context: context, code: preview.code))
        }
        let title = busy ? RGPluginStrings.installing : (preview.replacesExisting ? RGPluginStrings.reviewReplacement : RGPluginStrings.install)
        model.add("install", 3, .action(title: title, enabled: !busy)) {
            if preview.replacesExisting {
                rgPluginConfirm(context: context, from: handle.controller, title: RGPluginStrings.replace, text: RGPluginStrings.replaceWarning, confirm: RGPluginStrings.replace, destructive: true, action: install)
            } else {
                install()
            }
        }
        return model
    }
    return rgPluginList(context: context, handle: handle, model: model)
}
