# Stremio TV

This native Android TV edition targets the D-pad. It supports Fire OS on Android API 22 and later. Check your [Fire TV model and OS](https://developer.amazon.com/docs/fire-tv/fire-os-overview). Vega OS cannot install an APK.

## Install

Download Stremio-TV-5.0.0.apk from the [release](https://github.com/Lycro0/Stremio/releases/tag/v5.0.0) and compare its SHA-256 with SHA256SUMS.txt. Use the Fire TV file installer or [ADB](https://developer.amazon.com/docs/fire-tv/connecting-adb-to-device.html) from a computer you trust. For an ADB installation, enable debugging on the Stick, approve the computer on the TV, and run the following commands with your Stick's local IP.

```sh
adb connect STICK_IP:5555
adb install -r Stremio-TV-5.0.0.apk
adb disconnect STICK_IP:5555
```

Disable debugging after the installation. Launch Stremio TV from the applications list.

## Sign in and watch

1. Choose **Sign in** on Home. Use your Stremio email and password. This is the same account login used on iPhone. The app retrieves your installed add-ons and library. It keeps your session in Android Keystore-backed storage on API 23 and newer where available. Older devices require signing in again after the app exits.
2. Open an IMDb-backed movie or series. Choose **Play** or select an episode. The TV queries compatible HTTPS add-ons from your account, including configured debrid providers. You don't need to re-enter their manifest addresses. Choose **Account** to refresh the collection or sign out. Guest users can still add one source manually.
3. Press Menu during playback to select available audio and embedded subtitle tracks. Left and Right seek by ten seconds. Press OK while a skip prompt is visible to skip that section. The TV can hand a stream to an external player if enabled in Settings. This shares the full playback URL with that player. Only choose a player you trust.
4. **My List** and progress use the active Stremio account while signed in. Changes use the existing library record. Guest saves stay local. Home includes up to eight compatible installed movie and series catalogs. Search and Discover use Cinemeta. Filter Discover by type and genre or pick Surprise me. Use the filters in My List to browse long libraries. Find episode accepts a name, an air date or S02E03.

Streaming depends on the provider returning a direct HTTPS URL the player can open. A torrent-only result, a DRM session, or a source requiring a local streaming server or special proxy headers will not work as a direct stream. Codec support depends on your TV. The external player controls its own progress. By default each provider’s results are ranked using cached labels and video resolution. Turn this off in Settings to keep the provider’s order.

## Trailers and metadata

Home and title pages keep artwork on screen for five seconds while preparing an available trailer. Clips starts immediately when ready. Mute is shared across those screens. The featured row offers previous and next controls, and the details page keeps a video area above the episode list. Open Settings to control playback, skip markers, catalog rows, spoiler hiding and search history.

When enabled, trailer and rating lookup sends the title and year to Rotten Tomatoes. Fandango provides trailers. Add-on scores and TMDB community ratings can appear alongside IMDb. In **Settings → Connect ratings services**, you can save personal MDBList and OMDb keys on Android 6 or later. Each connected service receives its own key and the IMDb ID on opening Details. Remove the keys there or sign out. Extra details use Cinemeta Live, TMDB artwork and [TVmaze](https://www.tvmaze.com/api) under CC BY-SA. TheIntroDB receives the IMDb ID, episode information and duration for skip prompts. The app sends your account token only to Stremio. Stream add-ons receive the selected media ID and their own configuration.

## Updates

**Settings → Check for updates** looks up the latest public stable release. Automatic checks run at startup at most once every six hours. Accept the download, then approve your TV’s installer. The TV checks the GitHub digest, package name, version and signing certificate. If your device requests permission to install apps, grant it to Stremio TV and return to the app. You can disable automatic checks in Settings.

## Build and sign

Set ANDROID_HOME to an Android SDK with platform 35 and build tools 35.0.0. Use a Java 21 runtime on Linux. Run `bash tv/build.sh` to compile the unsigned APK. The script downloads the Eclipse Java compiler pinned by SHA-256 and runs Android's D8, aapt2 and zipalign. For a signed build, set TV_KEYSTORE and TV_PASSWORD_FILE to absolute paths outside the repository. The keystore must have one private signing key and use the same password for the key and store. Protect and back up both files privately. Future updates must use the same key. Never commit the signing material.

`python3 tv/verify.py tv/build/Stremio-TV-5.0.0.apk` checks that the signed payload matches the unsigned build. The CI workflow also pins the public signing certificate and exercises navigation with an emulator.
