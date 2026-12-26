# RayGram iOS Python porting reference

Target: a single UTF-8 `.rgplug` file, Brython 3.15 in JavaScriptCore. Use the subset below for generated ports. Keep the original purpose, language, setting keys, defaults and commands. Request only permissions actually needed. Never copy embedded executables, DEX/ELF payloads, dynamic loaders, secrets, tracking or obfuscated data. Never invent a hook, Telegram field, permission or `rg.*` method. If the essential behavior is unavailable, respond `UNSUPPORTED: reason` without a code block. For a useful partial port, implement the portable main behavior and document every omitted Android-only part in `__description__` and a `self.log` line from `on_plugin_load`; do not return a shell that only logs/waits or always returns the input unchanged.

## File and imports

Start with `# @language python`. Put one `# @permissions network, ui, secrets` style line in the header, listing only required grants; omit it for local-only plugins. Use simple top-level quoted strings `__id__`, `__name__`, `__version__`; optional `__description__`, `__author__`. Use the requested ID exactly. Define one class directly extending `BasePlugin`, without decorators or a custom constructor. Helper functions and literal constants are allowed; no module-level executable work. Import only the symbols used, without aliases:

    from raygram import BasePlugin, rg, fetch, Header, Divider, Switch, Input, Selector, EditText, Text
    import json
    import re
    import datetime

Allowed imports: `raygram`, `base_plugin`, `client_utils`, `android_utils`, `log_utils`, `ui.settings`, `ui.bulletin`, `ui.alert`, `file_utils`, `markdown_utils`, `extera_utils.text_formatting`, `typing`, `base64`, `uuid`, `re`, `datetime`, `collections`, `math`, `json`, `urllib.parse`, `browser` is **not** allowed. Android-only modules (`java`, `android`, `org`, `com`, `dalvik`, `androidx`, `hook_utils`, `extera_utils.classes`, `requests`, `PIL`) are rejected: they cannot run on iOS. Use `fetch` instead of `requests`; use `rg.ui`/`rg.telegram` instead of Android controllers/views/callbacks. Do not use `exec`, `eval`, `compile`, `open`, or `send_request`.

`json` has `loads`, `dumps` and `JSONDecodeError`. Use Python `True`, `False`, `None`. Translate legacy send hooks (`add_on_send_message_hook` + `on_send_message_hook`) to `on_will_send_text`; no manual hook registration, `HookResult`, account index or Android dialog objects.

## Permissions

Declare only what is used:

- `composer` — read/replace/cancel a draft or outgoing text before enqueue (`on_will_send_text`).
- `messages` — read peers/messages, search messages, observe send/incoming/edit/delete events.
- `send`, `edit`, `delete` — request sending, editing or deleting Telegram content; host asks the user to confirm each mutation.
- `manage` — request pin/unpin, archive/unarchive, mute/unmute, mark a chat read or mark all chats read; host asks the user to confirm.
- `network` — `fetch` (HTTPS, RayGram proxy policy).
- `ui` — bulletins, alerts/action sheets, forms, pickers, clipboard, opening URLs/chats/profiles, local notifications.
- `menus` — add items to message/chat/send/main/drawer menus.
- `decorations` — local message decoration and redraw requests.
- `secrets` — this plugin's Keychain strings.
- `files` — this plugin's sandbox files, `pickFile` imports and media sends.

## Methods (define only those needed)

- `on_plugin_load(self)` may be async. `on_plugin_unload(self)` is synchronous. `on_app_event(self, event)` receives an `AppEvent` string (`AppEvent.START`, `AppEvent.RESUME`, `AppEvent.PAUSE`, `AppEvent.STOP`).
- `on_screenshot(self, event)` may be async and receives a dict with `timestamp` (the iOS `userDidTakeScreenshotNotification` already fired; iOS cannot mask the captured frame retrospectively).
- `create_settings(self)` is synchronous and returns a list of up to 64 rows. Local settings, storage, lifecycle and logging require no permission.
- **composer**: `on_will_send_text(self, event)` receives `text`, `peerId`, `entities`, `dialogId` and optional `threadId`. Return `None` to pass through, `{"text": "replacement"}` (optional `entities` or `parseMode`: `"plain"`/`"markdown"`) to replace, or `{"cancel": True}` to cancel. Keep it fast and local: timeouts send the original. Never call `sendMessage` to replace a draft.
- **messages**: `on_send_message(self, event)` observes local enqueue. Both this and `on_message_deleted(self, event)` receive only `peerId`, `namespace` and `id`. `on_incoming_message(self, event)` and `on_message_edited(self, event)` observe message content. Return `None`. Avoid send loops.
- **decorations**: `on_message_decoration(self, event)` returns `None` or a dict of local overrides: `statusPrefix` (str, 64 units), `textOverride` (str, 4096), `footnote` (str, 1024), `alpha` or `footnoteAlpha` (0..1), `revealsSpoilers` or `hidesViaBot` (bool). Keep this hook cheap; no network, UI or writes during rendering.

Events are Python dicts. Use `event.get("key")`, never `event.key`. Message events can include `peerId` (opaque string), `namespace` and `id` (integers), `text`, `authorId`, `timestamp`, `isOutgoing`, `hasMedia`, `entities`, `forwardCount` and `viewCount`. Counters are optional: absent means unknown. Never infer a list of people who forwarded a message. Entity offsets use UTF-16. Keep peer IDs as strings. Menu callbacks receive a context dict with `peerId` (packed Postbox peer ID), `dialogId` (Android-compatible number string), plus message fields (message context) or `text` (send menu, with `composer` grant).

## Native settings

    Header(text)
    Divider(text=None)
    Switch(key, text, default, subtext=None, icon=None, on_change=None)
    Input(key, text, default="", subtext=None, icon=None, on_change=None)
    Selector(key, text, default, items, icon=None, on_change=None)
    EditText(key, hint, default="", multiline=False, max_length=256, *, on_change=None)
    Text(text, subtext=None, icon=None, accent=False, red=False, on_click=None, create_sub_fragment=None)

Use unique string keys. Switch defaults are bool; Selector takes a zero-based integer and a list of strings. Pass bound callbacks, not their results: `on_change=self.changed` calls `changed(self, value)`, `on_click=self.clicked` calls `clicked(self, view)` with view=None, `create_sub_fragment=self.rows` calls `rows(self)` returning a list. `on_change`, `on_click` and `create_sub_fragment` may be async when they await host calls; native settings reload when a key changes. Use `self.get_setting(key, default=None)` with the same default as the row. `self.set_setting(key, value, reload_settings=False)` returns bool. `self.log(message)` logs one string.

## Host calls

Use positional arguments only on JS host functions. `rg.plugin` exposes id, name, version, author, description, permissions. Synchronous helpers: `rg.log(value)`, `rg.utils.uuid()`, `rg.utils.language()` (e.g. `"ru"`, `"en"`), `rg.utils.toJSON(value)` (use `json.loads(...)` to turn JS arrays/objects/proxies into Python values), `rg.accounts.selected()` (currently `0`), `rg.accounts.list()` (`[0]`), `rg.format.parseMarkdown(text)`, `rg.settings`/`rg.storage`/`rg.secrets`/`rg.files` each have `.get(key, fallback)`, `.set(key, value)`, `.remove(key)`; additionally `rg.settings.all()`, `rg.storage.keys()`, `rg.storage.clear()`, `rg.files.readText/writeText/readBase64/writeBase64/list/remove/exists/mkdir`, `rg.secrets.clear()`. Use JSON values; writes can fail.

Use `async def` and **await** each of the following. Handle exceptions and null results. JS results may be proxies: use `peer.title`, `response.ok`; for arrays use `json.loads(rg.utils.toJSON(value))`. No asyncio loop.

- No grant: `rg.utils.sleep(milliseconds)`, `rg.utils.spawn(async_task)`, `rg.ui.reloadSettings()`. `rg.utils.spawn(self.method)` starts a Python `async def` task from a fast synchronous hook (for example a confirmation/network work launched after `on_will_send_text` returns `cancel`); errors are logged to the plugin log. Do not await `spawn`.
- **network**: `response = await fetch(httpsURL, options)`; options optional dict with `method`, `headers`, `body`, `timeout` (seconds). Check `response.ok` and `response.status`, then `data = json.loads(await response.text())`. No synchronous HTTP.
- **messages**: `rg.telegram.getSelf()`, `getPeer(peerId)`, `resolveUsername(username)`, `getMessage(peerId, namespace, id)`, `searchMessages(peerId, options)`, `exportMessageLink(peerId, namespace, id)` all under `rg.telegram`. `searchMessages` options: `query`, `fromSelf` (bool), `limit` (1..100), `all` (collect up to 1000 results across pages), `minDate`/`maxDate`/`threadId` (optional). Results are message dicts, newest first; secret/copy-protected messages are filtered.
- **send**: `rg.telegram.sendMessage(peerId, text, options)`; optional dict `parseMode`, `silent`, `replyToMessageId`. `rg.telegram.forwardMessages(fromPeerId, ids, toPeerId, options)`; options `silent`, `hideAuthors`, `hideCaptions`; limit 20 messages per call.
- **edit**: `rg.telegram.editMessage(peerId, namespace, id, text, options)`; optional dict `parseMode`, `disableLinkPreview`. **delete**: `rg.telegram.deleteMessages(peerId, ids, forEveryone)`; ids is a list of up to 100 ints or message-id dicts, last argument optional. User confirmation applies.
- **manage**: `pinMessage(peerId, namespace, id, options)` (`unpin`, `silent`); `archiveChat(peerId, archived)`; `setMuted(peerId, muted)`; `markChatRead(peerId)`; `markAllChatsRead()`. Every mutation asks the user to confirm; grant `manage`.
- **media files** (grant `send` + `files`): all take a sandbox path and an options dict with optional `caption`, `parseMode`, `fileName`, `mimeType`, `silent`, `replyToMessageId`, `width`, `height`, `duration`, `round`, `isVoice`, `title`, `performer`:
  - `await rg.telegram.sendMedia(peerId, relativePath, options)` — infers photo/video/audio/document unless `mediaType` is given;
  - `sendPhoto`, `sendVideo`, `sendAudio`, `sendVoice`, `sendDocument` — typed wrappers;
  - `sendFile` — legacy document-only alias;
  - `sendVideo(peerId, path, {"round": True, "width": 640, "height": 640, "duration": 12.5})` sends a native Telegram round video (`.instantRoundVideo` attribute). The iOS host does not crop/transcode/mute video; choose a square clip. Photos use real `TelegramMediaImage` upload; video/audio set Telegram document attributes (dimensions/duration/voice/title/performer). Files are capped at 25 MB.
- **ui** (grant `ui`; `pickFile` also needs `files`):
  - `await rg.ui.bulletin(text)`, `copyToClipboard(text)`, `openURL(url)` (HTTPS only), `openChat(peerIdOrUsername)`, `openProfile(peerIdOrUsername)`.
  - `alert(options)`, `confirm(options)`, `prompt(options)`, `actionSheet(options)`: options are one dict with `title`, `message`; prompt adds `defaultValue`/`placeholder`; alert `buttons` or actionSheet `items` are lists of dicts with `id` and `title` and optional `style` (`default`/`cancel`/`destructive`). `confirm` returns bool.
  - `notify(options)`: `{"title": "...", "body": "..."}` local notification; requests permission once when undetermined.
  - `pickFile(options)`: options `types` (subset of `image`, `video`, `audio`, `document`, `any`) and `maxBytes` (<= 25 MB). Copies the pick into `picked/<uuid>.<ext>` in the plugin sandbox and returns `None` on cancel or `{path, name, size, mimeType, mediaType, width, height, duration}`.
  - `pickPeer(options)`: options `title`, `multiple`, `filter` (`any`/`users`/`groups`/`channels`/`writeable`), `excludeSelf`. Returns a peer dict, a list of peers for `multiple`, or `None` on cancel.
  - `presentForm(options)`: described below. Callbacks registered with settings (`on_click`, `on_change`) or menu actions may be async and await host calls before returning.
- **composer**: `rg.ui.replaceComposerText(text, parseMode)` (parseMode optional). **decorations**: `rg.ui.redrawMessage(peerId, namespace, id)`, `rg.ui.redrawAllMessages()` after a setting changes.
- **menus** (synchronous): `rg.menu.add({"id":"info", "text":"Info", "location":"messageContextMenu", "position":"top"}, self.clicked)` in `on_plugin_load`. Bound callback takes one context dict and may be `async def`. Locations: `messageContextMenu`, `chatActionMenu` (profile «…» menu; `profileActionMenu` maps here), `sendMenu`, `mainMenu` and `drawerMenu` (shown in the Plugins screen's actions section). Position: `top`, `bottom`, `submenu`. `rg.menu.remove(id)` removes it. `MenuItemData(condition=...)` conditions are supported (evaluated on open and on tap). Reading content also requires `messages` or `composer`.
- **secrets** (synchronous, requires `secrets`): `rg.secrets.get(key, fallback)`, `.set(key, string)`, `.remove(key)`, `.clear()`. Per-plugin device-only Keychain values, removed on uninstall. Use for API tokens/passwords, never settings or logs. Strings up to 16 KB; writes return bool and failed reads return the fallback.
- **files** (synchronous, requires `files`): `rg.files.readText(path, fallback)`, `writeText(path, text)`, `readBase64(path)`, `writeBase64(path, base64)`, `list(path)` (array of `{name, isDir}`), `mkdir(path)`, `remove(path)`, `exists(path)`. Relative paths in a per-plugin sandbox; `..` and absolute paths rejected; text/binary writes are capped at ~2 MB, media attachments at 25 MB; directory is removed with the plugin. Python `file_utils` wraps these using the virtual root `plugin/`.
- **ui.form** (requires `ui`): `data = await rg.ui.presentForm({"title": "...", "message": "...", "confirmText": "Continue", "fields": [...]})`. The native sheet returns a dict of field keys to values, or None if cancelled. Each field is a dict with `key`, `type` (`text`, `secure`, `multiline`, `switch`, `select`), `label`; optional `placeholder`, `defaultValue`, `required`, `maxLength` (1–16384, default 4096), `items` for select (1–64 strings) and numeric `defaultValue` index. Text/secure/multiline return strings, switch returns bool, select returns the selected string. The sheet checks required/maxLength only; the plugin validates formats and performs all network/work itself. The form does not save values; use `rg.secrets` or `rg.storage` if needed. Example: [bot-sender.rgplug](Examples/bot-sender.rgplug). Do not ask the app for a bot-login feature: MTProto/DEX account/session login is not supported (`UNSUPPORTED: ...`).
- **compat modules** (Python): `base_plugin` exports `BasePlugin`, `HookResult`, `HookStrategy`, `AppEvent`, `MenuItemData`, `MenuItemType`, `Logger`; `client_utils` provides `get_selected_account`, `run_on_queue`, `send_text`, `send_message`, `send_media`/`send_photo`/`send_video`/`send_audio`/`send_document`, `edit_message`, `forward_messages`, `delete_messages`, `search_messages`, `get_client`, `get_messages_storage` (readAllDialogs -> markAllChatsRead), `NotificationCenterDelegate`, `RequestCallback`; `android_utils` provides scheduling, logging, clipboard and listener wrappers; `ui.bulletin.BulletinHelper.show_info/show_error/show_success/show_with_button`; `ui.alert.AlertDialogBuilder` backed by native alert with callbacks `(builder, which)`; `markdown_utils.parse_markdown`; `extera_utils.text_formatting.parse_text`; `file_utils` maps virtual `plugin/` to sandbox; `log_utils`; `typing`, `base64`, `uuid`, `re`, `datetime`, `collections`, `urllib.parse`. Prefer `rg.*` APIs for new plugins. Android reflection, DEX, raw controllers/views, method hooks, Java proxies (`hook_utils`, `extera_utils.classes`) explicitly raise `NotImplementedError`; `add_hook` only logs; `send_request` is rejected. If a plugin uses unsupported native internals, report those parts explicitly and port only portable behavior.

## Migration rules for exteraGram plugins

1. Replace `java`/`android`/`org.telegram`/`com.exteragram` imports and Java callbacks with `rg.*` primitives or with `UNSUPPORTED: ...` for Android UI/reflection/DEX.
2. Replace `on_send_message_hook`/`HookResult` with `on_will_send_text` returning `{"text": ...}`, `{"cancel": True}` or `None`; keep commands/settings keys and localized strings.
3. Replace `client_utils.send_*` with `rg.telegram.sendMessage`/`sendMedia`/`sendPhoto`/`sendVideo` where possible (compat wrappers exist for simple text/document sends).
4. Replace `AlertDialogBuilder` with `await rg.ui.confirm/prompt/alert` or the `ui.alert` compat facade; show errors/success with `rg.ui.bulletin`.
5. Replace `get_last_fragment`, `get_messages_controller`, `get_send_messages_helper`, `get_notifications_controller`, `hook_utils`, `dynamic_proxy`, `MethodHook`, `TLRPC` and request/update hooks with the closest event/menu/API primitive; if the main scenario depends on them, return `UNSUPPORTED: reason`.
6. Use `rg.utils.language()` + `rg.settings` for localization instead of `LocaleController`/`java.util.Locale`.
7. Keep one class per file (helpers can be methods or module-level functions/literal constants); don't copy embedded DEX/base64/exec payloads.

## Examples

- [forward-count.rgplug](Examples/forward-count.rgplug) — decoration prefix from `forwardCount`.
- [ported/own-msgs-deleter.rgplug](Examples/ported/own-msgs-deleter.rgplug) — chat menu -> confirm -> search (`fromSelf`, `all`) -> chunked `deleteMessages`.
- [ported/rounder.rgplug](Examples/ported/rounder.rgplug) — chat menu -> `pickFile` -> validate GIF/60s -> `sendVideo({round: True})`.
- [ported/screenshot-privacy.rgplug](Examples/ported/screenshot-privacy.rgplug) — settings + manual decoration masking + `on_screenshot` warning; documents iOS limits.
- [ported/corpus/readall.rgplug](Examples/ported/corpus/readall.rgplug), [clearurls.rgplug](Examples/ported/corpus/clearurls.rgplug), [datetimer.rgplug](Examples/ported/corpus/datetimer.rgplug) — corpus ports.

## Complete example: forward count

```python
# @language python
# @permissions decorations
from raygram import BasePlugin, Switch

__id__ = "org.example.forwardcount"
__name__ = "Forward count"
__version__ = "1.0"

class ForwardCount(BasePlugin):
    def create_settings(self):
        return [Switch("visible", "Show forward count", True)]

    def on_message_decoration(self, event):
        count = event.get("forwardCount")
        if count is not None and self.get_setting("visible", True):
            return {"statusPrefix": f"↗ {count} "}
```
