// Only used for Ray answers in a temporary JSContext without a host bridge.
// py2js checks syntax and scope rules. Never evaluate its output or load a plugin.
globalThis.__rgCheckPython = function (source, sdk, pluginID, permissions) {
    const B = __BRYTHON__, A = B.ast;
    const issues = new Set();
    const report = (node, message) => {
        if (issues.size < 8) issues.add(`Line ${node.lineno || 1}: ${message}`);
    };
    const functionDef = n => n instanceof A.FunctionDef || n instanceof A.AsyncFunctionDef;
    const path = n => n instanceof A.Name ? n.id :
        n instanceof A.Attribute ? path(n.value) + "." + n.attr : "";
    const literal = n => n instanceof A.Constant ? n.value : undefined;
    const isLiteral = n => {
        if (n instanceof A.Constant) return true;
        if (n instanceof A.UnaryOp) return isLiteral(n.operand);
        if (n instanceof A.List || n instanceof A.Tuple || n instanceof A.Set) return n.elts.every(isLiteral);
        if (n instanceof A.Dict) return n.keys.every(k => k === null || isLiteral(k)) && n.values.every(isLiteral);
        return false;
    };
    const positional = fn => [...fn.args.posonlyargs, ...fn.args.args].map(a => a.arg);
    const requireGrant = (node, grant) => {
        if (grant && !permissions.includes(grant)) report(node, `Missing # @permissions ${grant}`);
    };
    // Visit ASDL fields only: Brython attaches cyclic parent and arena pointers.
    function walk(node, visit, parent) {
        if (!node || !node.constructor._fields) return;
        if (visit(node, parent) === false) return;
        for (const key of node.constructor._fields) {
            const value = node[key];
            if (Array.isArray(value)) {
                for (const child of value) walk(child, visit, node);
            } else walk(value, visit, node);
        }
    }

    let tree;
    try {
        tree = B.py2js({src: source, filename: "plugin.py"}, "plugin", "plugin", B.builtins_scope)._ast;
    } catch (error) {
        return `Line ${error.lineno || 1}: ${error.msg || error.message || "Invalid Python syntax"}`;
    }

    const factories = ["Header", "Divider", "Switch", "Input", "Selector", "EditText", "Text"];
    const exports = new Set(["BasePlugin", "rg", "fetch", "HookResult", "HookStrategy", "AppEvent", "MenuItemData", "MenuItemType", "Logger", ...factories]);
    const moduleExports = new Map([
        ["raygram", exports],
        ["ui.settings", new Set(factories)],
        ["base_plugin", new Set(["BasePlugin", "HookResult", "HookStrategy", "AppEvent", "MenuItemData", "MenuItemType", "Logger"])],
        ["ui.bulletin", new Set(["BulletinHelper"])],
        ["ui.alert", new Set(["AlertDialogBuilder", "AlertDialog"])],
        ["extera_utils.text_formatting", new Set(["parse_text"])],
        ["markdown_utils", new Set(["parse_markdown"])],
        ["client_utils", null],
        ["android_utils", null],
        ["log_utils", null],
        ["file_utils", null],
        ["urllib.parse", null],
        ["re", null],
        ["datetime", null],
        ["collections", null],
        ["typing", null]
    ]);
    const androidOnlyModules = new Set(["hook_utils", "extera_utils.classes", "java", "android", "org", "dalvik", "com", "androidx"]);
    const importModules = new Set(["math", "json", "typing", "base64", "uuid", "re", "datetime", "collections", "raygram", "client_utils", "android_utils", "log_utils", "base_plugin", "markdown_utils", "urllib", "urllib.parse", "ui", "ui.settings", "ui.bulletin", "ui.alert", "extera_utils", "extera_utils.text_formatting", "file_utils"]);
    const imports = new Set();
    const compatGrants = { send_text: "send", send_message: "send", send_media: "send", send_photo: "send", send_document: "send", send_video: "send", send_audio: "send", forward_messages: "send", get_messages_storage: "manage", edit_message: "edit", write_file: "files", read_file: "files", write_file_bytes: "files", read_file_bytes: "files", delete_file: "files", ensure_dir_exists: "files", list_dir: "files" };
    const moduleGrants = { "ui.bulletin": "ui", "ui.alert": "ui" };
    const compatFileSends = new Set(["send_media", "send_photo", "send_document", "send_video", "send_audio"]);
    function checkImport(n) {
        const names = [];
        if (n instanceof A.ImportFrom) {
            const moduleName = n.module || "";
            if (n.level || androidOnlyModules.has(moduleName.split(".")[0]) || !moduleExports.has(moduleName)) {
                report(n, androidOnlyModules.has(moduleName.split(".")[0]) ? `Unsupported import from ${moduleName} (Android-only API)` : `Unsupported import from ${moduleName}`);
                return names;
            }
            if (moduleGrants[moduleName]) requireGrant(n, moduleGrants[moduleName]);
            const allowed = moduleExports.get(moduleName);
            for (const item of n.names) {
                if (item.name === "*") {
                    if (allowed === null) continue;
                    report(n, `Import explicit names from ${moduleName}`);
                    continue;
                }
                if (allowed !== null && !allowed.has(item.name)) report(n, `Unsupported import ${moduleName}.${item.name}`);
                imports.add(item.name);
                const local = item.asname || item.name;
                names.push(local);
                if (compatGrants[item.name]) {
                    compatGrants[local] = compatGrants[item.name];
                    if (compatFileSends.has(item.name)) compatFileSends.add(local);
                }
            }
        } else if (n instanceof A.Import) {
            for (const item of n.names) {
                const root = item.name.split(".")[0];
                if (androidOnlyModules.has(root)) {
                    report(n, `Unsupported import ${item.name} (Android-only API)`);
                } else if (!importModules.has(item.name) && !importModules.has(root)) {
                    report(n, `Unsupported import ${item.name}`);
                }
                if (moduleGrants[item.name]) requireGrant(n, moduleGrants[item.name]);
                imports.add(root);
                names.push(item.asname || root);
            }
        }
        return names;
    }
    const classes = [];
    const meta = new Map();
    for (const n of tree.body) {
        if (n instanceof A.ImportFrom || n instanceof A.Import) {
            checkImport(n);
        } else if (n instanceof A.Assign) {
            for (const target of n.targets) {
                const name = path(target);
                if (!["__id__", "__name__", "__version__"].includes(name)) {
                    if (!(target instanceof A.Name) || !isLiteral(n.value)) report(n, "Keep executable statements inside plugin methods");
                    continue;
                }
                const value = literal(n.value);
                if (meta.has(name) || typeof value !== "string" || !value.trim()) report(n, `Declare ${name} once as a nonempty string`);
                meta.set(name, value);
            }
        } else if (n instanceof A.AnnAssign) {
            if (!isLiteral(n.value)) report(n, "Keep executable statements inside plugin methods");
        } else if (n instanceof A.ClassDef) {
            classes.push(n);
        } else if (!functionDef(n) && !(n instanceof A.Expr && typeof literal(n.value) === "string")) {
            report(n, "Move executable statements into plugin methods");
        }
    }
    for (const name of ["__id__", "__name__", "__version__"]) {
        if (!meta.has(name)) report(tree, `Missing ${name} string assignment`);
    }
    if (meta.get("__id__") !== pluginID) report(tree, `Use __id__ = "${pluginID}"`);
    const cls = classes[0];
    if (classes.length !== 1 || cls.bases.length !== 1 || path(cls.bases[0]) !== "BasePlugin" ||
        cls.decorator_list.length || !imports.has("BasePlugin")) {
        report(cls || tree, "Import BasePlugin from raygram or base_plugin and define exactly one class Plugin(BasePlugin)");
        return [...issues].join("\n");
    }

    // Derive Python positional, keyword-only and default arguments from the shipped SDK.
    const signatures = new Map();
    for (const n of B.pythonToAST(sdk, "raygram.py").body) {
        if (functionDef(n) && factories.includes(n.name)) signatures.set(n.name, n);
        if (n instanceof A.ClassDef && n.name === "BasePlugin") {
            for (const method of n.body.filter(functionDef)) {
                if (!method.name.startsWith("_")) signatures.set("self." + method.name, method);
            }
        }
    }
    const methods = new Map();
    const referenced = new Set();
    walk(cls, n => {
        if (n instanceof A.Attribute && path(n.value) === "self") referenced.add(n.attr);
    });
    const hooks = new Map([
        ["on_plugin_load", null], ["on_plugin_unload", null], ["create_settings", null],
        ["on_app_event", null], ["on_screenshot", null], ["on_will_send_text", "composer"], ["on_send_message", "messages"],
        ["on_incoming_message", "messages"], ["on_message_edited", "messages"],
        ["on_message_deleted", "messages"], ["on_message_decoration", "decorations"]
    ]);
    let implemented = false;
    const isLogStubStatement = s => {
        if (s instanceof A.Expr && (s.value instanceof A.Constant || s.value instanceof A.Name && (s.value.id === "..." || s.value.id === "Ellipsis"))) return true;
        if (!(s instanceof A.Expr)) return false;
        const call = s.value;
        if (!(call instanceof A.Call)) return false;
        const target = path(call.func);
        return target === "print" || target === "self.log" || target === "log" || target.startsWith("self.logger.");
    };
    const meaningfulStatement = s => !(
        s instanceof A.Pass || s instanceof A.Raise ||
        s instanceof A.Return && (!s.value || literal(s.value) === B.builtins.None) ||
        isLogStubStatement(s)
    );
    const legacyHooks = new Map([
        ["on_send_message_hook", 3], ["on_update_hook", 4],
        ["on_updates_hook", 4], ["pre_request_hook", 4], ["post_request_hook", 5]
    ]);
    for (const fn of cls.body.filter(functionDef)) {
        const name = fn.name;
        if (methods.has(name)) report(fn, `Duplicate method ${name}`);
        methods.set(name, fn);
        signatures.set("self." + name, fn);
        if (name === "__init__") {
            if (positional(fn).length > 1 || fn.args.kwonlyargs.length) report(fn, "__init__ must be callable with no arguments");
        }
        if (legacyHooks.has(name)) {
            if (positional(fn).length !== legacyHooks.get(name) || fn.decorator_list.length) {
                report(fn, `Expected ${name} with ${legacyHooks.get(name) - 1} arguments`);
            }
            if (name === "on_send_message_hook") requireGrant(fn, "composer");
            if (fn.body.some(meaningfulStatement)) implemented = true;
            continue;
        }
        if (!hooks.has(name)) {
            if (!referenced.has(name) && (name.startsWith("on_") || /^(on[A-Z]|createSettings)/.test(name))) {
                report(fn, `Unknown hook ${name}; use a documented hook or rename the helper`);
            }
            continue;
        }
        const takesEvent = !["on_plugin_load", "on_plugin_unload", "create_settings"].includes(name);
        if (positional(fn)[0] !== "self" || positional(fn).length !== (takesEvent ? 2 : 1) ||
            fn.args.kwonlyargs.length || fn.args.vararg || fn.args.kwarg || fn.decorator_list.length) {
            report(fn, `Expected ${name}(self${takesEvent ? ", event" : ""}) without decorators`);
        }
        if (fn instanceof A.AsyncFunctionDef && ["on_plugin_unload", "create_settings"].includes(name)) {
            report(fn, `${name} must be synchronous`);
        }
        requireGrant(fn, hooks.get(name));
        if (fn.body.some(meaningfulStatement)) implemented = true;
    }
    if (!implemented) report(cls, "Implement at least one supported hook with real behavior; logging-only or empty stubs are not allowed");

    // JS host functions accept positional arguments only.
    const host = new Map();
    function add(grant, async, specs) {
        for (const [name, min, max = min] of specs) host.set(name, {grant, async, min, max});
    }
    add(null, false, [["rg.log", 1, Infinity], ["rg.utils.uuid", 0], ["rg.utils.language", 0],
        ["rg.utils.toJSON", 1], ["rg.utils.spawn", 1],
        ["rg.accounts.selected", 0], ["rg.accounts.list", 0],
        ["rg.format.parseMarkdown", 1],
        ["rg.settings.all", 0], ["rg.storage.keys", 0], ["rg.storage.clear", 0]]);
    for (const group of ["rg.settings", "rg.storage"]) {
        add(null, false, [[group + ".get", 1, 2], [group + ".set", 2], [group + ".remove", 1]]);
    }
    add("menus", false, [["rg.menu.add", 1, 2], ["rg.menu.remove", 1]]);
    add(null, true, [["rg.utils.sleep", 1], ["rg.ui.reloadSettings", 0]]);
    add("network", true, [["fetch", 1, 2]]);
    add("messages", true, [["rg.telegram.getSelf", 0], ["rg.telegram.getPeer", 1],
        ["rg.telegram.resolveUsername", 1], ["rg.telegram.getMessage", 3], ["rg.telegram.searchMessages", 1, 2],
        ["rg.telegram.exportMessageLink", 3]]);
    add("send", true, [["rg.telegram.sendMessage", 2, 3], ["rg.telegram.sendFile", 2, 3],
        ["rg.telegram.sendMedia", 2, 3], ["rg.telegram.sendPhoto", 2, 3], ["rg.telegram.sendVideo", 2, 3],
        ["rg.telegram.sendAudio", 2, 3], ["rg.telegram.sendVoice", 2, 3], ["rg.telegram.sendDocument", 2, 3],
        ["rg.telegram.forwardMessages", 3, 4]]);
    add("edit", true, [["rg.telegram.editMessage", 4, 5]]);
    add("delete", true, [["rg.telegram.deleteMessages", 2, 3]]);
    add("manage", true, [["rg.telegram.pinMessage", 3, 4], ["rg.telegram.archiveChat", 2],
        ["rg.telegram.setMuted", 2], ["rg.telegram.markChatRead", 1], ["rg.telegram.markAllChatsRead", 0]]);
    add("composer", true, [["rg.ui.replaceComposerText", 1, 2]]);
    add("secrets", false, [["rg.secrets.get", 1, 2], ["rg.secrets.set", 2], ["rg.secrets.remove", 1], ["rg.secrets.clear", 0]]);
    add("decorations", true, [["rg.ui.redrawMessage", 3], ["rg.ui.redrawAllMessages", 0]]);
    add("ui", true, ["alert", "confirm", "prompt", "actionSheet", "presentForm", "bulletin", "copyToClipboard", "openURL", "openChat", "openProfile", "notify"]
        .map(name => ["rg.ui." + name, 1]).concat([["rg.ui.pickFile", 0, 1], ["rg.ui.pickPeer", 0, 1]]));
    const fileSendApis = new Set(["rg.telegram.sendFile", "rg.telegram.sendMedia", "rg.telegram.sendPhoto",
        "rg.telegram.sendVideo", "rg.telegram.sendAudio", "rg.telegram.sendVoice", "rg.telegram.sendDocument"]);
    const members = new Set(["rg.plugin", ...["id", "name", "version", "author", "description", "permissions"].map(key => "rg.plugin." + key)]);
    for (const key of host.keys()) {
        members.add(key);
        members.add(key.split(".").slice(0, -1).join("."));
    }

    function checkCall(n, parent) {
        const name = path(n.func);
        if (["exec", "eval", "compile", "__import__", "open", "breakpoint", "send_request"].includes(name)) report(n, `Unsupported ${name}`);
        if (host.has(name)) {
            const spec = host.get(name);
            requireGrant(n, spec.grant);
            if (n.keywords.length || n.args.length < spec.min || n.args.length > spec.max) {
                report(n, `Check positional arguments to ${name}`);
            }
            if (spec.async !== (parent instanceof A.Await)) report(n, spec.async ? `Use await ${name}(...) in async def` : `Do not await ${name}`);
            if (fileSendApis.has(name)) {
                requireGrant(n, "files");
                requireGrant(n, "send");
            }
            if (name === "rg.ui.pickFile") {
                requireGrant(n, "ui");
                requireGrant(n, "files");
            }
            if (name === "rg.menu.add") {
                if (n.args.length === 2) {
                    const callback = n.args[1], handler = signatures.get(path(callback));
                    if (callback instanceof A.Call || path(callback).startsWith("self.") && (!handler || positional(handler).length !== 2)) {
                        report(n, "Pass a bound callback with 1 argument to rg.menu.add");
                    }
                }
                if (n.args[0] instanceof A.Dict) {
                    const dict = n.args[0];
                    for (let index = 0; index < dict.keys.length; index++) {
                        if (literal(dict.keys[index]) !== "location") continue;
                        const location = literal(dict.values[index]);
                        if (typeof location === "string" && !["messageContextMenu", "chatActionMenu", "sendMenu", "mainMenu", "drawerMenu"].includes(location)) {
                            report(n, `Unknown menu location ${location}`);
                        }
                    }
                }
            }
            return;
        }
        if (name.startsWith("rg.") && members.has(name)) report(n, `${name} is not callable`);
        if (compatGrants[name]) requireGrant(n, compatGrants[name]);
        if (compatFileSends.has(name)) requireGrant(n, "files");
        if (name.startsWith("self.") && name.split(".").length === 2 && !signatures.has(name)) report(n, `Undefined method ${name}`);
        const fn = signatures.get(name);
        if (!fn) return;
        const args = positional(fn).slice(name.startsWith("self.") ? 1 : 0);
        if (fn instanceof A.AsyncFunctionDef && !(parent instanceof A.Await)) report(n, `Use await ${name}(...)`);
        const optional = fn.args.kwonlyargs.map(arg => arg.arg);
        const used = new Set(args.slice(0, n.args.length));
        const values = new Map(n.args.map((value, i) => [args[i], value]));
        if ((n.args.length > args.length && !fn.args.vararg) || n.args.some(arg => arg instanceof A.Starred)) {
            report(n, `Check positional arguments to ${name}(${args.join(", ")})`);
        }
        for (const kw of n.keywords) {
            const extra = factories.includes(name) && (["on_long_click", "link_alias", "mask"].includes(kw.arg));
            if (used.has(kw.arg) || (!args.includes(kw.arg) && !optional.includes(kw.arg) && !extra && !(fn.args.kwarg && !factories.includes(name)))) {
                report(n, `Invalid or duplicate keyword ${kw.arg} for ${name}`);
            }
            used.add(kw.arg);
            values.set(kw.arg, kw.value);
        }
        for (const key of args.slice(0, args.length - fn.args.defaults.length)) {
            if (!used.has(key)) report(n, `Missing ${key} for ${name}`);
        }
        if (!factories.includes(name)) return;
        const defaultValue = literal(values.get("default"));
        if (name === "Switch" && defaultValue !== undefined && typeof defaultValue !== "boolean") report(n, "Switch default must be bool");
        if ((name === "Input" || name === "EditText") && defaultValue !== undefined && typeof defaultValue !== "string") report(n, `${name} default must be str`);
        if (name === "Selector") {
            const items = values.get("items");
            if (defaultValue !== undefined && (!Number.isInteger(defaultValue) || defaultValue < 0 ||
                items instanceof A.List && defaultValue >= items.elts.length)) report(n, "Selector default must be a valid zero-based index");
            if (items instanceof A.Constant || items instanceof A.List && (!items.elts.length || items.elts.length > 64 ||
                items.elts.some(i => i instanceof A.Constant && typeof literal(i) !== "string"))) report(n, "Selector needs 1–64 string items");
        }
        for (const key of ["on_click", "on_change", "create_sub_fragment"]) {
            const value = values.get(key);
            if (!value) continue;
            const handler = signatures.get(path(value));
            const count = key === "create_sub_fragment" ? 1 : 2;
            if (value instanceof A.Call || path(value).startsWith("self.") && !handler ||
                (handler && (positional(handler).length !== count || count === 1 && handler instanceof A.AsyncFunctionDef))) {
                report(n, `Pass a bound callback with ${count - 1} argument(s) to ${key}`);
            }
        }
    }

    const known = new Set([...imports, ...Object.keys(B.builtins), cls.name, "__name__"]);
    walk(tree, n => {
        if (n instanceof A.Name && n.ctx instanceof A.Store) known.add(n.id);
        if (n instanceof A.arg) known.add(n.arg);
        if (functionDef(n) || n instanceof A.ClassDef || n instanceof A.ExceptHandler) known.add(n.name);
        if (n instanceof A.ImportFrom || n instanceof A.Import) {
            for (const item of n.names) {
                const name = item.asname || (item.name || "").split(".")[0];
                if (name) known.add(name);
            }
        }
    });
    walk(tree, (n, parent) => {
        if ((n instanceof A.ImportFrom || n instanceof A.Import) && parent !== tree) checkImport(n);
        if (n instanceof A.Name && n.ctx instanceof A.Load && !known.has(n.id)) report(n, `Undefined name ${n.id}`);
        if (n instanceof A.Call) checkCall(n, parent);
        if (n instanceof A.Attribute && path(n).startsWith("rg.") && !members.has(path(n))) report(n, `Unknown host API ${path(n)}`);
        if (n instanceof A.Attribute && path(n.value) === "json" && !["dumps", "loads", "JSONDecodeError"].includes(n.attr)) {
            report(n, `Unsupported json.${n.attr}`);
        }
    });
    const ids = ["peerId", "namespace", "id"];
    const message = [...ids, "text", "authorId", "timestamp", "isOutgoing", "hasMedia", "entities", "forwardCount", "viewCount"];
    const fields = {
        on_app_event: ["event"], on_screenshot: ["timestamp"],
        on_will_send_text: ["text", "peerId", "entities", "dialogId", "threadId"],
        on_message_deleted: ids, on_send_message: ids, on_incoming_message: message,
        on_message_edited: message, on_message_decoration: message
    };
    const results = {
        on_will_send_text: ["text", "entities", "parseMode", "cancel"],
        on_message_decoration: ["statusPrefix", "textOverride", "alpha", "footnote", "footnoteAlpha", "revealsSpoilers", "hidesViaBot"]
    };
    for (const [name, fn] of methods) {
        if (!hooks.has(name)) continue;
        const event = positional(fn)[1];
        let returns = false;
        walk(fn, n => {
            if (n !== fn && (functionDef(n) || n instanceof A.Lambda)) return false;
            if (fields[name] && event) {
                let key;
                if (n instanceof A.Subscript && path(n.value) === event) key = literal(n.slice);
                if (n instanceof A.Call && path(n.func) === event + ".get") key = literal(n.args[0]);
                if (typeof key === "string" && !fields[name].includes(key)) report(n, `Unknown ${name} event field ${key}`);
                if (n instanceof A.Attribute && path(n.value) === event && !["get", "keys", "items", "values", "copy"].includes(n.attr)) {
                    report(n, `Use dictionary access for ${event}, not .${n.attr}`);
                }
            }
            if (!(n instanceof A.Return)) return;
            returns = true;
            if (name === "create_settings" && (!n.value || n.value instanceof A.Constant || n.value instanceof A.Dict ||
                n.value instanceof A.Tuple || n.value instanceof A.List && n.value.elts.length > 64)) report(n, "Return a list of up to 64 rows");
            if (!results[name]) return;
            if (n.value instanceof A.Dict) {
                for (const key of n.value.keys.map(literal)) {
                    if (typeof key === "string" && !results[name].includes(key)) report(n, `Unknown ${name} result key ${key}`);
                }
            } else if (n.value instanceof A.Constant && literal(n.value) !== B.builtins.None ||
                n.value instanceof A.List || n.value instanceof A.Tuple) report(n, `Return a dict or None from ${name}`);
        });
        if (name === "create_settings" && !returns) report(fn, "create_settings must return a list");
    }
    return [...issues].join("\n");
};
