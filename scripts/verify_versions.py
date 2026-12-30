"""Fail before native compilation on accidental version or identity drift."""
from pathlib import Path
import plistlib
import re
import tomllib

ROOT = Path(__file__).resolve().parents[1]
VERSION = "3.3.0"
BUILD = "41"


def check(label, actual, expected):
    if actual != expected:
        raise SystemExit(f"{label}: expected {expected!r}, got {actual!r}")


def verify():
    manifest = tomllib.loads((ROOT / "app/Cargo.toml").read_text())["package"]
    check("package", manifest["name"], "stremio-native")
    check("version", manifest["version"], VERSION)
    lock = tomllib.loads((ROOT / "Cargo.lock").read_text(encoding="utf-8"))
    check("lock", [p["version"] for p in lock["package"] if p["name"] == manifest["name"]], [VERSION])

    ios = ROOT / "ios"
    info = plistlib.loads((ios / "Info.plist").read_bytes())
    for key, value in {
        "CFBundleIdentifier": "net.lycro.stremiooled",
        "CFBundleVersion": BUILD,
        "CFBundleShortVersionString": VERSION,
        "CFBundleExecutable": "StremioOLED",
        "MinimumOSVersion": "16.0",
    }.items():
        check(key, info.get(key), value)
    check("default IPA build", "IOS_BUILD_NUMBER:-" + BUILD in (ios / "build.sh").read_text(encoding="utf-8"), True)
    setup = (ROOT / "setup/StremioNative.iss").read_text(encoding="utf-8")
    check("default setup version", re.findall(r'#define AppVersion "([^"]+)"', setup), [VERSION])
    check("AppId", re.findall(r"^AppId=(.+)$", setup, re.MULTILINE), ["{{9B7477C6-8E3D-4EA7-A128-EB249D052C6C}"])
    check("installer basename", "OutputBaseFilename=StremioSetup-v{#AppVersion}-x64" in setup, True)
    print(f"Windows installer, package, lockfile and iPhone build {BUILD} agree on {VERSION}")


if __name__ == "__main__":
    verify()
