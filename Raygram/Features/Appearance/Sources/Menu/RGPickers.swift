import Foundation
import UIKit
import ObjectiveC
import PhotosUI
import UniformTypeIdentifiers
import Display
import RGCore
import RGSettingsMenu
import RGAppearanceSettings

/// The system color picker for one color setting. The value is written once, when the picker
/// closes — not on every move of the finger (the old picker posted a settings notification per
/// frame, each rebuilding every chat cell) — and only if a color was picked in it: the picker
/// starts on the current or the theme's color, and closing it untouched must leave «Automatic» as it
/// is.
enum RGColorPicker {
    private static var key: UInt8 = 0

    static func present(context: RGMenuContext, setting: RGSetting<String>, fallback: UIColor) {
        let picker = UIColorPickerViewController()
        picker.supportsAlpha = false
        if let rgb = rgAppearanceParseColor(setting.value) {
            picker.selectedColor = UIColor(rgb: rgb)
        } else {
            picker.selectedColor = fallback
        }
        let delegate = RGColorPickerDelegate(setting: setting)
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &RGColorPicker.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        context.presentNative(picker)
    }
}

private final class RGColorPickerDelegate: NSObject, UIColorPickerViewControllerDelegate {
    private let setting: RGSetting<String>
    private var didPick = false

    init(setting: RGSetting<String>) {
        self.setting = setting
        super.init()
    }

    func colorPickerViewController(_ viewController: UIColorPickerViewController, didSelect color: UIColor, continuously: Bool) {
        self.didPick = true
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        if !self.didPick {
            return
        }
        var red: CGFloat = 0.0
        var green: CGFloat = 0.0
        var blue: CGFloat = 0.0
        var alpha: CGFloat = 0.0
        guard viewController.selectedColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return
        }
        let r = UInt32(max(0.0, min(1.0, red)) * 255.0)
        let g = UInt32(max(0.0, min(1.0, green)) * 255.0)
        let b = UInt32(max(0.0, min(1.0, blue)) * 255.0)
        self.setting.set(rgAppearanceColorString((r << 16) | (g << 8) | b))
    }
}

/// File and photo pickers for animated backgrounds. The delegates live as long as their picker
/// (associated object); the work after a pick runs off the main thread.
enum RGPickers {
    private static var key: UInt8 = 0

    static func pickBackground(context: RGMenuContext, kind: RGAnimatedBackgroundKind) {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: RGAppStrings.Appearance.Background.fromPhotos, style: .default, handler: { _ in
            RGPickers.pickBackgroundFromPhotos(context: context, kind: kind)
        }))
        sheet.addAction(UIAlertAction(title: RGAppStrings.Appearance.Background.fromFiles, style: .default, handler: { _ in
            RGPickers.pickBackgroundFromFiles(context: context, kind: kind)
        }))
        sheet.addAction(UIAlertAction(title: context.presentationData.strings.Common_Cancel, style: .cancel, handler: nil))
        context.presentNative(sheet)
    }

    private static func startImport(_ url: URL, context: RGMenuContext, kind: RGAnimatedBackgroundKind, cleanup: (() -> Void)?) {
        context.presentToast(RGAppStrings.Appearance.Background.preparing)
        RGAnimatedBackgrounds.importFile(at: url, kind: kind, completion: { success in
            cleanup?()
            context.presentToast(success ? RGAppStrings.Appearance.Background.ready : RGAppStrings.Appearance.Background.failed)
        })
    }

    private static func pickBackgroundFromFiles(context: RGMenuContext, kind: RGAnimatedBackgroundKind) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.gif, .movie, .mpeg4Movie, .quickTimeMovie], asCopy: true)
        picker.allowsMultipleSelection = false
        let delegate = RGDocumentPickerDelegate(pick: { url in
            RGPickers.startImport(url, context: context, kind: kind, cleanup: {
                try? FileManager.default.removeItem(at: url)
            })
        })
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &RGPickers.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        context.presentNative(picker)
    }

    /// «Добавить шрифт…»: a font file from Files (owner 2026-10-27). The picked copy is temporary;
    /// RGCustomFonts copies it into the app's container.
    static func pickFont(context: RGMenuContext) {
        var types: [UTType] = [.font]
        for fileExtension in ["ttf", "otf", "ttc"] {
            if let type = UTType(filenameExtension: fileExtension), !types.contains(type) {
                types.append(type)
            }
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        let delegate = RGDocumentPickerDelegate(pick: { url in
            RGCustomFonts.importFont(at: url, completion: { result in
                try? FileManager.default.removeItem(at: url)
                switch result {
                case let .added(font):
                    context.presentToast(RGAppStrings.Appearance.Font.added(name: font.familyName))
                case .notAFont:
                    context.presentToast(RGAppStrings.Appearance.Font.notAFont)
                case .tooMany:
                    context.presentToast(RGAppStrings.Appearance.Font.tooMany)
                }
            })
        })
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &RGPickers.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        context.presentNative(picker)
    }

    private static func pickBackgroundFromPhotos(context: RGMenuContext, kind: RGAnimatedBackgroundKind) {
        var configuration = PHPickerConfiguration()
        configuration.selectionLimit = 1
        configuration.filter = .any(of: [.videos, .images])
        let picker = PHPickerViewController(configuration: configuration)
        let delegate = RGPhotoPickerDelegate(pick: { url in
            RGPickers.startImport(url, context: context, kind: kind, cleanup: {
                try? FileManager.default.removeItem(at: url)
            })
        }, failed: {
            context.presentToast(RGAppStrings.Appearance.Background.failed)
        })
        picker.delegate = delegate
        objc_setAssociatedObject(picker, &RGPickers.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        context.presentNative(picker)
    }
}

private final class RGDocumentPickerDelegate: NSObject, UIDocumentPickerDelegate {
    private let pick: (URL) -> Void

    init(pick: @escaping (URL) -> Void) {
        self.pick = pick
        super.init()
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first {
            self.pick(url)
        }
    }
}

/// Photos hands out GIFs as images: the GIF representation is asked for first, then a movie. The
/// provided file is temporary, so it is copied before the callback returns.
private final class RGPhotoPickerDelegate: NSObject, PHPickerViewControllerDelegate {
    private let pick: (URL) -> Void
    private let failed: () -> Void

    init(pick: @escaping (URL) -> Void, failed: @escaping () -> Void) {
        self.pick = pick
        self.failed = failed
        super.init()
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else {
            return
        }
        let typeIdentifier: String
        let fileExtension: String
        if provider.hasItemConformingToTypeIdentifier(UTType.gif.identifier) {
            typeIdentifier = UTType.gif.identifier
            fileExtension = "gif"
        } else if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
            typeIdentifier = UTType.movie.identifier
            fileExtension = "mov"
        } else {
            self.failed()
            return
        }
        let pick = self.pick
        let failed = self.failed
        provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _ in
            guard let url else {
                DispatchQueue.main.async {
                    failed()
                }
                return
            }
            let copyURL = FileManager.default.temporaryDirectory.appendingPathComponent("rg-background-\(UInt32.random(in: 0 ... UInt32.max)).\(fileExtension)")
            do {
                try FileManager.default.copyItem(at: url, to: copyURL)
            } catch {
                DispatchQueue.main.async {
                    failed()
                }
                return
            }
            DispatchQueue.main.async {
                pick(copyURL)
            }
        }
    }
}
