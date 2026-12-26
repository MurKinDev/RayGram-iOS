import Foundation
import UIKit
import UniformTypeIdentifiers
import AccountContext
import Display
import ItemListUI
import RGCore
import RGHooks
import SwiftSignalKit
import TelegramPresentationData
import UndoUI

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

private func rgPluginImportMessage(_ error: Error) -> String {
    if let metadataError = error as? RGPluginMetadataError {
        if case let .androidImport(module, line) = metadataError {
            return RGPluginStrings.androidImport(module, line: line)
        }
        return metadataError.description
    }
    return error.localizedDescription
}

private func rgPluginImportError(_ error: Error, context: AccountContext, from presenter: ViewController?) {
    rgPluginError(context: context, from: presenter, title: RGPluginStrings.importError, text: rgPluginImportMessage(error))
}

func rgPluginPresentSourcePreview(context: AccountContext, from presenter: ViewController?, source: String, fileName: String?) {
    assert(Thread.isMainThread)
    let manager = RGPluginsManager.shared
    manager.activate(context: context)
    do {
        let preview = try manager.prepare(code: source, fileName: fileName, sourceURL: nil)
        rgPluginNavigation(context: context, from: presenter)?.pushViewController(rgPluginPreviewController(context: context, preview: preview))
    } catch {
        rgPluginImportError(error, context: context, from: presenter)
    }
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
    let scoped = url.startAccessingSecurityScopedResource()
    DispatchQueue.global(qos: .userInitiated).async { [weak presenter] in
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let outcome: (result: Result<RGPluginImport, Error>, source: String?) = {
            do {
                let code = try rgPluginReadSource(url)
                do {
                    return (.success(try manager.prepare(code: code, fileName: fileName, sourceURL: nil)), code)
                } catch {
                    return (.failure(error), code)
                }
            } catch {
                return (.failure(error), nil)
            }
        }()
        DispatchQueue.main.async {
            rgPluginShowImportResult(outcome.result, source: outcome.source, fileName: fileName, context: context, from: presenter)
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
    manager.activate(context: context)
    DispatchQueue.global(qos: .userInitiated).async { [weak presenter] in
        let outcome: (result: Result<RGPluginImport, Error>, source: String?) = {
            do {
                let preview = try manager.prepare(code: source, fileName: nil, sourceURL: nil)
                return (.success(preview), source)
            } catch {
                return (.failure(error), source)
            }
        }()
        DispatchQueue.main.async {
            guard let presenter else { return }
            rgPluginShowImportResult(outcome.result, source: outcome.source, fileName: nil, context: context, from: presenter)
        }
    }
}

// MARK: - Ray rewrite integration

func rgPluginRequestRayRewrite(context: AccountContext, from presenter: ViewController?, source: String, fileName: String?, pluginID: String?, reason: String? = nil, errorHint: String? = nil) {
    assert(Thread.isMainThread)
    guard source.count <= RGRayPluginRewriteHooks.maxSourceCharacters else {
        rgPluginError(context: context, from: presenter, title: RGPluginStrings.error, text: RGRayPluginRewriteText.tooLong)
        return
    }
    let text = [reason, errorHint, RGRayPluginRewriteText.transfer].compactMap { $0 }.joined(separator: "\n\n")
    rgPluginConfirm(context: context, from: presenter, title: RGRayPluginRewriteText.rewrite, text: text, confirm: RGRayPluginRewriteText.rewrite) {
        let request = RGRayPluginRewriteRequest(context: context, presenter: presenter, source: source, fileName: fileName, pluginID: pluginID, errorHint: errorHint)
        guard RGRayPluginRewriteHooks.requestRewrite(request) else {
            rgPluginError(context: context, from: presenter, title: RGPluginStrings.error, text: RGRayPluginRewriteText.unavailable)
            return
        }
        rgPluginShowRayStartedToast(context: context)
    }
}

func rgPluginShowRayStartedToast(context: AccountContext) {
    guard let window = context.sharedContext.mainWindow else { return }
    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
    window.present(UndoOverlayController(
        presentationData: presentationData,
        content: .info(title: nil, text: RGRayPluginRewriteText.started, timeout: 3.0, customUndoText: nil),
        elevatedLayout: false,
        action: { _ in false }
    ), on: .root)
}

/// Installs a Ray rewrite answer as a disabled plugin and returns its identity for the notification.
/// New code never runs until the normal enable confirmation.
func rgPluginInstallRewrittenFromRay(context: AccountContext, source: String, expectedID: String) -> RGRayPluginRewriteResult? {
    assert(Thread.isMainThread)
    let manager = RGPluginsManager.shared
    manager.activate(context: context)
    guard let preview = try? manager.prepare(code: source, fileName: nil, sourceURL: nil),
          preview.metadata.isPython, preview.metadata.id == expectedID, !preview.replacesExisting else {
        return nil
    }
    var result: RGRayPluginRewriteResult?
    manager.install(preview) { outcome in
        if case .success = outcome {
            result = RGRayPluginRewriteResult(id: preview.metadata.id, name: preview.metadata.name)
        }
    }
    return result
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
            let fileName = RGPluginFileFormats.isSupportedFileName(remoteName) ? remoteName : nil
            downloading.set(true)
            handle.controller?.view.endEditing(true)
            RGPluginHTTPTransportImpl().send(RGPluginHTTPRequest(url: url)) { response in
                DispatchQueue.global(qos: .userInitiated).async {
                    let outcome: (result: Result<RGPluginImport, Error>, source: String?) = {
                        switch response {
                        case let .failure(error):
                            return (.failure(error), nil)
                        case let .success(response):
                            guard (200..<300).contains(response.status) else {
                                return (.failure(RGPluginImportUIError.httpStatus(response.status)), nil)
                            }
                            do {
                                let code = try rgPluginDecodeSource(response.body)
                                do {
                                    return (.success(try manager.prepare(code: code, fileName: fileName, sourceURL: sourceURL)), code)
                                } catch {
                                    return (.failure(error), code)
                                }
                            } catch {
                                return (.failure(error), nil)
                            }
                        }
                    }()
                    DispatchQueue.main.async {
                        downloading.set(false)
                        guard let presenter = handle.controller, presenter.viewIfLoaded?.window != nil else { return }
                        rgPluginShowImportResult(outcome.result, source: outcome.source, fileName: fileName, context: context, from: presenter)
                    }
                }
            }
        }
        return model
    }
    return rgPluginList(context: context, handle: handle, model: model)
}

private func rgPluginShowImportResult(_ result: Result<RGPluginImport, Error>, source: String? = nil, fileName: String? = nil, context: AccountContext, from presenter: ViewController?) {
    switch result {
    case let .success(preview):
        rgPluginNavigation(context: context, from: presenter)?.pushViewController(rgPluginPreviewController(context: context, preview: preview))
    case let .failure(error):
        if let source, let metadataError = error as? RGPluginMetadataError, case .androidImport = metadataError {
            rgPluginRequestRayRewrite(context: context, from: presenter, source: source, fileName: fileName, pluginID: nil, reason: rgPluginImportMessage(error))
        } else {
            rgPluginImportError(error, context: context, from: presenter)
        }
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
        model.add("rewrite", 2, .action(title: RGRayPluginRewriteText.rewrite)) {
            rgPluginRequestRayRewrite(context: context, from: handle.controller, source: preview.code, fileName: nil, pluginID: preview.metadata.id)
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
