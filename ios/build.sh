#!/bin/bash
set -euo pipefail
swiftc -swift-version 5 -parse-as-library ios/StremioCore/ReleaseAsset.swift ios/tests/ReleaseAssetTests.swift -o release-asset-tests
./release-asset-tests
swiftc -swift-version 5 -parse-as-library ios/StremioCore/HomeRotation.swift ios/tests/HomeRotationTests.swift -o rotation-tests
./rotation-tests
swiftc -swift-version 5 -parse-as-library ios/Features/Clips/PreviewIndex.swift ios/tests/PreviewTests.swift -o preview-tests
./preview-tests
swiftc -swift-version 5 -parse-as-library ios/StremioCore/TitleRatings.swift ios/tests/TitleRatingsTests.swift -o ratings-tests
./ratings-tests
swiftc -swift-version 5 -parse-as-library ios/StremioCore/CinemaCredits.swift ios/tests/CinemaTests.swift -o cinema-tests
./cinema-tests
swiftc -swift-version 5 -parse-as-library ios/StremioCore/ArtworkURLResolver.swift ios/StremioCore/ArtworkTransfer.swift ios/tests/ArtworkTests.swift -o artwork-tests
./artwork-tests
app=Payload/StremioOLED.app
swiftc -swift-version 5 -parse-as-library ios/DownloadStorage.swift ios/tests/DownloadSafetyTests.swift -o download-tests
./download-tests
swiftc -swift-version 5 -parse-as-library ios/API.swift ios/LibrarySync.swift ios/Addon.swift ios/tests/SyncTests.swift -o sync-tests
./sync-tests
swiftc -swift-version 5 -parse-as-library ios/API.swift ios/LibrarySync.swift ios/Addon.swift ios/tests/AccountTests.swift -o account-tests
./account-tests
swiftc -swift-version 5 -parse-as-library ios/CaptionText.swift ios/CaptionTimeline.swift ios/tests/CaptionTests.swift -o caption-tests
./caption-tests
swiftc -swift-version 5 -parse-as-library ios/API.swift ios/LibrarySync.swift ios/Addon.swift ios/tests/CatalogTests.swift -o catalog-tests
./catalog-tests
swiftc -swift-version 5 -parse-as-library ios/ViewerIdentity.swift ios/tests/ViewerTests.swift -o viewer-tests
./viewer-tests
swiftc -swift-version 5 -parse-as-library ios/API.swift ios/LibrarySync.swift ios/Addon.swift ios/StremioCore/*.swift ios/tests/CoreTests.swift -o core-tests
./core-tests
swiftc -swift-version 5 -parse-as-library ios/API.swift ios/LibrarySync.swift ios/Addon.swift ios/ViewerIdentity.swift ios/StremioCore/*.swift ios/Features/Releases/LibraryReleaseTracker.swift ios/tests/ReleaseTests.swift -o release-tests
./release-tests
swiftc -swift-version 5 -parse-as-library ios/API.swift ios/LibrarySync.swift ios/Addon.swift ios/StremioCore/*.swift ios/tests/EpisodeIdentityTests.swift -o episode-tests
./episode-tests
swiftc -swift-version 5 -parse-as-library ios/API.swift ios/LibrarySync.swift ios/Addon.swift ios/StreamRanking.swift ios/ViewerIdentity.swift ios/tests/SourceTests.swift -o source-tests
./source-tests
swiftc -swift-version 5 -parse-as-library ios/PlayerLayoutCoordinator.swift ios/tests/PlayerLayoutTests.swift -o layout-tests
./layout-tests
swiftc -swift-version 5 -parse-as-library ios/CaptionCoordinator.swift ios/tests/SubtitleSelectionTests.swift -o subtitle-tests
./subtitle-tests
swiftc -swift-version 5 -parse-as-library ios/PlaybackMetrics.swift ios/tests/MetricsTests.swift -o metrics-tests
./metrics-tests
swiftc -swift-version 5 -parse-as-library ios/TrackKey.swift ios/tests/TrackKeyTests.swift -o track-tests
./track-tests
swiftc -swift-version 5 -parse-as-library ios/PlaybackRouting.swift ios/tests/RoutingTests.swift -o routing-tests
./routing-tests
swiftc -swift-version 5 -parse-as-library ios/RemuxPlan.swift ios/tests/RemuxTests.swift -o remux-tests
./remux-tests
# Some macOS runner images provide a metal stub without the compiler.
if ! xcrun -sdk iphoneos metal --version >/dev/null 2>&1; then
  xcodebuild -downloadComponent MetalToolchain
  xcrun -sdk iphoneos metal --version
fi
# App build: XcodeGen project + SwiftPM KSPlayer (pinned in ios/project.yml), unsigned.
export HOMEBREW_NO_AUTO_UPDATE=1
bash scripts/xcodegen.sh generate --spec ios/project.yml
xcodebuild -project ios/StremioOLED.xcodeproj -scheme StremioOLED -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build \
  -skipPackagePluginValidation -skipMacroValidation \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
built=build/Build/Products/Release-iphoneos/StremioOLED.app
test -d "$built"
rm -rf Payload
mkdir -p Payload
cp -R "$built" "$app"
plutil -replace CFBundleVersion -string "${IOS_BUILD_NUMBER:-51}" "$app/Info.plist"
plutil -lint "$app/Info.plist"
test -d "$app/LaunchScreen.storyboardc"
for size in 120 180; do
  sips -z "$size" "$size" app/ui/assets/images/app_icon.png --out "$app/Icon$size.png"
done
# Reuse the licensed iPhone runtime from the integrated preview. No Discord credentials in CI.
framework="$app/Frameworks/discord_partner_sdk.framework"
mkdir -p "$framework"
if [[ -n "${DISCORD_IOS_FRAMEWORK:-}" ]]; then
  cp "$DISCORD_IOS_FRAMEWORK"/{Info.plist,discord_partner_sdk} "$framework/"
else
  curl -fLsS --retry 3 https://github.com/Lycro0/Stremio/releases/download/ios-preview-2-1/StremioOLED.ipa -o runtime.ipa
  echo "6d2d432d5cb760ad12ae26beacf78cdc2f11b99668b8db54e83c9713bfd4d935  runtime.ipa" | shasum -a 256 -c -
  unzip -oq runtime.ipa "$framework/*"
fi
echo "a7f2544842128f112055097797bc52e2ca0d514c7048b6a26e2c826aa74dd525  $framework/discord_partner_sdk" | shasum -a 256 -c -
plutil -lint "$framework/Info.plist"
xcrun lipo "$framework/discord_partner_sdk" -verify_arch arm64
test -x "$framework/discord_partner_sdk"
test -x "$app/StremioOLED"
xcrun lipo "$app/StremioOLED" -verify_arch arm64
# Every @rpath dylib/framework the app (or an embedded framework) links must be in Frameworks/.
echo "Embedded frameworks:"; ls -1 "$app/Frameworks"
missing=0
for bin in "$app/StremioOLED" "$app"/Frameworks/*.framework/*; do
  [[ -f "$bin" && -x "$bin" ]] || continue
  file "$bin" | grep -q "Mach-O" || continue
  while read -r dep; do
    rel=${dep#@rpath/}
    case "$rel" in libswift*.dylib) continue ;; esac  # Swift runtime ships with iOS
    if [[ ! -e "$app/Frameworks/$rel" ]]; then
      echo "missing $dep (needed by ${bin#$app/})"; missing=1
    fi
  done < <(otool -L "$bin" | awk 'NR>1 && $1 ~ /^@rpath\// {print $1}')
done
test "$missing" = 0
zip -qr stremio.ipa Payload
unzip -t stremio.ipa
