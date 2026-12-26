// Keep all Brython-version-specific APIs here. No user source is interpolated
// into JS. The existing Swift runtime owns hook discovery, grants and timeouts.
globalThis.__rgLoadPython = function (source, sdk, compat) {
    window._rgRegexOne = function (pattern, flags, text, start, sticky) {
        try {
            const re = new RegExp(pattern, flags + (sticky ? "y" : ""));
            re.lastIndex = Math.max(0, start || 0);
            const m = re.exec(text);
            if (!m) return null;
            const items = Array.from(m, value => value === undefined ? null : value);
            const named = m.groups ? Object.assign({}, m.groups) : null;
            return JSON.stringify({value: m[0], index: m.index, items: items, named: named, end: re.lastIndex});
        } catch (error) {
            return JSON.stringify({error: String(error && error.message || error)});
        }
    };
    window._rgRegexAll = function (pattern, flags, text) {
        try {
            const re = new RegExp(pattern, flags.indexOf("g") < 0 ? flags + "g" : flags);
            const result = [];
            let guard = 0;
            while (result.length < 10000 && guard < 20000) {
                guard++;
                const m = re.exec(text);
                if (!m) break;
                const items = Array.from(m, value => value === undefined ? null : value);
                const named = m.groups ? Object.assign({}, m.groups) : null;
                result.push({value: m[0], index: m.index, items: items, named: named});
                if (m[0] === "") re.lastIndex++;
            }
            return JSON.stringify(result);
        } catch (error) {
            return JSON.stringify({error: String(error && error.message || error)});
        }
    };
    const B = __BRYTHON__;
    const extra = compat || {};
    document.dispatchEvent = () => {};
    B.use_VFS = true;
    B.update_VFS({
        base_plugin: [".py", extra.base_plugin || "from raygram import BasePlugin, HookResult, HookStrategy, AppEvent, MenuItemData, MenuItemType, Logger", ["raygram"]],
        client_utils: [".py", extra.client_utils || "from raygram import rg\n", ["raygram"]],
        android_utils: [".py", extra.android_utils || "def log(data):\n    print(data)\ndef run_on_ui_thread(func, delay=0):\n    func()\n", []],
        log_utils: [".py", extra.log_utils || "def log(data):\n    print(data)\n", ["raygram"]],
        hook_utils: [".py", extra.hook_utils || "", []],
        markdown_utils: [".py", extra.markdown_utils || "", ["raygram", "json"]],
        urllib: [".py", "", [], 1],
        "urllib.parse": [".py", extra.urllib_parse || "", []],
        typing: [".py", extra.typing || "Any = object\n", []],
        base64: [".py", extra.base64 || "", []],
        uuid: [".py", extra.uuid || "", ["raygram"]],
        file_utils: [".py", extra.file_utils || "", ["raygram", "base64"]],
        re: [".py", extra.re || "def escape(value):\n    return str(value)\n", []],
        datetime: [".py", extra.datetime || "class datetime:\n    pass\n", []],
        collections: [".py", extra.collections || "class Counter(dict):\n    pass\n", []],
        ui: [".py", "from ui.settings import Header, Divider, Switch, Input, Selector, EditText, Text\n", [], 1],
        "ui.settings": [".py", "from raygram import Header, Divider, Switch, Input, Selector, EditText, Text", ["raygram"]],
        "ui.bulletin": [".py", extra.ui_bulletin || "class BulletinHelper:\n    @staticmethod\n    def show_info(text, *args, **kwargs):\n        pass\n", ["raygram"]],
        "ui.alert": [".py", extra.ui_alert || "", ["raygram"]],
        extera_utils: [".py", "", [], 1],
        "extera_utils.text_formatting": [".py", extra.extera_text_formatting || "def parse_text(text, parse_mode='Markdown', is_caption=False):\n    return {'message': str(text), 'entities': []}\n", ["raygram"]],
        "extera_utils.classes": [".py", extra.extera_classes || "", []],
        json: [".py", "from _json import loads, dumps, JSONDecodeError", ["_json"]]
    });

    function pythonError(error) {
        if (error && error.ob_type) {
            try { return new Error(B.error_trace(error)); } catch (_) {}
        }
        return error;
    }

    function settings(rows) {
        if (!Array.isArray(rows)) throw new TypeError("create_settings must return a list");
        return rows.slice(0, 64).map(row => {
            if (!B.is_dict(row)) throw new TypeError("Expected a settings dictionary");
            const result = Object.create(null);
            for (const [key, value] of B.dict_key_values(row)) {
                if (value === B.builtins.None) continue;
                if (key === "onChange" || key === "onClick" || key === "createSubScreen") {
                    result[key] = wrap(value, key === "createSubScreen" ? settings : () => undefined);
                } else {
                    result[key] = B.pyobj2structuredclone(value);
                }
            }
            return result;
        });
    }

    function wrap(method, convert) {
        return function (...args) {
            try {
                const value = B.$call(method, ...args.map(arg => B.structuredclone2pyobj(arg)));
                if (B.exact_type(value, B.coroutine)) {
                    if (convert === settings) throw new TypeError("Settings must be synchronous");
                    return B.promise(value).then(convert).catch(error => { throw pythonError(error); });
                }
                return convert(value);
            } catch (error) {
                throw pythonError(error);
            }
        };
    }

    try {
        const ignore = () => undefined;
        const spawn = rg.utils.spawn;
        rg.utils.spawn = function (fn) {
            try {
                const value = typeof fn === "function" ? fn() : fn;
                if (value !== null && value !== undefined && B.exact_type(value, B.coroutine)) {
                    B.promise(value).catch(error => {
                        try { rg.log("Background task: " + B.error_trace(error)); } catch (_) { rg.log("Background task failed"); }
                    });
                    return true;
                }
                if (value && typeof value.then === "function") {
                    value.catch(error => {
                        try { rg.log("Background task: " + String(error)); } catch (_) {}
                    });
                    return true;
                }
                return true;
            } catch (error) {
                try { rg.log("Background task: " + String(error)); } catch (_) {}
                return false;
            }
        };
        const menuAdd = rg.menu.add;
        rg.menu.add = function (item, action) {
            var wrappedAction = action === undefined || action === null ? action : wrap(action, ignore);
            var wrappedItem = item;
            if (item && typeof item === "object" && item.condition) {
                wrappedItem = Object.assign({}, item);
                wrappedItem.condition = wrap(item.condition, ignore);
            }
            return menuAdd(wrappedItem, wrappedAction);
        };
        const api = B.runPythonSource(sdk, "raygram");
        const module = B.runPythonSource(source, "plugin");
        const instance = B.$call(B.$getattr(api, "_resolve"), module);
        const plugin = {};
        const output = value => B.pyobj2structuredclone(value);
        function bind(name, convert = ignore, target = name) {
            const method = B.$getattr(instance, name, null);
            if (method !== null) plugin[target] = wrap(method, convert);
        }
        bind("on_plugin_load");
        bind("on_plugin_unload");
        bind("create_settings", settings);
        bind("on_will_send_text", output);
        if (!plugin.on_will_send_text && B.$getattr(instance, "on_send_message_hook", null)) {
            bind("_before_send", output, "on_will_send_text");
        }
        bind("on_send_message");
        bind("on_incoming_message");
        bind("on_message_edited");
        bind("on_message_deleted");
        bind("on_message_decoration", output);
        bind("on_screenshot");
        if (B.$getattr(instance, "on_app_event", null) !== null) {
            if (B.$getattr(instance, "_before_app_event", null) !== null) {
                bind("_before_app_event", ignore, "on_app_event");
            } else {
                bind("on_app_event");
            }
        }
        if (!Object.keys(plugin).length) throw new Error("No supported Python plugin methods found");
        definePlugin(plugin);
    } catch (error) {
        throw pythonError(error);
    }
};
