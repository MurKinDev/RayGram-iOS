# RGPlugins — current handoff for agents

Last updated: 2026-12-25. Plugin/sandbox/compat/coverage changes are uncommitted; `build/artifacts/Raygram-13.5-135019.ipa` predates the latest stdlib/media/menu/coverage changes and no build was run in this pass.

## Goal

Native iOS plugin system for RayGram (Swift + Bazel, JavaScriptCore). Support `.rgplug` JavaScript and Python (bundled Brython 3.15.1) plus a portable subset of exteraGram `.plugin` source APIs. No WebView, CPython, Android runtime, Java reflection, Xposed/DEX or `.elyx`.

## Where the code lives

- `Raygram/Features/Plugins/Sources/Core/` — models/metadata/storage, JS runtime, Python resources, form spec, Keychain secrets, file sandbox, polyfills.
- `Raygram/Features/Plugins/Sources/Bridge/` — host UI/Telegram/network/file bridges, hook router, manager.
- `Raygram/Features/Plugins/Sources/UI/` — plugin list/detail/settings/logs/source, import preview, native forms, strings.
- `Raygram/Features/RGRayAgent/Sources/RGRayPluginRewrite*.swift` — background Ray porting, compiler-only validation retries and notifications.
- `Raygram/RGHooks/UI/Chat/RGRayPluginHooks.swift` — cross-module hook points (`rewrite`, `install`, `complete`, `validate`).
- `Raygram/Features/Plugins/Python/` — `RGPythonSDK.py`, bridge, environment, preflight checker, `Compat/` modules, vendored Brython.
- `Raygram/Features/Plugins/Docs/` — user/agent docs and examples.
- `Raygram/Features/Plugins/Tools/` — JSC probes, preflight regression tests, offline extera translator.

## Implemented

- JavaScript `.rgplug` plugins; Python plugins via bundled Brython inside each plugin's JSContext.
- Lifecycle, native declarative settings (header/divider/switch/input/selector/editText/text/sub-screens), logs, storage, Keychain secrets (`rg.secrets`), sandbox files (`rg.files`, ~2 MB text/binary), proxy-aware HTTPS `fetch`.
- Hooks: composer text transform/cancel, outgoing/incoming/edit/delete observation, message decoration, app events, **`onScreenshot` / `on_screenshot`** (iOS `userDidTakeScreenshotNotification`, event `{timestamp}`; frame already captured).
- Menus: message context, profile «…» (`chatActionMenu`, with both packed `peerId` and Android-style `dialogId`), send, main/drawer actions shown on Plugins screen; conditions (including Python `MenuItemData.condition`) evaluated on open and tap.
- Telegram bridge: getSelf/getPeer/resolveUsername/getMessage/exportMessageLink, **searchMessages** (`query`, `fromSelf`, `limit`, `all` up to 1000 across pages, `minDate`/`maxDate`/`threadId`), sendMessage/editMessage/deleteMessages (up to 100 per delete call) with user confirmation, **forwardMessages** (up to 20, silent/hideAuthors/hideCaptions), **pinMessage** (pin/unpin), **archiveChat**, **setMuted**, **markChatRead**, **markAllChatsRead** — all management mutations require `manage` + confirmation. Negative Android-style dialog IDs resolve for sends.
- Native media: **`sendMedia` / `sendPhoto` / `sendVideo` / `sendAudio` / `sendVoice` / `sendDocument`** (and legacy document-only `sendFile`) from sandbox; real `TelegramMediaImage` photos, `TelegramMediaFile` video/audio/document attributes (dimensions, duration, `.instantRoundVideo`, voice/title/performer), captions/entities, reply, silent; **25 MB** media cap; host confirmation; `ui.pickFile` native document picker returns sandbox path/name/size/mime/kind/width/height/duration (image metadata via ImageIO, video via AVFoundation async load on iOS 15+, zeroes on older iOS).
- Native UI: prompt/alert/actionSheet/confirm, form sheet (`rg.ui.presentForm`), **file picker (`rg.ui.pickFile`)**, **peer picker single/multiple (`rg.ui.pickPeer` via `PeerSelectionController`)**, **openProfile**, **local notification (`rg.ui.notify`)**, bulletin, clipboard, open URL/chat; `rg.utils.language()` and `rg.utils.toJSON()`; `rg.utils.spawn()` starts async work from fast sync hooks (JS Promise or Python async method, errors logged).
- Python compatibility: `BasePlugin` with logger/AppEvent/HookResult/MenuItemData/settings export-import/client, `client_utils` (text/media/forward/delete/search/get_messages_storage wrappers), `android_utils`, `ui.bulletin`, `ui.alert.AlertDialogBuilder` backed by native alert callbacks, `markdown_utils.parse_markdown`, `extera_utils.text_formatting`, `extera_utils.classes` and `hook_utils` explicit NotImplementedError stubs, `log_utils`, `file_utils` sandbox, `urllib.parse` subset, `typing`, `base64`, `uuid`, `re`, `collections`, `datetime`. `BasePlugin` hook_method/hook_all_methods/etc. fail explicitly instead of no-op.
- Ray background rewrite: fresh in-memory conversation without tools/Telegram context, bundled `RGPythonAPI.md` contract (updated with new APIs, migration rules and anti-stub rules), compiler-only Brython preflight with permission/signature/event/result checks, new-API/anti-stub/no-op detection, up to two diagnostic repairs, result saved disabled with new ID, local notification opens `raygram://plugins/<id>`. Failures/`UNSUPPORTED` show a localized alert directly when the app is active (or a localized notification with reason in background), with preflight messages translated (ru/uk/ar/en); Ray chat is not required to see the result. Source transfer confirmation; original plugin untouched.
- Metadata/import/export/update disables plugin, Safe Mode crash guard, runtime watchdog/timeouts.
- Real-plugin ports in `Docs/Examples/ported/`: forwards, own-msgs-deleter, rounder, screenshot-privacy (partial), corpus readall/clearurls/datetimer/paranoia/ipinfo, and `bot-login.UNSUPPORTED.md`.
- Corpus coverage tooling: `Tools/coverage/manifest.json` (62 plugins: 57 public + 5 user, metadata only), `run_coverage.py`, `report.json`. Current honest result: **8/62 (12.9%) successful ports, 1 partial, 1 unsupported, 52 not ported**; top blockers are Android method/field hooks and Java proxies (33) and embedded DEX (9); see report for missing APIs.

## Known limitations (do not silently fake these)

- Android Java reflection/Xposed/DEX, Java proxy classes, raw MTProto/Android controllers/TL request-response hooks, `.elyx`, Android View/custom drawable objects, Android media-editor hooks. `hook_utils` / `extera_utils.classes` and `BasePlugin.hook_*` raise explicit errors; `add_hook` logs unavailable.
- iOS cannot intercept/mask the screenshot frame before capture (only `on_screenshot` after the fact), cannot selectively hook native chat header/avatar/name/timestamp rendering from plugins, and cannot save a clean screenshot from a plugin; Screenshot Privacy port is partial and documented.
- Round video send sets Telegram `.instantRoundVideo` attributes; iOS host does not crop, mute or transcode arbitrary video. Photo/video thumbnails are not generated by the host for sandbox media (dimensions/duration come from options or picker metadata); media replacement in `edit_message` unavailable; `FilesController` unavailable.
- Multi-account isolation is only the selected-account alias `0` (`rg.accounts.selected()==0`, `list()==[0]`); plugins restart on account switch because runtime host binds one `AccountContext`.
- Request/update hooks (`add_hook`) only log unavailable; MVEL menu conditions ignored (Python conditions work); custom Android settings rows/views are replaced by declarative settings + native forms.
- Ray/model can only port behavior expressible through the iOS SDK; bot-login/session internals and embedded DEX cannot be ported. Corpus coverage is limited by Android-only plugins; do not inflate it with shells or by dropping hard plugins.
- `RGPluginsTests` and new Swift host paths have not been compiled/run on device in this pass (no Bazel/build permission).

## Verification (no Bazel build without explicit user request)

```bash
python3 -B Raygram/Features/Plugins/Tools/check_rewrites.py -v               # 9 JSC cases: preflight + examples + compat + ported preflight/smoke
python3 -B Raygram/Features/Plugins/Tools/probe_brython.py python            # 5 contexts, startup/RSS/hooks/tracebacks
python3 -B Raygram/Features/Plugins/Tools/probe_brython.py js
python3 -B Raygram/Features/Plugins/Tools/coverage/run_coverage.py           # corpus report + port preflight/smoke verification
xcrun swiftc -frontend -parse <modified swift files>                        # syntax only, not a build
```

Latest artifacts:
- `build/artifacts/Raygram-13.5-135019.ipa` — built before latest stdlib/media/menu changes; ZIP/resources/signature verified.
- `135019` uses fake-codesigning (local self-signed `Apple Distribution: Telegram FZ-LLC`) requiring re-sign for device install.
- Build command when explicitly authorized: `python3 -u build-system/Make/Make.py --overrideXcodeVersion build --configurationPath="build-system/appstore-configuration.json" --codesigningInformationPath=build-system/fake-codesigning --configuration=release_arm64 --buildNumber=<next>`. If signing identity is missing, ensure `~/Library/Keychains/temp.keychain-db` is in `security list-keychains` or run `build-system/Make/ImportCertificates.py --path build-system/fake-codesigning/certs`.

## Next work for agents

1. **Device verification of latest build/tests** (needs explicit build permission): `RGPluginsTests`, `RGRayTurnStateTests`; forms, Keychain, files sandbox, pickFile/pickPeer/notify/openProfile, real photo/video/round-video/audio sends, search/forward/pin/archive/mute/read, compat modules, async callbacks/spawn, imports, Safe Mode, proxy, CPU/RAM; Ray rewrite cancel/account switch/original preservation/notification routing.
2. **Corpus gap closure (honest):** 52 unported corpus plugins are mostly Android hooks/DEX; of the portable candidates, `genderlib`, `direct`, `speedtest`, `songlinker` need a decision on content licensing, HTML parser/async fetch, larger uploads/webpage metadata. Add generic iOS primitives only when they unlock whole categories, not single plugins; update manifest/report and regression tests.
3. **Media refinement:** generate video thumbnails/previews where possible, crop/mute/transcode round videos with AVFoundation if needed, consider larger media limits, and expose media replacement in `editMessage` if TelegramCore supports it.
4. **Multi-account isolation:** per-account plugin runtime/account index if required; keep host bound to the account context and preserve single-account behavior.
5. **Remaining extera modules:** deeper screenshot/header privacy primitives if iOS hooks become available, richer event contexts (webpage previews for composer, message author/time decoration fields if cross-module work is approved), Android-only modules stay explicit errors or `UNSUPPORTED`.

## Rules

- Read root `AGENTS.md`; never build/compile with Bazel unless user explicitly asks.
- Preserve `-warnings-as-errors`; update `BUILD` deps for any new imports.
- Do not modify `RayGram-old`; keep unrelated workspace changes untouched.
- Keep app free of plugin-specific hardcoding: add generic primitives, examples demonstrate composition.
