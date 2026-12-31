#!/usr/bin/env bash
set -euo pipefail
mkdir -p smoke
device=net.lycro.stremio.tv
apk=Stremio-TV-4.2.0.apk
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
sdkmanager 'system-images;android-30;default;x86_64' 'emulator' >smoke/sdk.txt
echo no | avdmanager create avd -n tv -k 'system-images;android-30;default;x86_64' --device tv_1080p || echo no | avdmanager create avd -n tv -k 'system-images;android-30;default;x86_64'
emulator -avd tv -skin 1920x1080 -no-snapshot -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -accel on >smoke/emulator.log 2>&1 &
trap 'adb logcat -d -s AndroidRuntime:E > smoke/crash.log || true; adb emu kill || true' EXIT
timeout 180 adb wait-for-device
timeout 300 bash -c 'until [[ $(adb shell getprop sys.boot_completed | tr -d "\r") == 1 ]]; do sleep 2; done'
sleep 10
adb shell wm size 1920x1080
adb shell wm density 320
adb shell settings put system accelerometer_rotation 0
adb shell settings put secure show_ime_with_hard_keyboard 0
adb install -r "$apk"
adb shell am start -W -n "$device/.MainActivity"
sleep 8
capture() {
  sleep 1
  adb exec-out screencap -p >"smoke/$1.png"
  adb shell uiautomator dump /sdcard/tree.xml
  adb exec-out cat /sdcard/tree.xml >"smoke/$1.xml"
  grep -q "package=\"$device\"" "smoke/$1.xml"
  grep -Fq "$2" "smoke/$1.xml"
}
key() {
  adb shell input keyevent "$@"
  sleep 1
}
capture home "Popular films"
key DPAD_RIGHT DPAD_CENTER
capture search "Film or series title"
key BACK
# An open software keyboard may consume the first Back.
if adb shell dumpsys window | grep 'mCurrentFocus=' | grep -q "$device"; then
  adb shell uiautomator dump /sdcard/tree.xml
  if adb shell cat /sdcard/tree.xml | grep -q 'Film or series title'; then key BACK; fi
fi
capture returned "Popular films"
key DPAD_RIGHT DPAD_CENTER
capture library "My List"
key BACK DPAD_RIGHT DPAD_CENTER
capture source "Streaming source"
adb shell am force-stop "$device"
adb shell am start -W -n "$device/.MainActivity"
sleep 6
capture cold "Popular films"
adb logcat -d -s AndroidRuntime:E > smoke/crash.log
! grep -q 'FATAL EXCEPTION' smoke/crash.log
echo "Android TV installation, launcher, remote navigation and restart passed"
