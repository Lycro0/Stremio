## Stremio 4.0 for Windows and iPhone

### Playback

- The Windows timeline now follows the playback clock after dragging or seeking. Buffered media stays on a separate track.
- Press **Enter** when a skip prompt or Up Next appears. You can turn on automatic intro and recap skips. Rewind to watch a skipped opening again.
- **Prefer original audio** uses original track labels and available title language, then falls back to your preference and the stream. For Korean shows, this can select Korean over an English dub. Track labels and language metadata vary.
- **Remember player adjustments** applies your choices to later titles. A manual language selection becomes the new preference. Turn Prefer original audio back on to prioritize the original track. Caption appearance, track language, speed, audio delay and framing can carry over. Windows also remembers volume, mute and secondary caption preferences. Title-specific synchronization and temporary speed holds stay separate.

### Windows

- **Ctrl+K** opens search. Edit bindings in **Settings → Shortcuts** and see your current keys with **Ctrl+/**. F11 remains available for fullscreen.
- Use **Page Up**, **Page Down**, **Home** and **End** in the active list. Toggle **Scroll Lock** for smaller steps with the arrow keys. For hands-free scrolling, middle-click, move above or below the starting point, then click or press Escape to stop.
- Windows still starts fullscreen. The first windowed view uses about 86% of the display. Later exits from fullscreen restore your windowed size or maximized state within the display bounds.
- Changing hardware acceleration preserves other recent changes. The app saves pending preferences before normal shutdown and keeps a previous local settings snapshot for recovery.

### Browsing

- Home shuffles loaded catalog titles. Discover shuffles within catalogs. Both filter out known library and viewing history entries by default. Continue Watching stays in its own row. The shuffle, rotation and trailer switches are independent.
- iPhone Home plays available trailers muted on the selected card. Swiping, leaving Home or moving the card off screen stops the preview. Low Power Mode and Reduce Motion suppress automatic playback. The profile picker draws from 19 studio images without consulting a viewer's history.
- On iPhone, open **Settings → Browsing → Keyboard shortcuts** to configure a physical keyboard.
- Title pages can show language, airing information from [TVmaze](https://www.tvmaze.com/api) and anime facts and scores for matching [Kitsu](https://kitsu.io/) IDs. Available information depends on the provider. Turn off additional lookups in Settings. Posters, artwork and trailers come from existing catalogs and studios. No generated media is bundled.

## Install or upgrade

- **Windows x64** requires an x86-64-v3 processor with AVX2. Run **StremioSetup-v4.0.0-x64.exe** over your existing installation. The ZIP is for the updater.
- **iPhone** requires iOS 16 or later. Sideload **Stremio-4.0.0.ipa** (build 45). Keep your bundle identifier and signing identity when upgrading to retain access to local data.
- Both packages are unsigned. Check your download against **SHA256SUMS.txt**.

Independent build by Lycro0. See the [browsing and data source credits](https://github.com/Lycro0/Stremio/blob/v4.0.0/docs/v3/KAI-REVIEW.md).
