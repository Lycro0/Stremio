# Stremio 5.1.0

## Android TV and Fire TV

- Home has a new featured panel with title artwork, a watch action, My List, history and genre shortcuts. Pick a shelf heading to browse its catalog. Open **All add-on catalogs** for installed lists beyond the first eight rows.
- Discover keeps your category and genre as you page. **Next** moves through loaded titles and **Load more** requests another batch when the provider supports offsets. Repeated pages and duplicate IDs are filtered out.
- Clips looks for fresh trailers across catalog pages. **Previous** goes through your history. Automatic wraparound is off. Turn on **Repeat current clip** in Settings if you prefer looping.
- The player uses a hardware surface, device-aware buffering and custom controls. Press **Up** from the transport row to focus the timeline. Hold **Left** or **Right** to preview larger jumps, release or press **OK** to seek once, or press **Back** to cancel. With controls hidden, Left and Right make short jumps.
- Open the audio and subtitle icons to change tracks, synchronize sound or adjust captions. External SRT, WebVTT and ASS text files can also supply a second subtitle. Add-on coverage varies by title. Choose sleep timers, capture a frame, inspect playback or set A and B loop points from **Menu**.
- Switch streams from the player while keeping your current position. Episode rows now show available stills and local watched markers. The spoiler setting hides episode previews.
- GPU upscaling is optional. Use direct output for lower overhead on older sticks. Playback, output routing and picture in picture depend on device capabilities. TV uses Lanczos scaling. The desktop Anime4K and FSR shader chains require mpv.
- Continue using your Stremio account and installed providers. Playback requires a direct HTTPS video or a supported offline download. Torrent-only links and DRM sessions are unsupported.

## Windows

Preview events now recheck the current frame and mute state before updating the screen. The clip position resets between titles. Previous and Next stop at the catalog boundaries.

## iPhone

Clips loads more candidates on demand, including paged add-on catalogs. A failed preloaded item no longer advances a different title. Looping defaults to off and existing preferences are retained.

## Installation

- **Windows** — Run the unsigned x64 installer on an AVX2-capable PC. The ZIP is for the updater.
- **iPhone** — Sign and sideload the unsigned IPA on iOS 16 or later. Keep the same signing identity and bundle identifier to preserve local data.
- **Android TV or Fire OS** — Install the signed APK over your existing installation. Fire TV models running Vega OS cannot install Android packages.

Use SHA256SUMS.txt to verify the downloads.
