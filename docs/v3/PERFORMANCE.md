# Resource budgets and measurements

## Caption lookup

The Linux x86-64 test used Swift 6.2.1 with `-O`. Compare the body of `caption(at:)` from 2.0.3 with `CaptionTimeline`. Use 10,000 cues saying “caption” starting every 1.8 seconds. Query 100,000 times at `Double((i * 65537) % 36000) / 2` seconds. Sum returned UTF-8 lengths to consume output. Alternate order, discard the first pair and report the median of seven runs. Parsing and index construction are excluded.

| Per 100,000 lookups | 2.0.3 | Initial 3.0.0 candidate |
| --- | ---: | ---: |
| 1.6 second cues | 21.12 ms | 31.71 ms |
| 30 second overlapping cues | 122.48 ms | 273.17 ms |

The simple case returned the same byte count. The overlap case produced 13,222,696 bytes versus 6,297,696 previously because the original scan stopped at eight cues. These times therefore measure unequal work. The new path preserves long cues in the backward-seek regression test. The additional work in this experiment costs under two microseconds per query. This is a logic benchmark. It cannot predict on-device subtitle layout time or playback frame rate.

## Artwork and browsing

- Windows limits waiting artwork jobs to 192, with up to 16 workers, 8 network transfers, 4 disk reads and 3 decodes. The base cache has a 32 MiB budget and the required tier has 64 MiB with a 60 second idle interval. Desktop disk budget is 1.5 GiB.
- iPhone sets cost and count targets of 72 MiB and 180 decoded entries, with a separate 180 MiB disk budget. NSCache can evict sooner. A shared transport can serve multiple decode sizes while the views retain independent cancellation. Both clients limit individual artwork response bodies to 16 MiB.
- For a 2000 × 3000 portrait fallback in a 1200 × 600 landscape area, fitting requests 400 × 600 instead of 1200 × 1800 for an equivalent fill. That is one ninth of the requested pixel count in this example. Actual allocations depend on decoder rounding, copies and caching.

## Reproduction on hardware

Use the same account snapshot, providers, power mode, display scale and local media. Separate cold launch from repeated warm runs. Log window appearance and first usable catalogue independently. Record peak memory across a ten-minute scroll, profile change and repeated player teardown. Use Instruments for SwiftUI hitches, Core Animation and memory, and Windows Performance Recorder or PresentMon for presentation intervals and CPU. Record percentile frame times and dropped frames at each refresh rate. Repeat with no network and with slow providers. Discard any trace containing account or signed URL data before sharing.

Hosted launch metrics include software rendering and should only be compared with equivalent hosted runs. There is no matched hardware baseline for FPS, battery, decoder throughput, HDR or network startup.

## Follow-up after the first run

A non-overlapping track now avoids allocating the interval tree and returns the matching text directly after binary search. The same benchmark rerun against 2.0.3 measured 10.79 ms versus 17.87 ms for 100,000 simple lookups, about 40% less time. The overlap set still follows the complete index and measured 226.63 ms versus 104.19 ms for the former truncated output. These are medians from a second paired run on a shared host. Use the paired comparisons because host load varies.

## Hosted Windows observation on d869cf1

The final Windows job observed the first top-level window after 651 ms. At 15.088 seconds the process reported 319.3 MiB working set, 393.0 MiB peak working set and 2.875 seconds of process CPU time. The previous candidate had recorded 675 ms to a window on another runner. Both are single observations using Mesa software OpenGL. Neither measures time to first usable content, hardware-accelerated playback or a repeatable improvement over 2.0.3.
