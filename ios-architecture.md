# stremio for iPhone

XcodeGen collects Swift files recursively under ios with the tests directory excluded. The deployment target stays iOS 16. Open the generated project on macOS after running xcodegen generate from ios. Select a device and signing team for local debugging. From the repository root, bash ios/build.sh runs the Foundation tests and packages the unsigned device app.

## Phase 1

- DesignSystem contains the OLED palette, type scale, dimensions, billboard gradients, format badge and loading skeleton.
- StremioCore wraps API.swift and Addon.swift. CatalogServing and ManifestFetching supply provider data. CatalogRequest preserves optional genre, pagination and search arguments. Title, Episode, Source and LibraryEntry remain the identities shared with the resolver and watch state.
- Pass -StremioFixtures as an Xcode Run argument for offline Home and Clips data. Use the chooser to enter Home, filter by genre, toggle My List, open the ranked collection and exercise Continue Watching. Detail and Release tests also support fixtures. Use a test profile because viewer settings and watched flags persist. Actual streaming requires configured services. Never commit configured manifest URLs or account exports.
- tests/CoreTests.swift covers fixture filtering, progress, malformed payloads, duplicate IDs, endpoint encoding, subtitles and separate device libraries.

## Phase 2

- OLED.swift owns launch, open-file handling, account environments and the profile gate. Viewers.swift owns profile management. App/AppShell.swift hosts Home, Clips, Search and My stremio. Discover remains available via the compass. Local defaults belong to the viewer. New profiles default to a device-only library with separate watch progress and no cloud playback events. Turn this off at creation to use account sync. Existing profiles keep account sync. Device libraries use the profile session store independently of the login. Signing into a shared account still shares its add-ons.
- Home.swift owns section composition and existing row customization. Features/Home contains the route picker, rank labels, category overlay and stretch effect. Rankings reflect provider order, limited to ten. Home opens Detail for source selection using the existing episode suggestion.
- Motion/CachedArtwork.swift owns artwork decoding, memory pressure eviction, disk LRU, prefetching and the ambient sample. Use physical devices to measure frame times and memory.

## Title presentation and playback

Motion/TitleLink.swift gives each poster its own presentation source. On iOS 18 and later the system supplies an interactive zoom. Reduced Motion and earlier systems use the standard draggable sheet. Detail.swift loads the first supported episode list, matches the requested episode by provider ID or the same season and episode, then resolves installed stream add-ons concurrently. The grouped drawer in Features/Detail/StreamPickerSheet.swift dismisses before presenting the player. Automatic selection is opt-in. Ratings stay on the device.

## Clips and notifications

- Features/Clips/ClipsFeedView.swift keeps the capsule outside the page viewport. An AVPlayerLayer fits direct media, WebKit hosts YouTube and the artwork view handles missing video. Only the current and next native items are retained. Open Details, change tabs or background the app to stop active playback.
- Features/Home/HomeHeaderView.swift binds to the root tab selection. The bell opens Features/Releases/NotificationsCalendarView.swift. The calendar icon in My stremio opens the schedule without clearing unread alerts.
- Features/Releases/LibraryReleaseTracker.swift filters saved series, refreshes cached metadata after six hours, and limits concurrent series requests to four. Pull down to bypass the refresh interval. An active app rechecks air dates every minute. The server must provide dates for the calendar. The app does not run a remote polling service.
- Opening Updates acknowledges released items. Mark Watched updates the local viewer and clears that episode’s resume point. The tracker also recognises the account’s last flagged episode where provided. It does not decode a complete history from third-party services.
- Reminders are opt-in. The active viewer can schedule the nearest 48 unmuted upcoming episodes, subject to iOS permission. Display times follow the local calendar. Notification triggers use absolute air times.

## Phase 5 verification

The build script runs the account, caption, catalogue, profile, core and release suites before packaging the arm64 app. ReleaseTests covers duplicate and missing IDs, fractional seconds, invalid dates, time offsets across the UK daylight saving change, cached metadata, read and watched state, and the exact release boundary.

### Device acceptance checklist

Run on a compact iPhone, a Dynamic Island iPhone and a ProMotion device, in portrait and landscape. These checks require hardware and are not covered by the unsigned build.

- Browse the fixture catalogue with Reduce Motion and VoiceOver. Verify the selected tab, episode actions and dismissal labels. Enlarge Dynamic Type, check that the episode row stacks and the week strip and agenda scroll together.
- Enter Clips, swipe rapidly and background the app. Check that no audio continues behind details or another tab. Check a missing backdrop, rejected embed and failed direct trailer. Confirm that controls clear the status area and capsule.
- Open a show, drag down slowly, reverse the drag and release. Try both swipe dismissal and the close button. Confirm that a source selection opens one player and a failed add-on leaves other results usable.
- With a test profile, save two series. Verify the badge, updates acknowledgement, watched state, muted show, notification denial and profile switch. Change time zone and compare the same scheduled episode on either side of midnight.
- Use Instruments for frame pacing and retained allocations while scrolling, rotating and opening sheets repeatedly. Trigger a memory warning, revisit the shelves and check cache recovery. Compare HDR10 and SDR material with HDR enabled and disabled. Disabling HDR requests SDR tone mapping from KSPlayer.
