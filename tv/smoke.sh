#!/usr/bin/env bash
set -euo pipefail
mkdir -p smoke
device=net.lycro.stremio.tv
apk=Stremio-TV-5.1.2.apk
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
timeout 300 sdkmanager 'system-images;android-30;default;x86_64' 'emulator' >smoke/sdk.txt
echo 'Android emulator package installed'
export ANDROID_USER_HOME="$RUNNER_TEMP/android"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
mkdir -p "$ANDROID_AVD_HOME"
echo no | avdmanager create avd -n tv -p "$ANDROID_AVD_HOME/tv.avd" -k 'system-images;android-30;default;x86_64' --device tv_1080p
avdmanager list avd
test -s "$ANDROID_AVD_HOME/tv.avd/config.ini"
if [ ! -s "$ANDROID_AVD_HOME/tv.ini" ]; then
    printf 'avd.ini.encoding=UTF-8\npath=%s/tv.avd\ntarget=android-30\n' "$ANDROID_AVD_HOME" > "$ANDROID_AVD_HOME/tv.ini"
fi
emulator -list-avds
emulator -avd tv -skin 1920x1080 -no-snapshot -no-window -no-audio -no-boot-anim -gpu swiftshader -no-metrics -no-snapshot-save -no-snapshot-load -accel on >smoke/emulator.log 2>&1 &
emupid=$!
trap 'timeout 8 adb logcat -d -s AndroidRuntime:E > smoke/crash.log || true; timeout 8 adb emu kill || true; tail -35 smoke/emulator.log' EXIT
sleep 8
kill -0 "$emupid" || exit 1
adb devices
timeout 100 adb wait-for-device
timeout 180 bash -c 'until [[ $(adb shell getprop sys.boot_completed | tr -d "\r") == 1 ]]; do sleep 2; done'
sleep 10
adb shell wm size 1920x1080
adb shell wm density 320
adb shell settings put system accelerometer_rotation 0
adb shell settings put secure show_ime_with_hard_keyboard 0
bash tv/tests/fixture.sh
adb uninstall net.lycro.stremio.probe
adb uninstall "$device"
adb install -r "$apk"
adb shell am start -W -n "$device/.MainActivity"
sleep 8
capture() {
  sleep 1
  echo "Checking $1"
  adb exec-out screencap -p >"smoke/$1.png"
  timeout 30 adb shell uiautomator dump "/sdcard/check-$1.xml"
  adb exec-out cat "/sdcard/check-$1.xml" >"smoke/$1.xml"
  grep -q "package=\"$device\"" "smoke/$1.xml"
  grep -Fq "$2" "smoke/$1.xml"
}
key() {
  for code in "$@"; do
    adb shell input keyevent "$code"
    sleep 1
  done
}
capture home "Popular films"
key DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_CENTER
capture search "Find titles"
key BACK
# An open software keyboard may consume the first Back.
if adb shell dumpsys window | grep 'mCurrentFocus=' | grep -q "$device"; then
  timeout 30 adb shell uiautomator dump /sdcard/tree.xml
  if adb shell cat /sdcard/tree.xml | grep -q 'Find titles'; then key BACK; fi
fi
capture returned "Popular films"
key DPAD_LEFT DPAD_CENTER
capture library "Save titles from their details page"
key BACK DPAD_LEFT DPAD_LEFT DPAD_CENTER
capture discover "All genres"
key DPAD_DOWN DPAD_RIGHT DPAD_CENTER
capture series "Series"
adb shell am force-stop "$device"
adb shell am start -W -n "$device/.MainActivity"
sleep 4
key DPAD_RIGHT DPAD_RIGHT DPAD_CENTER
for attempt in $(seq 1 25); do
  adb logcat -d -s StremioPreview:I > smoke/frames.log
  if grep -q 'Clip frame rendered' smoke/frames.log; then break; fi
  sleep 2
done
capture clips "Previous"
cat smoke/frames.log
grep -q 'Clip frame rendered' smoke/frames.log
key DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_CENTER
sleep 6
key MEDIA_PAUSE
capture transport "Sleep timer"
key MEDIA_FAST_FORWARD
capture seeking "Play"
adb logcat -d -s StremioTransport:I > smoke/player.log
grep -q "First video frame" smoke/player.log
key DPAD_UP
capture focused-seek "Seek"
key DPAD_UP
capture player-top "Back"
key DPAD_DOWN DPAD_DOWN
capture player-bottom "Play"
key DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_CENTER DPAD_LEFT
capture volume "Volume"
python3 - <<'VERIFY'
import xml.etree.ElementTree as ET
def selected(name):
    return next(n.get("content-desc") for n in ET.parse("smoke/"+name+".xml").iter("node") if n.get("focused")=="true")
assert selected("player-top") == "Back"
assert selected("player-bottom") == "Play"
assert selected("volume") == "Volume 95%", selected("volume")
VERIFY
key DPAD_CENTER DPAD_UP
adb shell input keyevent --longpress DPAD_RIGHT
sleep 1
adb logcat -d -s StremioTransport:I > smoke/player.log
test "$(grep -c "Commit scrub" smoke/player.log)" = 1
key MENU
capture tools "Playback tools"
python3 - <<'VERIFY'
import xml.etree.ElementTree as ET
assert any(n.get("focused") == "true" and n.get("text") == "Playback information"
           for n in ET.parse("smoke/tools.xml").iter("node"))
VERIFY
key BACK
python3 tv/tests/touch.py player
key BACK
key BACK DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_CENTER
capture account "Stremio account"
adb shell am force-stop "$device"
adb shell am start -W -n "$device/.MainActivity"
sleep 4
key DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_CENTER
capture settings "Mute all trailers"
key DPAD_DOWN DPAD_CENTER
capture playback "Remember player changes"
key BACK DPAD_RIGHT DPAD_RIGHT DPAD_CENTER
capture source "Streaming source"
adb shell am force-stop "$device"
adb shell am start -W -n "$device/.MainActivity"
sleep 6
capture cold "Popular films"
key DPAD_DOWN DPAD_CENTER
sleep 4
capture detail "Trailer"
python3 - <<'VERIFY'
import xml.etree.ElementTree as ET
def focus(page):
    return [node.get('text') for node in ET.parse('smoke/'+page+'.xml').iter('node') if node.get('focused')=='true']
assert focus('detail')==['Play'], focus('detail')
VERIFY
key DPAD_CENTER
capture play-sources "Sign in to Stremio"
key BACK DPAD_UP DPAD_RIGHT DPAD_CENTER
capture muted "Unmute"
adb shell am force-stop "$device"
adb shell am start -W -n "$device/.MainActivity"
sleep 4
capture persisted "Unmute"
key DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_RIGHT DPAD_CENTER
capture profiles "Manage profiles"
key DPAD_DOWN DPAD_CENTER
capture new-profile "Profile name"
adb shell input text FilmClub
key DPAD_DOWN DPAD_DOWN DPAD_DOWN DPAD_CENTER
capture saved-profile "FilmClub"
adb shell am force-stop "$device"
adb shell am start -W -n "$device/.MainActivity"
sleep 3
capture choose-profile "FilmClub"
key DPAD_RIGHT DPAD_CENTER
sleep 4
capture second-home "Popular films"
grep -Fq 'text="Mute"' smoke/second-home.xml
adb shell am force-stop "$device"
adb shell am start -W -n "$device/.MainActivity"
sleep 3
key DPAD_CENTER
sleep 4
capture original-home "Unmute"
python3 tv/tests/touch.py discover
adb logcat -d -s AndroidRuntime:E > smoke/crash.log
! grep -q 'FATAL EXCEPTION' smoke/crash.log
echo "Android TV installation, launcher, remote navigation and restart passed"
