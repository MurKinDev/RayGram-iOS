import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import AlertUI
import PresentationDataUtils
import RGCore
import RGFeaturesShared

// Screens of «VPN по подписке»: servers and subscriptions (status, choice, ping), a new
// subscription, a subscription's settings.

enum RGVlessText {
    static func status(_ status: RGVlessStatus) -> String {
        switch status {
        case .off:
            return RGAppStrings.Vless.Status.off
        case .notBundled:
            return RGAppStrings.Vless.Status.notBundled
        case .noServer:
            return RGAppStrings.Vless.Status.noServer
        case .starting:
            return RGAppStrings.Vless.Status.starting
        case let .running(serverName):
            return RGAppStrings.Vless.Status.running(server: serverName)
        case let .unreachable(serverName):
            return RGAppStrings.Vless.Status.unreachable(server: serverName)
        case let .failed(failure):
            switch failure {
            case .loadFailed:
                return RGAppStrings.Vless.Status.loadFailed
            case .configInvalid:
                return RGAppStrings.Vless.Status.configInvalid
            case .startFailed:
                return RGAppStrings.Vless.Status.startFailed
            }
        }
    }

    static func error(_ error: RGVlessFetchError) -> String {
        return RGVlessText.error(code: RGVlessController.errorCode(error))
    }

    static func error(code: String) -> String {
        if code.hasPrefix("http:") {
            return RGAppStrings.Vless.Error.http(code: String(code.dropFirst("http:".count)))
        }
        switch code {
        case "invalidURL":
            return RGAppStrings.Vless.Error.invalidURL
        case "tooLarge":
            return RGAppStrings.Vless.Error.tooLarge
        case "empty":
            return RGAppStrings.Vless.Error.empty
        default:
            return RGAppStrings.Vless.Error.network
        }
    }

    static func bytes(_ value: Int64) -> String {
        return ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    static func date(_ timestamp: Double) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: RGLocalization.shared.languageCode)
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: timestamp))
    }

    static func interval(_ interval: RGVlessUpdateInterval) -> String {
        switch interval {
        case .provider:
            return RGAppStrings.Vless.Subscription.Interval.provider
        case .hours6:
            return RGAppStrings.Vless.Subscription.Interval.hours6
        case .hours12:
            return RGAppStrings.Vless.Subscription.Interval.hours12
        case .hours24:
            return RGAppStrings.Vless.Subscription.Interval.hours24
        case .manual:
            return RGAppStrings.Vless.Subscription.Interval.manual
        }
    }

    /// Usage, expiry, last refresh or its error — one info block under a subscription's header.
    static func subscriptionInfo(_ subscription: RGVlessSubscription) -> String {
        var lines: [String] = [RGAppStrings.Vless.Subscription.servers(count: subscription.servers.count)]
        if let usage = subscription.usage {
            let used = usage.upload + usage.download
            if usage.total > 0 {
                lines.append(RGAppStrings.Vless.Servers.usage(used: RGVlessText.bytes(used), total: RGVlessText.bytes(usage.total)))
            } else {
                lines.append(RGAppStrings.Vless.Servers.usageUnlimited(used: RGVlessText.bytes(used)))
            }
            if usage.expire > 0 {
                lines.append(RGAppStrings.Vless.Servers.expires(date: RGVlessText.date(Double(usage.expire))))
            }
        }
        if subscription.url == nil {
            lines.append(RGAppStrings.Vless.Servers.manual)
        } else if let error = subscription.lastError {
            lines.append(RGAppStrings.Vless.Error.lastRefresh(reason: RGVlessText.error(code: error)))
        } else if subscription.updatedAt > 0 {
            lines.append(RGAppStrings.Vless.Servers.updated(date: RGVlessText.date(subscription.updatedAt)))
        }
        return lines.joined(separator: "\n")
    }
}

func rgVlessMakeServersController(context: AccountContext) -> ViewController {
    RGVlessController.shared.attach(context: context)
    weak var weakController: ViewController?
    let push: (ViewController) -> Void = { controller in
        (weakController?.navigationController as? NavigationController)?.pushViewController(controller)
    }

    let model = combineLatest(queue: .mainQueue(),
        RGVlessStore.shared.subscriptionsSignal,
        RGVlessController.shared.status,
        RGVlessController.shared.pingResults,
        RGVlessController.shared.traffic(),
        RGSettingsStore.shared.revision,
        RGLocalization.shared.languageCodeSignal
    )
    |> map { subscriptions, status, pings, traffic, _, _ -> RGVlessScreenModel in
        var model = RGVlessScreenModel(title: RGAppStrings.Vless.Servers.title)
        let selectedId = RGVlessSettings.selectedServer.value

        var statusRows: [RGVlessRow] = [RGVlessRow(id: "status.header", kind: .header(RGAppStrings.Vless.Status.title))]
        // The same switch as in the menu: this screen is also reached from Telegram's proxy screen.
        let enabled = RGVlessSettings.enabled.value
        let canSwitch = enabled || (RGXrayCore.isBundled && !selectedId.isEmpty)
        statusRows.append(RGVlessRow(id: "status.enabled", kind: .toggle(title: RGAppStrings.Vless.Menu.enable, value: enabled, enabled: canSwitch)))
        model.toggle["status.enabled"] = { value in
            RGVlessSettings.enabled.set(value)
        }
        var statusText = RGVlessText.status(status)
        if let traffic {
            statusText += "\n" + RGAppStrings.Vless.Status.traffic(up: RGVlessText.bytes(traffic.uplink), down: RGVlessText.bytes(traffic.downlink))
        }
        if !selectedId.isEmpty && RGVlessStore.shared.server(id: selectedId) == nil, case let .running(serverName) = status {
            statusText += "\n" + RGAppStrings.Vless.Servers.removed(server: serverName)
        }
        statusRows.append(RGVlessRow(id: "status.text", kind: .info(statusText)))
        model.sections.append(statusRows)

        var actions: [RGVlessRow] = [RGVlessRow(id: "action.add", kind: .action(title: RGAppStrings.Vless.Servers.add, destructive: false, enabled: true))]
        model.tap["action.add"] = {
            push(rgVlessMakeAddController(context: context))
        }
        if !subscriptions.isEmpty {
            actions.append(RGVlessRow(id: "action.ping", kind: .action(title: RGAppStrings.Vless.Servers.ping, destructive: false, enabled: true)))
            model.tap["action.ping"] = {
                RGVlessController.shared.pingAll()
            }
            if subscriptions.contains(where: { $0.url != nil }) {
                actions.append(RGVlessRow(id: "action.refresh", kind: .action(title: RGAppStrings.Vless.Servers.refreshAll, destructive: false, enabled: true)))
                model.tap["action.refresh"] = {
                    for subscription in RGVlessStore.shared.subscriptions where subscription.url != nil {
                        let _ = RGVlessController.shared.refresh(subscriptionId: subscription.id).start()
                    }
                }
            }
        } else {
            actions.append(RGVlessRow(id: "action.empty", kind: .footer(RGAppStrings.Vless.Servers.empty)))
        }
        model.sections.append(actions)

        for subscription in subscriptions {
            var rows: [RGVlessRow] = [RGVlessRow(id: "sub.\(subscription.id).header", kind: .header(subscription.name.isEmpty ? RGAppStrings.Vless.Subscription.title : subscription.name))]
            for server in subscription.servers {
                let rowId = "server.\(subscription.id).\(server.id)"
                var label = ""
                if let ping = pings[server.id] {
                    label = ping >= 0 ? RGAppStrings.Vless.Servers.pingMs(ms: String(ping)) : RGAppStrings.Vless.Servers.pingFailed
                }
                rows.append(RGVlessRow(id: rowId, kind: .check(title: server.name, label: label, checked: server.id == selectedId)))
                let serverId = server.id
                model.tap[rowId] = {
                    RGVlessSettings.selectedServer.set(serverId)
                }
            }
            let settingsId = "sub.\(subscription.id).settings"
            rows.append(RGVlessRow(id: settingsId, kind: .disclosure(title: RGAppStrings.Vless.Servers.settings, label: "")))
            let subscriptionId = subscription.id
            model.tap[settingsId] = {
                push(rgVlessMakeSubscriptionController(context: context, subscriptionId: subscriptionId))
            }
            rows.append(RGVlessRow(id: "sub.\(subscription.id).info", kind: .footer(RGVlessText.subscriptionInfo(subscription))))
            model.sections.append(rows)
        }
        return model
    }
    let controller = rgVlessMakeListController(context: context, model: model)
    weakController = controller
    return controller
}

func rgVlessMakeAddController(context: AccountContext) -> ViewController {
    weak var weakController: ViewController?
    struct State: Equatable {
        var link = ""
        var name = ""
        var loading = false
        var error: String?
    }
    let state = ValuePromise(State(), ignoreRepeated: true)
    let stateValue = Atomic(value: State())
    let update: ((inout State) -> Void) -> Void = { f in
        state.set(stateValue.modify { current in
            var current = current
            f(&current)
            return current
        })
    }
    let addDisposable = MetaDisposable()

    let model = combineLatest(queue: .mainQueue(), state.get(), RGLocalization.shared.languageCodeSignal)
    |> map { state, _ -> RGVlessScreenModel in
        var model = RGVlessScreenModel(title: RGAppStrings.Vless.Add.title)
        model.sections.append([
            RGVlessRow(id: "link.header", kind: .header(RGAppStrings.Vless.Add.linkHeader)),
            RGVlessRow(id: "link", kind: .multilineInput(text: state.link, placeholder: RGAppStrings.Vless.Add.linkPlaceholder)),
            RGVlessRow(id: "link.footer", kind: .footer(RGAppStrings.Vless.Add.linkFooter))
        ])
        model.sections.append([
            RGVlessRow(id: "name.header", kind: .header(RGAppStrings.Vless.Add.nameHeader)),
            RGVlessRow(id: "name", kind: .input(text: state.name, placeholder: RGAppStrings.Vless.Add.namePlaceholder))
        ])
        var actionRows: [RGVlessRow] = [RGVlessRow(id: "add", kind: .action(title: state.loading ? RGAppStrings.Vless.Add.adding : RGAppStrings.Vless.Add.add, destructive: false, enabled: !state.loading && !state.link.isEmpty))]
        if let error = state.error {
            actionRows.append(RGVlessRow(id: "error", kind: .footer(RGAppStrings.Vless.Add.failed(reason: error))))
        }
        model.sections.append(actionRows)
        model.text["link"] = { value in
            update { $0.link = value }
        }
        model.text["name"] = { value in
            update { $0.name = value }
        }
        model.tap["add"] = {
            let current = stateValue.with { $0 }
            if current.loading || current.link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return
            }
            update {
                $0.loading = true
                $0.error = nil
            }
            addDisposable.set((RGVlessController.shared.addSubscription(input: current.link, name: current.name)
            |> deliverOnMainQueue).start(next: { subscription in
                if RGVlessSettings.selectedServer.value.isEmpty, let first = subscription.servers.first {
                    RGVlessSettings.selectedServer.set(first.id)
                }
                weakController?.dismiss()
            }, error: { error in
                update {
                    $0.loading = false
                    $0.error = RGVlessText.error(error)
                }
            }))
        }
        return model
    }
    let controller = rgVlessMakeListController(context: context, model: model)
    controller.navigationPresentation = .modal
    weakController = controller
    return controller
}

func rgVlessMakeSubscriptionController(context: AccountContext, subscriptionId: String) -> ViewController {
    weak var weakController: ViewController?
    // Text edits stay in the screen until «Готово»: no write per keystroke.
    let draftName = Atomic<String?>(value: nil)
    let draftURL = Atomic<String?>(value: nil)
    let refreshDisposable = MetaDisposable()

    let model = combineLatest(queue: .mainQueue(), RGVlessStore.shared.subscriptionsSignal, RGLocalization.shared.languageCodeSignal)
    |> map { subscriptions, _ -> RGVlessScreenModel in
        var model = RGVlessScreenModel(title: RGAppStrings.Vless.Subscription.title)
        guard let subscription = subscriptions.first(where: { $0.id == subscriptionId }) else {
            return model
        }
        model.sections.append([
            RGVlessRow(id: "name.header", kind: .header(RGAppStrings.Vless.Subscription.nameHeader)),
            RGVlessRow(id: "name", kind: .input(text: draftName.with { $0 } ?? subscription.name, placeholder: RGAppStrings.Vless.Add.namePlaceholder))
        ])
        model.text["name"] = { value in
            let _ = draftName.swap(value)
        }
        if let url = subscription.url {
            model.sections.append([
                RGVlessRow(id: "url.header", kind: .header(RGAppStrings.Vless.Subscription.urlHeader)),
                RGVlessRow(id: "url", kind: .multilineInput(text: draftURL.with { $0 } ?? url, placeholder: RGAppStrings.Vless.Add.linkPlaceholder))
            ])
            model.text["url"] = { value in
                let _ = draftURL.swap(value)
            }
            var intervalRows: [RGVlessRow] = [RGVlessRow(id: "interval.header", kind: .header(RGAppStrings.Vless.Subscription.intervalHeader))]
            for interval in RGVlessUpdateInterval.allCases {
                let rowId = "interval.\(interval.rawValue)"
                intervalRows.append(RGVlessRow(id: rowId, kind: .check(title: RGVlessText.interval(interval), label: "", checked: subscription.updateInterval == interval)))
                model.tap[rowId] = {
                    RGVlessController.shared.updateSubscription(id: subscriptionId, { $0.updateInterval = interval })
                }
            }
            intervalRows.append(RGVlessRow(id: "interval.footer", kind: .footer(RGAppStrings.Vless.Subscription.intervalFooter)))
            model.sections.append(intervalRows)
            model.sections.append([RGVlessRow(id: "refresh", kind: .action(title: RGAppStrings.Vless.Subscription.refresh, destructive: false, enabled: true))])
            model.tap["refresh"] = {
                refreshDisposable.set(RGVlessController.shared.refresh(subscriptionId: subscriptionId).start())
            }
        }
        model.sections.append([
            RGVlessRow(id: "delete", kind: .action(title: RGAppStrings.Vless.Subscription.delete, destructive: true, enabled: true)),
            RGVlessRow(id: "info", kind: .footer(RGVlessText.subscriptionInfo(subscription)))
        ])
        let name = subscription.name
        model.tap["delete"] = {
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let alert = textAlertController(context: context, title: nil, text: RGAppStrings.Vless.Subscription.deleteConfirm(name: name), actions: [
                TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                TextAlertAction(type: .destructiveAction, title: RGAppStrings.Vless.Subscription.delete, action: {
                    RGVlessController.shared.removeSubscription(id: subscriptionId)
                    let _ = weakController?.navigationController?.popViewController(animated: true)
                })
            ])
            weakController?.present(alert, in: .window(.root))
        }
        model.rightButton = (RGAppStrings.Vless.Subscription.save, {
            let name = draftName.swap(nil)
            let url = draftURL.swap(nil)
            var urlChanged = false
            RGVlessController.shared.updateSubscription(id: subscriptionId, { subscription in
                if let name {
                    subscription.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let url, subscription.url != nil {
                    let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty && trimmed != subscription.url {
                        subscription.url = trimmed
                        subscription.lastError = nil
                        urlChanged = true
                    }
                }
            })
            if urlChanged {
                refreshDisposable.set(RGVlessController.shared.refresh(subscriptionId: subscriptionId).start())
            }
            let _ = weakController?.navigationController?.popViewController(animated: true)
        })
        return model
    }
    let controller = rgVlessMakeListController(context: context, model: model)
    weakController = controller
    return controller
}
