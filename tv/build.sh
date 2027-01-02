#!/usr/bin/env bash
# Android platform 35 and Build Tools 35.0.0. No Gradle, native ABI or Play Services dependency.
set -euo pipefail
cd "$(dirname "$0")"
tools=${BUILD_TOOLS:-"$ANDROID_HOME/build-tools/35.0.0"}
android=${ANDROID_JAR:-"$ANDROID_HOME/platforms/android-35/android.jar"}
out="$PWD/build"
mkdir -p "$out"
tmp=$(mktemp -d "$out/work.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/classes" "$tmp/res"
cp -R res/. "$tmp/res/"
cp ../app/ui/assets/images/app_icon.png "$tmp/res/drawable/mark.png"
cp ../app/ui/assets/images/ratings/rating-imdb.png "$tmp/res/drawable/imdb.png"
cp ../app/ui/assets/images/ratings/rating-critics-positive.png "$tmp/res/drawable/critics.png"
cp ../app/ui/assets/images/ratings/rating-audience-positive.png "$tmp/res/drawable/audience.png"
cp ../app/ui/assets/images/ratings/rating-audience-negative.png "$tmp/res/drawable/low_audience.png"
cp ../app/ui/assets/images/ratings/rating-critics-negative.png "$tmp/res/drawable/negative.png"
cp ../app/ui/assets/images/ratings/rating-tvmaze.png "$tmp/res/drawable/tvmaze.png"
for icon in tmdb trakt metacritic letterboxd anime ebert; do
  cp "../app/ui/assets/images/ratings/rating-$icon.png" "$tmp/res/drawable/$icon.png"
done
deps=$(python3 media.py)
IFS=: read -ra libraries <<< "$deps"
unzip -oq "$out/media/media3-effect-1.5.1.aar" "assets/shaders/*" -d "$tmp"
cp ../app/ui/assets/fonts/PlusJakartaSans.ttf "$tmp/assets/"
"$tools/aapt2" compile --dir "$tmp/res" -o "$tmp/resources.zip"
"$tools/aapt2" link -I "$android" --manifest AndroidManifest.xml -A "$tmp/assets" -o "$tmp/base.apk" --java "$tmp" "$tmp/resources.zip"
compiler="$out/ecj.jar"
if [[ ! -s "$compiler" ]]; then
  curl -fsSL --retry 3 https://repo.maven.apache.org/maven2/org/eclipse/jdt/ecj/3.39.0/ecj-3.39.0.jar -o "$compiler"
fi
echo "01f5a92ac19bb2b3bf85e295a68f2c73c264369109158b566ce9b490af982948  $compiler" | sha256sum -c -
java -jar "$compiler" -1.8 -encoding UTF-8 -g:none -classpath "$android:$deps" -d "$tmp/classes" "$tmp/net/lycro/stremio/tv/R.java" src/net/lycro/stremio/tv/*.java
(
  cd "$tmp"
  java -cp "$tools/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 22 --lib "$android" --output . classes/net/lycro/stremio/tv/*.class "${libraries[@]}"
  zip -q base.apk classes*.dex
  "$tools/zipalign" -f 4 base.apk "$out/tv-unsigned.apk"
)
if [[ -n "${TV_KEYSTORE:-}" ]]; then
  apk="$out/Stremio-TV-5.1.1.apk"
  java -jar "$tools/lib/apksigner.jar" sign --ks "$TV_KEYSTORE" --ks-pass "file:$TV_PASSWORD_FILE" --out "$apk" "$out/tv-unsigned.apk"
  java -jar "$tools/lib/apksigner.jar" verify --verbose --print-certs "$apk"
  "$tools/aapt2" dump badging "$apk"
fi
