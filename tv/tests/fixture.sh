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
# Silence only. Three selectable audio tracks and an embedded text track.
if ! command -v ffmpeg >/dev/null; then sudo apt-get update -q && sudo apt-get install -y -q ffmpeg; fi
ffmpeg -loglevel error -f lavfi -i anullsrc=channel_layout=mono:sample_rate=22050 -i tv/tests/embedded.srt \
    -loop 1 -framerate 5 -i tv/res/drawable/home_mark.png -map 2:v -c:v libx264 -pix_fmt yuv420p -preset ultrafast -g 10 \
    -map 0:a -map 0:a -map 0:a -map 1:s -c:a aac -ar:a:2 44100 -c:s srt -metadata:s:a:0 language=eng \
    -metadata:s:a:1 language=kor -metadata:s:a:2 language=kor -metadata:s:a:2 title=Commentary -metadata:s:s:0 language=eng -t 180 "$fixture/assets/tracks.mkv"
ffmpeg -loglevel error -f lavfi -i anullsrc=channel_layout=mono:sample_rate=22050 -map 0:a -map 0:a -c:a aac -ar:a:1 44100 \
    -metadata:s:a:0 language=spa -metadata:s:a:1 language=fra -t 180 "$fixture/assets/spanish.mkv"
out="$fixture/assets/base.mp4"
ffmpeg -y -loglevel error -loop 1 -framerate 5 -i tv/res/drawable/home_mark.png -vf scale=320:180 -c:v libx265 -x265-params 'pools=none:log-level=error' -preset ultrafast -pix_fmt yuv420p -tag:v hvc1 -t 15 "$out"
python3 - "$out" <<'PY'
# Signal Profile 7 around a small HEVC base layer. moov follows mdat, so
# extending the sample entry keeps every media chunk offset intact.
from pathlib import Path
import sys
p=Path(sys.argv[1])
data=bytearray(p.read_bytes())
box=bytes.fromhex('00000020')+b'dvcC'+bytes([1,0,7<<1,(6<<3)|7])+bytes(20)
pos=data.index(b'moov',data.index(b'mdat'))
for kind in (b'moov',b'trak',b'mdia',b'minf',b'stbl',b'stsd',b'hvc1'):
    pos=data.index(kind,pos)
    end=pos-4+int.from_bytes(data[pos-4:pos],'big')
    data[pos-4:pos]=(end-pos+4+len(box)).to_bytes(4,'big')
data[pos:pos+4]=b'dvhe'
data[end:end]=box
p.write_bytes(data)
PY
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
