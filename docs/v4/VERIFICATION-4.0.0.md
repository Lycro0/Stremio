# Stremio 4.0.0 verification

[Release](https://github.com/Lycro0/Stremio/releases/tag/v4.0.0) · [Native builds](https://github.com/Lycro0/Stremio/actions/runs/52880240912) · [Publication](https://github.com/Lycro0/Stremio/actions/runs/52887315348) · [Release notes](NOTES-4.0.0.md)

## Windows

The hosted Windows x64 build passed 193 app tests, six preview tests and six metadata tests. Local runs of the two full portable suites passed 52 playback tests and 20 integration tests. These counts overlap.

At 51 minutes 10 seconds out of 53 minutes 40 seconds, the player should show 3,070 / 3,220, or 95.34%. The regression test writes a stale position of 1.5%, sets the buffer to 99%, then checks that the fill and thumb follow the decoder through four clock changes. This Slint render uses catalog art as a still and the reported times.

![Red timeline at 95.34 percent](screenshots/timeline.png)

The hosted runner started fullscreen at 1024 × 768. The first windowed view measured 1016 × 699. After resizing it to 1016 × 664, entering fullscreen and leaving it again restored exactly 1016 × 664. A separate installer check upgraded 3.6.0 in place on a disposable machine. It did not use a live account.

![First window, restored resized window, fullscreen and sign-in](screenshots/windows.jpg)

The headless navigation checks exercised repeated pages, scroll bounds, middle-click scroll mode, episode selection, season changes and isolation between the active pane, search and playback. Native key tests covered Scroll Lock mapping, shortcut conflict checks and Enter. Audio tests covered original flags, Korean and Japanese codes, commentary exclusion and missing matches. Preferences tests included restoring an older config, recovering from a malformed primary snapshot and preserving custom settings.

## iPhone

The arm64 device package retains net.lycro.stremiooled, iOS 16 minimum, version 4.0.0 and build 45. The device build and separate simulator run passed. Checks covered icons, executable architecture, bundle identity, the absence of simulator launch flags in the device executable and the archive checksum.

The first image is from the separate [iPhone validation](https://github.com/Lycro0/Stremio/actions/runs/52869570779). The remaining three are from the release simulator. The two profile screens demonstrate different randomly chosen studio images. Home and Series show catalog artwork. Both simulator runs also exercised unavailable artwork, search, title details, profile switching, the library and larger text.

![Two launch selections, Home and Series](screenshots/iphone.jpg)

## Coverage limits

- Screenshots show the still-artwork path. They do not demonstrate trailer audio or playback. Embeddability, availability and supported formats vary.
- No physical iPhone, external keyboard or personal account was used. The window test exercises fullscreen toggling within one run. Upgrade, restart and preference tests cover separate parts of the persistence path.
- Original audio selection requires a usable track and a matching original flag, label or language. Lookups for The Glory and One Piece returned Korean and Japanese respectively. Playback of those shows was not part of the test.
- The application adds no generated media. It relies on studio and provider assets, including third-party catalog and add-on results.

## Release checksums

```text
3a6aaf700accebbb269ddc714694c586f2266a8e5925ff9a57cd2d860658e4ad  StremioSetup-v4.0.0-x64.exe
cc0d8c0f1bc5175cd6a9c163f1e83c8183d3bcb7eed87857272e7f9cc5a6a93b  stremio-native-v4.0.0-x86_64-pc-windows-msvc.zip
c52100c5690f8ac884cff62e24b99864b4b6deea81fce8cbe0f60dd2dcc4fd77  Stremio-4.0.0.ipa
```
