# Stremio 5.0.0

## Home, title pages and Clips

- Home and title pages show artwork first. Stay on a title for five seconds to start an available trailer. Previews start with sound by default. Use the speaker control once to mute Home, Details and Clips until you turn sound back on. Existing mute choices are respected.
- On iPhone the featured title stays in place as catalogs load. Swipe horizontally to change it. A single visible card owns the preview, and the artwork stays up while the video loads. The detail preview remains above the episode list in the regular portrait layout.
- Native video replaces web trailer cards. Clips starts as soon as playable media is ready. Windows gains pause, timeline seeking and fit controls. iPhone drops the line above Clips. TV has remote controls for skipping ten seconds, pausing, muting and opening the title.
- Expand a synopsis or select a score to visit the review service. Some services open a title search. Trailer, rating, cast and release date coverage varies by provider and region. If a trailer is unavailable, the artwork remains visible.

## Fire TV and Android TV

Choose **Sign in** and enter your usual Stremio email and password. Open a title and choose Play or an episode. The app retrieves your installed add-ons, including compatible debrid providers. A provider that returns direct HTTPS streams needs no separate setup. Playback depends on device codec support. Torrent-only sources and streams requiring special proxy headers are unsupported.

- Choose **Profiles** to create up to six viewers with separate sign-ins and settings. Add a four-digit PIN on Android 6 or later. Open **Settings** to adjust Home, Clips, playback, languages, sources and updates.
- Press OK during playback to show the timeline. Use the remote to pause, seek, choose fit or fill, set a sleep timer or change speed on supported devices.
- Create collections and save favorites under **My List**. Choose **Download** next to a supported direct video source for offline playback. Check storage and progress under **My List → Downloads**.
- Browse add-on rows, Continue Watching, Discover genre filters, Surprise me, My List and related titles. My List and resume positions sync with the signed-in account when using the built-in player.
- Find an episode by title, date or S02E03. Press Menu during playback for audio and embedded subtitles. Press OK on a skip prompt. Original audio, spoiler hiding, automatic intro skips, stream sorting and the external player are configurable.
- Review links include IMDb, Rotten Tomatoes and TVmaze when available. Connect personal MDBList or OMDb keys in Settings for additional ratings.

## Installation and future updates

- **Windows** — Run StremioSetup-v5.0.0-x64.exe on x64 with AVX2. The EXE is unsigned. The ZIP is for the updater.
- **iPhone** — Stremio-5.0.0.ipa is unsigned build 48 for iOS 16 or later. Use your signing and sideloading tool, retaining the same signing identity and bundle ID. Future updates can be downloaded and shared with that tool from Settings.
- **Fire TV** — Install Stremio-TV-5.0.0.apk on Android-based Fire OS or Android TV, API 22 or later. Vega OS cannot install APKs. Future updates open the device installer for approval. [TV installation and playback](https://github.com/Lycro0/Stremio/blob/v5.0.0/tv/README.md)

iPhone and TV check for stable releases at launch up to once every six hours. In Settings you can check manually or disable automatic checks. Compare downloads with SHA256SUMS.txt.

[Platform features, verification and limitations](https://github.com/Lycro0/Stremio/blob/v5.0.0/docs/v5/COVERAGE.md)
