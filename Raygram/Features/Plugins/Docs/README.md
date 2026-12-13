# RayGram JavaScript plugins

RayGram runs `.rgplug` files as JavaScript in JavaScriptCore. Use **RayGram → More → Plugins** to import a file, paste source, or download a plugin over HTTPS. You can also open a `.rgplug` from a chat or Files. RayGram shows the name, source information and requested permissions before installing. The plugin does not run until you explicitly enable it. Installing new code for an existing ID disables that plugin until you review it again.

## Write a plugin

Save plain UTF-8 JavaScript with metadata near the top. You can use `definePlugin({…})`, `module.exports`, or a plugin class. There is no DOM, Node.js or access to native objects and files. Android `.plugin` files from exteraGram are Python; port their behavior to JavaScript using this API rather than renaming the file.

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

`chatActionMenu` and `sendMenu` accept the same positions. A plugin that adds one item should use `top` or `bottom`.

### Permissions and behavior

| `@permissions` value | Allows |
| --- | --- |
| `network` | `fetch`, using RayGram's proxy policy. Requests use HTTPS and do not follow cross-origin redirects. SOCKS5 requires iOS 17 or newer to prevent direct fallback. Other active Telegram proxy types block requests. |
| `messages` | Read ordinary Telegram peers and messages via the bridge and subscribe to outgoing, incoming, edit and delete events. |
| `composer` | Read/replace the current draft and transform or cancel a normal chat send before it is enqueued. |
| `send`, `edit`, `delete` | Request the corresponding Telegram action. RayGram asks for confirmation before applying it. |
| `ui` | Present plugin prompts/bulletins, copy text, and open links or chats. |
| `menus` | Add actions to chat, message or send menus. Reading the message body or draft in a menu action additionally requires `messages` or `composer`, respectively. |
| `decorations` | Modify message presentation locally and request redraws. This does not change the message stored by Telegram. |

List multiple permissions separated by commas. Omit the field when using only local features such as logs, settings, storage and application lifecycle. IDs for peers/accounts are strings: do not convert them to `Number`. Message IDs include `peerId`, `namespace` and `id`. Entity offsets are UTF-16. Telegram update events are observations, not transactions or proof that a message arrived for the first time. The outgoing event reports local enqueue, not server delivery. Secret and protected chat content is excluded where the host can identify it.

`rg.settings.get(key, fallback)` reads settings; use the fallback for a row's declared default. `rg.storage` is private to each plugin ID and survives reloads. Both APIs return `false` when a write exceeds its quota or fails.

Write to `rg.storage` or `rg.settings` before asking for a redraw: a successful write invalidates the cached menu conditions and message decorations of that plugin, so the next menu or bubble layout sees the new state. `rg.ui.redrawMessage(peerId, namespace, id)` then re-runs `onMessageDecoration` for that message.

A menu item with a `condition` is shown while the condition is unknown: menus are built synchronously, before JavaScript can answer. The condition is evaluated when the menu opens and again when the item is tapped, so a stale visible item does nothing. Return a boolean (or a Promise of one) from `condition`.

Return a Promise from `onClick` when the handler awaits something — `return editNote(message);`, not `editNote(message);`. Without the `return` the runtime cannot track the work, and a rejection inside it is never reported. Keep handlers fast: a send proceeds without a late plugin result.

### Recovery and limitations

Only enable source you trust. JavaScriptCore contexts isolate plugin globals; they are not separate processes or a complete sandbox for code deliberately trying to exhaust CPU or memory. RayGram stops accepting work and revokes the plugin's bridges on an execution timeout; it cannot forcibly terminate every runaway JavaScript loop with public JavaScriptCore APIs. An interrupted plugin startup enables **Safe Mode** on the next launch. In Safe Mode you can inspect, disable, or remove a problematic plugin before turning Safe Mode off. A separate JavaScriptCore context does not imply App Store approval for distributing a client that loads external plugins.
