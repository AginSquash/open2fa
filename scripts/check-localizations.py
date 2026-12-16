#!/usr/bin/env python3
"""Check translations and regenerate in isolation so builds never edit the checkout."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


def fail(path, message):
    raise SystemExit(f"{path}: error: {message}")


def signatures(path):
    data = subprocess.check_output(["plutil", "-convert", "json", "-o", "-", path])
    values = json.loads(data)
    # plutil silently collapses duplicate keys. Keep one entry per line.
    if len(re.findall(r'^\s*"', path.read_text(), re.MULTILINE)) != len(values):
        fail(path, "Duplicate key or invalid entry layout")
    result = {}
    for key, value in values.items():
        if not value.strip():
            fail(path, f"Empty translation for {key}")
        if path.name == "AppShortcuts.strings" and value.count("${applicationName}") != 1:
            fail(path, f"Missing or repeated application name in {key}")
        if path.name == "Localizable.strings" and not re.fullmatch(r"[a-z]\w*(\.[a-z]\w*)+", key):
            fail(path, f"Expected a namespaced lowerCamelCase key, got {key}")
        tokens = re.findall(r"%(?:%|@|lld|llu|d|.)?", value)
        if any(t not in ("%d", "%lld", "%llu", "%@", "%%") for t in tokens):
            fail(path, f"Unsupported format in {key}: {tokens}")
        if "%llu" in tokens and ("%d" in tokens or "%lld" in tokens):
            fail(path, f"Mixed signed and unsigned arguments in {key}")
        result[key] = tokens
    return result


def check_generated(inputs):
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        outputs = []
        for path in inputs:
            (root / path.parent).mkdir(parents=True, exist_ok=True)
            if path.name.endswith(".generated.swift"):
                outputs.append(path)
            else:
                shutil.copyfile(path, root / path)
        subprocess.run(["swiftgen", "config", "run", "--quiet"], cwd=root, check=True)
        for path in outputs:
            if (root / path).read_bytes() != path.read_bytes():
                fail(path, "Stale SwiftGen output. Run 'swiftgen config run' in the repository root.")


if __name__ == "__main__":
    lines = Path("scripts/localization-inputs.xcfilelist").read_text().splitlines()
    inputs = [Path(line.removeprefix("$(SRCROOT)/")) for line in lines if line]
    for path in inputs:
        if path.suffix != ".strings" or path.parent.name == "en.lproj":
            continue
        base = signatures(path.parent.parent / "en.lproj" / path.name)
        translated = signatures(path)
        for key in sorted(base.keys() | translated.keys()):
            if base.get(key) != translated.get(key):
                fail(path, f"{key}: expected {base.get(key)}, got {translated.get(key)}")
    if shutil.which("swiftgen"):
        check_generated(inputs)
