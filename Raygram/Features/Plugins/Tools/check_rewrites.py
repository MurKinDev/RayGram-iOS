"""Regression checks for Ray's offline preflight using the macOS JSC framework.

Only the checked-in documentation example is executed, with mock host callbacks.
All invalid and synthetic candidates go through the compiler-only checker.
"""
import json
import re
import unittest

from probe_brython import MOCK, ROOT, RUNTIME, new_context, read_compat, release_context, run


PRE, POST = re.findall(r'#"""(.*?)"""#', (ROOT / "Sources/Core/RGPluginPolyfills.swift").read_text(), re.S)
SDK = (RUNTIME / "RGPythonSDK.py").read_text()
COMPAT = json.dumps(read_compat())
EXAMPLE = (ROOT / "Docs/RGPythonAPI.md").read_text().split("```python\n")[1].split("```")[0]
HELLO = (ROOT / "Docs/Examples/quick-hello.rgplug").read_text()
BOT = (ROOT / "Docs/Examples/bot-sender.rgplug").read_text()
ENGINE = [(RUNTIME / name).read_text() for name in ("RGPythonEnvironment.js", "Vendor/RGBrython.min.js")]


class RewriteTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ctx = new_context(None)
        for script in [PRE, *ENGINE, (RUNTIME / "RGPythonPreflight.js").read_text()]:
            run(cls.ctx, script)

    @classmethod
    def tearDownClass(cls):
        release_context(cls.ctx)

    def check(self, source, grants=("decorations",), plugin_id="org.example.forwardcount"):
        args = json.dumps([source, SDK, plugin_id, grants])
        return run(self.ctx, f"__rgCheckPython(...{args})")

    def test_examples(self):
        self.assertEqual(EXAMPLE.strip(), (ROOT / "Docs/Examples/forward-count.rgplug").read_text().strip())
        self.assertEqual(self.check(EXAMPLE), "")
        self.assertEqual(self.check(HELLO, ["composer"], "org.example.quickhello"), "")
        self.assertEqual(self.check(BOT, ["network", "messages", "ui", "menus", "secrets"], "org.example.botmessage"), "")
        for old, new, error in [
            ("network, messages, ui, menus, secrets", "network, messages, ui, menus", "Missing # @permissions secrets"),
            ("data = await rg.ui.presentForm(", "data = rg.ui.presentForm(", "Use await rg.ui.presentForm"),
            ("rg.secrets.get(\"bot_token\", \"\")", "rg.secrets.get(\"bot_token\", \"\", True)", "Check positional arguments to rg.secrets.get"),
            ("on_click=self.open_from_settings", "on_click=self.open_from_settings()", "bound callback"),
            ("from raygram import BasePlugin, rg, fetch", "from raygram import BasePlugin, rg", "Undefined name fetch"),
        ]:
            with self.subTest(bot_replacement=new):
                changed = BOT.replace(old, new, 1)
                self.assertNotEqual(changed, BOT)
                grants = ["network", "messages", "ui", "menus"] if old.startswith("network, messages") else ["network", "messages", "ui", "menus", "secrets"]
                checked = self.check(changed, grants, "org.example.botmessage")
                self.assertIn(error, checked)
        extra = '''
    def on_change(self, value):
        self.log(value)
    async def on_incoming_message(self, event):
        await rg.utils.sleep(1)
        self.log(event.get("text", ""))
'''
        source = EXAMPLE.replace("BasePlugin, Switch", "BasePlugin, Switch, Selector, rg")
        source = source.replace('True)]', 'True, on_change=self.on_change), Selector("format", "Style", 0, ["A", "B"])]')
        self.assertEqual(self.check(source + extra, ["decorations", "messages"]), "")

    def test_rejections(self):
        cases = [
            ("class ForwardCount(", "class ForwardCount((", "Line "),
            ("from raygram", "import requests\nfrom raygram", "Unsupported import"),
            ("from raygram", "from java.lang import System\nfrom raygram", "Unsupported import from"),
            ("BasePlugin, Switch", "BasePlugin, Switch, Toast", "raygram.Toast"),
            ("__version__", "__wrong__", "Missing __version__"),
            ("org.example.forwardcount", "existing.id", "Use __id__"),
            ("class ForwardCount", "class Other(BasePlugin): pass\nclass ForwardCount", "one class"),
            ("on_message_decoration", "onMessageDecoration", "Unknown hook"),
            ("self, event", "self, account, event", "Expected on_message_decoration"),
            ("def create_settings", "async def create_settings", "synchronous"),
            ("return [Switch", "return [Unknown", "Undefined name"),
            ('", True)]', '")]', 'Missing default'),
            ('", True)]', '", "yes")]', 'must be bool'),
            ('", True)]', '", True, onChange=None)]', "duplicate keyword"),
            ('", True)]', '", True, on_change=self.no_such_method)]', "bound callback"),
            ('event.get("forwardCount")', "event.forwards", "dictionary access"),
            ('"forwardCount"', '"forwards"', "event field"),
            ('"statusPrefix"', '"counter"', "result key"),
            ("self.get_setting", "self.get_settings", "Undefined method"),
            ("self.get_setting", "rg.ui.magic", "Unknown host API"),
            ("self.get_setting", "self.get_setting", "Missing # @permissions"),
            ("class ForwardCount", "raise RuntimeError('must never run')\nclass ForwardCount", "executable statements"),
        ]
        for old, new, expected in cases:
            with self.subTest(replacement=new):
                self.assertIn(old, EXAMPLE)
                diagnostic = self.check(EXAMPLE.replace(old, new), [] if old == new else ["decorations"])
                self.assertIn(expected, diagnostic)
        for call, expected in [
            ("rg.ui.bulletin('okay')", "Use await"),
            ("await rg.telegram.getMessage('12')", "positional arguments"),
            ("await fetch('https://example.invalid/')", "Missing # @permissions network"),
            ("await rg.settings.get('x')", "Do not await"),
            ("rg.telegram.getChat", "Unknown host API"),
        ]:
            with self.subTest(call=call):
                source = EXAMPLE.replace("BasePlugin, Switch", "BasePlugin, Switch, rg, fetch")
                source += "\n    async def on_plugin_load(self):\n        " + call
                self.assertIn(expected, self.check(source, ["decorations", "ui", "messages"]))

    def test_compiler_only(self):
        run(self.ctx, "__BRYTHON__.runPythonSource = () => { throw Error('unexpected evaluation') }")
        self.assertEqual(self.check(EXAMPLE), "")
        self.assertEqual(run(self.ctx, "typeof rg + ':' + typeof fetch"), "undefined:undefined")

    def test_documented_bot_sender_bridge(self):
        ctx = new_context(None)
        try:
            mock = MOCK.replace(
                "var timers = [], storage = {}, logs = [];",
                "var timers = [], storage = {}, logs = [], hostCalls = [];",
            ).replace(
                '() => "", fn => timers.push(fn)',
                '() => "12345678-1234-1234-1234-123456789012", fn => timers.push(fn)',
            ).replace(
                '(op, args, reply) => timers.push(() => reply("Denied: " + op, null)),',
                '(op, args, reply) => { hostCalls.push([op, args]); timers.push(() => reply("Denied: " + op, null)); },',
            ).replace(
                "() => true, () => true, () => true",
                "() => true, (item, action) => { globalThis.botTap = action; return true; }, () => true",
            )
            for script in [PRE, mock, POST, *ENGINE, (RUNTIME / "Vendor/RGBrythonModules.js").read_text(),
                           (RUNTIME / "RGPythonBridge.js").read_text()]:
                run(ctx, script)
            run(ctx, f"__rgLoadPython({json.dumps(BOT)}, {json.dumps(SDK)}, {COMPAT})")
            result = run(ctx, """
                var p = __rgResolvePluginInstance();
                p.on_plugin_load();
                var menu = botTap({});
                var settings = p.create_settings();
                var click = settings[1].onClick();
                JSON.stringify({menu: menu instanceof Promise, click: click instanceof Promise,
                                pending: timers.length, text: settings[1].text,
                                calls: hostCalls});
            """)
            parsed = json.loads(result)
            self.assertEqual({key: parsed[key] for key in ("menu", "click", "pending", "text")},
                             {"menu": True, "click": True, "pending": 2, "text": "Open the message form"})
            self.assertEqual([call[0] for call in parsed["calls"]], ["ui.presentForm", "ui.presentForm"])
            options = json.loads(parsed["calls"][0][1])[0]
            self.assertEqual(options["title"], "Message as a bot")
            self.assertEqual([field["key"] for field in options["fields"]], ["token", "chat", "message"])
            self.assertEqual([field["type"] for field in options["fields"]], ["secure", "text", "multiline"])
            self.assertTrue(options["fields"][0]["required"])
            for _ in range(2):
                run(ctx, "timers.shift()()")
            output = json.loads(run(ctx, "JSON.stringify(logs)"))
            self.assertEqual(len(output), 2)
            self.assertTrue(all("Denied: ui.presentForm" in message for message in output))
        finally:
            release_context(ctx)

    def test_extera_compat_preflight(self):
        source = '''# @language python
# @permissions menus, send, ui, composer
from base_plugin import BasePlugin, HookResult, HookStrategy, MenuItemData, MenuItemType
from client_utils import send_text
from ui.settings import Switch
from typing import Any, List
__id__ = "org.example.legacy"
__name__ = "Legacy"
__version__ = "1.0"
DEFAULT = "hi"
class Legacy(BasePlugin):
    def on_plugin_load(self):
        self.add_on_send_message_hook()
        self.add_menu_item(MenuItemData(menu_type=MenuItemType.CHAT_ACTION_MENU, text="Hi", on_click=self.clicked))
    def clicked(self, context):
        send_text("123", "hello")
    def create_settings(self) -> List[Any]:
        return [Switch(key="enabled", text="Enabled", default=True)]
    def on_send_message_hook(self, account, params):
        if params.message == ".hi":
            params.message = "Hello"
            return HookResult(strategy=HookStrategy.MODIFY, params=params)
        return HookResult()
'''
        self.assertEqual(self.check(source, ["menus", "send", "ui", "composer"], "org.example.legacy"), "")
        self.assertIn("Missing # @permissions send", self.check(source, ["menus", "ui", "composer"], "org.example.legacy"))
        fileSource = source.replace("from typing import Any, List", "from file_utils import write_file\nfrom typing import Any, List").replace(
            "def on_plugin_load(self):", "def on_plugin_load(self):\n        write_file('plugin/test.txt', 'ok')")
        self.assertEqual(self.check(fileSource, ["menus", "send", "ui", "composer", "files"], "org.example.legacy"), "")
        self.assertIn("Missing # @permissions files", self.check(fileSource, ["menus", "send", "ui", "composer"], "org.example.legacy"))
        mediaSource = source.replace("from client_utils import send_text", "from client_utils import send_text, send_document").replace(
            "send_text(\"123\", \"hello\")", "send_text(\"123\", \"hello\")\n        send_document(\"123\", \"plugin/a.txt\")")
        self.assertEqual(self.check(mediaSource, ["menus", "send", "ui", "composer", "files"], "org.example.legacy"), "")
        self.assertIn("Missing # @permissions files", self.check(mediaSource, ["menus", "send", "ui", "composer"], "org.example.legacy"))

    def test_extera_compat_modules(self):
        ctx = new_context(None)
        try:
            mock = MOCK.replace(
                "var timers = [], storage = {}, logs = [];",
                "var timers = [], storage = {}, logs = [], hostCalls = [];",
            ).replace(
                '() => "", fn => timers.push(fn)',
                '() => "12345678-1234-1234-1234-123456789012", fn => timers.push(fn)',
            ).replace(
                '(op, args, reply) => timers.push(() => reply("Denied: " + op, null)),',
                '(op, args, reply) => { hostCalls.push([op, args]); timers.push(() => reply("Denied: " + op, null)); },',
            ).replace(
                "() => true, () => true, () => true",
                "() => true, (item, action) => { globalThis.botTap = action; return true; }, () => true",
            )
            for script in [PRE, mock, POST, *ENGINE, (RUNTIME / "Vendor/RGBrythonModules.js").read_text(),
                           (RUNTIME / "RGPythonBridge.js").read_text()]:
                run(ctx, script)
            source = '''
from base_plugin import BasePlugin, HookResult, HookStrategy, MenuItemData, MenuItemType, AppEvent
from raygram import rg
from client_utils import send_text, get_client, get_selected_account, run_on_queue, PLUGINS_QUEUE
from android_utils import run_on_ui_thread, copy_to_clipboard
from ui.bulletin import BulletinHelper
from ui.alert import AlertDialogBuilder
from markdown_utils import parse_markdown
from urllib.parse import urlparse, urlencode, urlunparse
from hook_utils import find_class
from ui.settings import Header, Input
from extera_utils.text_formatting import parse_text
from file_utils import get_plugins_dir, write_file, read_file
from client_utils import get_client, send_text, get_selected_account, run_on_queue, PLUGINS_QUEUE, send_document
import re
import datetime
import collections
import json
from typing import Any, List, Optional
from base64 import b64encode, b64decode
from uuid import uuid4

__id__ = "org.example.compat"
__name__ = "Compat"
__version__ = "1.0"
DEFAULT = "ok"

class Example(BasePlugin):
    def on_plugin_load(self):
        self.menu_id = self.add_menu_item(MenuItemData(
            menu_type=MenuItemType.CHAT_ACTION_MENU,
            text="Run",
            on_click=self.clicked,
            priority=5,
        ))
        self.add_on_send_message_hook()
        if self.menu_id:
            rg.storage.set("menu_id", self.menu_id)
        self.logger.info("loaded %s", self.id)
        send_text("123", "hello")
        BulletinHelper.show_info("note")
        run_on_queue(lambda: self.logger.debug("queued"), PLUGINS_QUEUE, 1)
        rg.storage.set("selfcheck", parse_text("**bold**", "Markdown")["message"])
        rg.storage.set("markdown", parse_markdown("**bold**").text)
        rg.storage.set("url", urlunparse(urlparse("https://e.com/x?utm_source=1&b=2")._replace(query=urlencode([("b", "2")]), fragment="")))
        try:
            find_class("java.lang.String")
        except NotImplementedError:
            rg.storage.set("hook_denied", "yes")
        rg.storage.set("alert_builder", AlertDialogBuilder.__name__)
        rg.storage.set("encoded", b64encode(b"hi").decode())
        rg.storage.set("decoded", b64decode("aGk=").decode())
        rg.storage.set("uuid", str(uuid4()))
        rg.storage.set("selected", str(get_selected_account()))
        rg.storage.set("files_root", get_plugins_dir())
        rg.storage.set("file_write", str(write_file("config/test.txt", "ok")))
        rg.storage.set("re_match", str(bool(re.match(r"h(\\w+)o", "hello"))))
        rg.storage.set("re_find", json.dumps(re.findall(r"\\d+", "a1 b22")))
        rg.storage.set("re_sub", re.sub(r"(?P<n>\\d+)", r"[\\g<n>]", "x12y"))
        rg.storage.set("dt", datetime.datetime(2026, 12, 25, 10, 30, 5).isoformat())
        rg.storage.set("td", str((datetime.datetime(2026, 1, 2) - datetime.datetime(2026, 1, 1)).total_seconds()))
        rg.storage.set("coll", str(collections.Counter("abca").most_common(1)))
        send_document("123", "cache/a.txt", "cap")
    def clicked(self, context):
        self.logger.debug("clicked")
    def create_settings(self):
        return [Header(text="Header"), Input(key="name", text="Name", default="A", link_alias="a")]
    def on_send_message_hook(self, account, params):
        if params.message == ".hi":
            params.message = "Hello"
            return HookResult(strategy=HookStrategy.MODIFY, params=params)
        return HookResult()
    def on_app_event(self, event_type):
        if event_type == AppEvent.RESUME:
            self.logger.info("resumed")
'''
            run(ctx, f"__rgLoadPython({json.dumps(source)}, {json.dumps(SDK)}, {COMPAT})")
            result = run(ctx, """
                var p = __rgResolvePluginInstance();
                p.on_plugin_load();
                var menuOk = typeof botTap === "function";
                var text = p.on_will_send_text({text: ".hi", dialogId: "-123"});
                var settings = p.create_settings();
                JSON.stringify({menuId: rg.storage.get("menu_id", ""), menuOk: menuOk, text: text,
                                settings: settings.length, parsed: rg.storage.get("selfcheck", ""),
                                encoded: rg.storage.get("encoded", ""),
                                decoded: rg.storage.get("decoded", ""),
                                uuid: rg.storage.get("uuid", "").length,
                                selected: rg.storage.get("selected", ""),
                                filesRoot: rg.storage.get("files_root", ""),
                                fileWrite: rg.storage.get("file_write", ""),
                                reMatch: rg.storage.get("re_match", ""),
                                reFind: rg.storage.get("re_find", ""),
                                reSub: rg.storage.get("re_sub", ""),
                                dt: rg.storage.get("dt", ""),
                                td: rg.storage.get("td", ""),
                                coll: rg.storage.get("coll", ""),
                                markdown: rg.storage.get("markdown", ""),
                                url: rg.storage.get("url", ""),
                                hookDenied: rg.storage.get("hook_denied", ""),
                                alertBuilder: rg.storage.get("alert_builder", ""),
                                calls: hostCalls,
                                pending: timers.length});
            """)
            parsed = json.loads(result)
            self.assertTrue(parsed["menuOk"])
            self.assertEqual(parsed["menuId"].split("-")[0], "extera")
            self.assertEqual(parsed["text"], {"text": "Hello"})
            self.assertEqual(parsed["settings"], 2)
            self.assertEqual(parsed["parsed"], "bold")
            self.assertEqual(parsed["encoded"], "aGk=")
            self.assertEqual(parsed["decoded"], "hi")
            self.assertEqual(parsed["uuid"], 36)
            self.assertEqual(parsed["selected"], "0")
            self.assertEqual(parsed["filesRoot"], "plugin")
            self.assertEqual(parsed["fileWrite"], "False")
            self.assertEqual(parsed["reMatch"], "True")
            self.assertEqual(json.loads(parsed["reFind"]), ["1", "22"])
            self.assertEqual(parsed["reSub"], "x[12]y")
            self.assertEqual(parsed["dt"], "2026-12-25T10:30:05")
            self.assertEqual(parsed["td"], "86400.0")
            self.assertEqual(parsed["coll"], "[('a', 2)]")
            self.assertEqual(parsed["markdown"], "bold")
            self.assertEqual(parsed["url"], "https://e.com/x?b=2")
            self.assertEqual(parsed["hookDenied"], "yes")
            self.assertEqual(parsed["alertBuilder"], "AlertDialogBuilder")
            self.assertIn("telegram.sendFile", [call[0] for call in parsed["calls"]])
            self.assertGreaterEqual(parsed["pending"], 3)
        finally:
            release_context(ctx)

    def test_ported_examples_preflight(self):
        cases = [
            ("ported/forwards.rgplug", ["decorations"], "org.example.port.forwards"),
            ("ported/own-msgs-deleter.rgplug", ["menus", "messages", "delete", "ui"], "org.example.port.msgsdeleter"),
            ("ported/rounder.rgplug", ["menus", "files", "send", "ui"], "org.example.port.rounder"),
            ("ported/screenshot-privacy.rgplug", ["decorations", "menus", "ui"], "org.example.port.screenshotprivacy"),
            ("ported/corpus/readall.rgplug", ["menus", "manage", "ui"], "org.example.port.readall"),
            ("ported/corpus/clearurls.rgplug", ["composer"], "org.example.port.clearurls"),
            ("ported/corpus/datetimer.rgplug", ["composer", "ui"], "org.example.port.datetimer"),
            ("ported/corpus/paranoia.rgplug", ["composer", "send", "ui"], "org.example.port.paranoia"),
            ("ported/corpus/ipinfo.rgplug", ["composer", "send", "network"], "org.example.port.ipinfo"),
        ]
        sources = {}
        for relative, grants, plugin_id in cases:
            source = (ROOT / "Docs/Examples" / relative).read_text()
            sources[relative] = source
            with self.subTest(example=relative):
                self.assertEqual(self.check(source, grants, plugin_id), "")
        own = sources["ported/own-msgs-deleter.rgplug"]
        self.assertIn("Missing # @permissions manage", self.check(
            sources["ported/corpus/readall.rgplug"], ["menus", "ui"], "org.example.port.readall"))
        self.assertIn("Missing # @permissions files", self.check(
            sources["ported/rounder.rgplug"], ["menus", "send", "ui"], "org.example.port.rounder"))
        self.assertIn("Missing # @permissions delete", self.check(own, ["menus", "messages", "ui"], "org.example.port.msgsdeleter"))
        # Android hooks are rejected before a shell can be generated.
        android_source = '''# @language python
# @permissions composer
from base_plugin import BasePlugin
from hook_utils import find_class
__id__ = "org.example.port.bad"
__name__ = "Bad"
__version__ = "1"
class Bad(BasePlugin):
    def on_will_send_text(self, event):
        return {"text": event.get("text", "")}
'''
        self.assertIn("Unsupported import from hook_utils", self.check(android_source, ["composer"], "org.example.port.bad"))
        # Logging-only stubs are rejected.
        stub = '''# @language python
# @permissions ui
from raygram import BasePlugin, rg
__id__ = "org.example.port.stub"
__name__ = "Stub"
__version__ = "1"
class Stub(BasePlugin):
    def on_plugin_load(self):
        self.log("loaded")
    def on_app_event(self, event):
        print("event")
'''
        self.assertIn("logging-only or empty stubs", self.check(stub, ["ui"], "org.example.port.stub"))

    def _run_port(self, relative, grants, plugin_id, host_js, action_js, mock_extra=None):
        ctx = new_context(None)
        try:
            mock = MOCK.replace(
                "(op, args, reply) => timers.push(() => reply(\"Denied: \" + op, null)),", host_js
            ).replace(
                "() => true, () => true, () => true",
                "() => true, (item, action) => { (globalThis.rgMenus = globalThis.rgMenus || []).push(item); globalThis.rgMenuAction = action; return true; }, () => true",
            )
            if mock_extra:
                mock = mock.replace("var timers = [], storage = {}, logs = [];", mock_extra)
            for script in [PRE, mock, POST, *ENGINE, (RUNTIME / "Vendor/RGBrythonModules.js").read_text(),
                           (RUNTIME / "RGPythonBridge.js").read_text()]:
                run(ctx, script)
            source = (ROOT / "Docs/Examples" / relative).read_text()
            run(ctx, f"__rgLoadPython({json.dumps(source)}, {json.dumps(SDK)}, {COMPAT})")
            run(ctx, action_js)
            for _ in range(80):
                if run(ctx, "timers.length ? (timers.shift()(), 1) : 0") == "0":
                    break
            return run(ctx, "JSON.stringify({calls: globalThis.hostCalls || [], menus: globalThis.rgMenus || [], actions: globalThis.rgActions || [], result: globalThis.rgResult === undefined ? null : globalThis.rgResult})")
        finally:
            release_context(ctx)

    def test_ported_examples_smoke(self):
        noop_host = '''(op, args, reply) => { (globalThis.hostCalls = globalThis.hostCalls || []).push([op, args]);
            timers.push(() => reply(null, op === "ui.confirm" ? true : (op === "ui.alert" ? "confirm" : null))); },'''
        output = json.loads(self._run_port(
            "ported/forwards.rgplug", ["decorations"], "org.example.port.forwards", noop_host,
            "var p=__rgResolvePluginInstance(); (p.on_plugin_load||function(){})(); globalThis.rgResult=[p.on_message_decoration({forwardCount:0}), p.on_message_decoration({forwardCount:7}), p.on_message_decoration({})];"
        ))
        self.assertEqual(output["result"], [{"statusPrefix": "↗ 0 "}, {"statusPrefix": "↗ 7 "}, None])

        search_host = '''(op, args, reply) => { (globalThis.hostCalls = globalThis.hostCalls || []).push([op, args]);
            if (op === "telegram.searchMessages") timers.push(() => reply(null, [{id: 5, namespace: 0, peerId: "123"}, {id: 4, namespace: 0, peerId: "123"}]));
            else if (op === "ui.alert") timers.push(() => reply(null, "confirm"));
            else if (op === "telegram.deleteMessages") timers.push(() => reply(null, true));
            else timers.push(() => reply(null, null)); },'''
        output = json.loads(self._run_port(
            "ported/own-msgs-deleter.rgplug", ["menus", "messages", "delete", "ui"], "org.example.port.msgsdeleter", search_host,
            "var p=__rgResolvePluginInstance(); p.on_plugin_load(); rgMenuAction({peerId:'123'});"
        ))
        calls = output["calls"]
        self.assertEqual([call[0] for call in calls], ["ui.alert", "telegram.searchMessages", "telegram.deleteMessages", "ui.bulletin"])
        self.assertEqual(json.loads(calls[2][1])[1], [5, 4])

        picker_host = '''(op, args, reply) => { (globalThis.hostCalls = globalThis.hostCalls || []).push([op, args]);
            if (op === "ui.pickFile") timers.push(() => reply(null, {path: "picked/a.mp4", name: "a.mp4", size: 100, mimeType: "video/mp4", mediaType: "video", width: 720, height: 720, duration: 12.5}));
            else if (op === "telegram.sendMedia") timers.push(() => reply(null, [{peerId: "123", namespace: 0, id: 1}]));
            else timers.push(() => reply(null, null)); },'''
        output = json.loads(self._run_port(
            "ported/rounder.rgplug", ["menus", "files", "send", "ui"], "org.example.port.rounder", picker_host,
            "var p=__rgResolvePluginInstance(); p.on_plugin_load(); rgMenuAction({peerId:'123'});"
        ))
        send_call = [call for call in output["calls"] if call[0] == "telegram.sendMedia"][0]
        send_args = json.loads(send_call[1])
        self.assertEqual(send_args[0], "123")
        self.assertEqual(send_args[2]["round"], True)
        self.assertEqual(send_args[2]["width"], 640)

        screenshot_host = '''(op, args, reply) => { (globalThis.hostCalls = globalThis.hostCalls || []).push([op, args]);
            timers.push(() => reply(null, null)); },'''
        output = json.loads(self._run_port(
            "ported/screenshot-privacy.rgplug", ["decorations", "menus", "ui"], "org.example.port.screenshotprivacy", screenshot_host,
            "var p=__rgResolvePluginInstance(); p.on_plugin_load(); var a=p.on_message_decoration({text:'x'}); rg.settings.set('manual_masking', true); var b=p.on_message_decoration({text:'x'}); p.on_screenshot({timestamp:1}); globalThis.rgResult=[a,b,p.create_settings().length];"
        ))
        self.assertEqual(output["result"], [None, {"alpha": 0}, 19])

        readall_host = '''(op, args, reply) => { (globalThis.hostCalls = globalThis.hostCalls || []).push([op, args]);
            timers.push(() => reply(null, op === "telegram.markAllChatsRead" ? true : null)); },'''
        output = json.loads(self._run_port(
            "ported/corpus/readall.rgplug", ["menus", "manage", "ui"], "org.example.port.readall", readall_host,
            "var p=__rgResolvePluginInstance(); p.on_plugin_load(); rgMenuAction({});"
        ))
        self.assertIn("telegram.markAllChatsRead", [call[0] for call in output["calls"]])

        output = json.loads(self._run_port(
            "ported/corpus/clearurls.rgplug", ["composer"], "org.example.port.clearurls", noop_host,
            "var p=__rgResolvePluginInstance(); p.on_plugin_load(); globalThis.rgResult=p.on_will_send_text({text:'https://www.youtube.com/watch?v=abc&utm_source=x&t=10#frag'});"
        ))
        self.assertEqual(output["result"], {"text": "https://youtu.be/abc?t=10"})

        output = json.loads(self._run_port(
            "ported/corpus/datetimer.rgplug", ["composer", "ui"], "org.example.port.datetimer", noop_host,
            "var p=__rgResolvePluginInstance(); p.on_plugin_load(); globalThis.rgResult=[p.create_settings().length, p.on_will_send_text({text:'.d25.02 Hi {-}'})];"
        ))
        self.assertEqual(output["result"][0], 6)
        self.assertTrue(output["result"][1]["text"].startswith("Hi "))

        output = json.loads(self._run_port(
            "ported/corpus/paranoia.rgplug", ["composer", "send", "ui"], "org.example.port.paranoia", noop_host,
            "var p=__rgResolvePluginInstance(); p.on_plugin_load(); globalThis.rgResult=p.on_will_send_text({text:'.hello', peerId:'123'});"
        ))
        self.assertEqual(output["result"], {"cancel": True})
        self.assertIn("telegram.sendMessage", [call[0] for call in output["calls"]])

        ip_host = '''(op, args, reply) => { (globalThis.hostCalls = globalThis.hostCalls || []).push([op, args]);
            if (op === "fetch") timers.push(() => reply(null, {status: 200, statusText: "OK", headers: {}, body: JSON.stringify({ip: "1.2.3.4", city: "X", location: {country_name: "Y"}})}));
            else timers.push(() => reply(null, true)); },'''
        output = json.loads(self._run_port(
            "ported/corpus/ipinfo.rgplug", ["composer", "send", "network"], "org.example.port.ipinfo", ip_host,
            "var p=__rgResolvePluginInstance(); p.on_plugin_load(); globalThis.rgResult=p.on_will_send_text({text:'/ip 1.2.3.4', peerId:'123'});"
        ))
        self.assertEqual(output["result"], {"cancel": True})
        self.assertIn("fetch", [call[0] for call in output["calls"]])
        self.assertIn("telegram.sendMessage", [call[0] for call in output["calls"]])

    def test_documented_forward_counter(self):
        ctx = new_context(None)
        try:
            for script in [PRE, MOCK, POST, *ENGINE, (RUNTIME / "Vendor/RGBrythonModules.js").read_text(),
                           (RUNTIME / "RGPythonBridge.js").read_text()]:
                run(ctx, script)
            run(ctx, "__rgLoadPython(..." + json.dumps([EXAMPLE, SDK]) + ")")
            output = run(ctx, """
                var p = __rgResolvePluginInstance();
                var result = [p.create_settings()[0].default, p.on_message_decoration({}),
                              p.on_message_decoration({forwardCount:0}), p.on_message_decoration({forwardCount:9})];
                rg.settings.set("visible", false);
                result.push(p.on_message_decoration({forwardCount:9}));
                JSON.stringify(result)
            """)
            self.assertEqual(json.loads(output), [True, None, {"statusPrefix": "↗ 0 "}, {"statusPrefix": "↗ 9 "}, None])
        finally:
            release_context(ctx)


if __name__ == "__main__":
    unittest.main()
