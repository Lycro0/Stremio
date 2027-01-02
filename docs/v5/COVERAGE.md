# Stremio 5.1.2 platform guide

## What carries over

Sign in with your Stremio email and password on each device. Compatible add-ons come from that account. Configure your provider once in your Stremio account and choose a returned stream in the app. The TV requires a playable direct HTTPS stream. It does not ask for a debrid password.

Stremio library membership and supported resume positions follow the account. Profile names, PINs, saved credentials, collections, downloads and viewing preferences stay on each device. The same account used in several profiles shares its server-side library and progress. The TV account sync uses IMDb-backed titles.

| Area | Windows | iPhone | Fire OS and Android TV |
| --- | --- | --- | --- |
| Viewer selection | Local profiles, roles and PINs | Viewer picker, custom avatars and PINs | Up to six local viewers, initials, color, optional PIN on API 23+ |
| Browsing | Home, search, Discover, library, calendar, add-ons | Home, category filters, search, Discover and library | Home, search, Discover, genre filters, Surprise me, My List, installed add-on shelves, catalog picker and continuous grids |
| Previews | Native mpv on Home, Details, Clips and poster hover | AVPlayer on Home, Details and Clips | Native Android video on Home, Details and Clips |
| Audio | Shared preview mute and hover volume | Shared preview mute per viewer | Shared preview mute per viewer and separate full player mute |
| Title pages | Expandable synopsis, rating links, cast, season tools and episode search | Expandable synopsis, rating links, cast, season tools and episode search | Full synopsis sheet, rating links, cast, related titles, season tools and episode search |
| Playback | mpv, keyboard shortcuts, speed, sleep timer, audio, subtitles and skip prompts | Native and FFmpeg playback paths, gestures, speed, audio, subtitles and skip prompts | Custom transport, accelerated seek, external player, speed, sleep, alternate audio, Dolby Vision base-layer selection, embedded and add-on subtitles, skip prompts |
| Saved content | Downloads and library tools | Downloads, local collections and playlists | Direct video downloads, local collections and Liked |
| Updating | Windows installer and updater archive | Verified IPA download to share with your signing tool | Verified APK download and device installer |

## Limits

- Artwork, ratings and available native trailers depend on the title, service and region. Five seconds is the intended dwell before autoplay. Network delays can extend it. Artwork remains when the app cannot obtain a supported preview. Clips skips unavailable items. There is no YouTube web player. Windows can still use mpv to play an add-on trailer URL.
- Provider results differ. An icon can open a provider search when an exact page is unavailable. Optional services require the viewer’s own API keys. TV ratings keys use Android Keystore when available. See the [TV instructions](../../tv/README.md) for source data, settings and storage details.
- On iPhone, Reduce Motion can prevent automatic previews. The preview scrolls with the page in compact height or accessibility text layouts to preserve room for content.
- iPhone features such as its dedicated Jellyfin and Emby screens, network shares, playlist editor and custom avatar cropping do not have direct equivalents across all three builds. Touch gestures, remote controls and keyboard bindings differ. TV profile PINs do not provide the iPhone age filters. There is no built-in TV torrent engine or proxy-header emulation.
- TV searches Cinemeta. Other movie and series IDs require an installed metadata provider. TV app downloads require a complete progressive file with a known size. The TV player relies on the device’s codecs. Playing a compatible Profile 7 or 8 base layer can drop Dolby Vision enhancements. Profile 5 requires a compatible decoder and display. Audio from another source requires a matching cut and may use the bandwidth of both streams. External players handle their own progress and receive the full link. Guest sources and login sessions on Android API 22 last for the current session.

## Verification

- [Windows x64](https://github.com/Lycro0/Stremio/actions/runs/53279289681) ran 197 application tests, 25 media integration tests and eight preview tests. The workflow launched the app with OpenGL, tested the installer over version 5.1.1 and compared the updater archive with the installer. Local Slint checks reproduced the misplaced Discover heading on 5.1.1 and verified its position in 5.1.2 after Page Down, End and Home at 1280 × 720 and 2048 × 1152. The local Linux mpv preview test captured 24 frames per step through a 1080p banner, a 960 × 540 hover card, a 1080p clip, a 1080p banner and a 720p clip. These were local silent fixtures.
- Each platform’s parser was checked against the published records for Jujutsu Kaisen, Jujutsu Kaisen 0 and Demon Slayer. The series and movie returned distinct trailers.
- [iPhone build 51](https://github.com/Lycro0/Stremio/actions/runs/53279403755) ran 50 randomized Home cases plus checks for clip completion, late arrivals and invalid playback times. Other checks covered accounts, profiles, routing, captions, ratings, downloads, watch state, track restoration and updates. The simulator verified that the Jujutsu Kaisen trailer advanced with sound enabled at 1920 × 1080 on Home, Clips and Details.
- [TV verification](https://github.com/Lycro0/Stremio/actions/runs/53281311010) includes 1,171 host assertions, APK signature and payload comparison, and a bytecode scan for stock controller and menu classes. The emulator script checks remote and touch controls, navigation history, mute persistence, profiles, timeline navigation, inline volume, delay adjustment, seeking and a live catalog through title 113. The emulator rendered 1920 × 1080 banners and Clips. The Jujutsu Kaisen title page played at 1080p.
- [Track instrumentation](../../tv/tests/TrackProbe.java) uses a separate test certificate on the rebuilt application and a video file with three silent audio tracks. It checks a mixed Trakt row from an installed add-on fixture, follows the highlight through a long subtitle menu, switches between Korean commentary, Korean main audio and English, displays embedded and HTTP-delivered captions together and checks that playback continues after both are turned off. The probe also tests the automatic language picker on a second source with French and Spanish audio, checks the decoder language and sample rate, verifies that video continues, restores the original tracks and verifies the Profile 5, 7 and 8 decoder decisions using 3840 × 2160 format descriptors. The emulator rendered a first frame from a 320 × 180 HEVC test file with a Profile 7 container flag. This checks the fallback path without an enhancement layer or physical Dolby Vision display. These fixtures are excluded from the public package.

No physical Fire TV Stick, physical iPhone, private debrid account, paid ratings key or future production update was used for verification. The tests do not establish compatibility with every device, stream or installer.

## Release process

1. Run `python3 scripts/verify_versions.py`. Review the [Windows](../../.github/workflows/release-512.yml), [iPhone](../../.github/workflows/ios-512.yml) and [TV](../../.github/workflows/tv-512.yml) candidate jobs. The TV candidate includes the signed APK on the build branch alone.
2. Pin the successful commits in the [publication workflow](../../.github/workflows/publish-512.yml). The workflow compares the source trees and downloads the matching build outputs. Review [the release notes](NOTES-5.1.2.md) before pushing the publication branch.
3. Check the public latest tag, the four release downloads and SHA256SUMS.txt.
