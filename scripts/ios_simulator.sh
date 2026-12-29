#!/bin/bash
# Run against a disposable iPhone simulator. The device-only XcodeGen project
# and unsigned IPA use the original build settings and a separate build root.
set -euo pipefail
mkdir -p smoke
xcodebuild -version
command -v xcodegen >/dev/null || brew install xcodegen
if ! xcrun -sdk iphonesimulator metal --version >/dev/null 2>&1; then
  xcodebuild -downloadComponent MetalToolchain
fi
xcodegen generate --spec ios/project.yml
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
phones = [p for runtime, entries in devices.items() if "iOS" in runtime
          for p in entries if p["name"].startswith("iPhone")]
print(next((p for p in phones if p["name"] == "iPhone 16"), phones[0])["udid"])')
xcrun simctl boot "$device"
trap 'xcrun simctl shutdown "$device" || true' EXIT
xcodebuild -quiet -project ios/StremioOLED.xcodeproj -scheme StremioOLED -configuration Debug \
  -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
  -derivedDataPath build-sim -skipPackagePluginValidation -skipMacroValidation \
  SUPPORTED_PLATFORMS=iphonesimulator ARCHS="$(uname -m)" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" build-sim/Build/Products/Debug-iphonesimulator/StremioOLED.app
bundle=net.lycro.stremiooled
capture() {
  local label=$1
  shift
  xcrun simctl launch --terminate-running-process "$device" "$bundle" "$@"
  sleep 6
  xcrun simctl io "$device" screenshot "smoke/$label.png"
  xcrun simctl terminate "$device" "$bundle"
}
capture profiles
capture home -StremioHome
capture offline -StremioHome -StremioFixtures
capture search -StremioSearch
capture library -StremioLibrary
xcrun simctl ui "$device" content_size accessibility-large
capture accessible -StremioHome -StremioFixtures
