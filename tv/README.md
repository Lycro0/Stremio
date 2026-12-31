# Stremio TV

This native Android TV edition targets the D-pad. It supports Fire OS on Android API 22 and later. Check your [Fire TV model and OS](https://developer.amazon.com/docs/fire-tv/fire-os-overview). Vega OS cannot install an APK.

## Install

Download Stremio-TV-4.2.0.apk from the [release](https://github.com/Lycro0/Stremio/releases/tag/v4.2.0) and compare its SHA-256 with SHA256SUMS.txt. Use the Fire TV file installer or [ADB](https://developer.amazon.com/docs/fire-tv/connecting-adb-to-device.html) from a computer you trust. For an ADB installation, enable debugging on the Stick, approve the computer on the TV, and run the following commands with your Stick's local IP.

```sh
adb connect STICK_IP:5555
adb install -r Stremio-TV-4.2.0.apk
adb disconnect STICK_IP:5555
```

Disable debugging after the installation. Launch Stremio TV from the applications list.

## Use

Home and Search use Cinemeta. The details page offers verified trailer links when the title and year match the trailer index. My List and progress are local to this device. Open Sources to add or replace a direct-stream provider using its HTTPS manifest link. The provider receives the requested media ID. Only enter addresses you trust. To disconnect it, select Remove source.

Choose a film or select an episode and then a source. Media support depends on the device's Android player, codecs and network. No account sync, torrent engine or DRM session manager is included in this first edition.

## Build and sign

Set ANDROID_HOME to an Android SDK with platform 35 and build tools 35.0.0. Use a Java 21 runtime on Linux. Run `bash tv/build.sh` to compile the unsigned APK. The script downloads the Eclipse Java compiler pinned by SHA-256 and runs Android's D8, aapt2 and zipalign. For a signed build, set TV_KEYSTORE and TV_PASSWORD_FILE to absolute paths outside the repository. The keystore must have one private signing key and use the same password for the key and store. Protect and back up both files privately. Future updates must use the same key. Never commit the signing material.

`python3 tv/verify.py tv/build/Stremio-TV-4.2.0.apk` checks that the signed payload matches the unsigned build. The CI workflow also pins the public signing certificate and exercises navigation with an emulator.
