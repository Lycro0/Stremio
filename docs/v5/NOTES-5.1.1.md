# Stremio 5.1.1

## Fire TV and Android TV

- Home uses the desktop logo, Plus Jakarta Sans, a wide featured trailer, title logos, a search field and compact navigation. Focused posters and menu choices scroll into view.
- Home recognizes mixed Trakt lists alongside movie and series catalogs, including lists beyond the first eight. Choose **Account → Sync add-ons and library** to refresh lists. Select a row heading to browse the full catalog.
- Opening a title focuses **Play** or **Resume**. With no saved progress, a series starts with its first regular episode. Pressing Play while details load queues the request.
- In the player, press Up to reach the timeline and Up again to reach Back. Down returns through the timeline to the last bottom control. The extra fullscreen button is gone. The aspect ratio control offers Fit, Fill, 16:9, 4:3 and 2.35:1.
- Press OK on the volume bar, then use Left and Right. Press OK or Back to finish.
- Choose a subtitle language before selecting a track. Labels show CC, SDH or forced subtitles when the file or provider identifies them. Under **Size, style and timing → Delay**, use −50 ms, Reset and +50 ms while watching the video. Audio delay uses the same controls.
- Discover and full catalogs append new rows automatically. The TV loads nearby artwork and keeps a small window of cards on screen. My List and collections use the same continuous grid.
- Clips moves to the next trailer automatically in the feed and in full screen. Repeat is opt-in under **Settings → Home & Clips**.
- For black video with working audio, automatic mode prefers the HEVC base layer on compatible Dolby Vision Profile 7 streams on Fire TV. If audio advances without a first frame, the player can retry compatible streams. Open **Picture and quality → Dolby Vision → Prefer HEVC base layer** if the decoder reports a frame but the picture stays black. This retains the source resolution and can lose Dolby Vision enhancements. Profile 5 requires compatible Dolby Vision playback or another source.
- **Audio tracks → Audio from another stream** keeps the current video and takes sound from another direct source for the same title. Select the same cut. The player can open two network connections and may download both complete streams. Check your provider’s limits. Restore the original audio from the same menu.
- Subtitle add-ons can match the selected file using available video hash, file size and filename hints. External text updates immediately on selection and seeks. Timing corrections apply to the current playback so one mismatched file doesn’t shift every other title.

## Windows and iPhone

- Windows Clips advances at the end of a trailer and ignores late events from previous titles. A new clip resets the progress indicator, and invalid volume changes leave the previous level intact.
- iPhone Clips advances as the next playable item becomes available. The feed honors autoplay, repeat and Reduce Motion. Invalid initial playback times now trigger the existing stalled-preview recovery.

## Installation

Install the signed TV APK over 5.1.0 on Android TV or Android-based Fire OS. Sign and sideload the unsigned iPhone IPA with the existing bundle identifier and signing identity. Run the unsigned Windows x64 installer on an AVX2-capable PC. The ZIP is for the Windows updater. SHA256SUMS.txt lists the four downloads.
