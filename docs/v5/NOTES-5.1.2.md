# Stremio 5.1.2

## Sharper trailers

Home, Details and Clips prefer the highest compatible trailer stream up to 1080p. When a provider offers several streams at the same resolution, the apps favor the higher bitrate. Availability varies by title, network and device. HD previews can use more data.

- **Windows** — Clips now renders up to 1920 × 1080. The previous version used the 480 × 270 hover preview size even in full-screen Clips. Home and title banners also support 1080p. Hover previews now render up to 960 × 540. Switching between a card and a large preview clears the previous scale setting.
- **iPhone** — On regular Wi-Fi the app tries a high-quality stream first. On cellular and constrained connections it lets the system adapt. If the selected HD stream fails to start, playback retries with adaptive quality.
- **Fire TV and Android TV** — The player now prefers up to 1080p over the previous 540p target. If the HD preview cannot start, it can retry once at a lower resolution.

## More series and anime trailers

- The apps distinguish **Jujutsu Kaisen** from **Jujutsu Kaisen 0** even when a catalog uses a translated name or the movie’s original release year.
- Series previews prefer a matching series or first-season trailer from the title’s video list. If the show page has no usable trailer, the apps also check its first season and verify the parent show and premiere year. Season ratings never replace the show’s ratings.
- Catalog metadata can help recover previews when the displayed title differs from the provider’s listing. Availability still depends on the publisher and region.

## Fire TV and Android TV audio

- Open **Audio tracks**, choose a language, then choose the soundtrack. A checkmark shows the current language and track. You can see the codec, channels, bitrate and commentary labels when provided.
- **Audio tracks → Audio from another stream** keeps the current video. If the new source has multiple playable tracks, the language picker opens automatically. Return to **Audio tracks** to change the language again or choose **Restore original stream audio**.
- Choose sources with matching cuts. Using a second stream can increase data usage and count against provider limits. Languages and codec support depend on the file and device. Tracks without a recognizable language tag or label are grouped under **Unknown language**.

## Windows Discover

“All collections” and Filters stay in their own row beneath the navigation bar while posters load and as you scroll. They no longer cover the middle of the catalog.

## Installation

Run the unsigned Windows x64 installer on an AVX2-capable PC. The ZIP is for the Windows updater. Install the signed TV APK over the existing version on Android TV or Android-based Fire OS. Sign and sideload the unsigned iPhone IPA using your existing signing identity and bundle identifier. SHA256SUMS.txt lists the checksums for all four downloads.
