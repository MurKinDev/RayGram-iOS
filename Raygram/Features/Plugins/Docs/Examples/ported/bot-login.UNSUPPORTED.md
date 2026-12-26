# Bot Login — UNSUPPORTED on RayGram iOS

Source: `Bot Login.plugin` by `@kvucoPlugins`, version 1.4, ID `bot_login`.

## What it does on Android

The plugin embeds a DEX payload (`com.extera.plugins.botlogin.BotLoginCore`) and loads it
with `dalvik.system.InMemoryDexClassLoader`. Java-side code implements a "Log in as bot"
flow: it creates/uses a Telegram bot account from a BotFather API token, performs MTProto
authorization, stores the session and adds the account to the client. Its Python side only
loads the DEX and opens the native Android login page from settings.

## Why it cannot be ported as `.rgplug`

- iOS plugin runtime is JavaScriptCore + Brython. It has no Java VM, no DEX loader, no
  reflection and no Android `ApplicationLoader`/`jclass` bridge. The embedded payload cannot
  be executed or translated line-by-line on iOS.
- Logging in a bot account requires access to Telegram's MTProto authorization/session and
  account storage internals. RayGram's plugin host deliberately exposes only the selected
  account's peer/message operations. There is no generic primitive to create a new account
  session, and adding one would be an account/session security boundary, not a plugin API.
- A settings page that only shows the original text or logs "not available" would be a
  shell, not a port. That is forbidden by the project UI/porting rules.

## Verdict for Ray / coverage

`UNSUPPORTED: Bot Login embeds an Android DEX implementation of MTProto bot-account login;
RayGram iOS has no Java/DEX runtime and does not expose account/session creation to plugins.`

For users who need to call a bot, the generic primitives are available instead: the
[message-as-bot example](../bot-sender.rgplug) demonstrates a native form, Keychain secret
storage and HTTPS Bot API calls without any app-level bot-login code.
