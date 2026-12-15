#!/bin/bash
set -euo pipefail
app=Payload/StremioOLED.app
mkdir -p "$app"
swiftc -swift-version 5 -parse-as-library ios/API.swift ios/Addon.swift ios/tests/AccountTests.swift -o account-tests
./account-tests
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -isysroot "$sdk" -O2 -Wall -c ios/PresenceBridge.c -o bridge.o
xcrun --sdk iphoneos swiftc -import-objc-header ios/PresenceBridge.h bridge.o -Xlinker -rpath -Xlinker /usr/lib/swift -Xlinker -rpath -Xlinker @executable_path/Frameworks -swift-version 5 -parse-as-library -sdk "$sdk" -target arm64-apple-ios16.0 -O ios/*.swift -o "$app/StremioOLED"
cp ios/Info.plist "$app/"
plutil -replace CFBundleVersion -string "${GITHUB_RUN_NUMBER:-1}" "$app/Info.plist"
plutil -lint "$app/Info.plist"
for size in 120 180; do
  sips -z "$size" "$size" app/ui/assets/images/app_icon.png --out "$app/Icon$size.png"
done
# Reuse the licensed iPhone runtime from the integrated preview. No Discord credentials in CI.
framework="$app/Frameworks/discord_partner_sdk.framework"
mkdir -p "$framework"
if [[ -n "${DISCORD_IOS_FRAMEWORK:-}" ]]; then
  cp "$DISCORD_IOS_FRAMEWORK"/{Info.plist,discord_partner_sdk} "$framework/"
else
  curl -fLsS --retry 3 https://github.com/Lycro0/stremio-native-oled/releases/download/ios-preview-2-1/StremioOLED.ipa -o runtime.ipa
  echo "6d2d432d5cb760ad12ae26beacf78cdc2f11b99668b8db54e83c9713bfd4d935  runtime.ipa" | shasum -a 256 -c -
  unzip -oq runtime.ipa "$framework/*"
fi
echo "a7f2544842128f112055097797bc52e2ca0d514c7048b6a26e2c826aa74dd525  $framework/discord_partner_sdk" | shasum -a 256 -c -
plutil -lint "$framework/Info.plist"
xcrun lipo "$framework/discord_partner_sdk" -verify_arch arm64
test -x "$framework/discord_partner_sdk"
test -x "$app/StremioOLED"
xcrun lipo "$app/StremioOLED" -verify_arch arm64
zip -qr StremioOLED.ipa Payload
unzip -t StremioOLED.ipa
