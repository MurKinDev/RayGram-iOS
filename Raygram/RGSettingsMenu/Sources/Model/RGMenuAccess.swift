import Foundation
import UIKit
import Display
import SwiftSignalKit
import AccountContext
import RGCore

/// What the menu is about to open (`RGMenuAccessGates.gate`).
public struct RGMenuAccessRequest {
    public enum Target: Equatable {
        /// A category or a tab: a tap in the menu, a result of the RayGram search or of Telegram's
        /// settings search (which may jump straight into a tab deep inside a category).
        case screen(RGMenuScreenID)
        /// An `.action` row (export, import, a feature's own action).
        case action(rowId: String)
    }

    public let target: Target
    /// The screens from the category down to the target screen (for `.action` — down to the row's
    /// screen), without the root. A gate that locks a whole category checks whether it is on the path.
    public let path: [RGMenuScreenID]
    /// The screens of `path` access was already granted to and that are still open: a tab inside an
    /// unlocked category does not have to ask again.
    public let unlocked: Set<RGMenuScreenID>
    public let context: AccountContext
}

/// «Ask for the code before entering» — the point the security feature (Face ID / Touch ID / the
/// passcode through LocalAuthentication) registers its check in. The menu itself checks nothing:
/// with no gate everything opens at once, as before.
public enum RGMenuAccessGates {
    /// Policy; the first gate that returns `true` takes the request over: it asks for the code and
    /// calls `proceed` (any thread, at most once) after access was granted — never when it was
    /// refused or cancelled. Return `false` to let the request through untouched. Called on the main
    /// thread for every open of a category / tab and every `.action` row; answer from memory.
    public static let gate = RGHookPoint<(RGMenuAccessRequest, @escaping () -> Void) -> Bool>("menu.accessGate")
}

/// The screens from the first category down to `screen` (the root is not part of a path).
func rgMenuScreenPathIds(_ screen: RGMenuScreenID, depth: Int = 0) -> [RGMenuScreenID] {
    if depth > 8 {
        return []
    }
    switch screen {
    case .root:
        return []
    case .category:
        return [screen]
    case let .tab(tabId):
        guard let tab = RGMenuStorage.shared.tabs[tabId] else {
            return [screen]
        }
        return rgMenuScreenPathIds(tab.parent, depth: depth + 1) + [screen]
    }
}

/// Screens access was granted to, each anchored to the controller opened after the grant: the grant
/// lasts while that controller is alive (i.e. while the user stays inside). Main thread only.
private final class RGMenuAccessState {
    private final class Grant {
        let screen: RGMenuScreenID
        weak var anchor: ViewController?

        init(screen: RGMenuScreenID, anchor: ViewController) {
            self.screen = screen
            self.anchor = anchor
        }
    }

    static let shared = RGMenuAccessState()

    private var grants: [Grant] = []

    func unlocked(in path: [RGMenuScreenID]) -> Set<RGMenuScreenID> {
        self.grants.removeAll(where: { $0.anchor == nil })
        var result = Set<RGMenuScreenID>()
        for grant in self.grants where path.contains(grant.screen) {
            result.insert(grant.screen)
        }
        return result
    }

    func noteGranted(path: [RGMenuScreenID], anchor: ViewController) {
        for screen in path {
            self.grants.append(Grant(screen: screen, anchor: anchor))
        }
    }
}

/// Runs `perform` at once, or after the gate that took the request over granted access. `perform`
/// returns the controller it opened (the anchor of the grant) or nil for an action.
func rgMenuWithAccess(_ target: RGMenuAccessRequest.Target, path: [RGMenuScreenID], context: AccountContext, perform: @escaping () -> ViewController?) {
    assert(Thread.isMainThread)
    if RGMenuAccessGates.gate.isEmpty || path.isEmpty {
        let _ = perform()
        return
    }
    let request = RGMenuAccessRequest(target: target, path: path, unlocked: RGMenuAccessState.shared.unlocked(in: path), context: context)
    let didProceed = Atomic<Bool>(value: false)
    let proceed: () -> Void = {
        if didProceed.swap(true) {
            return
        }
        Queue.mainQueue().async {
            if let controller = perform() {
                RGMenuAccessState.shared.noteGranted(path: path, anchor: controller)
            }
        }
    }
    for handler in RGMenuAccessGates.gate.handlers {
        if handler(request, proceed) {
            return
        }
    }
    let _ = perform()
}
