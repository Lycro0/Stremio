# Native client architecture

## Release boundary

Windows and iPhone share catalogue conventions, user intent and the release version. They have separate runtimes, account stores and playback engines. Keep stable provider IDs, episode keys, profile IDs and storage paths. A display name or a card index can change during refresh and must never become the key for a download, credential or progress record.

## Windows

The Slint shell owns presentation and short-lived input such as hover, edit and focus. Rust in `app/src` bridges callbacks to the event loop, service clients and model projections. `models/board.rs` resolves the selected feature and library state. `ui/components/billboard.slint` renders the projection and emits user actions. Retain the model behind the current row during horizontal paging. In Discover, distinguish editing a query from changing catalogue, type or genre. Handle zero catalogues before indexing a selection.

`image_cache.rs` separates network, disk and decode work from the UI thread. Use cache-only lookup during episode projection. Admit visible work to a bounded queue, drop old waiting requests under pressure and refresh after completion. Slot keys allow independent sizes for the same source. A miss must leave usable text and actions.

`mpv_integration.rs` coordinates the native player, track changes and integration events. Slint surfaces the clock, timeline, buffering and track actions. Keep explicit Off distinct from the absence of a preference. Playback and download lifetimes outlast individual UI rows. The download manager persists the job, reserves a sidecar and verifies the remote byte range before appending. A completed entry can leave the list without deleting its destination.

## iPhone

SwiftUI views use a viewer session and platform navigation. `Viewers.swift` selects a session by stable viewer ID. The optional PIN reference points to Keychain data. A viewer PIN gates local selection. It does not encrypt the library or replace account authentication. Viewer preferences, remote account state and files have different lifetimes.

`StremioCore` isolates request routing, parsing and identity. Home resolves real provider rows, feature metadata and progress. Search and catalogue work can be superseded by a query, viewer or selection change. Keep work bounded and check task cancellation before applying late results. The simulator catalogue is opt-in and excluded from iOS device builds by compilation conditions.

`CachedArtwork.swift` checks decoded memory, then disk. Concurrent consumers may share a URL transfer. Each consumer releases its own interest and the last one cancels the network task. A serial delegate checks the body incrementally. Decode by presentation key and discard unreadable disk entries before retrying. Network data and decoded pixels have distinct costs.

Playback retains KSPlayer, AVPlayer and FFmpeg. The routing, track, caption and layout helpers can be exercised outside the player. External text has its own cue clock, delay and rate correction. Overlapping lines use an index of maximum end times so seeking can recover a long-lived sign behind intervening dialogue. Embedded tracks keep their native clocks.

## Migration contracts

- Keep the Windows AppId, per-user install and data directories, updater ZIP member and application identity. Preserve intentional theme choices. Use the prior stable installer in disposable upgrade tests.
- Retain `net.lycro.stremiooled`, iOS 16, the primary viewer and existing Keychain and preference namespaces. Missing optional PIN references decode as unlocked. A new sideloading team or bundle ID can change access to these stores.
- Preserve older unowned iPhone downloads as shared. New transfers are scoped to their initiating viewer. Reconcile missing files. Do not assign old files based on guesses about who used the phone.
- No mandatory new service, schema reset, credential export or filesystem wipe is part of the upgrade.
