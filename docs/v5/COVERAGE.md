# Stremio 5.0.0 platform guide

## What carries over

Sign in with your Stremio email and password on each device. Compatible add-ons come from that account. Configure your provider once in your Stremio account and choose a returned stream in the app. The TV requires a playable direct HTTPS stream. It does not ask for a debrid password.

Stremio library membership and supported resume positions follow the account. Profile names, PINs, saved credentials, collections, downloads and viewing preferences stay on each device. The same account used in several profiles shares its server-side library and progress. The TV account sync uses IMDb-backed titles.

| Area | Windows | iPhone | Fire OS and Android TV |
| --- | --- | --- | --- |
| Viewer selection | Local profiles, roles and PINs | Viewer picker, custom avatars and PINs | Up to six local viewers, initials, color, optional PIN on API 23+ |
| Browsing | Home, search, Discover, library, calendar, add-ons | Home, category filters, search, Discover and library | Home, search, Discover, genre filters, Surprise me, My List, up to eight compatible installed catalog rows |
| Previews | Native mpv on Home, Details, Clips and poster hover | AVPlayer on Home, Details and Clips | Native Android video on Home, Details and Clips |
| Audio | Shared preview mute and hover volume | Shared preview mute per viewer | Shared preview mute per viewer and separate full player mute |
| Title pages | Expandable synopsis, rating links, cast, season tools and episode search | Expandable synopsis, rating links, cast, season tools and episode search | Full synopsis dialog, rating links, cast, related titles, season tools and episode search |
| Playback | mpv, keyboard shortcuts, speed, sleep timer, audio, subtitles and skip prompts | Native and FFmpeg playback paths, gestures, speed, audio, subtitles and skip prompts | Remote controls, built-in or external player, speed on API 23+, sleep timer, audio tracks, embedded subtitles, skip prompts |
| Saved content | Downloads and library tools | Downloads, local collections and playlists | Direct video downloads, local collections and Liked |
| Updating | Windows installer and updater archive | Verified IPA download to share with your signing tool | Verified APK download and device installer |

## Limits

- Artwork, ratings and available native trailers depend on the title, service and region. Five seconds is the intended dwell before autoplay. Network delays can extend it. Artwork remains when the app cannot obtain a supported preview. Clips skips unavailable items. There is no YouTube web player. Windows can still use mpv to play an add-on trailer URL.
- Provider results differ. An icon can open a provider search when an exact page is unavailable. Optional services require the viewer’s own API keys. TV ratings keys use Android Keystore when available. See the [TV instructions](../../tv/README.md) for source data, settings and storage details.
- On iPhone, Reduce Motion can prevent automatic previews. The preview scrolls with the page in compact height or accessibility text layouts to preserve room for content.
- iPhone features such as its dedicated Jellyfin and Emby screens, network shares, playlist editor and custom avatar cropping do not have direct equivalents across all three builds. Touch gestures, remote controls and keyboard bindings differ. TV profile PINs do not provide the iPhone age filters. There is no built-in TV torrent engine or proxy-header emulation.
- TV searches Cinemeta and supports IMDb movie and series IDs. TV app downloads require a complete progressive file with a known size. The TV player relies on the device’s codecs. External players handle their own progress and receive the full link. Guest sources and login sessions on Android API 22 last for the current session.

## Verification

- [Windows x64](https://github.com/Lycro0/Stremio/actions/runs/53071256483) passed 194 app tests, 23 media integration tests and 7 preview tests. The CI runner launched fullscreen with OpenGL, restored the expected 1016 × 664 window and upgraded a disposable 4.2.0 installation. The installer and updater archive passed comparison.
- Separate Slint runs checked seek progress, keyboard scrolling, focus and preview timers. The route test covered cancellation, late metadata, switching between Home and Details, takeover by the main player and disabling previews. The rotation test advanced at 37.28 seconds after a manual selection, delayed first frame and four seconds of simulated buffering.
- [iPhone build 48](https://github.com/Lycro0/Stremio/actions/runs/53103932940) includes 50 randomized Home cases and checks for profiles, add-ons, playback, routing, captions, ratings, artwork, downloads, progress, update selection and release files. On the iPhone simulator, Home, Clips and Details each showed changing frames from The Glory. Each player logged unmuted output and an advancing playback clock. The test checks all three routes and fails if a player only reports a ready frame.
- [The signed TV build](https://github.com/Lycro0/Stremio/actions/runs/53101515410) passed 175 checks covering account transport using in-memory fixtures, configured provider paths, merge behavior, source ranking, score validation, playback math, intro markers, downloads and update selection. The 1080p Android API 30 emulator installed the APK, rendered native Home and Clips frames, paused a full-screen trailer and advanced from 0:06 to 0:16. It tested Search, My List, Discover, Sources, sign-in navigation, title details, Settings and profile creation. A second profile started with sound on and the original stayed muted across cold restarts.

No physical Fire TV Stick, physical iPhone, private debrid account, paid ratings key or future production update was used for verification. The tests do not establish compatibility with every device, stream or installer.

## Release process

1. Run `python3 scripts/verify_versions.py`. Review the [Windows](../../.github/workflows/release-500.yml), [iPhone](../../.github/workflows/ios-500.yml) and [TV](../../.github/workflows/tv-500.yml) candidate jobs. The TV candidate includes the signed APK on the build branch alone.
2. Pin the successful commits in the [publication workflow](../../.github/workflows/publish-500.yml). The workflow compares the source trees and downloads the matching build outputs. Review [the release notes](NOTES-5.0.0.md) before pushing the publication branch.
3. Check the public latest tag, the four release downloads and SHA256SUMS.txt.
