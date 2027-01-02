#!/usr/bin/env bash
# Verify the same rebuilt app payload with an ephemeral certificate for instrumentation.
set -euo pipefail
tools=${BUILD_TOOLS:-"$ANDROID_HOME/build-tools/35.0.0"}
android=${ANDROID_JAR:-"$ANDROID_HOME/platforms/android-35/android.jar"}
fixture=$(mktemp -d)
mkdir -p "$fixture/assets" "$fixture/classes"
cat >"$fixture/AndroidManifest.xml" <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="net.lycro.stremio.probe">
    <uses-sdk android:minSdkVersion="22" android:targetSdkVersion="35"/>
    <instrumentation android:name=".TrackProbe" android:targetPackage="net.lycro.stremio.tv"/>
    <application android:label="Track probe"/>
</manifest>
XML
# Silence only. Two selectable audio tracks and an embedded text track.
if ! command -v ffmpeg >/dev/null; then sudo apt-get update -q && sudo apt-get install -y -q ffmpeg; fi
ffmpeg -loglevel error -f lavfi -i anullsrc=channel_layout=mono:sample_rate=22050 -i tv/tests/embedded.srt \
    -loop 1 -framerate 5 -i tv/res/drawable/home_mark.png -map 2:v -c:v libx264 -pix_fmt yuv420p -preset ultrafast -g 10 \
    -map 0:a -map 0:a -map 1:s -c:a aac -c:s srt -metadata:s:a:0 language=eng \
    -metadata:s:a:1 language=kor -metadata:s:s:0 language=eng -t 180 "$fixture/assets/tracks.mkv"
ffmpeg -loglevel error -f lavfi -i anullsrc=channel_layout=mono:sample_rate=22050 -c:a aac \
    -metadata:s:a:0 language=spa -t 180 "$fixture/assets/spanish.mkv"
java -jar tv/build/ecj.jar -1.8 -encoding UTF-8 -classpath "$android" -d "$fixture/classes" tv/tests/TrackProbe.java
"$tools/aapt2" link -I "$android" --manifest "$fixture/AndroidManifest.xml" -A "$fixture/assets" -o "$fixture/probe.apk"
java -cp "$tools/lib/d8.jar" com.android.tools.r8.D8 --min-api 22 --lib "$android" --output "$fixture" "$fixture"/classes/net/lycro/stremio/probe/*.class
(cd "$fixture"; zip -q probe.apk classes.dex)
keytool -genkeypair -alias ci -keystore "$fixture/ci.jks" -storepass fixture -keypass fixture -dname 'CN=Test Only' -keyalg RSA -validity 1
for package in tv/build/tv-unsigned.apk "$fixture/probe.apk"; do
    "$tools/apksigner" sign --ks "$fixture/ci.jks" --ks-pass pass:fixture --out "$fixture/signed.apk" "$package"
    adb install -r "$fixture/signed.apk"
done
adb shell am instrument -w -e sidecar "https://raw.githubusercontent.com/Lycro0/Stremio/$GITHUB_SHA/tv/tests/sidecar.srt" \
    net.lycro.stremio.probe/.TrackProbe | tee smoke/tracks.txt
adb logcat -d -s TrackProbe:I > smoke/track-log.txt
cat smoke/track-log.txt
grep -q 'TRACK_SWITCH_PASS' smoke/tracks.txt
