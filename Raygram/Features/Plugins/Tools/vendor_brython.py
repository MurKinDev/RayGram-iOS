"""Refresh the offline Python runtime manually. Never run as part of an app build."""
import base64
import hashlib
import io
import json
from pathlib import Path
import tarfile
from urllib.request import urlopen

VERSION = "3.15.1"
SHA512 = "EhVKC0Kye2EVTfcBr+K2hNNnXjZv+h52/EKGvUKKfFHkklMSfjsU7MNW3ZqxjkdkY30ejgHwCHSMILmSBN1C6Q=="
DEST = Path(__file__).resolve().parents[1] / "Python" / "Vendor"


def main():
    url = f"https://registry.npmjs.org/brython/-/brython-{VERSION}.tgz"
    with urlopen(url, timeout=30) as response:
        archive = response.read()
    if hashlib.sha512(archive).digest() != base64.b64decode(SHA512):
        raise ValueError("Unexpected Brython archive")
    with tarfile.open(fileobj=io.BytesIO(archive)) as package:
        core = package.extractfile("package/brython.min.js").read()
        stdlib = package.extractfile("package/brython_stdlib.js").read().decode()
    # Keep Brython's own module records intact. No JS evaluation during extraction.
    modules, _ = json.JSONDecoder().raw_decode(stdlib.split("var scripts = ", 1)[1])
    subset = {name: modules[name] for name in ("math", "_json")}
    with urlopen(f"https://raw.githubusercontent.com/brython-dev/brython/{VERSION}/LICENCE.txt", timeout=15) as response:
        license_text = response.read()
    DEST.mkdir(parents=True, exist_ok=True)
    (DEST / "RGBrythonLicense.txt").write_bytes(license_text)
    (DEST / "RGBrython.min.js").write_bytes(core)
    (DEST / "RGBrythonModules.js").write_text(
        "__BRYTHON__.update_VFS(" + json.dumps(subset, separators=(",", ":")) + ");\n"
    )


if __name__ == "__main__":
    main()
