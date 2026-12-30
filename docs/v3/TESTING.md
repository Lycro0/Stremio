# Verification record

## Local checks on the initial candidate

- `python3 scripts/verify_versions.py` checks version, lockfile, identifiers and installer naming. Workflow lint and shell syntax checks cover the new release paths.
- `cargo test --locked -p stream-ranking -p debrid -p credential-store -p media-integrations` passed 31 unit tests on Linux. These packages are separate from the Windows executable suite.
- Swift 6.2.1 parsed the application sources. Eight portable Swift executables passed for artwork, download safety, captions, viewer isolation, subtitle selection, track restoration, routing, remux and related helpers. Routing and timestamps share an executable. The native build runs the full list in `ios/build.sh`.
- An isolated URLSession exercise used a loopback HTTP server. Checked a 64 KiB no-store response, a streamed oversized response without Content-Length, HTTP 403, empty data and 30 immediate or delayed cancellations.
- Slint 1.17.1 checked the shell. Offline screenshot review used copies of the native Slint files with inputs supplied to the viewer, public catalogue art, synthetic profile data and a still for the player. This exercises rendering independently of Rust callbacks and MPV. No test artwork or profile data goes in the packages.

## Visual review

Compared 2.0.3 and redesigned Home and profile entry. Reviewed Home at 900, 1280, 1366, 1600, 1920, 2560, 3440 and 3840 pixel widths, plus player controls, search, signed-out library, downloads, empty Discover and add-ons and compact settings. The passes addressed unused navigation space, profile sizing and search guidance. At large desktop sizes the hero scales independently from shelf width. At compact sizes fewer cards fit and the rightmost card indicates more content. Version strings, artwork during playback and signed-in data require runtime input.

## CI and acceptance

Use the linked run in [release tracking](RELEASE.md) for build results. The stable 2.0.3 run passed 70 selected desktop tests with 96 filtered. The new job requests the entire desktop test executable serially. The simulator job uses a disposable copy of the project configured for the Simulator SDK. The device build stays arm64. A screenshot from the offline catalogue demonstrates a UI state only. The production IPA is separate and unsigned.

Repeat on devices with a backed-up 2.0.3 profile. Check PIN reset and removal, add-on order, history, offline files and sync after a viewer switch. Exercise full keyboard navigation, screen readers, larger text, rotation, Bluetooth, interruptions, AirPlay, PiP and sleep. Try a local video, a supported remote stream and an unavailable provider. Verify caption delay after seeking, alternate audio, buffering recovery and track changes. Test the updater with the actual stable feed. Record credentials only in protected system storage. No personal accounts, paid services or physical devices are part of the local results.

## iPhone CI on 915028f

The [device job](https://github.com/Lycro0/Stremio/actions/runs/52632676384/job/162874708177) passed all 17 standalone Swift test programs, the Release iphoneos build and arm64, framework dependency and IPA validation. An independent check of the downloaded archive found the expected bundle, build 40, display name, deployment target, arm64 executable, 120 and 180 pixel icons and no Simulator launch switches in the executable.

The [Simulator job](https://github.com/Lycro0/Stremio/actions/runs/52632676384/job/162874708801) completed seven launches and captures. Reviewed profiles, public catalogue Home, offline Home, Search, offline Clips, empty Library and accessibility-large Home. The fixture screens showed text and controls without artwork. Large text increased headings and the bottom navigation changed to labelled accessibility elements with visible symbols. The filter strip scrolls horizontally. The live Home and Search captures displayed provider imagery. See [selected screenshots](SCREENSHOTS.md). Launch arguments selected these destinations. This did not test taps, account login or media playback.

## Regression uncovered by the expanded Windows suite

On the first build 176 tests passed and one failed. The expected 70% white tint was #FFFFFFB3 and the editor persisted #FFFFFFB2. The live preview and storage paths now specify the rounded channel values 179 and 128 explicitly. The original assertion remains, with additional checks for a non-white primary colour with its own alpha. The Slint compiler accepted the updated theme. The eight portable Swift programs passed again after adding the non-overlap caption path.

## Second candidate on 0c0ba10

[All four jobs passed](https://github.com/Lycro0/Stremio/actions/runs/52642650867), including 177 unfiltered Windows tests, the real 2.0.3 installer upgrade and all 17 Swift test programs. The hosted desktop appeared after 675 ms and remained fullscreen with no observed helper console. Screenshots confirmed the F11 round trip. The downloaded IPA contained the expected device binary, 24 framework executables and no frame pacing development note.

Screenshot review found two further issues. On this Simulator run the Home metadata arrived before the logo and poster art. The title could remain invisible while a network request was outstanding. The hosted Windows welcome screen revealed the old blue-purple background behind the dialog. Neither candidate was promoted. The next build uses text during artwork loading, includes a separate pending-artwork capture, replaces the legacy background and guest badge, and captures setup dismissal. Compact Slint renders also exposed clipped registration labels and overlapping header text. Rechecked at 1000 × 600 after correction.

## Released build d869cf1

The [production workflow](https://github.com/Lycro0/Stremio/actions/runs/52648656685) and [promotion](https://github.com/Lycro0/Stremio/actions/runs/52653785745) passed on the same commit.

- Windows passed 177 tests with zero ignored or filtered. The runtime import check, crash signature check, app launch, fullscreen restoration, installer creation, 2.0.3 upgrade, retained sentinel and executable comparison passed. The 15 second observation saw no visible helper console. Reviewed startup, windowed, restored and after-setup captures. The new background appears and the last capture shows sign-in with guest access.
- The device workflow ran 17 Swift test executables and built the arm64 application using Xcode 26.6. Verified build 40 and the device bundle, icon files, frameworks and absence of the pending-artwork and fixture switches from the downloaded executable. The application remains unsigned.
- The separate Simulator job launched and captured profiles, pending artwork, Home, offline Home, Search, offline Clips, Library and larger-text Home. All eight captures were reviewed. The pending state now displays the featured title before network artwork arrives. [Selected captures](SCREENSHOTS.md#final-build-d869cf1).
- No known P0 or P1 remained at promotion. The native tests did not exercise every keyboard or touch path. Remaining gaps include real account migration, provider credentials, paid integrations, full screen reader traversal, actual video and audio output under load, hardware-specific performance and physical iPhone sideloading.
