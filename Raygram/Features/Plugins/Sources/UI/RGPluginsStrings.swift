import RGCore

enum RGPluginStrings {
    static func text(_ en: String, _ ru: String, _ uk: String, _ ar: String) -> String {
        switch RGLocalization.shared.languageCode {
        case "ru": return ru
        case "uk": return uk
        case "ar": return ar
        default: return en
        }
    }

    static var plugins: String { text("Plugins", "Плагины", "Плагіни", "الإضافات") }
    static var menuSubtitle: String { text("Import and manage RayGram plugins", "Импорт и управление плагинами RayGram", "Імпорт і керування плагінами RayGram", "استيراد إضافات RayGram وإدارتها") }
    static var safeMode: String { text("Safe Mode", "Безопасный режим", "Безпечний режим", "الوضع الآمن") }
    static var safeModeActive: String { text("Plugins cannot run while Safe Mode is on. Turning it off resumes previously enabled plugins.", "В безопасном режиме плагины не работают. После его отключения ранее включённые плагины снова запустятся.", "У безпечному режимі плагіни не працюють. Після його вимкнення раніше ввімкнені плагіни знову запустяться.", "لا تعمل الإضافات في الوضع الآمن. إيقافه يستأنف الإضافات المفعّلة سابقًا.") }
    static var resumeTitle: String { text("Turn off Safe Mode?", "Отключить безопасный режим?", "Вимкнути безпечний режим?", "إيقاف الوضع الآمن؟") }
    static var resume: String { text("Turn Off", "Отключить", "Вимкнути", "إيقاف") }
    static var installed: String { text("Installed", "Установленные", "Встановлені", "المثبّتة") }
    static var empty: String { text("No plugins installed", "Нет установленных плагинов", "Немає встановлених плагінів", "لا توجد إضافات مثبّتة") }
    static var importSection: String { text("Import", "Импорт", "Імпорт", "استيراد") }
    static var pluginActions: String { text("Plugin actions", "Действия плагинов", "Дії плагінів", "إجراءات الإضافات") }
    static var files: String { text("Import from Files", "Импорт из Файлов", "Імпорт із Файлів", "استيراد من الملفات") }
    static var clipboard: String { text("Import from Clipboard", "Импорт из буфера обмена", "Імпорт із буфера обміну", "استيراد من الحافظة") }
    static var url: String { text("Import from URL", "Импорт по ссылке", "Імпорт за посиланням", "استيراد من رابط") }
    static var download: String { text("Download", "Загрузить", "Завантажити", "تنزيل") }
    static var downloading: String { text("Downloading…", "Загрузка…", "Завантаження…", "جارٍ التنزيل…") }
    static var reloadAll: String { text("Reload All", "Перезагрузить все", "Перезавантажити всі", "إعادة تحميل الكل") }
    static var reload: String { text("Reload", "Перезагрузить", "Перезавантажити", "إعادة تحميل") }
    static var loaded: String { text("Running", "Работает", "Працює", "قيد التشغيل") }
    static var disabled: String { text("Disabled", "Выключен", "Вимкнено", "معطّلة") }
    static var paused: String { text("Paused", "Приостановлен", "Призупинено", "متوقفة مؤقتًا") }
    static var enabled: String { text("Enabled", "Включён", "Увімкнено", "مفعّلة") }
    static var error: String { text("Plugin Error", "Ошибка плагина", "Помилка плагіна", "خطأ في الإضافة") }
    static var unavailable: String { text("This plugin is no longer available.", "Этот плагин больше недоступен.", "Цей плагін більше недоступний.", "هذه الإضافة لم تعد متاحة.") }
    static var changed: String { text("The plugin changed. Go back and review its permissions again.", "Плагин изменился. Вернитесь назад и снова проверьте его разрешения.", "Плагін змінився. Поверніться назад і знову перевірте його дозволи.", "تغيّرت الإضافة. ارجع وراجع أذوناتها مرة أخرى.") }
    static var unknownPermissions: String { text("Unrecognized permissions will not be granted.", "Неизвестные разрешения не предоставляются.", "Нерозпізнані дозволи не надаються.", "لن تُمنح الأذونات غير المعروفة.") }
    static var permissions: String { text("Declared Permissions", "Заявленные разрешения", "Заявлені дозволи", "الأذونات المعلنة") }
    static var none: String { text("None", "Нет", "Немає", "لا شيء") }
    static var enableTitle: String { text("Enable plugin?", "Включить плагин?", "Увімкнути плагін?", "تفعيل الإضافة؟") }
    static var language: String { text("Language", "Язык", "Мова", "اللغة") }
    static func androidImport(_ module: String, line: Int) -> String {
        return text(
            "Line \(line): \(module) requires Android. This plugin needs an iOS port.",
            "Строка \(line): для \(module) нужен Android. Плагин нужно адаптировать для iOS.",
            "Рядок \(line): для \(module) потрібен Android. Плагін потрібно адаптувати для iOS.",
            "السطر \(line): تتطلب الوحدة \(module) نظام Android. يجب تكييف الإضافة مع iOS."
        )
    }
    static var pythonNote: String { text("Python support is experimental. Plugins that use Android APIs need an iOS port.", "Поддержка Python экспериментальная. Плагины с API Android требуют адаптации для iOS.", "Підтримка Python експериментальна. Плагіни з API Android потребують адаптації для iOS.", "دعم Python تجريبي. تحتاج الإضافات التي تستخدم واجهات Android إلى تكييفها مع iOS.") }
    static var enableWarning: String { text("This runs third-party code and grants the permissions listed below. Enable only plugins you trust.", "Это запускает сторонний код и предоставляет указанные ниже разрешения. Включайте только те плагины, которым доверяете.", "Це запускає сторонній код і надає зазначені нижче дозволи. Вмикайте лише плагіни, яким довіряєте.", "يؤدي هذا إلى تشغيل شيفرة من طرف ثالث ومنح الأذونات أدناه. لا تفعّل إلا الإضافات التي تثق بها.") }
    static var enable: String { text("Enable & Grant", "Включить и разрешить", "Увімкнути й дозволити", "تفعيل ومنح الأذونات") }
    static var settings: String { text("Plugin Settings", "Настройки плагина", "Налаштування плагіна", "إعدادات الإضافة") }
    static var settingsUnavailable: String { text("Settings are available only while the plugin is running.", "Настройки доступны только во время работы плагина.", "Налаштування доступні лише під час роботи плагіна.", "الإعدادات متاحة فقط أثناء تشغيل الإضافة.") }
    static var noSettings: String { text("No settings to display.", "Нет настроек для отображения.", "Немає налаштувань для відображення.", "لا توجد إعدادات لعرضها.") }
    static var logs: String { text("Console Logs", "Журнал", "Журнал", "سجل وحدة التحكم") }
    static var noLogs: String { text("No console entries yet.", "Записей пока нет.", "Записів поки немає.", "لا توجد سجلات بعد.") }
    static var clearLogs: String { text("Clear Logs", "Очистить журнал", "Очистити журнал", "مسح السجلات") }
    static var copyLogs: String { text("Copy Logs", "Скопировать журнал", "Скопіювати журнал", "نسخ السجلات") }
    static var source: String { text("View Source Code", "Просмотреть исходный код", "Переглянути вихідний код", "عرض الشيفرة المصدرية") }
    static var sourceTitle: String { text("Source Code", "Исходный код", "Вихідний код", "الشيفرة المصدرية") }
    static var version: String { text("Version", "Версия", "Версія", "الإصدار") }
    static var author: String { text("Author", "Автор", "Автор", "المؤلف") }
    static var minimumVersion: String { text("Minimum RayGram Version", "Минимальная версия RayGram", "Мінімальна версія RayGram", "الحد الأدنى لإصدار RayGram") }
    static var sourceOrigin: String { text("Download Origin", "Источник загрузки", "Джерело завантаження", "مصدر التنزيل") }
    static var export: String { text("Share Plugin File", "Поделиться файлом плагина", "Поділитися файлом плагіна", "مشاركة ملف الإضافة") }
    static var reset: String { text("Reset Settings", "Сбросить настройки", "Скинути налаштування", "إعادة ضبط الإعدادات") }
    static var resetWarning: String { text("Restore this plugin’s default settings?", "Восстановить настройки этого плагина по умолчанию?", "Відновити типові налаштування цього плагіна?", "هل تريد استعادة الإعدادات الافتراضية لهذه الإضافة؟") }
    static var remove: String { text("Delete Plugin", "Удалить плагин", "Видалити плагін", "حذف الإضافة") }
    static var removeWarning: String { text("The plugin and its local data will be removed.", "Плагин и его локальные данные будут удалены.", "Плагін і його локальні дані буде видалено.", "سيتم حذف الإضافة وبياناتها المحلية.") }
    static var install: String { text("Install", "Установить", "Встановити", "تثبيت") }
    static var installing: String { text("Installing…", "Установка…", "Встановлення…", "جارٍ التثبيت…") }
    static var preview: String { text("Plugin Preview", "Предпросмотр плагина", "Перегляд плагіна", "معاينة الإضافة") }
    static var previewNote: String { text("This preview does not run the code. The plugin will be installed disabled. Review its source and enable only plugins you trust.", "Предпросмотр не запускает код. Плагин будет установлен выключенным. Просмотрите исходный код и включайте только те плагины, которым доверяете.", "Перегляд не запускає код. Плагін буде встановлено вимкненим. Перегляньте вихідний код і вмикайте лише плагіни, яким довіряєте.", "لا تشغّل المعاينة الشيفرة. ستُثبَّت الإضافة دون تفعيلها. راجع شيفرتها ولا تفعّل إلا ما تثق به.") }
    static var reviewReplacement: String { text("Review Replacement", "Проверить замену", "Перевірити заміну", "مراجعة الاستبدال") }
    static var replace: String { text("Replace Plugin", "Заменить плагин", "Замінити плагін", "استبدال الإضافة") }
    static var replaceWarning: String { text("A plugin with this ID is already installed. The new code will replace it, and the plugin will remain disabled until you approve it again.", "Плагин с этим ID уже установлен. Новый код заменит его, и плагин останется выключенным до повторного подтверждения.", "Плагін із цим ID уже встановлено. Новий код замінить його, і плагін залишиться вимкненим до повторного підтвердження.", "هناك إضافة مثبّتة بهذا المعرّف. ستحل الشيفرة الجديدة محلها وستبقى معطّلة حتى توافق عليها مجددًا.") }
    static var importError: String { text("Could Not Import Plugin", "Не удалось импортировать плагин", "Не вдалося імпортувати плагін", "تعذّر استيراد الإضافة") }
    static var emptyClipboard: String { text("Copy the plugin source before importing from the clipboard.", "Скопируйте код плагина перед импортом из буфера обмена.", "Скопіюйте код плагіна перед імпортом із буфера обміну.", "انسخ شيفرة الإضافة قبل الاستيراد من الحافظة.") }
    static var invalidURL: String { text("Enter a direct HTTPS link to the plugin source.", "Введите прямую HTTPS-ссылку на исходный код плагина.", "Введіть пряме HTTPS-посилання на вихідний код плагіна.", "أدخل رابط HTTPS مباشرًا إلى شيفرة الإضافة.") }
    static var invalidFile: String { text("Choose a .rgplug, .rgplugin, .rg.js, .js, .plugin or .py file.", "Выберите файл .rgplug, .rgplugin, .rg.js, .js, .plugin или .py.", "Виберіть файл .rgplug, .rgplugin, .rg.js, .js, .plugin або .py.", "اختر ملفًا بامتداد ‎.rgplug أو ‎.rgplugin أو ‎.rg.js أو ‎.js أو ‎.plugin أو ‎.py.") }
    static var notUTF8: String { text("The plugin must be plain UTF-8 text.", "Плагин должен быть текстом в кодировке UTF-8.", "Плагін має бути текстом у кодуванні UTF-8.", "يجب أن تكون الإضافة نصًا عاديًا بترميز UTF-8.") }
    static var tooLarge: String { text("The plugin file is too large (maximum 2 MB).", "Файл плагина слишком велик (не более 2 МБ).", "Файл плагіна завеликий (не більше 2 МБ).", "ملف الإضافة كبير جدًا (الحد الأقصى 2 ميغابايت).") }
    static var loadError: String { text("Could not read the plugin file.", "Не удалось прочитать файл плагина.", "Не вдалося прочитати файл плагіна.", "تعذّرت قراءة ملف الإضافة.") }

    static func permission(_ name: String) -> String {
        let title: String
        switch name {
        case "network": title = text("Make network requests", "Отправлять сетевые запросы", "Надсилати мережеві запити", "إجراء طلبات الشبكة")
        case "messages": title = text("Read message and account data", "Читать данные сообщений и аккаунта", "Читати дані повідомлень і облікового запису", "قراءة بيانات الرسائل والحساب")
        case "send": title = text("Modify outgoing text and send messages", "Менять исходящий текст и отправлять сообщения", "Змінювати вихідний текст і надсилати повідомлення", "تعديل النص الصادر وإرسال الرسائل")
        case "edit": title = text("Edit messages", "Редактировать сообщения", "Редагувати повідомлення", "تعديل الرسائل")
        case "delete": title = text("Delete messages", "Удалять сообщения", "Видаляти повідомлення", "حذف الرسائل")
        case "manage": title = text("Pin, archive, mute and mark chats read", "Закреплять, архивировать, отключать уведомления и читать чаты", "Закріплювати, архівувати, вимикати сповіщення й читати чати", "تثبيت المحادثات وأرشفتها وكتمها وتحديدها كمقروءة")
        case "ui": title = text("Show dialogs, pickers, notifications, copy text, and open links", "Показывать диалоги, выбор, уведомления, копировать текст и открывать ссылки", "Показувати діалоги, вибір, сповіщення, копіювати текст і відкривати посилання", "عرض الحوارات والمنتقيات والإشعارات ونسخ النص وفتح الروابط")
        case "menus": title = text("Add menu actions", "Добавлять пункты меню", "Додавати пункти меню", "إضافة إجراءات إلى القوائم")
        case "decorations": title = text("Change how messages are displayed", "Менять вид сообщений", "Змінювати вигляд повідомлень", "تغيير طريقة عرض الرسائل")
        case "composer": title = text("Replace text in the message composer", "Заменять текст в поле ввода сообщения", "Замінювати текст у полі введення повідомлення", "استبدال النص في محرر الرسائل")
        case "secrets": title = text("Store credentials in the device Keychain", "Хранить секреты в связке ключей устройства", "Зберігати секрети в ключниці пристрою", "حفظ بيانات الاعتماد في سلسلة مفاتيح الجهاز")
        case "files": title = text("Read and write files in the plugin's private sandbox", "Читать и записывать файлы в личной папке плагина", "Читати й записувати файли в особистій папці плагіна", "قراءة الملفات وكتابتها في المجلد الخاص بالإضافة")
        default: return name
        }
        return "\(title) (\(name))"
    }

    // MARK: Native forms

    static var formTitle: String { text("Plugin Form", "Форма плагина", "Форма плагіна", "نموذج الإضافة") }
    static var formSubmit: String { text("Continue", "Продолжить", "Продовжити", "متابعة") }
    static var formCancel: String { text("Cancel", "Отмена", "Скасувати", "إلغاء") }
    static var formInvalid: String { text("Fill in all required fields and stay within the length limit.", "Заполните обязательные поля и не превышайте ограничение длины.", "Заповніть обов’язкові поля й не перевищуйте обмеження довжини.", "املأ الحقول المطلوبة والتزم بحد الطول.") }
    static func formFromPlugin(_ name: String) -> String {
        switch RGLocalization.shared.languageCode {
        case "ru": return "Форма открыта плагином «\(name)»."
        case "uk": return "Форму відкрив плагін «\(name)»."
        case "ar": return "فُتح النموذج بواسطة الإضافة «\(name)»."
        default: return "Opened by plugin “\(name)”."
        }
    }
}
