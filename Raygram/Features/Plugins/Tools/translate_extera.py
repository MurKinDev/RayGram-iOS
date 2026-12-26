"""Best-effort offline translator for single-file exteraGram plugins.

    python3 Raygram/Features/Plugins/Tools/translate_extera.py input.plugin -o out.rgplug

This rewrites supported high-level imports and reports Android/Java-only APIs.
It never rewrites hook targets: plugins using them need a manual iOS port.
"""
from __future__ import annotations

import argparse
import ast
from dataclasses import dataclass
from pathlib import Path
import sys

SUPPORTED_REWRITES = {
    "base_plugin": "raygram",
    "ui.settings": "raygram",
}

# Modules that exist as shims in the RayGram Python bridge.
SHIM_MODULES = {"android_utils", "log_utils", "ui", "raygram"}

UNSUPPORTED_ROOTS = {
    "android",
    "java",
    "org",
    "com",
    "hook_utils",
    "extera_utils",
    "client_utils",
    "plugin_settings",
}


@dataclass
class Issue:
    line: int
    message: str


@dataclass
class Translation:
    source: str
    changed: bool
    issues: list[Issue]


def translate(source: str) -> Translation:
    try:
        tree = ast.parse(source)
    except SyntaxError as error:
        return Translation(source, False, [Issue(error.lineno or 1, f"Python syntax error: {error.msg}")])

    edits: list[tuple[int, int, str, str]] = []
    issues: list[Issue] = []
    for node in ast.walk(tree):
        if isinstance(node, ast.ImportFrom):
            module = node.module or ""
            root = module.split(".", 1)[0]
            if root in UNSUPPORTED_ROOTS:
                issues.append(Issue(node.lineno, f"unsupported Android API: {module}"))
                continue
            target = SUPPORTED_REWRITES.get(module)
            if target is not None:
                names = ", ".join(alias.name if not alias.asname else f"{alias.name} as {alias.asname}" for alias in node.names)
                replacement = f"from {target} import {names}"
                old = _line(source, node.lineno)
                if old.strip() != replacement:
                    edits.append((node.lineno, node.col_offset, old, replacement))
        elif isinstance(node, ast.Import):
            for alias in node.names:
                root = alias.name.split(".", 1)[0]
                if root in UNSUPPORTED_ROOTS:
                    issues.append(Issue(node.lineno, f"unsupported Android API: {alias.name}"))
        elif isinstance(node, ast.Attribute) and node.attr in {
            "hook_method", "hook_call_site", "hook_field_read", "hook_field_write",
            "hook_string_constant", "hook_return_value", "get_method", "get_field",
        }:
            issues.append(Issue(node.lineno, f"unsupported low-level hook: {node.attr}"))

    if edits:
        lines = source.splitlines(keepends=True)
        for line_number, _column, _old, replacement in sorted(edits, reverse=True):
            original = lines[line_number - 1]
            newline = "\n" if original.endswith("\n") else ""
            lines[line_number - 1] = replacement + newline
        source = "".join(lines)

    return Translation(source, bool(edits), issues)


def _line(source: str, number: int) -> str:
    lines = source.splitlines()
    return lines[number - 1] if 0 < number <= len(lines) else ""


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("-o", "--output", type=Path)
    args = parser.parse_args(argv)
    result = translate(args.input.read_text(encoding="utf-8"))
    if args.output:
        args.output.write_text(result.source, encoding="utf-8")
    if result.changed:
        print(f"Rewritten: {args.input}")
    for issue in result.issues:
        print(f"line {issue.line}: {issue.message}", file=sys.stderr)
    if result.issues:
        print("Manual iOS port required; the translated output is not fully compatible.", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
