import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PresentationDataUtils
import AlertUI
import LocalizedPeerData
import RGCore
import RGHooks
import RGFeaturesShared

/// «Следы»: what gives you away besides ray mode itself.
///
/// - «Скрыть свой номер в Настройках» — the number is decided at every display (Settings header and
///   row, own profile), so the switch applies at once, without a restart, and has one place.
/// - «Подтверждать звонки» — a question before an outgoing call (point `RGCallHooks.outgoingCall`,
///   request R1).
/// - «Предупреждать перед историей» — before stories open, and only when the view would really be
///   sent (ray mode does not keep it); the stories wait and nothing is marked as seen until the
///   answer (point `RGStoryHooks.openGate`, request R2).
enum RGRayTraces {
    static func register() {
        // Ahead of a replaced (fake) number: hiding wins.
        RGPeerInfoHooks.displayedPhoneNumber.register({ request in
            if request.isAccountPeer && RGRaySettings.hidePhoneInSettings.value {
                return .hidden
            }
            return nil
        }, order: -100)

        RGCallHooks.outgoingCall.register({ request, proceed in
            if !RGRaySettings.confirmCalls.value {
                return false
            }
            RGRayTraces.confirmCall(request, proceed: proceed)
            return true
        }, order: 100)

        RGStoryHooks.openGate.register({ request, completion in
            if !RGRaySettings.warnBeforeStories.value {
                return false
            }
            if let peerId = request.peerId, RGRayPolicy.hides(.storyViews, peerId: peerId, account: request.context.account.id.rg) {
                // Ray mode keeps the view: nothing to warn about.
                return false
            }
            RGRayTraces.warnBeforeStories(request, completion: completion)
            return true
        }, order: 100)
    }

    private static func confirmCall(_ request: RGOutgoingCallRequest, proceed: @escaping () -> Void) {
        let context = request.context
        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: request.peerId))
        |> deliverOnMainQueue).start(next: { peer in
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let name = peer?.compactDisplayTitle ?? ""
            let text = request.isVideo ? RGAppStrings.RayMode.Call.confirmVideo(name: name) : RGAppStrings.RayMode.Call.confirmAudio(name: name)
            context.sharedContext.mainWindow?.present(textAlertController(context: context, title: nil, text: text, actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .defaultAction, title: RGAppStrings.RayMode.Call.call, action: {
                    proceed()
                })
            ]), on: .root)
        })
    }

    private static func warnBeforeStories(_ request: RGStoryOpenRequest, completion: @escaping (Bool) -> Void) {
        let context = request.context
        let alert = textAlertController(context: context, title: RGAppStrings.RayMode.Stories.warnTitle, text: RGAppStrings.RayMode.Stories.warnText, actions: [
            TextAlertAction(type: .genericAction, title: RGAppStrings.RayMode.Stories.close, action: {
                completion(false)
            }),
            TextAlertAction(type: .defaultAction, title: RGAppStrings.RayMode.Stories.watch, action: {
                completion(true)
            })
        ], dismissOnOutsideTap: false)
        if let controller = request.controller {
            controller.present(alert, in: .window(.root))
        } else {
            context.sharedContext.mainWindow?.present(alert, on: .root)
        }
    }
}
