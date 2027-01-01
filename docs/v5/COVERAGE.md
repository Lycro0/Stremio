# Stremio 5.1.0 platform guide

## What carries over

Sign in with your Stremio email and password on each device. Compatible add-ons come from that account. Configure your provider once in your Stremio account and choose a returned stream in the app. The TV requires a playable direct HTTPS stream. It does not ask for a debrid password.

Stremio library membership and supported resume positions follow the account. Profile names, PINs, saved credentials, collections, downloads and viewing preferences stay on each device. The same account used in several profiles shares its server-side library and progress. The TV account sync uses IMDb-backed titles.

| Area | Windows | iPhone | Fire OS and Android TV |
| --- | --- | --- | --- |
| Viewer selection | Local profiles, roles and PINs | Viewer picker, custom avatars and PINs | Up to six local viewers, initials, color, optional PIN on API 23+ |
| Browsing | Home, search, Discover, library, calendar, add-ons | Home, category filters, search, Discover and library | Home, search, Discover, genre filters, Surprise me, My List, eight add-on previews, full catalog picker and paged results |
| Previews | Native mpv on Home, Details, Clips and poster hover | AVPlayer on Home, Details and Clips | Native Android video on Home, Details and Clips |
| Audio | Shared preview mute and hover volume | Shared preview mute per viewer | Shared preview mute per viewer and separate full player mute |
| Title pages | Expandable synopsis, rating links, cast, season tools and episode search | Expandable synopsis, rating links, cast, season tools and episode search | Full synopsis sheet, rating links, cast, related titles, season tools and episode search |
| Playback | mpv, keyboard shortcuts, speed, sleep timer, audio, subtitles and skip prompts | Native and FFmpeg playback paths, gestures, speed, audio, subtitles and skip prompts | Custom transport, accelerated seek, external player, speed, sleep, audio tracks, embedded and add-on subtitles, skip prompts |
| Saved content | Downloads and library tools | Downloads, local collections and playlists | Direct video downloads, local collections and Liked |
| Updating | Windows installer and updater archive | Verified IPA download to share with your signing tool | Verified APK download and device installer |

## Limits

- Artwork, ratings and available native trailers depend on the title, service and region. Five seconds is the intended dwell before autoplay. Network delays can extend it. Artwork remains when the app cannot obtain a supported preview. Clips skips unavailable items. There is no YouTube web player. Windows can still use mpv to play an add-on trailer URL.
- Provider results differ. An icon can open a provider search when an exact page is unavailable. Optional services require the viewer’s own API keys. TV ratings keys use Android Keystore when available. See the [TV instructions](../../tv/README.md) for source data, settings and storage details.
- On iPhone, Reduce Motion can prevent automatic previews. The preview scrolls with the page in compact height or accessibility text layouts to preserve room for content.
- iPhone features such as its dedicated Jellyfin and Emby screens, network shares, playlist editor and custom avatar cropping do not have direct equivalents across all three builds. Touch gestures, remote controls and keyboard bindings differ. TV profile PINs do not provide the iPhone age filters. There is no built-in TV torrent engine or proxy-header emulation.
- TV searches Cinemeta. Other movie and series IDs require an installed metadata provider. TV app downloads require a complete progressive file with a known size. The TV player relies on the device’s codecs. External players handle their own progress and receive the full link. Guest sources and login sessions on Android API 22 last for the current session.

## Verification

- [Windows x64](https://github.com/Lycro0/Stremio/actions/runs/53146126672) ran 195 application tests, 23 media integration tests and seven preview tests. The workflow launched the app with OpenGL, tested the installer over version 5.0.0 and compared the updater archive with the installer. The local Slint route test exercised dwell time, cancellation, late metadata, page transitions, main player takeover and preview opt-out.
- [iPhone build 49](https://github.com/Lycro0/Stremio/actions/runs/53146241218) ran 50 randomized Home cases including the active clip after a failed item. Other checks covered accounts, profiles, routing, captions, ratings, downloads, watch state, track restoration and updates. The simulator tested advancing playback and sound state on Home, Clips and Details.
- [TV verification](https://github.com/Lycro0/Stremio/actions/runs/53212416915) includes 1,109 host assertions, APK signature and payload comparison, and a bytecode scan for stock controller and menu classes. The emulator script checks remote and touch controls, navigation history, mute persistence, profiles, seeking and a live catalog beyond title 49.
- [Track instrumentation](../../tv/tests/TrackProbe.java) uses a separate test certificate on the rebuilt application and an audio-only file with two silent tracks. It switches between English and Korean, displays embedded and HTTP-delivered captions together and checks that playback continues after both are turned off. These fixtures are excluded from the public package.

No physical Fire TV Stick, physical iPhone, private debrid account, paid ratings key or future production update was used for verification. The tests do not establish compatibility with every device, stream or installer.

## Release process

1. Run `python3 scripts/verify_versions.py`. Review the [Windows](../../.github/workflows/release-510.yml), [iPhone](../../.github/workflows/ios-510.yml) and [TV](../../.github/workflows/tv-510.yml) candidate jobs. The TV candidate includes the signed APK on the build branch alone.
2. Pin the successful commits in the [publication workflow](../../.github/workflows/publish-510.yml). The workflow compares the source trees and downloads the matching build outputs. Review [the release notes](NOTES-5.1.0.md) before pushing the publication branch.
3. Check the public latest tag, the four release downloads and SHA256SUMS.txt.
