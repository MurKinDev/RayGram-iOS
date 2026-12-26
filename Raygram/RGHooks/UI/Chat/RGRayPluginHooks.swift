import Foundation
import UIKit
import AccountContext
import Display
import RGCore

/// A request from the plugin screens to Ray. Ray receives the source as untrusted data and starts
/// a background rewrite turn. The user can keep using chats; completion is delivered by a local
/// notification whose tap opens the installed plugin's settings card.
public struct RGRayPluginRewriteRequest {
    public let context: AccountContext
    public let presenter: ViewController?
    public let source: String
    public let fileName: String?
    public let pluginID: String?
    public let errorHint: String?

    public init(context: AccountContext, presenter: ViewController?, source: String, fileName: String? = nil, pluginID: String? = nil, errorHint: String? = nil) {
        self.context = context
        self.presenter = presenter
        self.source = source
        self.fileName = fileName
        self.pluginID = pluginID
        self.errorHint = errorHint
    }
}

/// A plugin proposed in a Ray answer. The handler validates metadata and opens the normal import
/// preview when the user explicitly asked to open the Ray panel.
public struct RGRayPluginInstallRequest {
    public let context: AccountContext
    public let presenter: ViewController?
    public let source: String
    public let fileName: String?

    public init(context: AccountContext, presenter: ViewController?, source: String, fileName: String? = nil) {
        self.context = context
        self.presenter = presenter
        self.source = source
        self.fileName = fileName
    }
}

/// Completion of a background rewrite. Handlers save the rewritten source as a disabled plugin and
/// return its identity so Ray can route the notification to that plugin's settings card.
public struct RGRayPluginCompleteRequest {
    public let context: AccountContext
    public let source: String
    public let expectedID: String

    public init(context: AccountContext, source: String, expectedID: String) {
        self.context = context
        self.source = source
        self.expectedID = expectedID
    }
}

public struct RGRayPluginRewriteResult: Equatable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Shown directly in the plugin UI while the app is active, so a failed rewrite/UNSUPPORTED
/// verdict does not require opening Ray chat.
public struct RGRayPluginRewriteFailureRequest {
    public let context: AccountContext
    public let title: String
    public let message: String
    public let pluginID: String?

    public init(context: AccountContext, title: String, message: String, pluginID: String? = nil) {
        self.context = context
        self.title = title
        self.message = message
        self.pluginID = pluginID
    }
}

public enum RGRayPluginRewriteHooks {
    public static let maxSourceCharacters = 60_000
    /// Pure, off-main validation. Only nil means the candidate passed.
    public static let validate = RGHookPoint<@Sendable (String, String?) -> String?>("ray.plugins.validate")
    /// Implemented by RGRayAgent: starts a background porting turn. `false` if Ray is unavailable or busy.
    public static let rewrite = RGHookPoint<(RGRayPluginRewriteRequest) -> Bool>("ray.plugins.rewrite")
    /// Implemented by RGPlugins: opens the regular import preview for a plugin in a Ray answer.
    public static let install = RGHookPoint<(RGRayPluginInstallRequest) -> Bool>("ray.plugins.install")
    /// Implemented by RGPlugins: installs a background rewrite result as a disabled plugin.
    public static let complete = RGHookPoint<(RGRayPluginCompleteRequest) -> RGRayPluginRewriteResult?>("ray.plugins.complete")
    /// Implemented by RGPlugins: shows a localized failure/UNSUPPORTED alert when the app is active.
    /// Returns false when the alert could not be shown (background/inactive), so Runner falls back to a notification.
    public static let failure = RGHookPoint<(RGRayPluginRewriteFailureRequest) -> Bool>("ray.plugins.failure")

    @discardableResult
    public static func requestRewrite(_ request: RGRayPluginRewriteRequest) -> Bool {
        assert(Thread.isMainThread)
        for handler in self.rewrite.handlers {
            if handler(request) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public static func installPlugin(_ request: RGRayPluginInstallRequest) -> Bool {
        assert(Thread.isMainThread)
        for handler in self.install.handlers {
            if handler(request) {
                return true
            }
        }
        return false
    }

    @discardableResult
    public static func completeRewrite(_ request: RGRayPluginCompleteRequest) -> RGRayPluginRewriteResult? {
        assert(Thread.isMainThread)
        for handler in self.complete.handlers {
            if let result = handler(request) {
                return result
            }
        }
        return nil
    }

    @discardableResult
    public static func reportFailure(_ request: RGRayPluginRewriteFailureRequest) -> Bool {
        assert(Thread.isMainThread)
        for handler in self.failure.handlers {
            if handler(request) {
                return true
            }
        }
        return false
    }
}

public enum RGRayPluginRewriteText {
    private static func text(_ en: String, _ ru: String, _ uk: String, _ ar: String) -> String {
        switch RGLocalization.shared.languageCode {
        case "ru": return ru
        case "uk": return uk
        case "ar": return ar
        default: return en
        }
    }

    public static var rewrite: String {
        text("Rewrite with Ray", "Переписать через Ray", "Переписати через Ray", "إعادة الكتابة عبر Ray")
    }

    public static var install: String {
        text("Install plugin", "Установить плагин", "Встановити плагін", "تثبيت الإضافة")
    }

    public static var transfer: String {
        text(
            "Ray sends the source to your selected model provider and may request up to two corrections. Check for secrets first. A successful port is saved as a separate, disabled plugin.",
            "Ray отправит исходный код выбранному провайдеру модели и при необходимости запросит до двух исправлений. Проверьте, нет ли в коде секретов. Результат сохранится как отдельный выключенный плагин.",
            "Ray надішле код вибраному провайдеру моделі й за потреби запросить до двох виправлень. Перевірте, чи немає в коді секретів. Результат збережеться як окремий вимкнений плагін.",
            "سيرسل Ray الشيفرة إلى مزود النموذج المحدد وقد يطلب تصحيحين. تأكد من خلوها من الأسرار. ستُحفظ النتيجة كإضافة منفصلة معطّلة."
        )
    }

    public static var tooLong: String {
        text("Ray can rewrite up to 60,000 characters. Shorten the source first.",
             "Ray может переписать до 60 000 символов. Сначала сократите исходный код.",
             "Ray може переписати до 60 000 символів. Спочатку скоротіть код.",
             "يمكن لـ Ray إعادة كتابة 60 ألف حرف كحد أقصى. اختصر الشيفرة أولاً.")
    }

    public static var started: String {
        text(
            "Rewriting in the background. You can keep using chats; a notification will arrive when done.",
            "Переписывание запущено в фоне. Можно продолжать общаться в чатах — по завершении придёт уведомление.",
            "Переписування запущено у фоні. Можна продовжувати спілкуватися в чатах — після завершення надійде сповіщення.",
            "تجري إعادة الكتابة في الخلفية. يمكنك متابعة الدردشات، وسيصلك إشعار عند الانتهاء."
        )
    }

    public static var doneTitle: String {
        text("Plugin rewritten", "Плагин переписан", "Плагін переписано", "تمت إعادة كتابة الإضافة")
    }

    public static func doneBody(_ name: String) -> String {
        switch RGLocalization.shared.languageCode {
        case "ru": return "«\(name)» готов к проверке в настройках плагинов."
        case "uk": return "«\(name)» готовий до перевірки в налаштуваннях плагінів."
        case "ar": return "«\(name)» جاهز للمراجعة في إعدادات الإضافات."
        default: return "“\(name)” is ready to review in plugin settings."
        }
    }

    public static var failedTitle: String {
        text("Plugin rewrite failed", "Не удалось переписать плагин", "Не вдалося переписати плагін", "فشلت إعادة كتابة الإضافة")
    }

    public static var failedBody: String {
        text(
            "The source plugin was not changed. Try again.",
            "Исходный плагин не изменён. Попробуйте ещё раз.",
            "Початковий плагін не змінено. Спробуйте ще раз.",
            "لم تتغير الإضافة الأصلية. حاول مرة أخرى."
        )
    }

    /// Background notification body; includes the localized reason when available.
    public static func failureBody(detail: String?) -> String {
        guard let detail else { return failedBody }
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return failedBody }
        let compact = trimmed.replacingOccurrences(of: "\n", with: " • ")
        if compact.count <= 300 {
            return compact
        }
        return String(compact.prefix(299)) + "…"
    }

    public static var installFailedBody: String {
        text(
            "Ray returned code, but it could not be saved. Check metadata and ID, then try again.",
            "Ray вернул код, но его не удалось сохранить. Проверьте метаданные и ID и попробуйте снова.",
            "Ray повернув код, але його не вдалося зберегти. Перевірте метадані та ID і спробуйте знову.",
            "أعاد Ray شيفرة لكن تعذّر حفظها. تحقق من البيانات الوصفية والمعرّف وحاول مرة أخرى."
        )
    }

    public static var unavailable: String {
        text(
            "Ray is unavailable or busy. Enable Ray, add a provider, and wait for the current Ray turn to finish.",
            "Ray недоступен или занят. Включите Ray, добавьте провайдера и дождитесь завершения текущего запроса Ray.",
            "Ray недоступний або зайнятий. Увімкніть Ray, додайте провайдера та дочекайтеся завершення поточного запиту Ray.",
            "Ray غير متاح أو مشغول. فعّل Ray وأضف مزوّدًا وانتظر انتهاء طلب Ray الحالي."
        )
    }
}
