# Stremio 4.2.0 verification

| Target | Results |
| --- | --- |
| [Windows x64](https://github.com/Lycro0/Stremio/actions/runs/52966452863) | 194 native tests, 22 media integration tests and 6 preview tests passed. The catalogue test covers 50 randomized combinations of overlapping lists and excluded titles. The hosted smoke check launched the desktop app and exercised fullscreen, windowed and restored state. The installer upgraded a disposable 4.1.0 installation. |
| [Final iPhone build 47](https://github.com/Lycro0/Stremio/actions/runs/52971626337) | 50 randomized Home cases passed along with the Swift suites for preview identity, scores and dates, artwork, downloads, sync, accounts, search, catalogues, profiles, releases, episodes, sources, player layout, captions, track selection, timestamps and remux eligibility. Device IPA and simulator builds passed. |
| [TV APK](https://github.com/Lycro0/Stremio/actions/runs/52970056700) | Recompiled the package, compared its payload with the signed APK and verified signatures and alignment. Installed and launched the app in the Android API 30 emulator with a TV profile. Tested D-pad focus, Search, Back, My List, Sources, cold restart and opening Details. |

The first iPhone simulator run showed empty icon spaces. The final run displayed the provider marks and January 20, 2008 in the Breaking Bad details view. Successive Home and Clips captures of The Glory showed changing frames with mute enabled. The Windows Slint test used a manual selection at 8 seconds, the first simulated frame at 13 seconds and a stall between seconds 20 and 24. The first automatic change occurred about 37 seconds after test start.

These checks include automated cases and emulator observations. No physical Fire TV Stick, iPhone gesture replay or full stream session with a private TV add-on was available. The TV edition requires Fire OS or Android, a compatible source and device codec support.
