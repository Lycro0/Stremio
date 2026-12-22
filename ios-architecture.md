# stremio for iPhone

XcodeGen collects Swift files recursively under ios with the tests directory excluded. The deployment target stays iOS 16. Open the generated project on macOS after running xcodegen generate from ios. Select a device and signing team for local debugging. From the repository root, bash ios/build.sh runs the Foundation tests and packages the unsigned device app.

## Phase 1

- DesignSystem contains the OLED palette, type scale, dimensions, billboard gradients, format badge and loading skeleton.
- StremioCore wraps API.swift and Addon.swift. CatalogServing and ManifestFetching supply provider data. CatalogRequest preserves optional genre, pagination and search arguments. Title, Episode, Source and LibraryEntry remain the identities shared with the resolver and watch state.
- Pass -StremioFixtures as an Xcode Run argument for offline Home and Clips data. Use the chooser to enter Home, filter by genre, toggle My List, open the ranked collection and exercise Continue Watching. Fixture changes are in memory. Other screens and actual playback still need their usual services. Never commit configured manifest URLs or account exports.
- tests/CoreTests.swift covers fixture filtering, progress, malformed payloads, duplicate IDs, endpoint encoding, subtitles and separate device libraries.

## Phase 2

- OLED.swift owns launch, open-file handling, account environments and the profile gate. Viewers.swift owns profile management. App/AppShell.swift hosts Home, Clips, Search and My stremio. Discover remains available via the compass. Local defaults belong to the viewer. New profiles default to a device-only library with separate watch progress and no cloud playback events. Turn this off at creation to use account sync. Existing profiles keep account sync. Device libraries use the profile session store independently of the login. Signing into a shared account still shares its add-ons.
- Home.swift owns section composition and existing row customization. Features/Home contains the route picker, rank labels, category overlay and stretch effect. Rankings reflect provider order, limited to ten. Home opens Detail for source selection using the existing episode suggestion.
- Motion/CachedArtwork.swift owns artwork decoding, memory pressure eviction, disk LRU, prefetching and the ambient sample. Use physical devices to measure frame times and memory.

## Next stages

3. Extract Detail.swift and its stream groups into Features/Detail and Features/StreamPicker. Keep multi-provider stream resolution in the existing service. Add an interactive poster transition in Motion, with a reduced motion path.
4. Extend Features/Clips from manually launched trailers to visibility-controlled playback. Move Search.swift, Library.swift and Settings.swift into Features/Search and Features/MyStremio. Preserve profile defaults and parental restrictions. Move Player.swift and its gesture extensions into Features/Player without changing subtitle timing or watch-state units.
5. Check slow and failing providers, missing logos, memory warnings, portrait and landscape, VoiceOver, Dynamic Type, HDR and SDR output. Profile rapid scroll and repeated tab changes in Instruments on a 120 Hz device. Test template changes against installed add-ons and the offline fixtures.
