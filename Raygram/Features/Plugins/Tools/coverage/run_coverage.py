#!/usr/bin/env python3
"""Reproducible coverage check for the exteraGram plugin corpus.

The manifest stores only metadata, source URLs, categories and static analysis results;
no third-party plugin source code is stored in the repository. Every successful or
partial port is re-checked with the compiler-only Python preflight and a JSC smoke
scenario using a mock host.

    python3 -B Raygram/Features/Plugins/Tools/coverage/run_coverage.py
    python3 -B Raygram/Features/Plugins/Tools/coverage/run_coverage.py --fetch  # re-analyze downloaded sources in a temp dir

Only static analysis (AST/regex) is used for external sources; downloaded code is
never executed. Use --fetch only with trusted network access.
"""
from __future__ import annotations

import argparse
import ast
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import urllib.parse
import urllib.request
from collections import Counter, defaultdict

HERE = Path(__file__).resolve().parent
TOOLS = HERE.parent
PLUGINS = TOOLS.parent
sys.path.insert(0, str(TOOLS))

from probe_brython import MOCK, RUNTIME, new_context, read_compat, release_context, run  # noqa: E402


def _read_runtime():
    pre, post = re.findall(r'#"""(.*?)"""#', (PLUGINS / "Sources/Core/RGPluginPolyfills.swift").read_text(), re.S)
    sdk = (RUNTIME / "RGPythonSDK.py").read_text()
    compat = json.dumps(read_compat())
    preflight = (RUNTIME / "RGPythonPreflight.js").read_text()
    engine = [(RUNTIME / name).read_text() for name in ("RGPythonEnvironment.js", "Vendor/RGBrython.min.js")]
    modules = (RUNTIME / "Vendor/RGBrythonModules.js").read_text()
    bridge = (RUNTIME / "RGPythonBridge.js").read_text()
    return pre, post, sdk, compat, preflight, engine, modules, bridge


def _preflight_context(pre, engine, preflight):
    ctx = new_context(None)
    for script in [pre, *engine, preflight]:
        run(ctx, script)
    return ctx


def _smoke(port_source: str, grants, smoke: dict, pre, post, sdk, compat, engine, modules, bridge):
    ctx = new_context(None)
    try:
        mock_data = json.dumps(smoke.get("mock", {}))
        host_js = (
            "(op, args, reply) => { (globalThis.hostCalls = globalThis.hostCalls || []).push([op, args]);"
            f" const m = {mock_data}; const value = Object.prototype.hasOwnProperty.call(m, op) ? m[op] : null;"
            " timers.push(() => reply(null, value)); },"
        )
        mock = MOCK.replace(
            '(op, args, reply) => timers.push(() => reply("Denied: " + op, null)),', host_js
        ).replace(
            "() => true, () => true, () => true",
            "() => true, (item, action) => { globalThis.rgMenuAction = action; return true; }, () => true",
        )
        for script in [pre, mock, post, *engine, modules, bridge]:
            run(ctx, script)
        run(ctx, f"__rgLoadPython({json.dumps(port_source)}, {json.dumps(sdk)}, {compat})")
        run(ctx, smoke.get("action", "var p=__rgResolvePluginInstance(); (p.on_plugin_load||function(){})();"))
        for _ in range(160):
            if run(ctx, "timers.length ? (timers.shift()(), 1) : 0") == "0":
                break
        check = smoke.get("check", "true")
        passed = run(ctx, f"String(({check}))") == "true"
        return passed, None if passed else "JSC smoke check returned false"
    except Exception as error:  # noqa: BLE001 - report JSC/Python errors in the report
        return False, str(error).splitlines()[-1][:300]
    finally:
        release_context(ctx)


def _static_analysis(path: Path) -> dict:
    text = path.read_text(encoding="utf-8", errors="replace")
    imports = set()
    dex = bool(re.search(r"InMemoryDexClassLoader|__DEX_BEGIN__|dex_string\s*=|from dalvik", text))
    try:
        tree = ast.parse(text)
    except Exception:
        tree = None
    if tree:
        for node in ast.walk(tree):
            if isinstance(node, ast.ImportFrom) and node.module:
                imports.add(node.module.split(".")[0])
            elif isinstance(node, ast.Import):
                for alias in node.names:
                    imports.add(alias.name.split(".")[0])
    hooks = bool(re.search(
        r"\bhook_method\b|\bhook_all_methods\b|\bhook_all_constructors\b|\bfind_class\b|"
        r"\bget_private_field\b|\bMethodHook\b|\bdynamic_proxy\b|\bjava_subclass\b|"
        r"\bMethodReplacement\b|\bXposedHook\b|\bsend_request\s*\(|\badd_hook\s*\(",
        text,
    ))
    return {"imports": sorted(imports), "dex": dex, "androidHooks": hooks}


def _fetch_sources(entries: list[dict]) -> None:
    """Download public sources into a temp dir and compare static analysis, never executing them."""
    mismatches = 0
    with tempfile.TemporaryDirectory(prefix="rg-corpus-") as directory:
        for entry in entries:
            url = entry.get("sourceUrl")
            if not url:
                continue
            target = Path(directory) / (entry["id"].replace("/", "_") + ".plugin")
            try:
                request = urllib.request.Request(url, headers={"User-Agent": "RayGram-coverage/1.0"})
                with urllib.request.urlopen(request, timeout=25) as response:
                    data = response.read(2 * 1024 * 1024 + 1)
                if len(data) > 2 * 1024 * 1024:
                    print(f"SKIP oversized source {entry['id']}")
                    continue
                target.write_bytes(data)
                observed = _static_analysis(target)
                expected = entry["analysis"]
                for key in ("dex", "androidHooks"):
                    if observed[key] != bool(expected.get(key)):
                        mismatches += 1
                        print(f"MISMATCH {entry['id']}.{key}: manifest={expected.get(key)} observed={observed[key]}")
                if set(observed["imports"]) != set(expected.get("imports", [])):
                    mismatches += 1
                    print(f"MISMATCH {entry['id']}.imports: manifest={expected.get('imports')} observed={observed['imports']}")
            except Exception as error:  # noqa: BLE001
                print(f"FETCH-ERROR {entry['id']}: {error}")
                mismatches += 1
    print(f"Static re-analysis: {len(entries) - sum(1 for e in entries if not e.get('sourceUrl'))} public sources, {mismatches} mismatch(es)")


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, default=HERE / "manifest.json")
    parser.add_argument("--report", type=Path, default=HERE / "report.json")
    parser.add_argument("--fetch", action="store_true", help="Download public sources in a temp dir and re-check static analysis")
    args = parser.parse_args(argv)

    manifest = json.loads(args.manifest.read_text(encoding="utf-8"))
    entries = manifest["entries"]
    pre, post, sdk, compat, preflight, engine, modules, bridge = _read_runtime()
    check_ctx = _preflight_context(pre, engine, preflight)
    failures = []
    verified_entries = []
    try:
        for entry in entries:
            verified = None
            verification_error = None
            port = entry.get("port")
            if port and entry.get("status") in ("success", "partial"):
                source_path = PLUGINS / "Docs/Examples" / port
                if not source_path.is_file():
                    verification_error = f"missing port file {port}"
                else:
                    source = source_path.read_text(encoding="utf-8")
                    grants = entry.get("grants") or []
                    args_json = json.dumps([source, sdk, entry["id"], grants])
                    # The preflight checker expects the port's generated ID, not the original plugin ID.
                    metadata_id = re.search(r'^\s*__id__\s*=\s*["\']([^"\']+)', source, re.M)
                    plugin_id = metadata_id.group(1) if metadata_id else entry["id"]
                    args_json = json.dumps([source, sdk, plugin_id, grants])
                    diagnostic = run(check_ctx, f"__rgCheckPython(...{args_json})")
                    if diagnostic:
                        verification_error = "preflight: " + diagnostic.replace("\n", " | ")[:400]
                    elif not entry.get("smoke"):
                        verification_error = "missing smoke scenario in manifest"
                    else:
                        ok, error = _smoke(source, grants, entry["smoke"], pre, post, sdk, compat, engine, modules, bridge)
                        verified = ok
                        if not ok:
                            verification_error = error
                    if verification_error:
                        verified = False
                        failures.append(f"{entry['id']}: {verification_error}")
            verified_entries.append((entry, verified, verification_error))
    finally:
        release_context(check_ctx)

    if args.fetch:
        _fetch_sources(entries)

    status_counts = Counter(entry["status"] for entry in entries)
    successful = sum(1 for entry, verified, _ in verified_entries if entry["status"] == "success" and verified)
    partial = sum(1 for entry, verified, _ in verified_entries if entry["status"] == "partial" and verified)
    total = len(entries)
    public_count = sum(1 for entry in entries if entry.get("public"))
    by_category = defaultdict(Counter)
    for entry, verified, _ in verified_entries:
        effective = entry["status"]
        if effective in ("success", "partial") and not verified:
            effective = "verification_failed"
        by_category[entry["category"]][effective] += 1
    failure_reasons = Counter()
    missing_apis = Counter()
    for entry, verified, _ in verified_entries:
        if entry["status"] in ("success", "partial") and verified:
            continue
        reason = entry.get("reason") or "Unported"
        failure_reasons[reason] += 1
        for api in entry.get("missingApis") or []:
            missing_apis[api] += 1
    report = {
        "schema": 1,
        "manifest": args.manifest.name,
        "policy": manifest.get("policy", ""),
        "totals": {
            "total": total,
            "public": public_count,
            "userProvided": total - public_count,
            "success": successful,
            "partial": partial,
            "unsupported": status_counts.get("unsupported", 0),
            "notPorted": status_counts.get("not_ported", 0),
            "verificationFailed": len(failures),
            "coveragePercent": round(100.0 * successful / total, 1) if total else 0.0,
            "successOrPartialPercent": round(100.0 * (successful + partial) / total, 1) if total else 0.0,
        },
        "byCategory": {category: dict(counts) for category, counts in sorted(by_category.items())},
        "failureReasons": dict(failure_reasons.most_common()),
        "missingApis": dict(missing_apis.most_common()),
        "verificationFailures": failures,
        "entries": [
            {
                "id": entry["id"],
                "name": entry.get("name", ""),
                "category": entry.get("category", ""),
                "status": entry["status"],
                "portability": entry.get("portability", ""),
                "port": entry.get("port"),
                "verified": verified,
                "reason": entry.get("reason"),
                "missingApis": entry.get("missingApis") or [],
                "source": entry.get("sourceUrl") or entry.get("source"),
            }
            for entry, verified, _ in verified_entries
        ],
    }
    args.report.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")

    print(f"Corpus: {total} plugins ({public_count} public, {total - public_count} user-provided)")
    print(f"Successful ports: {successful}/{total} ({report['totals']['coveragePercent']}%)")
    print(f"Partial ports: {partial}; unsupported: {report['totals']['unsupported']}; not ported: {report['totals']['notPorted']}")
    print("Categories:")
    for category, counts in sorted(by_category.items()):
        summary = ", ".join(f"{key}={value}" for key, value in sorted(counts.items()))
        print(f"  {category}: {summary}")
    print("Top failure reasons:")
    for reason, count in failure_reasons.most_common(10):
        print(f"  {count:2d}  {reason}")
    print("Top missing APIs:")
    for api, count in missing_apis.most_common(12):
        print(f"  {count:2d}  {api}")
    if failures:
        print("Verification failures:")
        for failure in failures:
            print("  " + failure)
        return 1
    print(f"Report: {args.report}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
