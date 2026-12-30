# Stremio 3.0.0 for Windows and iPhone

Lycro’s independent build brings a redesigned Home, faster access to your library and more control over playback.

## Getting started

- **Windows x64** — Run **StremioSetup-v3.0.0-x64.exe** over the existing installation. Keep your profile directory. Requires an x86-64-v3 processor with AVX2. The ZIP is for the desktop updater.
- **iPhone** — Sideload **Stremio-3.0.0.ipa** (build 40, iOS 16 or later). Use the same signing identity and bundle identifier as your existing installation to retain access to its data. Back up important local files before changing signing tools.
- Both packages are unsigned. Compare your download with **SHA256SUMS.txt**. This release is independent of the official Stremio clients.

## Finding your next title

- Choose a language or skip setup, then sign in or continue as a guest. Browse the Windows spotlight with arrows, save titles and use the top navigation or Ctrl+F. The desktop now gives more of the window to posters and episode art.
- On iPhone, switch between Home, Clips, Search and My Stremio. Browse the featured selection at your own pace. Search by IMDb title ID or link, find episodes by number or title and search Settings.
- Continue Watching gives more context about the episode and remaining time. Clearing a desktop Discover search retains filters and works with an empty add-on list.
- Browse with clearer profile and focus indicators. On iPhone, optional profile PINs live in Keychain. You can crop profile pictures and hide episode spoilers.

## Watching and downloading

- Choose sources by quality or size on iPhone. Language-aware ordering uses playback preferences. Audio and video badges depend on information supplied by the provider.
- Explore the revised player controls. Caption updates improve overlapping cues, track restoration and manual Off. iPhone adds per-video timing adjustments.
- Artwork loading uses bounded requests and memory. Download recovery checks for missing files and invalid resume responses. New iPhone downloads belong to the viewer who started them. Older downloads remain shared on that device.
- Removing a finished Windows transfer from the list keeps the file on disk.

Availability of streams, captions, artwork, catalogues and account sync depends on your providers. Hardware decoding, HDR, external displays and audio routes vary by device. A Trakt catalogue alone does not establish that scrobbling is connected.

[See the new iPhone screens and compare the desktop designs](https://github.com/Lycro0/Stremio/blob/104c3ff8ac73b14727607b454202b207f654a79a/docs/v3/SCREENSHOTS.md)
