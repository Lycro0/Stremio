# Stremio TV

This native Android TV edition targets the D-pad. It supports Fire OS on Android API 22 and later. Check your [Fire TV model and OS](https://developer.amazon.com/docs/fire-tv/fire-os-overview). Vega OS cannot install an APK.

## Install

Download Stremio-TV-5.1.2.apk from the [release](https://github.com/Lycro0/Stremio/releases/tag/v5.1.2) and compare its SHA-256 with SHA256SUMS.txt. Use the Fire TV file installer or [ADB](https://developer.amazon.com/docs/fire-tv/connecting-adb-to-device.html) from a computer you trust. For an ADB installation, enable debugging on the Stick, approve the computer on the TV, and run the following commands with your Stick's local IP.

```sh
adb connect STICK_IP:5555
adb install -r Stremio-TV-5.1.2.apk
adb disconnect STICK_IP:5555
```

Disable debugging after the installation. Launch Stremio TV from the applications list.

## Profiles

Choose **Profiles** from Home, then **Add profile** or **Manage profiles**. Keep up to six viewers. Set a name, choose a color and optionally set a four-digit PIN on Android 6 or later. The picker opens at startup when there are multiple viewers or a PIN. The first profile keeps the previous TV installation’s settings. Deleting another profile clears its local data, including downloads.

Each profile has its own login, settings, searches, collections and guest library. Using the same Stremio account in two profiles shares the account library and watch progress. The PIN controls entry to a local profile. It does not filter titles by age.

## Sign in and watch

1. Choose **Sign in** on Home. Use your Stremio email and password. This is the same account login used on iPhone. The app retrieves your installed add-ons and library. It keeps your session in Android Keystore-backed storage on API 23 and newer where available. Older devices require signing in again after the app exits.
2. Open an IMDb-backed movie or series. Choose **Play** or select an episode. The TV queries compatible HTTPS add-ons from your account, including configured debrid providers. You don't need to re-enter their manifest addresses. Choose **Account** to refresh the collection or sign out. Guest users can still add one source manually.
3. Press OK to show controls or use the active skip prompt. Select the speaker, audio tracks or subtitle icon to change sound and captions. Menu opens playback tools. The TV can hand a stream to an external player if enabled in Settings. This shares the full playback URL with that player. Only choose a player you trust.
4. **My List** and progress use the active Stremio account while signed in. Changes use the existing library record. Guest saves stay local. Home loads mixed Trakt lists and compatible movie and series catalogs as you scroll. For new Trakt lists, sync your account to refresh the installed Trakt add-on manifests. Choose **All add-on catalogs** for the complete list, including genre-specific catalogs. Select a row heading to browse a continuous grid. More rows load automatically when the provider supports paging. Search and Discover use Cinemeta. Filter Discover by type and genre or pick Surprise me. Use the filters in My List to browse long libraries. Find episode accepts a name, an air date or S02E03.

Streaming depends on the provider returning a direct HTTPS URL the player can open. A torrent-only result, a DRM session, or a source requiring a local streaming server or special proxy headers will not work as a direct stream. Codec support depends on your TV. The external player controls its own progress. By default each provider’s results are ranked using cached labels and video resolution. Turn this off in Settings to keep the provider’s order.

## Remote and player

- Left and Right jump by the configured distance when controls are hidden. On the action row they move between controls. Up from the action row focuses the timeline. Hold Left or Right on the timeline to step by 10, 30, 60 and then 120 seconds. Release or press OK to seek. Back cancels the preview.
- Press OK on the volume bar, then Left or Right to adjust the level. Press OK again or Back to leave adjustment. Use the speaker icon to toggle mute. Up twice reaches Back, and Down returns via the timeline to the last control.
- Select a subtitle language first, then a track. CC, SDH and forced labels depend on source metadata. Choose **Size, style and timing → Delay** for a live timing strip. Each press changes the delay by 50 ms. Use Reset for zero and Done to return to playback.
- Use Settings → Playback for seek distance, control timeout, speed, optional GPU upscaling and online seek previews. Frame previews on Android 8.1 or later may use a second request to the media provider. Keep them off for a single connection. The timestamp is always available for seekable content.
- Open **Subtitles** for embedded and external tracks. The app queries compatible installed subtitle providers with the video ID and downloads only selected or language-matched files. Plain text SRT, WebVTT and ASS are supported. Use an external subtitle as the secondary track. Off clears both tracks. Caption style, size, vertical position and timing can be adjusted. When available, the subtitle request includes file name, size and video hash to help match the cut. Timing adjustments apply to this playback only.
- In **Audio tracks**, choose a language and then the track. Checkmarks show the active language and track. Tracks include format, channel count and labels when available. If a device cannot decode a track, it is marked unsupported. Use **Change language** to return to the list.
- Under **Audio tracks → Audio from another stream**, choose another direct source for the same title with the same cut. When the new source has multiple playable tracks, the language picker opens automatically. You can switch languages or restore the original sound in **Audio tracks**. This can use two complete streams. Check your provider’s connection limits and available bandwidth.
- For 4K playback with audio and a black picture, open **Picture and quality → Dolby Vision → Prefer HEVC base layer**. Automatic mode already prefers the base layer for Profile 7 on Fire TV and can retry when the first frame never appears. For compatible Profile 7 and 8 sources this keeps the resolution but can drop Dolby Vision enhancements. Profile 5 requires Dolby Vision support or a different source.
- **Menu** includes playback diagnostics, a sleep timer, A and B points, captures on Android 7 or later, picture in picture if the TV offers it, and source actions. The output selector lists devices exposed by the TV firmware. Episode and season checkmarks are local to the current viewer.
- Keep the default direct output on low-memory models. Select Lanczos upscaling to use the GPU. This changes the video pipeline and reopens the stream at the current position.

## Library and downloads

Open **My List → Collections** for Liked and named collections. Use the collection button in Details to add and remove titles. Collections stay on this TV.

Choose **Download** beside a direct video source you have permission to save. Keep the app open in the same viewer while it downloads. Check progress, cancel a transfer, play offline or delete a file from **My List → Downloads**. The TV accepts complete progressive video files with a known size. It leaves 384 MiB free for system use. Playlist streams, encrypted services and media requiring special request headers are unsupported. Codec support varies by device. Offline positions stay local. Sign-out leaves downloads with the local viewer.

## Trailers and metadata

Home and title pages keep artwork on screen for five seconds while preparing an available trailer. Clips starts immediately when ready and advances when each trailer finishes. Enable repeat in **Settings → Home & Clips** to stay on the same trailer. Mute is shared across those screens. The featured row offers previous and next controls, and the details page keeps a video area above the episode list. Open Settings to control playback, skip markers, catalog rows, spoiler hiding and search history.

When enabled, trailer and rating lookup sends the title and year to Rotten Tomatoes. Fandango provides trailers. Add-on scores and TMDB community ratings can appear alongside IMDb. In **Settings → Sources & ratings → Connect ratings services**, you can save personal MDBList and OMDb keys on Android 6 or later. Each connected service receives its own key and the IMDb ID on opening Details. Remove the keys there or sign out. Extra details use Cinemeta Live, TMDB artwork and [TVmaze](https://www.tvmaze.com/api) under CC BY-SA. TheIntroDB receives the IMDb ID, episode information and duration for skip prompts. The app sends your account token only to Stremio. Stream add-ons receive the selected media ID and their own configuration.

## Updates

**Settings → Privacy & updates → Check for updates** looks up the latest public stable release. Automatic checks run at startup at most once every six hours. Accept the download, then approve your TV’s installer. The TV checks the GitHub digest, package name, version and signing certificate. If your device requests permission to install apps, grant it to Stremio TV and return to the app. You can disable automatic checks in Settings.

## Build and sign

Set ANDROID_HOME to an Android SDK with platform 35 and build tools 35.0.0. Use a Java 21 runtime on Linux. Run `bash tv/build.sh` to compile the unsigned APK. The script checks the Eclipse Java compiler and headless Media3 libraries against pinned SHA-256 digests in the build script and media.lock and runs Android's D8, aapt2 and zipalign. For a signed build, set TV_KEYSTORE and TV_PASSWORD_FILE to absolute paths outside the repository. The keystore must have one private signing key and use the same password for the key and store. Protect and back up both files privately. Future updates must use the same key. Never commit the signing material.

`python3 tv/verify.py tv/build/Stremio-TV-5.1.2.apk` checks that the signed payload matches the unsigned build. The verification also scans application bytecode for stock menus and players. CI pins the public signing certificate and exercises navigation on an emulator. A separate instrumentation package checks audio and subtitle switching against the same application payload signed with a temporary test certificate. No instrumentation code ships in the release APK.
