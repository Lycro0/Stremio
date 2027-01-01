#!/bin/bash
# Run against a disposable iPhone simulator. The device-only XcodeGen project
# and unsigned IPA use the original build settings and a separate build root.
set -euo pipefail
mkdir -p smoke
xcodebuild -version
if ! xcrun -sdk iphonesimulator metal --version >/dev/null 2>&1; then
  xcodebuild -downloadComponent MetalToolchain
fi
# Destination matching happens before command-line overrides are applied.
# Build a clean copy so a Simulator request can never alter the IPA target.
work="$RUNNER_TEMP/simulator"
mkdir -p "$work"
cp -R ios "$work/"
mkdir -p "$work/app/ui/assets/images"
cp -R app/ui/assets/images/ratings "$work/app/ui/assets/images/"
sed -e 's/SUPPORTED_PLATFORMS: iphoneos/SUPPORTED_PLATFORMS: iphonesimulator/' \
    -e 's/SDKROOT: iphoneos/SDKROOT: iphonesimulator/' \
    -e "s/ARCHS: arm64/ARCHS: $(uname -m)/" ios/project.yml > "$work/ios/project.yml"
bash scripts/xcodegen.sh generate --spec "$work/ios/project.yml"
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
phones = [p for runtime, entries in devices.items() if "iOS" in runtime
          for p in entries if p["name"].startswith("iPhone")]
print(next((p for p in phones if p["name"] == "iPhone 16"), phones[0])["udid"])')
xcrun simctl boot "$device"
trap 'xcrun simctl shutdown "$device" || true' EXIT
xcodebuild -quiet -project "$work/ios/StremioOLED.xcodeproj" -scheme StremioOLED -configuration Debug \
  -sdk iphonesimulator -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath build-sim -skipPackagePluginValidation -skipMacroValidation \
  ONLY_ACTIVE_ARCH=YES \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
xcrun simctl bootstatus "$device" -b
for icon in imdb critics-positive critics-negative audience-positive audience-negative tmdb tvmaze trakt metacritic kitsu anime ebert letterboxd; do
  test -s "build-sim/Build/Products/Debug-iphonesimulator/StremioOLED.app/rating-$icon.png"
done
xcrun simctl install "$device" build-sim/Build/Products/Debug-iphonesimulator/StremioOLED.app
bundle=net.lycro.stremiooled
capture() {
  local label=$1
  shift
  xcrun simctl launch --terminate-running-process "$device" "$bundle" "$@"
  sleep 9
  xcrun simctl io "$device" screenshot "smoke/$label.png"
  xcrun simctl terminate "$device" "$bundle"
}
xcrun simctl launch "$device" "$bundle"
# On a cold simulator the system launch screen can outlast the first capture.
# Sample the real animation without changing its duration or skipping startup.
for frame in 1 2 3 4 5 6 7 8; do
  sleep 0.35
  xcrun simctl io "$device" screenshot "smoke/intro-$frame.png"
done
sleep 3
xcrun simctl io "$device" screenshot smoke/profiles.png
xcrun simctl terminate "$device" "$bundle"
capture plain -StremioPendingArtwork
capture pending -StremioHome -StremioPendingArtwork
capture home -StremioHome
capture detail -StremioHome -StremioDetails
capture switcher -StremioHome -StremioSwitcher
capture series -StremioHome -StremioSeries
capture offline -StremioHome -StremioFixtures
capture search -StremioSearch
capture clips -StremioClips
for tab in Home Clips Details; do
  args=("-Stremio$tab" -StremioPreviewCheck)
  if [[ "$tab" == Details ]]; then args+=(-StremioHome); fi
  xcrun simctl launch --stdout="$PWD/smoke/native-$tab.log" "$device" "$bundle" "${args[@]}"
  sleep 7
  xcrun simctl io "$device" screenshot "smoke/native-$tab-before.png"
  sleep 7
  xcrun simctl io "$device" screenshot "smoke/native-$tab-a.png"
  sleep 4
  xcrun simctl io "$device" screenshot "smoke/native-$tab-b.png"
  cat "smoke/native-$tab.log"
  xcrun simctl terminate "$device" "$bundle"
done
capture library -StremioLibrary
xcrun simctl ui "$device" content_size accessibility-large
capture accessible -StremioHome -StremioFixtures

# A ready AVPlayerLayer alone can still show a black, paused frame.
for tab in Home Clips Details; do
  grep -q 'Native preview advancing' "smoke/native-$tab.log"
  grep -q 'frame ready, muted=false' "smoke/native-$tab.log"
done
