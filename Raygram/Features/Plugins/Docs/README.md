# RayGram plugins

RayGram runs `.rgplug` files as JavaScript or Python in JavaScriptCore. Use **RayGram → More → Plugins** to import a file, paste source, or download a plugin over HTTPS. You can also open a `.rgplug` from a chat or Files. RayGram shows the name, source information and requested permissions before installing. The plugin does not run until you explicitly enable it. Installing new code for an existing ID disables that plugin until you review it again.

## Python (experimental)

Try [quick-hello.rgplug](Examples/quick-hello.rgplug). After installing, review and enable it, then send `.hello` in an ordinary chat. The plugin replaces the shortcut with the greeting from its native settings. This hook can read and modify outgoing drafts. Only grant `composer` to code you trust.

Save UTF-8 Python in a `.rgplug` file (or import a single-file `.plugin` or `.py`). RayGram stores the language in the plugin manifest, so `.rgplug` stays the extension for both languages. Put `# @language python` in the first 120 lines; a `from raygram import …` or `from base_plugin import …` line there also selects Python. Declare an explicit ID; `# @id`, `# @name`, `# @version` and simple top-level string assignments work. The original source is stored and exported as `.rgplug`.

```python
# @language python
# @permissions composer
from raygram import BasePlugin, rg

__id__ = "org.example.greeting"
__name__ = "Greeting"

class Greeting(BasePlugin):
    def on_will_send_text(self, event):
        if event["text"] == ".hi":
            return {"text": "Hi 👋"}
```

Define one subclass of `BasePlugin`. `on_plugin_load` can be async. Keep `on_plugin_unload` and `create_settings` synchronous. Event methods take a Python dictionary with the same keys as the [JavaScript events](raygram-plugin.d.ts): `on_will_send_text`, `on_send_message` (after local enqueue), `on_incoming_message`, `on_message_edited`, `on_message_deleted`, `on_message_decoration`, `on_app_event`. Return a dictionary for a transformation or decoration, `{"cancel": True}` to cancel a draft, or `None` for no change. Never rely on a hook to prevent delivery: timeouts allow the original send.

`rg` is the existing JS API exposed through Brython. Use its camelCase methods, e.g. `peer = await rg.telegram.getSelf()` then `peer.title` for a non-null reply. Host objects can be JS proxies. `from raygram import fetch` uses the same permission checks and proxy policy as JS. Use `await rg.utils.sleep(milliseconds)` in async hooks; avoid networking in a send hook. `print` and Python tracebacks go to the plugin log. Brython loads locally only when a Python plugin starts. This distribution includes builtins, `math`, and `json.loads`, `json.dumps`, `json.JSONDecodeError`. No `pip`, full stdlib, `asyncio.run`, native extensions, or automatic remote imports.

### exteraGram compatibility

[legacy-greeting.plugin](Examples/legacy-greeting.plugin) demonstrates the supported text hook. The adapter implements these exteraGram-compatible modules on iOS:

- `base_plugin`: `BasePlugin`, `HookResult` (including `MODIFY_FINAL`, `request`, `response`, `update`, `updates`), `HookStrategy`, `AppEvent`, `MenuItemData`/`MenuItemType` for message, chat/profile action, send, main and drawer menus, `Logger`, settings backup (`export_settings`, `import_settings`) and `self.client()`.
- `client_utils`: queue constants, `run_on_queue`/`run_on_ui_thread`, `get_selected_account`, `get_client`, `send_text`, text-only `send_message`, `edit_message`, `send_media`/`send_photo`/`send_document`/`send_video`/`send_audio` (real photo/video/audio/document attributes; requires `send` + `files`), `forward_messages`, `delete_messages`, `search_messages`, `get_messages_storage` (`readAllDialogs` -> `markAllChatsRead`), `RequestCallback`. Raw Android controllers/fragments remain unavailable.
- `android_utils`: logging, delayed UI-thread scheduling, clipboard copy and callable listener wrappers.
- `ui.settings`, `ui.bulletin` and `ui.alert`: declarative settings rows (including clickable rows and nested sub-screens), bulletins and an `AlertDialogBuilder` facade backed by the native alert with positive/negative/neutral callbacks.
- `extera_utils.text_formatting.parse_text`, `markdown_utils.parse_markdown`, `file_utils` sandbox helpers (`get_plugins_dir`, `ensure_dir_exists`, `read_file`, `write_file`, `read_file_bytes`, `write_file_bytes`, `delete_file`, `list_dir`; virtual root `plugin/`; `FilesController` is not available), `typing` (common annotations), pure-Python `base64`, `re` (common patterns, flags, groups, sub/split), `collections` (Counter, defaultdict, deque, OrderedDict, namedtuple, ChainMap), `datetime` (date/datetime/time/timedelta/timezone common operations), `urllib.parse` (urlparse/parse_qsl/urlencode/unquote/quote), `log_utils`, and `uuid`.
- `hook_utils` and `extera_utils.classes` are present as explicit stubs: calling `find_class`, `get_private_field`, `java_subclass` etc. raises `NotImplementedError` describing the missing Android runtime; `BasePlugin` hook helper methods also fail explicitly instead of silently doing nothing.

What remains impossible without an Android runtime: Java reflection/Xposed/DEX hooks, Java proxy classes, raw MTProto/Android Telegram controllers, Android media/file/UI objects, Android `View`/editor hooks and request/update TL hook rewriting. `add_hook` only logs that request/update hooks are unavailable. `bot_login`-style account/session hooks and embedded DEX login cores are unsupported and must be reported as `UNSUPPORTED` instead of producing a shell.

### Building blocks, not built-in plugins

[bot-sender.rgplug](Examples/bot-sender.rgplug) is an ordinary example plugin built entirely from generic primitives: `rg.ui.presentForm` collects fields in a native sheet, `rg.secrets` stores the bot token in the device Keychain, `rg.telegram.getPeer` can prefill a recipient, and `fetch` calls Telegram's Bot API. RayGram has no hardcoded Bot API implementation or bot-account login. The plugin owns its validation, network request, error handling and storage. Python menu and settings click callbacks can be `async def`; the shipped bridge now awaits them and reports their errors in plugin logs.

Other plugins can use the same cubes for API clients, tokens, multi-field configuration, confirmations and chat actions. Tokens are available to a plugin with the `secrets` grant; grant it only to trusted code. The Android DEX bot-login plugin still has no iOS equivalent — account/session internals are not exposed, and Ray should mark that request `UNSUPPORTED` instead of generating a shell.

Ported examples from real exteraGram plugins (with attribution) live in [Examples/ported/](Examples/ported/):

- `forwards.rgplug` — forward count status prefix.
- `own-msgs-deleter.rgplug` — chat action menu, confirmation, `searchMessages(fromSelf, all)`, chunked `deleteMessages`.
- `rounder.rgplug` — chat action menu, native `pickFile`, GIF/60s checks, native round-video send (`sendVideo({round: true})`); iOS host sends round-video attributes without client-side crop/mute/transcode, documented in the plugin description.
- `screenshot-privacy.rgplug` — original settings keys/defaults, chat action menu toggle and decoration masking; automatic screenshot-frame interception, selective native header/avatar/name/time hooks and clean-screenshot saving are Android-only and documented as a partial port; `on_screenshot` warns after a system screenshot.
- `corpus/readall.rgplug`, `corpus/clearurls.rgplug`, `corpus/datetimer.rgplug`, `corpus/paranoia.rgplug`, `corpus/ipinfo.rgplug` — public corpus ports using generic primitives.
- `bot-login.UNSUPPORTED.md` — honest `UNSUPPORTED` verdict for the embedded DEX bot-account login plugin (no shell).

### Rewriting with Ray

See the [Python API reference supplied to Ray](RGPythonAPI.md), [forward-count.rgplug](Examples/forward-count.rgplug), [bot-sender.rgplug](Examples/bot-sender.rgplug) and the [ported examples](Examples/ported/). `forwardCount` and `viewCount` are optional on incoming, edited and decoration events and on `rg.telegram.getMessage()` results. Telegram can omit either count, so test for `None` separately from zero. The forward example displays a local prefix when a count exists. It does not load Android code.

1. Choose **Rewrite with Ray** from an import preview, an installed plugin or the Android import alert. Review the source for secrets. Confirmation sends the full file to your selected model provider. Files over 60,000 characters are rejected before transfer. For an installed Python plugin, an available exception type and line number are shown and included; the original logs stay local.
2. Keep using chats or open Ray to watch. The rewrite uses a fresh in-memory conversation without tools, archive lookup or Telegram context. The same [reference](RGPythonAPI.md) is supplied for every attempt. iOS can suspend the app if you leave it.
3. RayGram requires one complete code block and checks the metadata, assigned ID and grants. A temporary JavaScriptCore context compiles the Python using the bundled Brython compiler and inspects its syntax tree. The generated program is never run during validation. Checks include direct imports, supported hooks, SDK call signatures, missing permissions, event fields, result keys, new Telegram/UI operations and rejection of logging-only/empty stubs. The regular file importer still accepts a wider range of handwritten Python and JavaScript.
4. If a candidate fails, Ray gets the diagnostics and can return up to two corrections. These follow-up requests may consume provider credits. An explicit `UNSUPPORTED:` response stops immediately. If validation still fails, no file is installed: while the app is active a localized error alert is shown directly over the current screen (background rewrites post a localized notification with the reason), and the technical diagnostic is also kept in Ray history for repairs — you do not need to open Ray chat. Preflight messages are translated into the app language (Russian/Ukrainian/Arabic/English) and common Android-only/UNSUPPORTED cases get a clear explanation.
5. A successful result is saved **disabled with a new ID**. Your old code, grants, settings and storage are unchanged. A localized notification opens the new plugin card; review the code and permissions, disable any conflicting original hooks, and then enable the new plugin. Test each action in a private test chat. Static checks cannot prove the behavior of conditional paths, JS proxies, network replies or Telegram account state.

On macOS, `python3 -B Raygram/Features/Plugins/Tools/check_rewrites.py -v` checks the compiler-only path, deliberately broken candidates, all documented examples and the ported examples' preflight + JSC smoke scenarios. For a runtime error, use **Rewrite with Ray** on the failing plugin card so the next attempt can use the exception type and line.

### Corpus coverage (honest result)

`python3 -B Raygram/Features/Plugins/Tools/coverage/run_coverage.py` validates the manifest in `Tools/coverage/manifest.json` (62 plugins: 57 public from GitHub repositories + 5 user-provided), re-runs preflight and JSC smoke tests for every declared successful/partial port and writes `Tools/coverage/report.json`. Only metadata, URLs, categories and static analysis results are committed; third-party source code is not stored. Current result:

- **8/62 (12.9%) successful ports**: forwards, OwnMsgsDeleter, Rounder, Read All, ClearURLs, DateTimer, Paranoia, IP Info. Every one passes compiler-only preflight and its JSC smoke scenario.
- **1 partial port**: Screenshot Privacy (manual decoration masking + settings + screenshot warning; automatic frame masking, native render hooks and clean-screenshot saving are impossible on iOS as plugin primitives).
- **1 unsupported**: Bot Login (embedded DEX + MTProto bot account/session creation).
- **52 not ported**: 33 Android method/field hooks or Java proxies/TL request hooks, 9 embedded DEX, 3 Android views/controllers, plus individual blockers (ZwyLib dependency, raw TL/hooks, missing webpage metadata, policy on unattended spam flood, large upload/background speedtest, unported portable candidates).

The low percentage is not forced upward by deleting complex plugins or counting shells: most of the public corpus hooks Android UI internals (`hook_method`, `find_class`, `dynamic_proxy`, `MethodHook`, `TLRPC`, Android Views) or embeds DEX. The missing-API list in `report.json` explains what would be needed; iOS can continue improving behavior-level equivalents, but Android-only internals remain outside the plugin model.

### Offline translator

`Tools/translate_extera.py` parses a single-file exteraGram `.plugin`, rewrites the supported high-level imports (`base_plugin`, `ui.settings`) to `raygram`, and reports unsupported Android/Java imports or low-level hooks with line numbers. It never rewrites hook targets. Treat its output as a starting point for a manual iOS port:

```bash
python3 Raygram/Features/Plugins/Tools/translate_extera.py plugin.plugin -o plugin.rgplug
```

### Checking the runtime

From the repository root on macOS, run `python3 Raygram/Features/Plugins/Tools/probe_brython.py python` and repeat with `js`. Each process creates five independent JavaScriptCore contexts and measures startup, process peak RSS and 1,000 calls inside the VM. The probe uses the shipped bridge scripts with mock native callbacks. It excludes Swift, UIKit and Telegram. In one local run the first Python example took 61 ms, and peak RSS grew 29 MiB for one and 60 MiB for five. JS took 3 ms, with 4 and 5 MiB growth respectively. These peaks include temporary allocations; measure memory on device before enabling many Python plugins.

Brython 3.15.1 is [BSD-licensed](../Python/Vendor/RGBrythonLicense.txt). `Tools/vendor_brython.py` verifies the pinned npm archive and extracts the runtime and selected modules. Refresh manually, review the bridge against the new version and rerun the probe. Builds use the checked-in resources.

## JavaScript

Save plain UTF-8 JavaScript with metadata near the top. You can use `definePlugin({…})`, `module.exports`, or a plugin class. There is no DOM, Node.js or access to native objects and files.

```js
// @id org.example.hello
// @name Hello
// @version 1.0.0
// @description A local-only example.

definePlugin({
    onLoad() { console.info(`Loaded ${rg.plugin.name}`); },
    createSettings() {
        return [rg.ui.settings.Switch({ key: 'enabled', text: 'Enabled', default: true })];
    }
});
```

See [`raygram-plugin.d.ts`](raygram-plugin.d.ts) for the API and types and [`Examples/`](Examples/) for working source files. With TypeScript, use the `ES2020` library without DOM/Node types and ship the emitted JavaScript, not the TypeScript source. JS authors can reference the declarations with `/// <reference path="../raygram-plugin.d.ts" />` in their editor.

### Where menu items appear

`rg.menu.add({ location: 'messageContextMenu', position: … })` places an item in the long-press menu of a message:

| `position` | Result |
| --- | --- |
| `'top'` | The main menu, above Telegram's own items. Best for the plugin's primary action. |
| `'bottom'` | The main menu, below Telegram's own items. |
| `'submenu'` (default) | Inside the **RayGram** submenu. Use it for secondary actions, or a user who expects one button may never find it. |

`chatActionMenu` (the profile «…» menu) and `sendMenu` accept the same positions. A plugin that adds one item should use `top` or `bottom`. `mainMenu` and `drawerMenu` are shown in the **Plugins** screen under **Plugin actions**, the iOS equivalent of Android's drawer/main menu.

### Permissions and behavior

| `@permissions` value | Allows |
| --- | --- |
| `network` | `fetch`, using RayGram's proxy policy. Requests use HTTPS and do not follow cross-origin redirects. SOCKS5 requires iOS 17 or newer to prevent direct fallback. Other active Telegram proxy types block requests. |
| `messages` | Read ordinary Telegram peers and messages, search messages (`rg.telegram.searchMessages`) via the bridge and subscribe to outgoing, incoming, edit and delete events. |
| `composer` | Read/replace the current draft and transform or cancel a normal chat send before it is enqueued. |
| `secrets` | Read/write this plugin's own credentials in the device-only Keychain using `rg.secrets`. Removed when the plugin is uninstalled. Grant only to trusted plugins. |
| `files` | Read/write small text/binary files (up to ~2 MB) in this plugin's private sandbox using `rg.files`, `file_utils` or media sends; import picked files up to 25 MB. Relative paths only; removed when the plugin is uninstalled. |
| `send`, `edit`, `delete` | Request the corresponding Telegram action (send/forward/media, edit, delete). RayGram asks for confirmation before applying each mutation. |
| `manage` | Request pin/unpin, archive/unarchive, mute/unmute, mark chat read and mark all chats read; each asks for confirmation. |
| `ui` | Present plugin prompts, declarative forms, file/peer pickers, local notifications and bulletins, copy text, and open links, chats or profiles. |
| `menus` | Add actions to chat, message, send, main or drawer menus. Reading the message body or draft in a menu action additionally requires `messages` or `composer`, respectively. |
| `decorations` | Modify message presentation locally and request redraws. This does not change the message stored by Telegram. |

List multiple permissions separated by commas. Omit the field when using only local features such as logs, settings, storage and application lifecycle. IDs for peers/accounts are strings: do not convert them to `Number`. Message IDs include `peerId`, `namespace` and `id`. Entity offsets are UTF-16. Telegram update events are observations, not transactions or proof that a message arrived for the first time. The outgoing event reports local enqueue, not server delivery. Secret and protected chat content is excluded where the host can identify it.

`rg.settings.get(key, fallback)` reads settings; use the fallback for a row's declared default. `rg.storage` is private to each plugin ID and survives reloads. Both APIs return `false` when a write exceeds its quota or fails. `rg.secrets` stores sensitive credentials as strings in the device-only Keychain when the plugin has the `secrets` grant; it is namespaced by plugin ID and cleared when the plugin is removed.

Write to `rg.storage` or `rg.settings` before asking for a redraw: a successful write invalidates the cached menu conditions and message decorations of that plugin, so the next menu or bubble layout sees the new state. `rg.ui.redrawMessage(peerId, namespace, id)` then re-runs `onMessageDecoration` for that message.

A menu item with a `condition` is shown while the condition is unknown: menus are built synchronously, before JavaScript can answer. The condition is evaluated when the menu opens and again when the item is tapped, so a stale visible item does nothing. Return a boolean (or a Promise of one) from `condition`.

Return a Promise from `onClick` when the handler awaits something — `return editNote(message);`, not `editNote(message);`. Without the `return` the runtime cannot track the work, and a rejection inside it is never reported. Keep handlers fast: a send proceeds without a late plugin result.

### Recovery and limitations

Only enable source you trust. JavaScriptCore contexts isolate plugin globals; they are not separate processes or a complete sandbox for code deliberately trying to exhaust CPU or memory. RayGram stops accepting work and revokes the plugin's bridges on an execution timeout; it cannot forcibly terminate every runaway JavaScript loop with public JavaScriptCore APIs. An interrupted plugin startup enables **Safe Mode** on the next launch. In Safe Mode you can inspect, disable, or remove a problematic plugin before turning Safe Mode off. A separate JavaScriptCore context does not imply App Store approval for distributing a client that loads external plugins.
