"""Static checks for legacy integrations accidentally restored during upstream merges."""

from pathlib import Path
import re
import sys


ROOT = Path(__file__).resolve().parents[1]
PROJECT = "https://github.com/MurKinDev/RayGram-iOS"
LEGACY = re.compile(
    r"(?:https?://|applinks:|webcredentials:|[\"'])(?:[\w-]+\.)*"
    r"(?:raygram\.app|swiftgram\.app|(?:ray|ghost)pixel\.win)\b"
    r"|raw\.githubusercontent\.com/(?:Raygram|Swiftgram)/"
    r"|github\.com/Raygram/|6471879502|5846791198|(?:Raygram|Swiftgram)Bot\b"
    r"|\b(?:getSGApiToken|postSGReceipt|updateSGGHSettingsInteractivelly|"
    r"updateSGWebSettingsInteractivelly|forceGTranslate|sgGTranslate|APP_SG_CONFIG)\b",
    re.IGNORECASE,
)


def main():
    failures = []
    files = [ROOT / "README.md"]
    for folder in ("Raygram", "Telegram", "submodules"):
        files.extend(p for p in (ROOT / folder).rglob("*")
                     if p.name in {"BUILD", "BUILD.bazel"} or
                     p.suffix in {".swift", ".strings", ".entitlements", ".plist", ".bzl"})
    for path in files:
        if not path.is_file():
            continue
        data = path.read_bytes()
        encoding = "utf-16" if data.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8"
        text = data.decode(encoding, errors="replace")
        for match in LEGACY.finditer(text):
            line = text.count("\n", 0, match.start()) + 1
            failures.append(f"{path.relative_to(ROOT)}:{line}: {match.group()}")
    for name in ("README.md", "Raygram/RGSettingsMenu/Sources/Screens/RGSettingsDataScreens.swift"):
        if PROJECT not in (ROOT / name).read_text():
            failures.append(f"{name}: missing project URL")
    engine = ROOT / "Raygram/Features/Messages/Sources/Translation/RGTranslationEngine.swift"
    source = engine.read_text()
    if "guard RGMessagesPolicy.translationService == .google" not in source:
        failures.append("Missing Google service check in the translation client")
    policy = ROOT / "Raygram/Features/Shared/Sources/Messages/RGMessagesPolicy.swift"
    if "translationThirdPartyAccepted.value ? .google : .telegram" not in policy.read_text():
        failures.append("Review translation consent policy")
    if failures:
        print("\n".join(failures), file=sys.stderr)
        return 1
    print("RayGram network source checks passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
