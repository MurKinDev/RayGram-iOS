import Foundation
import UserNotifications
import AccountContext
import Postbox
import RGCore
import RGHooks
import RayContracts

/// Runs a plugin porting turn on the normal Ray conversation machinery without opening the panel.
/// The conversation is promoted to the primary global dialog, so opening Ray at will shows the
/// progress or the finished answer. Completion saves the plugin disabled and posts a local
/// notification whose URL route opens that plugin's settings card. Failures are shown immediately
/// as a localized alert when the app is active, or as a localized notification otherwise, so the
/// user never has to open Ray chat or read technical English diagnostics to know what happened.
@MainActor
final class RGRayPluginRewriteRunner {
    static let shared = RGRayPluginRewriteRunner()

    private init() {}

    @discardableResult
    func start(_ request: RGRayPluginRewriteRequest) -> Bool {
        assert(Thread.isMainThread)
        let accountID = request.context.account.id.rg
        guard RGRaySettings.isEnabled.value(for: accountID) else { return false }
        guard !RGRayRuntime.shared.isBusy(accountID: accountID) else { return false }
        guard request.source.count <= RGRayPluginRewriteHooks.maxSourceCharacters,
              let url = Bundle.main.url(forResource: "RGPythonAPI", withExtension: "md"),
              let reference = try? String(contentsOf: url, encoding: .utf8), !reference.isEmpty,
              let validate = RGRayPluginRewriteHooks.validate.handlers.first else { return false }
        RGRayRuntime.shared.activate(context: request.context)
        let conversation = RGRayChatSessionManager.shared.fresh(scope: .global, accountID: accountID)
        let languageCode = RGLocalization.shared.languageCode
        let prompt = RGRayPluginRewritePrompt(reference: reference, languageCode: languageCode)
        let context = request.context
        guard conversation.send(text: prompt.initial(source: request.source, errorHint: request.errorHint), scope: .global, context: context,
                                allowArchive: false, mediaApproval: nil, pluginInstructions: prompt.instructions) else { return false }
        let sourcePluginID = request.pluginID
        Task { @MainActor in
            await self.finish(conversation: conversation, context: context, prompt: prompt, validate: validate,
                              languageCode: languageCode, sourcePluginID: sourcePluginID)
        }
        return true
    }

    private func finish(conversation: RGRayChatConversation, context: AccountContext, prompt: RGRayPluginRewritePrompt,
                        validate: @escaping @Sendable (String, String?) -> String?, languageCode: String, sourcePluginID: String?) async {
        for attempt in 0...RGRayPluginRewritePrompt.maxRepairs {
            guard await conversation.waitForPluginTurn() else { return }
            guard conversation.pluginTurnIsCurrent else {
                if let failure = self.failureText(conversation.state.failure) {
                    self.reportFailure(context: context, message: failure, pluginID: sourcePluginID)
                }
                return
            }
            let answer = conversation.state.displayText
            let trimmedAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedAnswer.lowercased().hasPrefix("unsupported:") {
                let reason = RGRayPluginDiagnosticFormatter.unsupportedReason(from: answer)
                let message = RGRayPluginDiagnosticFormatter.localizedUnsupported(reason, languageCode: languageCode)
                conversation.showPluginDiagnostic(message)
                self.reportFailure(context: context, message: message, pluginID: sourcePluginID)
                return
            }
            let diagnostic: String
            if let source = RGRayPluginAnswer.extractPluginSource(from: answer) {
                let issue = await Task.detached(priority: .utility) {
                    validate(source, prompt.id)
                }.value
                guard conversation.pluginTurnIsCurrent, conversation.state.displayText == answer else { return }
                if let issue {
                    diagnostic = issue
                } else {
                    let request = RGRayPluginCompleteRequest(context: context, source: source, expectedID: prompt.id)
                    if let result = RGRayPluginRewriteHooks.completeRewrite(request) {
                        self.notify(context: context, result: result)
                    } else {
                        let message = RGRayPluginRewriteText.installFailedBody
                        conversation.showPluginDiagnostic(message)
                        self.reportFailure(context: context, message: message, pluginID: sourcePluginID)
                    }
                    return
                }
            } else {
                diagnostic = RGRayPluginAnswer.formatError
            }
            guard attempt < RGRayPluginRewritePrompt.maxRepairs,
                  conversation.send(text: prompt.repair(diagnostic: diagnostic), scope: .global, context: context,
                                    allowArchive: false, mediaApproval: nil, pluginInstructions: prompt.instructions) else {
                let message = RGRayPluginDiagnosticFormatter.localizedDiagnostic(diagnostic, languageCode: languageCode)
                conversation.showPluginDiagnostic(message)
                self.reportFailure(context: context, message: message, pluginID: sourcePluginID)
                return
            }
        }
    }

    private func failureText(_ failure: RayFailure?) -> String? {
        guard let failure else { return nil }
        switch failure.reason {
        case .configuration:
            switch failure.message {
            case RGRayChatConversation.FailureCode.skill:
                return RGAppStrings.Ray.Skills.unavailable
            case "mediaUnavailable":
                return RGAppStrings.Ray.Media.unavailable
            case "speechUnavailable":
                return RGAppStrings.Ray.Media.speechError
            case "analysisUnavailable":
                return RGAppStrings.Ray.Media.analysisHint
            case RGRayChatConversation.FailureCode.disabled:
                return RGAppStrings.Ray.Chat.disabled
            case RGRayChatConversation.FailureCode.noProfile:
                return RGAppStrings.Ray.Chat.noProfile
            case RGRayChatConversation.FailureCode.noKey:
                return RGAppStrings.Ray.Chat.noKey
            case RGRayChatConversation.FailureCode.invalidURL:
                return RGAppStrings.Ray.Settings.invalidUrl
            case "proxy":
                return RGAppStrings.Ray.Error.proxy
            default:
                return RGAppStrings.Ray.Error.configuration
            }
        case .provider:
            return RGAppStrings.Ray.Error.generic
        case .invalidResponse:
            return RGAppStrings.Ray.Error.invalidResponse
        case .unauthorized:
            return RGAppStrings.Ray.Error.unauthorized
        case .rateLimited:
            return RGAppStrings.Ray.Error.rateLimited
        case .modelUnavailable:
            return RGAppStrings.Ray.Error.modelUnavailable
        case .timeout:
            return RGAppStrings.Ray.Error.timeout
        case .contextOverflow:
            return RGAppStrings.Ray.Chat.contextOverflow
        case .budgetExhausted:
            return RGAppStrings.Ray.Chat.budget
        case .loopGuard:
            return RGAppStrings.Ray.Chat.loopGuard
        case .interrupted:
            return RGAppStrings.Ray.Chat.interrupted
        case .cancelled:
            return nil
        case .storage:
            return RGAppStrings.Ray.Error.storage
        }
    }

    private func reportFailure(context: AccountContext, message: String, pluginID: String?) {
        let title = RGRayPluginRewriteText.failedTitle
        let request = RGRayPluginRewriteFailureRequest(context: context, title: title, message: message, pluginID: pluginID)
        if RGRayPluginRewriteHooks.reportFailure(request) {
            return
        }
        let url = pluginID.flatMap { self.pluginURL(id: $0) } ?? URL(string: "raygram://plugins")
        self.scheduleNotification(
            context: context,
            title: title,
            body: RGRayPluginRewriteText.failureBody(detail: message),
            url: url,
            pluginID: pluginID
        )
    }

    private func pluginURL(id: String) -> URL? {
        var components = URLComponents()
        components.scheme = "raygram"
        components.host = "plugins"
        components.path = "/" + id
        return components.url
    }

    private func scheduleNotification(context: AccountContext, title: String, body: String, url: URL?, pluginID: String? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        var userInfo: [AnyHashable: Any] = [
            "accountId": context.account.id.int64,
            "ray.plugin.rewrite": true
        ]
        if let url {
            userInfo["url"] = url.absoluteString
        }
        if let pluginID {
            userInfo["ray.plugin.id"] = pluginID
        }
        content.userInfo = userInfo
        let identifier = "ray.plugin.rewrite.\(UUID().uuidString)"
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    private func notify(context: AccountContext, result: RGRayPluginRewriteResult) {
        self.scheduleNotification(
            context: context,
            title: RGRayPluginRewriteText.doneTitle,
            body: RGRayPluginRewriteText.doneBody(result.name),
            url: self.pluginURL(id: result.id) ?? URL(string: "raygram://plugins"),
            pluginID: result.id
        )
    }
}
