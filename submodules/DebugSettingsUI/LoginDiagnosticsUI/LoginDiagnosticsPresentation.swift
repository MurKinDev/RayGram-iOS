import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import RGCore

/// One presenter per screen. Called from UI actions on the main queue.
public final class LoginDiagnosticsPresentation {
    private var isPresenting = false

    public init() {
    }

    public static var title: String {
        return RGAppStrings.Core.LoginDiagnostics.share
    }

    public func present(from source: ViewController, presentationData: PresentationData) {
        guard !self.isPresenting, Self.nativePresenter(for: source) != nil else {
            return
        }
        self.isPresenting = true
        // Auth forms normally keep their field focused. End editing before either modal appears.
        source.view.endEditing(true)

        var confirmed = false
        let alert = standardTextAlertController(
            theme: AlertControllerTheme(presentationData: presentationData),
            title: Self.title,
            text: RGAppStrings.Core.LoginDiagnostics.disclosure,
            actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultAction, title: RGAppStrings.Core.LoginDiagnostics.confirm, action: { confirmed = true }),
            ],
            allowInputInset: false
        )
        alert.dismissed = { [weak self, weak source] _ in
            // Display's dismissed callback runs before the alert is removed from its presentation context.
            Queue.mainQueue().justDispatch {
                guard let self else {
                    return
                }
                guard confirmed, let source, Self.nativePresenter(for: source) != nil else {
                    self.isPresenting = false
                    return
                }
                self.export(from: source, presentationData: presentationData)
            }
        }
        source.present(alert, in: .window(.root), blockInteraction: true)
    }

    private func export(from source: ViewController, presentationData: PresentationData) {
        Queue.concurrentDefaultQueue().async { [weak self, weak source] in
            let result = Result { try LoginDiagnostics.shared.exportReport() }
            Queue.mainQueue().async {
                guard let self, let source, let presenter = Self.nativePresenter(for: source) else {
                    self?.isPresenting = false
                    if case let .success(url?) = result {
                        Self.removeExport(at: url)
                    }
                    return
                }

                switch result {
                case let .success(url?):
                    source.view.endEditing(true)
                    let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    if let popover = activity.popoverPresentationController {
                        popover.sourceView = presenter.view
                        popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1.0, height: 1.0)
                        popover.permittedArrowDirections = []
                    }
                    activity.completionWithItemsHandler = { [weak self, weak source] _, _, _, error in
                        Self.removeExport(at: url)
                        Queue.mainQueue().async {
                            self?.isPresenting = false
                            if error != nil, let source, source.viewIfLoaded?.window != nil {
                                Self.presentMessage(RGAppStrings.Core.LoginDiagnostics.shareFailed, from: source, presentationData: presentationData)
                            }
                        }
                    }
                    presenter.present(activity, animated: true)
                case .success(nil):
                    self.isPresenting = false
                    Self.presentMessage(RGAppStrings.Core.LoginDiagnostics.noEvents, from: source, presentationData: presentationData)
                case .failure:
                    self.isPresenting = false
                    Self.presentMessage(RGAppStrings.Core.LoginDiagnostics.exportFailed, from: source, presentationData: presentationData)
                }
            }
        }
    }

    private static func nativePresenter(for source: ViewController) -> UIViewController? {
        // Display mounts its controllers into the window separately from UIKit's modal stack.
        // Use the initiating screen's own window, not an application-global or keyboard window.
        guard let window = source.viewIfLoaded?.window,
              let presenter = window.rootViewController,
              presenter.viewIfLoaded?.window === window,
              presenter.presentedViewController == nil else {
            return nil
        }
        if let navigation = source.navigationController, navigation.topViewController !== source {
            return nil
        }
        return presenter
    }

    private static func presentMessage(_ text: String, from source: ViewController, presentationData: PresentationData) {
        let alert = standardTextAlertController(
            theme: AlertControllerTheme(presentationData: presentationData),
            title: Self.title,
            text: text,
            actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})],
            allowInputInset: false
        )
        source.present(alert, in: .window(.root), blockInteraction: true)
    }

    private static func removeExport(at url: URL) {
        Queue.concurrentDefaultQueue().async {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }
}
