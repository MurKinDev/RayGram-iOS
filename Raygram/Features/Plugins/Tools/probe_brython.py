"""macOS smoke test: system JavaScriptCore, shipped JS bridge, mock native callbacks.

Run once per language in a fresh process. Peak RSS includes this Python driver,
temporary strings and JSC. Never use this harness to run downloaded plugins.
"""
import argparse
import ctypes as c
from ctypes.util import find_library
import json
from pathlib import Path
import re
import resource
import time

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "Python"
COMPAT_FILES = {
    "base_plugin": "base_plugin.py",
    "client_utils": "client_utils.py",
    "android_utils": "android_utils.py",
    "ui_bulletin": "ui_bulletin.py",
    "ui_alert": "ui_alert.py",
    "typing": "typing.py",
    "base64": "base64.py",
    "uuid": "uuid.py",
    "extera_text_formatting": "extera_text_formatting.py",
    "extera_classes": "extera_classes.py",
    "file_utils": "file_utils.py",
    "markdown_utils": "markdown_utils.py",
    "hook_utils": "hook_utils.py",
    "log_utils": "log_utils.py",
    "urllib_parse": "urllib_parse.py",
    "re": "re.py",
    "datetime": "datetime.py",
    "collections": "collections.py",
}


def read_compat():
    return {key: (RUNTIME / "Compat" / name).read_text() for key, name in COMPAT_FILES.items()}
LIB = c.CDLL(find_library("JavaScriptCore"))
PTR = c.c_void_p


def api(name, result, *args):
    func = getattr(LIB, name)
    func.restype = result
    func.argtypes = args
    return func


new_context = api("JSGlobalContextCreate", PTR, PTR)
release_context = api("JSGlobalContextRelease", None, PTR)
new_string = api("JSStringCreateWithUTF8CString", PTR, c.c_char_p)
release_string = api("JSStringRelease", None, PTR)
evaluate = api("JSEvaluateScript", PTR, PTR, PTR, PTR, PTR, c.c_int, PTR)
as_string = api("JSValueToStringCopy", PTR, PTR, PTR, PTR)
copy_utf8 = api("JSStringGetUTF8CString", c.c_size_t, PTR, PTR, c.c_size_t)


def run(context, source):
    script = new_string(source.encode())
    error = PTR()
    value = evaluate(context, script, None, None, 1, c.byref(error))
    release_string(script)
    text = as_string(context, error.value or value, None)
    if not text:
        raise RuntimeError("JS result cannot be converted to a string")
    buffer = c.create_string_buffer(8192)
    copy_utf8(text, buffer, len(buffer))
    release_string(text)
    if error.value:
        raise RuntimeError(buffer.value.decode())
    return buffer.value.decode()


MOCK = """
var timers = [], storage = {}, logs = [];
__rgBuildBridge(
    (op, args, reply) => timers.push(() => reply("Denied: " + op, null)),
    (op, key, value) => {
        if (op.endsWith(".set")) { storage[key] = value; return "true"; }
        return storage[key] || "null";
    },
    (level, msg) => logs.push(msg), () => "", fn => timers.push(fn), () => {},
    () => true, () => true, () => true, () => "", () => "",
    { id: "local.example", permissions: ["composer"] }
);
"""

JS = """
definePlugin({
    createSettings() {
        return [rg.ui.settings.Header("Quick Hello"),
            rg.ui.settings.Input({ key: "greeting", text: "Greeting", default: "Hello 👋" })];
    },
    on_will_send_text(event) {
        if (event.text === ".hello") return {text: rg.settings.get("greeting", "Hello 👋")};
    }
});
"""


def peak():
    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1024**2


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("language", choices=["js", "python"])
    args = parser.parse_args()
    pre, post = re.findall(r'#"""(.*?)"""#', (ROOT / "Sources/Core/RGPluginPolyfills.swift").read_text(), re.S)
    scripts = [pre, MOCK, post]
    if args.language == "python":
        scripts.extend((RUNTIME / name).read_text() for name in (
            "RGPythonEnvironment.js", "Vendor/RGBrython.min.js",
            "Vendor/RGBrythonModules.js", "RGPythonBridge.js"))
        sdk = json.dumps((RUNTIME / "RGPythonSDK.py").read_text())
        compat = json.dumps(read_compat())

        def load(source):
            return f"__rgLoadPython({json.dumps(source)}, {sdk}, {compat})"

        example = load((ROOT / "Docs/Examples/quick-hello.rgplug").read_text())
    else:
        example = JS
    contexts = []

    def initialize(source):
        context = new_context(None)
        contexts.append(context)
        for script in scripts:
            run(context, script)
        run(context, source)
        return context

    try:
        print(f"{args.language}: initial peak {peak():.1f} MiB")
        for count in range(1, 6):
            start = time.perf_counter()
            ctx = initialize(example)
            run(ctx, "var plugin = __rgResolvePluginInstance(); (plugin.createSettings || plugin.create_settings)().length")
            print(f"{count}: startup {(time.perf_counter()-start)*1000:.1f} ms; peak {peak():.1f} MiB")
        cpu = time.process_time()
        result = run(ctx, """
            var result;
            for (let i=0; i<1000; i++) {
                result = JSON.stringify(plugin.on_will_send_text({text:".hello", peerId:"123", entities:[]}));
            }
            result
        """)
        assert json.loads(result) == {"text": "Hello 👋"}
        assert run(ctx, "typeof rg.ui.pickFile + ':' + typeof rg.telegram.sendMedia + ':' + typeof rg.utils.spawn + ':' + rg.utils.language()") == "function:function:function:en"
        print(f"1,000 in-VM hooks: {(time.process_time()-cpu)*1000:.1f} ms CPU")
        if args.language == "python":
            ctx = initialize(load((ROOT / "Docs/Examples/legacy-greeting.plugin").read_text()))
            result = run(ctx, """
                var legacy = __rgResolvePluginInstance();
                legacy.on_plugin_load();
                JSON.stringify(legacy.on_will_send_text({text:".hi", dialogId:"-123"}))
            """)
            assert json.loads(result) == {"text": "Hi 👋"}
            ctx = initialize(load("""
from raygram import BasePlugin, rg, fetch
import math, json
class AsyncExample(BasePlugin):
    async def on_will_send_text(self, event):
        await rg.utils.sleep(1)
        try:
            await fetch("https://example.invalid/")
        except Exception:
            return json.loads(json.dumps({"text": event["text"], "value": math.sqrt(4)}))
"""))
            run(ctx, """
                var reply;
                __rgResolvePluginInstance().on_will_send_text({text:"Hi"}).then(x => reply = x);
            """)
            run(ctx, "timers.shift()()")
            run(ctx, "timers.shift()()")
            assert json.loads(run(ctx, "JSON.stringify(reply)")) == {"text": "Hi", "value": 2}
            try:
                initialize(load("raise ValueError('startup failure')"))
            except RuntimeError as error:
                assert "ValueError: startup failure" in str(error) and "line 1" in str(error)
            else:
                raise AssertionError("Startup failure was ignored")
            print("Legacy hook, async errors and Python tracebacks passed")
    finally:
        for ctx in contexts:
            release_context(ctx)


if __name__ == "__main__":
    main()
