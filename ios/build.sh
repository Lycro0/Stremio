#!/bin/bash
set -euo pipefail
app=Payload/StremioOLED.app
mkdir -p "$app"
sdk=$(xcrun --sdk iphoneos --show-sdk-path)
xcrun --sdk iphoneos clang -target arm64-apple-ios16.0 -isysroot "$sdk" -O2 -Wall -c ios/PresenceBridge.c -o bridge.o
xcrun --sdk iphoneos swiftc -import-objc-header ios/PresenceBridge.h bridge.o -Xlinker -rpath -Xlinker /usr/lib/swift -Xlinker -rpath -Xlinker @executable_path/Frameworks -swift-version 5 -parse-as-library -sdk "$sdk" -target arm64-apple-ios16.0 -O ios/*.swift -o "$app/StremioOLED"
cp ios/Info.plist "$app/"
plutil -replace CFBundleVersion -string "${GITHUB_RUN_NUMBER:-1}" "$app/Info.plist"
plutil -lint "$app/Info.plist"
for size in 120 180; do
  sips -z "$size" "$size" app/ui/assets/images/app_icon.png --out "$app/Icon$size.png"
done
test -x "$app/StremioOLED"
xcrun lipo "$app/StremioOLED" -verify_arch arm64
zip -qr StremioOLED.ipa Payload
unzip -t StremioOLED.ipa
