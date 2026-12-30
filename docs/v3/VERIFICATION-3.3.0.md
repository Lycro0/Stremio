# Stremio 3.3.0 release verification

[Stable release](https://github.com/Lycro0/Stremio/releases/tag/v3.3.0) · [Native builds](https://github.com/Lycro0/Stremio/actions/runs/52714568110) · [Publication](https://github.com/Lycro0/Stremio/actions/runs/52723777576) · [Notes](NOTES-3.3.0.md)

The public tag resolves to `d783d84df4d6f921b8e257d04b1c853d3056401c`, the commit that passed all four build jobs. GitHub marked it latest on 30 December 2026. The public notes matched the reviewed file. The 3.0.0 tag still resolves to `d869cf1`.

## Home and series browsing

The comparison uses Slint renders with sample history and cached Tantara artwork. The left column shows 3.0.0 with the poster-only Continue Watching case. The right column shows 3.3.0 with the extra metadata available. The second row compares the same season. These renders test layout separately from live data retrieval.

![Windows Home and series details, 3.0.0 on the left and 3.3.0 on the right](screenshots/browsing-330.jpg)

A title can now gain artwork and details after selection, including when the user's library only contains a poster. The lookup result must match the current title. Episode search preserves the original video index, respects spoiler protection and resets on season changes. Resume prioritizes partial progress, then Next finds the first available unwatched episode. Both open source selection.

The [Kai review](KAI-REVIEW.md) and [97-file inventory](KAI-FILES.md) describe the inspiration, data providers, coverage and deliberate omissions. The release diff from v3.0.0 includes 43 Rust, Slint and Swift files across 67 changed files in total, including tests and documentation.

## Windows

- All 185 release-mode desktop tests passed. The four portable Rust packages passed 35 tests separately.
- A headless Slint check exercised 26 shelves and 90 episodes, repeated page commands, both bounds, small scroll steps, text and player focus, selection after clearing a filter, and resetting on season changes. This drives the viewport after key mapping. Physical Scroll Lock state and LED behaviour remain hardware checks.
- The hosted Windows job launched the application under Mesa OpenGL, switched out of fullscreen and back, skipped setup and reached sign-in. No visible console candidates were detected.
- On a disposable runner, the verified public 3.0.0 installer was upgraded in place. The test checked the new executable against the build, required runtime files and preservation of an unrelated file. It did not exercise migration of a real account.

![Windows startup, windowed mode, restored fullscreen and sign-in](screenshots/windows-330.jpg)

| Single hosted observation | 3.0.0 | 3.3.0 |
| --- | ---: | ---: |
| Time to first window | 651 ms | 1,286 ms |
| Working set after about 15 seconds | 319.3 MiB | 319.8 MiB |
| Peak working set | 393.0 MiB | 384.4 MiB |
| Process CPU time | 2.875 s | 1.953 s |

The first window appeared later on this runner. The [earlier observation](PERFORMANCE.md#hosted-windows-observation-on-d869cf1) and this one used different hosts. Repeat cold and warm starts on the same PC and measure time to usable shelves before attributing the difference to code.

## iPhone

The Swift checks covered credits, artwork, account and add-on behaviour, downloads, sync, search, episodes, player layout, tracks, captions and playback routing. The device archive passed integrity checks for arm64, icons, iOS 16 minimum, build 41 and the unchanged net.lycro.stremiooled identifier. Simulator launch arguments were absent from the device executable.

The iPhone 17 Pro Simulator produced eight screenshots. The offline, Clips and large-text cases use fixtures. The x86_64 Simulator linker emitted warnings for bundled libdav1d and libsmbclient objects. The app launched successfully. Sideloading, signed upgrades with existing data, sustained playback and battery use still need physical-device checks.

![Profiles, pending and loaded artwork, offline Home, search, Clips, Library and accessibility text](screenshots/iphone-330.jpg)

## Public files

All four anonymous downloads returned HTTP 200. The public [SHA256SUMS.txt](https://github.com/Lycro0/Stremio/releases/download/v3.3.0/SHA256SUMS.txt) matched the candidate manifest. The ZIP and IPA passed archive tests. The updater payload was identical to the public installer, and the public IPA was identical to the tested candidate. Both packages are unsigned.

```text
800d582ebe450f1e691f22fe56b15097e0c5255a2ca2a7c31e2b52fd33baa0ce  StremioSetup-v3.3.0-x64.exe
019859c2fc0ed03db5fba485c9e64d0977c0604eea096b8b246189c45b5c3f93  stremio-native-v3.3.0-x86_64-pc-windows-msvc.zip
741cb98b973a744e056490bff01f3bf6af2f0902df34909ab7792614aefef77f  Stremio-3.3.0.ipa
```
