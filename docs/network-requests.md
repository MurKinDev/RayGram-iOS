# RayGram network requests

Scope: additional iOS client features in this source tree. This inventory comes from source review. It does not enumerate every Telegram data center, operating-system service, web page or destination supplied by a user, plugin or proxy. A server can observe request timing and the IP address of the connection it receives.

## Startup and foreground

RayGram loads its interface strings from the app bundle. Telegram language packs still use Telegram. The fork no longer requests GitHub announcements, WebApp login data, account registration dates or Swiftgram Pro status. It no longer sends receipts or DeviceCheck tokens to a fork backend. Older cached announcement and web settings fields are ignored. Telegram purchases, login notices and standard Telegram networking remain separate.

The mask catalog has no URL or signing keys. Local masks remain available. RayGram logging writes locally; the upstream automatic crash-report prompt is disabled in `AppDelegate.swift`. Users can still share diagnostics manually. This does not cover OS diagnostics or Telegram's own reporting.

## Feature traffic

| Trigger | Destination and data | Source |
|---|---|---|
| Translate text, a chat, a draft or recognized text | Telegram by default; Apple system translation where supported; Google only when selected with consent. Google receives text fragments and language parameters at `translate.googleapis.com` over HTTPS via `RGNetwork`. Automatic chat translation can process multiple messages. Rich messages use Telegram's separate translation API. | `RGMessagesPolicy`, `RGTranslationProviders`, `RGTranslationEngine`, `RGTranslationHooks` |
| Speech recognition and subtitles | Depending on the feature, Premium and local model availability, Telegram or Apple may process audio. Apple recognition can run on device when supported. | `RGSpeechRecognition`, `RGSubtitlesEngine` |
| Ray provider setup and chat | Configured provider URL, model requests, prompts and conversation context, optional authorization key. | `RayModels`, `RayOpenAIProvider` |
| Ray web search or page extraction | Selected search provider (`api.search.brave.com`, `api.tavily.com`, configured SearXNG, `search.parallel.ai`, `mcp.exa.ai`, `lite.duckduckgo.com`), reader fallback `r.jina.ai`, or a public URL requested for extraction. Sends the query, URL and response text; private/local targets and blocklisted hosts are refused. Uses `RayTransportPolicy`. | `RayWeb`, `RGRayRuntime` |
| VLESS connection and subscription refresh, including scheduled refreshes | User-selected server and subscription URL, which may contain a secret. Optional `x-hwid` installation ID and `x-device-os`. HTTP is accepted. A failed tunnel or its local proxy can lead to a direct retry. With MTProxy or a web proxy, manual refresh can go direct; automatic refresh waits. | `RGVlessNetwork`, `RGVlessController` |
| Plugin import or enabled plugin with network permission | HTTPS destinations on port 443. Plugin code chooses the request data; an enabled plugin can run on events. Consider the combination of message and network permissions before enabling it. | `RGPluginHTTPTransportImpl`, `RGPluginsHostBridges` |
| TikTok download | TikTok and its media hosts, including `tiktok.com`, `tiktokcdn.com`, regional CDNs and `tiktokv.com`. Link, post ID and media requests. | `RGTikTokLinks`, `RGTikTokClient` |
| Display website shortcut or import badge | The shortcut host can receive icon requests when displayed. Badge import requests the supplied image URL. | `RGSettingsShortcuts`, `RGBadgeGallery` |
| Source, invitation and project update links | `github.com/MurKinDev/RayGram-iOS` when opened. The App Store action opens the project page until a positive RayGram `appstore_id` is configured. No localization or settings downloads from this repository. | `RGSettingsDataScreens`, `Localizable.strings`, `AppDelegate` |

`RGNetwork` uses an ephemeral session, HTTPS and the configured proxy policy. Plugins, VLESS, TikTok and Ray providers have separate transports. A single proxy guarantee across all of them would be inaccurate. Build dependencies such as the Watch TDLib package are fetched by development tools.

## Verification

Run `python3 build-system/check_raygram_network.py` after merging upstream changes. It checks known legacy references, source links and Google routing statically. For release testing, capture traffic on a clean install and an upgrade, then check login, foreground, language changes, translation with each provider and failed requests, and subscription refresh with and without a proxy. Use test data and redact request URLs, headers and bodies.
