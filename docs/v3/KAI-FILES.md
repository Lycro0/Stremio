# Kai source inventory

[Review and implementation decisions](KAI-REVIEW.md)

Every path links to the reviewed revision. Line counts include comments, whitespace and configuration. The role column summarizes the responsibility of each file.

## .github

| File | Lines | Role |
| --- | ---: | --- |
| [`FUNDING.yml`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/.github/FUNDING.yml) | 15 | Project support links |

## .github/ISSUE_TEMPLATE

| File | Lines | Role |
| --- | ---: | --- |
| [`bug_report.yml`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/.github/ISSUE_TEMPLATE/bug_report.yml) | 112 | Bug report environment and reproduction fields |
| [`feature_request.yml`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/.github/ISSUE_TEMPLATE/feature_request.yml) | 35 | Feature proposal template |

## Repository root

| File | Lines | Role |
| --- | ---: | --- |
| [`LICENSE.md`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/LICENSE.md) | 595 | GPL version 3 |
| [`README.md`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/README.md) | 263 | Features, configuration and distribution options |

## docs

| File | Lines | Role |
| --- | ---: | --- |
| [`changelog.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/docs/changelog.css) | 286 | Changelog layout |
| [`changelog.html`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/docs/changelog.html) | 131 | Changelog shell |
| [`changelog.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/docs/changelog.js) | 146 | Releases and Markdown formatting |
| [`index.html`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/docs/index.html) | 416 | Download and feature landing page |
| [`robots.txt`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/docs/robots.txt) | 4 | Search crawler hints |
| [`script.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/docs/script.js) | 404 | Release cache, carousel and gallery interactions |
| [`sitemap.xml`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/docs/sitemap.xml) | 13 | Published page list |
| [`styles.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/docs/styles.css) | 864 | Landing page layout and breakpoints |

## portable_config

| File | Lines | Role |
| --- | ---: | --- |
| [`input.conf`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/input.conf) | 72 | Player key bindings, media statistics and shader switching |
| [`mpv.conf`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/mpv.conf) | 161 | Playback, cache, rendering and subtitle defaults |

## portable_config/script-opts

| File | Lines | Role |
| --- | ---: | --- |
| [`notify_skip.conf`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/script-opts/notify_skip.conf) | 68 | Documented skip defaults and overrides |
| [`smart_track_selector.conf`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/script-opts/smart_track_selector.conf) | 81 | Track selector preferences |
| [`stats.conf`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/script-opts/stats.conf) | 148 | Statistics bindings and appearance |
| [`svp.conf`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/script-opts/svp.conf) | 28 | Interpolation thread and cache settings |
| [`thumbfast.conf`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/script-opts/thumbfast.conf) | 41 | Preview worker and thumbnail options |

## portable_config/scripts/notify_skip

| File | Lines | Role |
| --- | ---: | --- |
| [`main.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/main.lua) | 622 | Coordinates TheIntroDB lookup, chapter updates and file lifecycle |

## portable_config/scripts/notify_skip/modules

| File | Lines | Role |
| --- | ---: | --- |
| [`chapter-detection.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/chapter-detection.lua) | 375 | Classifies chapters, computes end points and checks windows |
| [`config.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/config.lua) | 62 | Loads skip options |
| [`content-detection.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/content-detection.lua) | 64 | Resolves media type, IMDb identity and episode context |
| [`filter-engine.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/filter-engine.lua) | 716 | Manages black frame and silence detection during playback |
| [`notification.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/notification.lua) | 105 | Shows notifications and enforces cooldowns |
| [`skip-executor.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/skip-executor.lua) | 244 | Resolves targets, confirmations and automatic skip decisions |
| [`skip-toast.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/skip-toast.lua) | 229 | Renders the skip prompt using mpv overlays |
| [`state.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/state.lua) | 168 | Resets per-title skip and filter state |
| [`utils.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/utils.lua) | 48 | Wraps time, pause, mute and speed operations |
| [`window-calculator.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/notify_skip/modules/window-calculator.lua) | 46 | Calculates likely opening and closing intervals |

## portable_config/scripts

| File | Lines | Role |
| --- | ---: | --- |
| [`profile-manager.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/profile-manager.lua) | 758 | Applies HDR, tone mapping, audio, shader and interpolation profiles |
| [`reactive_vf_bypass.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/reactive_vf_bypass.lua) | 398 | Temporarily bypasses filters across seek and resume |

## portable_config/scripts/smart-track-selector

| File | Lines | Role |
| --- | ---: | --- |
| [`main.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/smart-track-selector/main.lua) | 2,000 | Ranks language, forced and SDH tracks and handles late arrivals |
| [`track_preferences.json`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/smart-track-selector/track_preferences.json) | 0 | Empty preferences file at this revision |

## portable_config/scripts

| File | Lines | Role |
| --- | ---: | --- |
| [`svp_cleanup.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/svp_cleanup.lua) | 59 | Releases resources from the interpolation chain |
| [`thumbfast.lua`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/scripts/thumbfast.lua) | 965 | Worker process, seeks, dimensions and thumbnail rendering |

## portable_config

| File | Lines | Role |
| --- | ---: | --- |
| [`stremio-settings.ini`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/stremio-settings.ini) | 16 | Shell, thumbnail and window defaults |
| [`svp_anime.vpy`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/svp_anime.vpy) | 398 | Anime interpolation and fallback processing |
| [`svp_cinema.vpy`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/svp_cinema.vpy) | 394 | Cinema interpolation and fallback processing |

## portable_config/webmods/Metadata/Fetchers

| File | Lines | Role |
| --- | ---: | --- |
| [`mdblist-fetcher.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Fetchers/mdblist-fetcher.js) | 448 | Aggregates external scores and monitors quotas |
| [`metadata-fetcher.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Fetchers/metadata-fetcher.js) | 950 | Progressive Cinemeta, IMDb and Jikan metadata |
| [`title-search.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Fetchers/title-search.js) | 450 | Title cleanup, romanization and ID search |
| [`tmdb-fetcher.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Fetchers/tmdb-fetcher.js) | 842 | Finds TMDB titles, artwork and cast |

## portable_config/webmods/Metadata/Services

| File | Lines | Role |
| --- | ---: | --- |
| [`api-keys.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Services/api-keys.js) | 363 | Provider credential handling and availability |
| [`dom-processor.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Services/dom-processor.js) | 539 | Observes elements, batches changes and locates active titles |
| [`metadata-service.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Services/metadata-service.js) | 738 | Orchestrates providers and merges results |
| [`metadata-storage.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Services/metadata-storage.js) | 1,267 | Dexie persistence, cross references and record merging |
| [`mpv-bridge.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Services/mpv-bridge.js) | 541 | Transmits metadata and settings to the player |
| [`rate-limiter.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Services/rate-limiter.js) | 328 | Queues and throttles provider requests |

## portable_config/webmods/Metadata/Utils

| File | Lines | Role |
| --- | ---: | --- |
| [`anime-detection.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Utils/anime-detection.js) | 94 | Anime classification using origin and genre information |
| [`fetch-utils.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Utils/fetch-utils.js) | 390 | Timeouts, bounded attempts and response validation |
| [`id-conversion.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Utils/id-conversion.js) | 500 | Cross-provider identifiers and conversion cache |
| [`id-lookup.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Utils/id-lookup.js) | 285 | Lookup by alternate identifiers with background enrichment |
| [`preferences.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Utils/preferences.js) | 101 | Metadata field selection and change notifications |
| [`ratings-utils.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Utils/ratings-utils.js) | 1,037 | Formats source scores, votes and colours |
| [`route-detector.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Utils/route-detector.js) | 213 | Extracts media and episode identity from routes |
| [`title-utils.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/Utils/title-utils.js) | 426 | Normalizes titles and display strings |

## portable_config/webmods/Metadata

| File | Lines | Role |
| --- | ---: | --- |
| [`bootstrapper.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/bootstrapper.js) | 159 | Coordinates module and database readiness |
| [`config.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/config.js) | 85 | Metadata configuration and script loading |
| [`main.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Metadata/main.js) | 261 | Starts and stops the metadata UI |

## portable_config/webmods/Settings

| File | Lines | Role |
| --- | ---: | --- |
| [`auto-fullscreen.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Settings/auto-fullscreen.js) | 235 | Fullscreen settings and interaction handling |
| [`custom-shortcuts.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Settings/custom-shortcuts.js) | 468 | Shortcut labels and settings injection |
| [`enhanced-metadata.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Settings/enhanced-metadata.js) | 894 | Provider credentials, display fields and language selectors |
| [`mpv-settings.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Settings/mpv-settings.js) | 1,670 | Player options, live commands and subtitle keyword preferences |
| [`oled-theme-toggle.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Settings/oled-theme-toggle.js) | 257 | OLED theme preference and application |

## portable_config/webmods/Theme

| File | Lines | Role |
| --- | ---: | --- |
| [`Addons.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Theme/Addons.css) | 51 | Add-on screen styling |
| [`Board.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Theme/Board.css) | 245 | Shelf, poster and board styling |
| [`Calendar.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Theme/Calendar.css) | 83 | Calendar layout |
| [`Discover.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Theme/Discover.css) | 13 | Discover overrides |
| [`Episodes.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Theme/Episodes.css) | 427 | Season list and episode presentation |
| [`Library.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Theme/Library.css) | 148 | Library layout and filters |
| [`Main.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Theme/Main.css) | 398 | Navigation, shared surfaces and global colours |
| [`Settings.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Theme/Settings.css) | 559 | Settings panels and field controls |

## portable_config/webmods/UI/Hero Banner

| File | Lines | Role |
| --- | ---: | --- |
| [`HeroBanner.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/Hero%20Banner/HeroBanner.css) | 761 | Hero backgrounds, text and navigation |
| [`bootstrapper.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/Hero%20Banner/bootstrapper.js) | 58 | Starts the hero modules |

## portable_config/webmods/UI/Hero Banner/modules

| File | Lines | Role |
| --- | ---: | --- |
| [`api-selector.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/Hero%20Banner/modules/api-selector.js) | 417 | Source lists, custom selections and dropdowns |
| [`cache.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/Hero%20Banner/modules/cache.js) | 149 | In-memory and daily stored catalogue cache |
| [`catalog-service.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/Hero%20Banner/modules/catalog-service.js) | 965 | Fetches catalogues, fills selections and validates backgrounds |
| [`config.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/Hero%20Banner/modules/config.js) | 98 | Catalogue endpoints, timers and limits |
| [`main.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/Hero%20Banner/modules/main.js) | 583 | Refresh scheduling, auto-rotation and lifecycle |
| [`state.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/Hero%20Banner/modules/state.js) | 89 | Selection, timers and saved preferences |
| [`ui.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/Hero%20Banner/modules/ui.js) | 1,031 | Hero markup, metadata line, actions and artwork |

## portable_config/webmods/UI

| File | Lines | Role |
| --- | ---: | --- |
| [`details-enhancer.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/details-enhancer.css) | 573 | Details copy, credits and action layout |
| [`details-enhancer.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/details-enhancer.js) | 1,646 | Rebuilds credits and episode presentation on route changes |
| [`donation-manager.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/donation-manager.js) | 201 | Support prompt eligibility and state |
| [`hover-popup.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/hover-popup.css) | 947 | Hover panel and motion styles |
| [`hover-popup.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/hover-popup.js) | 1,870 | Hover intent, lazy loads, metadata and viewport placement |
| [`player-clock-eta.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/player-clock-eta.css) | 35 | Player clock appearance |
| [`player-clock-eta.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/player-clock-eta.js) | 581 | Reads player timing, updates finish time and clock preference |
| [`seekbar-hover-time.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/seekbar-hover-time.css) | 28 | Seek hint styling |
| [`seekbar-hover-time.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/seekbar-hover-time.js) | 401 | Pointer position, time parsing and tooltip placement |
| [`update-notification.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/update-notification.css) | 248 | Update notification appearance |
| [`update-notification.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/update-notification.js) | 186 | Version notification and badge behaviour |
| [`welcome-wizard.css`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/welcome-wizard.css) | 464 | Wizard screen appearance |
| [`welcome-wizard.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/UI/welcome-wizard.js) | 840 | First-run setup, preference changes and support prompts |

## portable_config/webmods/Utilities

| File | Lines | Role |
| --- | ---: | --- |
| [`navigation.js`](https://github.com/allecsc/Stremio-Kai/blob/a5a2a37e818fb5e9406caf65af374fa7fe7700af/portable_config/webmods/Utilities/navigation.js) | 1,337 | Directional navigation, focus restoration and controller polling |
