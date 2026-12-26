import Foundation
import JavaScriptCore

/// Pure-JS prelude injected into every plugin's `JSContext` before user code runs.
/// Provides `URLSearchParams`, `URL` (lightweight), `module`/`exports`, `BasePlugin`,
/// `ui.settings.*` factories (compatible with exteraGram-style declarative settings),
/// and safe `Promise` helpers.
enum RGPluginPolyfills {
    static let preludeScript: String = #"""
    (function(global) {
        "use strict";

        // CommonJS-compatible module/exports + registerPlugin helper
        var __module = { exports: {} };
        global.module = __module;
        global.exports = __module.exports;
        global.__rgRegisteredPlugin = null;

        global.definePlugin = function(plugin) {
            global.__rgRegisteredPlugin = plugin;
            return plugin;
        };
        global.registerPlugin = global.definePlugin;

        // Optional BasePlugin class for exteraGram-style OOP plugins
        global.BasePlugin = class BasePlugin {};

        global.__rgBuildBridge = function(host, access, log, uuid, setTimer, clearTimer, addHook, addMenu, removeMenu, encode, decode, metadata) {
            var stringify = JSON.stringify.bind(JSON);
            var parse = JSON.parse.bind(JSON);
            var slice = Function.call.bind(Array.prototype.slice);
            var sync = function(operation, key, value) {
                var result = access(operation, key == null ? "" : String(key), value === undefined ? "null" : stringify(value));
                return result == null ? null : parse(result);
            };
            var native = function(operation) {
                return function() {
                    var args = slice(arguments);
                    var callback = args.pop();
                    host(operation, stringify(args), callback);
                };
            };
            var async = function(operation) {
                return function() {
                    var args = stringify(slice(arguments));
                    return new Promise(function(resolve, reject) {
                        host(operation, args, function(error, value) {
                            if (error) reject(new Error(error));
                            else resolve(value);
                        });
                    });
                };
            };
            Object.freeze(metadata.permissions);
            global.rg = {
                __nativeLog: log,
                __nativeUUID: uuid,
                __nativeFetch: native("fetch"),
                plugin: Object.freeze(metadata),
                settings: {
                    get: function(key, fallback) { var value = sync("settings.get", key); return value == null ? fallback : value; },
                    set: function(key, value) { return sync("settings.set", key, value) === true; },
                    remove: function(key) { return sync("settings.set", key, null) === true; },
                    all: function() { return sync("settings.all") || {}; }
                },
                files: {
                    readText: function(path, fallback) { var value = sync("files.readText", path); return value == null ? fallback : value; },
                    writeText: function(path, text) { return sync("files.writeText", path, String(text)) === true; },
                    readBase64: function(path) { return sync("files.readBase64", path); },
                    writeBase64: function(path, data) { return sync("files.writeBase64", path, String(data)) === true; },
                    list: function(path) { return sync("files.list", path); },
                    remove: function(path) { return sync("files.remove", path) === true; },
                    exists: function(path) { return sync("files.exists", path) === true; },
                    mkdir: function(path) { return sync("files.mkdir", path) === true; }
                },
                secrets: {
                    get: function(key, fallback) { var value = sync("secrets.get", key); return value == null ? fallback : value; },
                    set: function(key, value) { return sync("secrets.set", key, value) === true; },
                    remove: function(key) { return sync("secrets.set", key, null) === true; },
                    clear: function() { return sync("secrets.clear") === true; }
                },
                storage: {
                    get: function(key, fallback) { var value = sync("storage.get", key); return value == null ? fallback : value; },
                    set: function(key, value) { return sync("storage.set", key, value) === true; },
                    remove: function(key) { return sync("storage.set", key, null) === true; },
                    keys: function() { return sync("storage.keys") || []; },
                    clear: function() { return sync("storage.clear") === true; }
                },
                hooks: { on: function(kind, callback) { return addHook(String(kind), callback); } },
                menu: {
                    add: function(item, action) { return addMenu(stringify(item), action || item.onClick, item.condition); },
                    remove: function(id) { return removeMenu(String(id)); }
                },
                ui: {
                    __alert: native("ui.alert"),
                    __prompt: native("ui.prompt"),
                    __actionSheet: native("ui.actionSheet"),
                    bulletin: async("ui.bulletin"),
                    copyToClipboard: async("ui.copyToClipboard"),
                    openURL: async("ui.openURL"),
                    openChat: async("ui.openChat"),
                    __presentForm: native("ui.presentForm"),
                    __pickFile: native("ui.pickFile"),
                    __pickPeer: native("ui.pickPeer"),
                    __notify: native("ui.notify"),
                    __openProfile: native("ui.openProfile"),
                    replaceComposerText: async("ui.replaceComposerText"),
                    redrawMessage: async("ui.redrawMessage"),
                    redrawAllMessages: async("ui.redrawAllMessages"),
                    reloadSettings: async("ui.reloadSettings")
                },
                telegram: {
                    __getSelf: native("telegram.getSelf"),
                    __getPeer: native("telegram.getPeer"),
                    __resolveUsername: native("telegram.resolveUsername"),
                    __getMessage: native("telegram.getMessage"),
                    __searchMessages: native("telegram.searchMessages"),
                    __sendMessage: native("telegram.sendMessage"),
                    __sendFile: native("telegram.sendFile"),
                    __sendMedia: native("telegram.sendMedia"),
                    __forwardMessages: native("telegram.forwardMessages"),
                    __editMessage: native("telegram.editMessage"),
                    __deleteMessages: native("telegram.deleteMessages"),
                    __pinMessage: native("telegram.pinMessage"),
                    __archiveChat: native("telegram.archiveChat"),
                    __setMuted: native("telegram.setMuted"),
                    __markChatRead: native("telegram.markChatRead"),
                    __markAllChatsRead: native("telegram.markAllChatsRead"),
                    __exportMessageLink: native("telegram.exportMessageLink")
                },
                accounts: {
                    selected: function() { var value = sync("accounts.selected"); return value == null ? 0 : value; },
                    list: function() { return sync("accounts.list") || [0]; }
                },
                format: { parseMarkdown: function(text) { return sync("format.parseMarkdown", text); } },
                __language: function() { var value = sync("utils.language"); return typeof value === "string" ? value : "en"; }
            };
            function timer(repeating) {
                return function(callback, delay) {
                    if (typeof callback !== "function") throw new TypeError("Expected timer callback");
                    var args = slice(arguments, 2);
                    return setTimer(function() { return callback.apply(undefined, args); }, Number(delay) || 0, repeating);
                };
            }
            global.setTimeout = timer(false);
            global.setInterval = timer(true);
            global.clearTimeout = global.clearInterval = clearTimer;
            global.btoa = function(value) {
                var result = encode(String(value));
                if (result == null) throw new TypeError("Invalid base64 input");
                return result;
            };
            global.atob = function(value) {
                var result = decode(String(value).replace(/[\t\n\f\r ]/g, ""));
                if (result == null) throw new TypeError("Invalid base64 input");
                return result;
            };
            delete global.__rgBuildBridge;
        };

        // Lightweight URLSearchParams
        if (typeof global.URLSearchParams === "undefined") {
            global.URLSearchParams = class URLSearchParams {
                constructor(init) {
                    this._entries = [];
                    if (typeof init === "string") {
                        var s = init.charAt(0) === "?" ? init.slice(1) : init;
                        if (s.length > 0) {
                            var parts = s.split("&");
                            for (var i = 0; i < parts.length; i++) {
                                var idx = parts[i].indexOf("=");
                                if (idx === -1) {
                                    this._entries.push([decodeURIComponent(parts[i].replace(/\+/g, " ")), ""]);
                                } else {
                                    this._entries.push([
                                        decodeURIComponent(parts[i].slice(0, idx).replace(/\+/g, " ")),
                                        decodeURIComponent(parts[i].slice(idx + 1).replace(/\+/g, " "))
                                    ]);
                                }
                            }
                        }
                    } else if (init && typeof init === "object") {
                        var keys = Object.keys(init);
                        for (var j = 0; j < keys.length; j++) {
                            this._entries.push([String(keys[j]), String(init[keys[j]])]);
                        }
                    }
                }
                append(key, value) { this._entries.push([String(key), String(value)]); }
                set(key, value) {
                    var k = String(key);
                    var v = String(value);
                    var replaced = false;
                    var out = [];
                    for (var i = 0; i < this._entries.length; i++) {
                        if (this._entries[i][0] === k) {
                            if (!replaced) {
                                out.push([k, v]);
                                replaced = true;
                            }
                        } else {
                            out.push(this._entries[i]);
                        }
                    }
                    if (!replaced) out.push([k, v]);
                    this._entries = out;
                }
                get(key) {
                    var k = String(key);
                    for (var i = 0; i < this._entries.length; i++) {
                        if (this._entries[i][0] === k) return this._entries[i][1];
                    }
                    return null;
                }
                getAll(key) {
                    var k = String(key);
                    var res = [];
                    for (var i = 0; i < this._entries.length; i++) {
                        if (this._entries[i][0] === k) res.push(this._entries[i][1]);
                    }
                    return res;
                }
                has(key) { return this.get(key) !== null; }
                delete(key) {
                    var k = String(key);
                    this._entries = this._entries.filter(function(e) { return e[0] !== k; });
                }
                toString() {
                    return this._entries.map(function(e) {
                        return encodeURIComponent(e[0]) + "=" + encodeURIComponent(e[1]);
                    }).join("&");
                }
            };
        }

        // Lightweight URL
        if (typeof global.URL === "undefined") {
            global.URL = class URL {
                constructor(urlStr, base) {
                    var full = String(urlStr);
                    if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//.test(full)) {
                        var b = String(base).replace(/\/+$/, "");
                        full = full.charAt(0) === "/" ? b + full : b + "/" + full;
                    }
                    var m = full.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#]+)([^?#]*)(\?[^#]*)?(#.*)?$/);
                    if (!m) {
                        throw new TypeError("Invalid URL: " + full);
                    }
                    this.protocol = m[1].toLowerCase();
                    this.host = m[2];
                    var hp = this.host.split(":");
                    this.hostname = hp[0];
                    this.port = hp[1] || "";
                    this.pathname = m[3] || "/";
                    this.search = m[4] || "";
                    this.hash = m[5] || "";
                    this.origin = this.protocol + "//" + this.host;
                    this.searchParams = new global.URLSearchParams(this.search);
                }
                get href() {
                    var q = this.searchParams.toString();
                    return this.origin + this.pathname + (q ? "?" + q : "") + this.hash;
                }
                toString() { return this.href; }
            };
        }

        // Format console arguments safely (handles circular objects)
        global.__rgFormatArgs = function(args) {
            var seen = [];
            var parts = [];
            for (var i = 0; i < args.length; i++) {
                var v = args[i];
                if (typeof v === "string") {
                    parts.push(v);
                } else if (v instanceof Error) {
                    parts.push((v.name || "Error") + ": " + v.message + (v.stack ? "\n" + v.stack : ""));
                } else if (v === null || v === undefined || typeof v !== "object") {
                    parts.push(String(v));
                } else {
                    try {
                        seen = [];
                        parts.push(JSON.stringify(v, function(_k, val) {
                            if (val && typeof val === "object") {
                                if (seen.indexOf(val) !== -1) return "[Circular]";
                                seen.push(val);
                            }
                            return val;
                        }));
                    } catch (e) {
                        parts.push(String(v));
                    }
                }
            }
            return parts.join(" ");
        };
    })(this);
    """#

    /// Helper injected after `rg` native bridges are attached, creating `rg.ui.settings`, `console`,
    /// `fetch`, `rg.utils.sleep`, and plugin entry resolution.
    static let postBridgeScript: String = #"""
    (function(global) {
        "use strict";
        var rg = global.rg;
        global.raygram = rg;

        // Console bridge
        global.console = {
            log: function() { rg.__nativeLog("info", global.__rgFormatArgs(arguments)); },
            info: function() { rg.__nativeLog("info", global.__rgFormatArgs(arguments)); },
            debug: function() { rg.__nativeLog("debug", global.__rgFormatArgs(arguments)); },
            warn: function() { rg.__nativeLog("warn", global.__rgFormatArgs(arguments)); },
            error: function() { rg.__nativeLog("error", global.__rgFormatArgs(arguments)); }
        };

        rg.log = function() {
            rg.__nativeLog("info", global.__rgFormatArgs(arguments));
        };

        // Declarative settings constructors (exteraGram-compatible + ergonomic JS objects)
        rg.ui.settings = {
            Header: function(opts) {
                var o = (typeof opts === "string") ? { text: opts } : (opts || {});
                return { type: "header", text: o.text || o.title || "" };
            },
            Switch: function(opts) {
                var o = opts || {};
                return {
                    type: "switch",
                    key: o.key || "",
                    text: o.text || o.title || "",
                    subtext: o.subtext || o.subtitle || null,
                    default: Boolean(o.default),
                    icon: o.icon || null,
                    onChange: o.onChange || o.on_change || null
                };
            },
            Selector: function(opts) {
                var o = opts || {};
                return {
                    type: "selector",
                    key: o.key || "",
                    text: o.text || o.title || "",
                    subtext: o.subtext || o.subtitle || null,
                    default: (typeof o.default === "number") ? o.default : 0,
                    items: Array.isArray(o.items) ? o.items : [],
                    icon: o.icon || null,
                    onChange: o.onChange || o.on_change || null
                };
            },
            Input: function(opts) {
                var o = opts || {};
                return {
                    type: "input",
                    key: o.key || "",
                    text: o.text || o.title || "",
                    subtext: o.subtext || o.subtitle || null,
                    hint: o.hint || o.placeholder || "",
                    default: (o.default !== undefined && o.default !== null) ? String(o.default) : "",
                    icon: o.icon || null,
                    onChange: o.onChange || o.on_change || null
                };
            },
            EditText: function(opts) {
                var o = opts || {};
                return {
                    type: "editText",
                    key: o.key || "",
                    text: o.text || o.title || o.hint || "",
                    hint: o.hint || o.placeholder || "",
                    default: (o.default !== undefined && o.default !== null) ? String(o.default) : "",
                    multiline: Boolean(o.multiline),
                    maxLength: (typeof o.maxLength === "number") ? o.maxLength : 512,
                    onChange: o.onChange || o.on_change || null
                };
            },
            Text: function(opts) {
                var o = opts || {};
                return {
                    type: "text",
                    text: o.text || o.title || "",
                    subtext: o.subtext || o.subtitle || null,
                    icon: o.icon || null,
                    accent: Boolean(o.accent),
                    red: Boolean(o.red || o.destructive),
                    onClick: o.onClick || o.on_click || null,
                    createSubScreen: o.createSubScreen || o.create_sub_fragment || null
                };
            },
            Divider: function(opts) {
                var o = (typeof opts === "string") ? { text: opts } : (opts || {});
                return { type: "divider", text: o.text || null };
            }
        };

        // Promise-based fetch() wrapper over native HTTP transport
        global.fetch = function(input, init) {
            var url = (input && typeof input === "object" && input.href) ? input.href : String(input);
            var opts = init || {};
            var method = opts.method ? String(opts.method).toUpperCase() : "GET";
            var headers = {};
            if (opts.headers && typeof opts.headers === "object") {
                var keys = Object.keys(opts.headers);
                for (var i = 0; i < keys.length; i++) {
                    headers[keys[i]] = String(opts.headers[keys[i]]);
                }
            }
            var body = null;
            if (opts.body !== undefined && opts.body !== null) {
                body = (typeof opts.body === "string") ? opts.body : JSON.stringify(opts.body);
            }
            var timeout = (typeof opts.timeout === "number") ? opts.timeout : 30;
            return new Promise(function(resolve, reject) {
                rg.__nativeFetch(url, method, headers, body, timeout, function(err, res) {
                    if (err) {
                        reject(new Error(String(err)));
                        return;
                    }
                    var bodyText = res.body || "";
                    resolve({
                        ok: res.status >= 200 && res.status < 300,
                        status: res.status,
                        statusText: res.statusText || "",
                        headers: res.headers || {},
                        text: function() { return Promise.resolve(bodyText); },
                        json: function() {
                            return new Promise(function(resJson, rejJson) {
                                try {
                                    resJson(JSON.parse(bodyText));
                                } catch (e) {
                                    rejJson(e);
                                }
                            });
                        }
                    });
                });
            });
        };

        // Wrap callback-style native methods into clean Promises
        function promisify(fn) {
            return function() {
                var args = Array.prototype.slice.call(arguments);
                return new Promise(function(resolve, reject) {
                    args.push(function(err, value) {
                        if (err) {
                            reject(new Error(String(err)));
                        } else {
                            resolve(value);
                        }
                    });
                    fn.apply(null, args);
                });
            };
        }

        rg.ui.alert = promisify(rg.ui.__alert);
        rg.ui.confirm = function(opts) {
            var o = opts || {};
            return rg.ui.alert({
                title: o.title || null,
                message: o.message || "",
                buttons: [
                    { id: "cancel", title: o.cancelText || "Cancel", style: "cancel" },
                    { id: "confirm", title: o.confirmText || "OK", style: o.destructive ? "destructive" : "default" }
                ]
            }).then(function(choice) {
                return choice === "confirm";
            });
        };
        rg.ui.prompt = promisify(rg.ui.__prompt);
        rg.ui.actionSheet = promisify(rg.ui.__actionSheet);
        rg.ui.presentForm = promisify(rg.ui.__presentForm);
        rg.ui.pickFile = promisify(rg.ui.__pickFile);
        rg.ui.pickPeer = promisify(rg.ui.__pickPeer);
        rg.ui.notify = promisify(rg.ui.__notify);

        rg.telegram.getSelf = promisify(rg.telegram.__getSelf);
        rg.telegram.getPeer = promisify(rg.telegram.__getPeer);
        rg.telegram.resolveUsername = promisify(rg.telegram.__resolveUsername);
        rg.telegram.getMessage = promisify(rg.telegram.__getMessage);
        rg.telegram.searchMessages = promisify(rg.telegram.__searchMessages);
        rg.telegram.sendMessage = promisify(rg.telegram.__sendMessage);
        rg.telegram.sendFile = promisify(rg.telegram.__sendFile);
        rg.telegram.sendMedia = promisify(rg.telegram.__sendMedia);
        rg.telegram.forwardMessages = promisify(rg.telegram.__forwardMessages);
        rg.telegram.editMessage = promisify(rg.telegram.__editMessage);
        rg.telegram.deleteMessages = promisify(rg.telegram.__deleteMessages);
        rg.telegram.pinMessage = promisify(rg.telegram.__pinMessage);
        rg.telegram.archiveChat = promisify(rg.telegram.__archiveChat);
        rg.telegram.setMuted = promisify(rg.telegram.__setMuted);
        rg.telegram.markChatRead = promisify(rg.telegram.__markChatRead);
        rg.telegram.markAllChatsRead = promisify(rg.telegram.__markAllChatsRead);
        rg.telegram.exportMessageLink = promisify(rg.telegram.__exportMessageLink);

        function withMediaType(type, method) {
            return function(peerId, relativePath, options) {
                var merged = {};
                if (options && typeof options === "object") {
                    var keys = Object.keys(options);
                    for (var i = 0; i < keys.length; i++) merged[keys[i]] = options[keys[i]];
                }
                merged.mediaType = type;
                return rg.telegram[method](peerId, relativePath, merged);
            };
        }
        rg.telegram.sendPhoto = withMediaType("photo", "sendMedia");
        rg.telegram.sendVideo = withMediaType("video", "sendMedia");
        rg.telegram.sendAudio = withMediaType("audio", "sendMedia");
        rg.telegram.sendVoice = withMediaType("voice", "sendMedia");
        rg.telegram.sendDocument = withMediaType("document", "sendMedia");

        rg.ui.openProfile = promisify(rg.ui.__openProfile);

        rg.utils = {
            sleep: function(ms) {
                return new Promise(function(resolve) {
                    global.setTimeout(resolve, Math.max(0, Number(ms) || 0));
                });
            },
            uuid: function() {
                return rg.__nativeUUID();
            },
            language: function() {
                return rg.__language();
            },
            toJSON: function(value) {
                return JSON.stringify(value === undefined ? null : value);
            },
            spawn: function(task) {
                try {
                    var value = (typeof task === "function") ? task() : task;
                    if (value && typeof value.then === "function") {
                        value.catch(function(error) {
                            try { rg.__nativeLog("error", "Background task: " + String(error)); } catch (_) {}
                        });
                    }
                    return true;
                } catch (error) {
                    try { rg.__nativeLog("error", "Background task: " + String(error)); } catch (_) {}
                    return false;
                }
            }
        };

        rg.__background = function(value) {
            try {
                Promise.resolve(value).catch(function(error) {
                    try {
                        if (rg.__nativeLog) {
                            rg.__nativeLog("error", "Background task: " + String(error));
                        }
                    } catch (_) {}
                });
            } catch (_) {}
        };

        // Resolve the active plugin instance after evaluating the user's script
        global.__rgResolvePluginInstance = function() {
            var candidate = global.__rgRegisteredPlugin;
            if (!candidate && global.module && global.module.exports) {
                var exp = global.module.exports;
                if (exp && (typeof exp === "function" || Object.keys(exp).length > 0)) {
                    candidate = exp;
                }
            }
            if (typeof candidate === "function") {
                try {
                    candidate = new candidate();
                } catch (e) {
                    throw e;
                }
            }
            if (!candidate || typeof candidate !== "object") {
                candidate = {};
                if (typeof global.onLoad === "function") candidate.onLoad = global.onLoad;
                if (typeof global.onUnload === "function") candidate.onUnload = global.onUnload;
                if (typeof global.createSettings === "function") candidate.createSettings = global.createSettings;
                if (typeof global.onSendMessage === "function") candidate.onSendMessage = global.onSendMessage;
                if (typeof global.onWillSendText === "function") candidate.onWillSendText = global.onWillSendText;
                if (typeof global.onIncomingMessage === "function") candidate.onIncomingMessage = global.onIncomingMessage;
                if (typeof global.onMessageEdited === "function") candidate.onMessageEdited = global.onMessageEdited;
                if (typeof global.onMessageDeleted === "function") candidate.onMessageDeleted = global.onMessageDeleted;
                if (typeof global.onMessageDecoration === "function") candidate.onMessageDecoration = global.onMessageDecoration;
                if (typeof global.onAppEvent === "function") candidate.onAppEvent = global.onAppEvent;
            }
            global.__rgActivePluginInstance = candidate;
            return candidate;
        };
    })(this);
    """#
}
