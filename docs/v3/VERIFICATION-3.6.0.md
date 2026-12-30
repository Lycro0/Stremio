# Stremio 3.6.0 verification

[GitHub release](https://github.com/Lycro0/Stremio/releases/tag/v3.6.0) · [Native builds](https://github.com/Lycro0/Stremio/actions/runs/52834650691) · [Publication](https://github.com/Lycro0/Stremio/actions/runs/52841620581) · [Notes](NOTES-3.6.0.md)

## Windows browsing

Hovering the third poster used to count its horizontal offset twice. With the same window, row and pointer, the popup now centres on the measured poster. The footer stays on screen while the text scrolls. The images below are Slint renders at 1280 × 600, with cached catalogue artwork standing in for a decoded frame. The top image is 3.3.0 and the bottom image is 3.6.0.

![Dune preview position, controls and title actions before and after](screenshots/hover-360.jpg)

- Pointer tests covered a horizontally scrolled row, long text, wheel input, the volume slider, mute, library and play actions. The slider stayed open during a drag started at its right edge. The test also observed automatic rotation after a manual arrow click.
- The billboard, poster previews and Clips share a preview worker. Requests carry a generation number to discard frames that arrive after switching titles. The billboard starts muted and leaves the artwork visible during slow or unavailable streams. It yields to hover, playback and navigation. Preview availability depends on the catalogue, viewer settings and decoder.
- A Linux libmpv smoke test using a local title image exercised six frames each at 1280 × 720, 480 × 270 and 1280 × 720, changing audio settings in the middle and stopping cleanly. This checks decoder handoff. Streaming latency, audibility and service availability still need live checks.
- 186 Windows app tests, six preview tests and five metadata tests passed in release mode. The two complete portable suites also passed locally, with 52 playback tests and 19 media integration tests. These totals overlap.
- A hosted Windows runner installed the verified public 3.3.0 setup, upgraded it in place, retained an unrelated file and checked executable identity and runtime files. The app reached sign-in and switched between fullscreen and windowed mode. No real account data was used.

![Windows launch and sign-in on a hosted runner](screenshots/windows-360.jpg)

### Launch observations

| Hosted Windows check | 3.3.0 | 3.6.0 |
| --- | ---: | ---: |
| First window | 1,286 ms | 1,195 ms |
| Peak working set | 384.4 MiB | 332.9 MiB |
| CPU time during roughly 15 seconds | 1,953 ms | 3,375 ms |

These are single samples on separate machines using software OpenGL. The higher startup CPU time warrants a repeat on matched hardware. The samples cannot establish a speedup or predict decoding costs during playback.

## iPhone browsing

The top row shows 3.3.0. The bottom row shows the refreshed profile picker, Home, Search and My Stremio in the [first 3.6.0 build](https://github.com/Lycro0/Stremio/actions/runs/52775913177). The final build changes the system launch background and desktop slider area. The in-app screens shown here have the same code in both candidates.

![iPhone profile picker, Home, Search and library comparison](screenshots/iphone-360.jpg)

The first two images below show the final build launching on black and falling back to text when the studio image is unavailable. The last two show loaded Series and title details from [validation](https://github.com/Lycro0/Stremio/actions/runs/52772521848) and the first candidate. Some final simulator captures still showed loading placeholders. The timed screenshots missed the brief red lettering between launch and the profile picker.

![Dark launch, fallback profile picker, Series and Breaking Bad details](screenshots/launch-360.jpg)

- The unsigned device IPA passed all 19 Swift test suites. Package checks covered arm64, build 44, version 3.6.0, both icon sizes, the compiled launch screen and the existing net.lycro.stremiooled identifier. The simulator exercised intro, profile, home, detail, series, search, clips, library, offline and accessibility states.
- The profile picker requests studio artwork from [DreamWorks Animation](https://www.dreamworks.com/movies/how-to-train-your-dragon). The app adds no AI-generated media. Individual catalogue images and trailers depend on the installed providers and cannot all be independently authenticated.
- This is an independent Stremio interface. The [iPhone guide](IPHONE-BROWSING.md) describes ratings, privacy, service limits and optional keys. The [Kai review](KAI-REVIEW.md) and [97-file inventory](KAI-FILES.md) cover earlier research. The release diff from v3.3.0 spans 50 files including 31 Swift, Rust and Slint files.
- On a signed phone, check cold-launch timing, PIN prompts, Keychain persistence, actual trailer sound, interruptions and offline downloads. Keep the same signing identity and bundle identifier for upgrades. Live personal OMDb and MDBList keys were not tested.

## Packages

The public latest tag v3.6.0 resolves to the reviewed commit `09c15f082bbdd3796b15509c465d4c4d08c38490`. The public notes match the reviewed file. The publication job compared the installer with the updater payload byte for byte, downloaded all four published assets and verified the three package hashes against [SHA256SUMS.txt](https://github.com/Lycro0/Stremio/releases/download/v3.6.0/SHA256SUMS.txt). Both installers are unsigned. The iPhone package requires sideloading.

```text
bf9f9252f95ed98c341d2145e876065de613b0214a89d7d47c9b62c193c76258  StremioSetup-v3.6.0-x64.exe
a4beef59afbcf61b779d46e72cf9c977390eb37bb2a3a90f1f1f2dc0d77432c0  stremio-native-v3.6.0-x86_64-pc-windows-msvc.zip
181ce306f90ec9ffe11e8926b2c9d638080fb590deed32ef29994f1a6d5394a7  Stremio-3.6.0.ipa
```
