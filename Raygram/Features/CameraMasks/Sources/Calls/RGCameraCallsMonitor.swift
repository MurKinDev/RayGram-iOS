import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import RGCore
import RGFeaturesShared

/// What the camera features of calls need to know about the calls in progress, without a call
/// screen: the account of the call (its anonymous mode decides the mask, also for a call answered
/// from the lock screen) and whether a call is sending its own video (the virtual camera stops
/// decoding once the user turned the camera off). Watches the calls only while masks in calls, the
/// virtual camera or an anonymous mode is on. Main thread.
final class RGCameraCallsMonitor {
    static let shared = RGCameraCallsMonitor()

    private var isStarted = false
    private let callsDisposable = MetaDisposable()
    private var neededDisposable: Disposable?

    private init() {
    }

    /// Idempotent; from `RGLifecycleHooks.rootControllersDidLoad`.
    func start(sharedContext: SharedAccountContext) {
        assert(Thread.isMainThread)
        if self.isStarted {
            return
        }
        guard let callManager = sharedContext.callManager else {
            return
        }
        self.isStarted = true
        let needed: Signal<Bool, NoError> = RGSettingsStore.shared.revision
        |> map { _ -> Bool in
            return RGCameraCallsMonitor.isNeeded
        }
        |> distinctUntilChanged
        self.neededDisposable = (needed |> deliverOnMainQueue).start(next: { [weak self] isNeeded in
            guard let self else {
                return
            }
            if isNeeded {
                self.watch(callManager: callManager)
            } else {
                self.callsDisposable.set(nil)
                // No call is watched: unknown, so nothing idles by mistake.
                RGVirtualCameraFeeder.setLocalVideoSending(nil)
            }
        })
    }

    private static var isNeeded: Bool {
        if RGVirtualCameraSettings.enabled.value || RGMaskSettings.inCalls.value {
            return true
        }
        return RGSettingsStore.shared.registeredAccounts.contains(where: { RGAnonymousMode.isActive.value(for: $0) })
    }

    private func watch(callManager: PresentationCallManager) {
        let oneToOne: Signal<(RGAccountID?, Bool), NoError> = callManager.currentCallSignal
        |> mapToSignal { call -> Signal<(RGAccountID?, Bool), NoError> in
            guard let call else {
                return .single((nil, false))
            }
            let account = call.context.account.id.rg
            return call.state
            |> map { state -> (RGAccountID?, Bool) in
                return (account, RGCameraCallsMonitor.isSendingVideo(state))
            }
        }
        let group: Signal<(RGAccountID?, Bool), NoError> = callManager.currentGroupCallSignal
        |> mapToSignal { call -> Signal<(RGAccountID?, Bool), NoError> in
            guard let call else {
                return .single((nil, false))
            }
            switch call {
            case let .group(groupCall):
                let account = groupCall.accountContext.account.id.rg
                return groupCall.state
                |> map { state -> (RGAccountID?, Bool) in
                    return (account, state.isMyVideoActive)
                }
            case let .conferenceSource(source):
                let account = source.context.account.id.rg
                return source.state
                |> map { state -> (RGAccountID?, Bool) in
                    return (account, RGCameraCallsMonitor.isSendingVideo(state))
                }
            }
        }
        self.callsDisposable.set((combineLatest(oneToOne, group)
        |> deliverOnMainQueue).start(next: { oneToOne, group in
            if let account = group.0 ?? oneToOne.0 {
                RGCallMasks.shared.currentAccount = account
            }
            RGVirtualCameraFeeder.setLocalVideoSending(oneToOne.1 || group.1)
        }))
    }

    private static func isSendingVideo(_ state: PresentationCallState) -> Bool {
        switch state.state {
        case .terminating, .terminated:
            return false
        default:
            break
        }
        switch state.videoState {
        case .active, .paused:
            return true
        case .inactive, .notAvailable:
            return false
        }
    }
}
