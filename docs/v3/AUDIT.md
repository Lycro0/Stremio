# Baseline and risk review

The stable tag and release branch for 2.0.3 resolved to `fb3e7820f65fae1eb3ebc71e9869a5defa6f9017`. Development starts from its child `7476c03d4424023575e0203e5c60a6279058b99f` on `fix/discover-empty-catalog-203`. This includes the subsequent Discover repair. The default branch was behind. No repository-specific AGENTS.md was present.

The initial candidate `915028f` changes 96 files against that tag, including 79 native code files. The non-vendor inventory and automated source scan covered 82 Rust, 77 Swift, 57 Slint, one C and one header file. It included test code. The scan checked legacy version literals, preview and fixture gates, unfinished markers and potential traps. It found 44 files containing at least one potential trap pattern, including test assertions. This count measures inspection scope, not defects or a line-by-line manual review. Manual review focused on changed paths and their callers.

| Area | Risk observed | Control or remaining check |
| --- | --- | --- |
| Discover | Empty catalogue and stale filtered offset | Safe selection, reset paging on edits, retain filters on clear |
| Artwork | Queued work grows during fast scrolling, unknown-length data can exceed budget | Queue bound, incremental byte guard, cancellation, size-specific decode |
| Subtitles | Last-eight search can lose a long cue, Off can be mistaken for default | Interval lookup, explicit selection and restoration tests |
| Offline media | Existing partial file, mismatched range or missing destination | Exclusive sidecar, exact suffix checks and file reconciliation |
| Identity | Old viewer records lack ownership and PIN fields | Optional decoding and stable IDs, preserve legacy visibility |
| Preview data | Test launch options and fixtures near application paths | Simulator compilation gates, production preview default off, separate staging locations |
| Delivery | Two platform outputs can diverge | One tested commit, promotion by run identity, archive comparison, published checksums |

## Follow-up

Treat a data loss path or unusable launch as P0 and a major functional failure as P1. Hold promotion until resolved. P2 validation includes very long localised strings, provider errors, very large libraries, recovery from network changes and power pressure. P3 review includes icon alignment and transitions on additional display scales. Hardware-only behaviours and third-party availability are test gaps, not confirmed defects.

Scope includes app, playback-mpv, core-env, server-connector, credential-store, debrid, media-integrations, stream-ranking, ios, setup, scripts and release workflows. The vendor tree, fonts, binary media runtime, package dependencies and other distribution targets were outside the manual redesign. Preserve third-party licences and verify downloaded runtime assets during packaging.

The released revision d869cf1 changes 121 tracked paths across 32 commits from the 2.0.3 tag, including 84 native source files (44 Swift, 25 Slint and 15 Rust). The 218-file automated scan was repeated. The source count excludes documentation, workflow scripts, manifest changes and artwork. The final inspection added first-run, theme persistence and delayed-image coverage.
