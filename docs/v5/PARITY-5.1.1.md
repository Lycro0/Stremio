# Desktop inventory and TV acceptance checks

The source of truth for controls is `app/ui/pages/player.slint` and its player components. The table lists desktop behavior. Device dependencies and TV differences are described below.

| Surface | Desktop controls and states |
| --- | --- |
| Header | Back, title and episode, current time, projected end time, fullscreen toggle |
| Timeline | Position, duration, remaining time, buffered and played ranges, hover time and preview, scrub, opening/recap/credits skip, next episode countdown and cancellation |
| Transport | Short rewind, play or pause, forward, next, mute, volume level |
| Tools | Cast and disconnect, ratings and title information, speed presets, subtitle and audio menus, upscaling, episode drawer, scaling and more actions |
| Subtitles | Off, embedded tracks, add-on sources and languages, secondary captions, delay, size and vertical position |
| Audio and video | Original and alternate tracks, audio delay, fit, crop, stretch, upscaler presets and HDR |
| Episodes | Season selector, previous and next, select episode, episode and season watched actions |
| More | Change stream, copy URL or magnet, save video or subtitles, open in external player, picture in picture, capture frame, reveal capture, playback information |
| Timing | A and B set, update and clear with a 250 ms minimum gap, sleep interval from 15 to 360 minutes, sleep after current or next episode |
| Diagnostics | Loading, video, audio, container, hardware, buffered range and torrent statistics, retry, alternate source or return on failure |

Desktop routes row headers to catalog views and requests the next page via the selected catalog identity in `app/src/models/discover.rs`. The request keeps the provider, type, ID, genre and search extra. TV must isolate late responses after a filter change, advance by the raw result count, deduplicate by type and ID and handle sources ignoring skip. A presentation window on TV must never become a result limit.

TV accepts direct streams from Stremio add-ons. A direct URL does not imply access to a torrent swarm or a magnet. The system installer, permissions for sideloading and explicit links to other applications are OS operations.


## TV implementation and limits

- The player uses a SurfaceView with headless Media3. Hardware availability depends on the installed codecs. Low-memory models target 12–32 seconds of buffering and other devices target 21–52 seconds. A byte budget takes priority on high-bitrate sources. Startup and rebuffer targets are 1 and 2.8 seconds.
- Short jumps use sync points. The timeline accumulates 10, 30, 60 and 120 second jumps on the UI thread. A committed scrub performs one exact seek. The optional online thumbnail uses a separate, debounced frame request on Android 8.1 or later.
- On the transport row, Left and Right navigate controls. With the controls hidden they perform short jumps. Up from the row selects the timeline. The menus and keyboard are app views. Android still handles the launcher, installation, external apps and picture in picture.
- In TV 5.1.1, the header has one action, Back. The player already covers the display. The aspect menu matches iPhone with Fit, Fill, 16:9, 4:3 and 2.35:1. Press OK on volume to adjust with Left and Right. Select a subtitle language before choosing a track. Timing controls remain at the bottom of the picture.
- TV uses the device's media routes, video track variants and optional Lanczos scaling. Desktop mpv shader presets, desktop casting discovery and torrent engine statistics have no identical TV implementation. The secondary caption track uses external timed text. ASS text is supported without its original animation and layout styling.
- Remote verification uses an Android emulator with a TV device profile. Playback on a physical Fire TV Stick and across different high-bitrate debrid sources still needs device testing.

See [platform verification](COVERAGE.md#verification) for the build records.
