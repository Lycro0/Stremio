# Stremio interface

## Shared rules

Use black for the canvas, near-black for groups, #121212 for elevated content, #1C1C1E for input surfaces and #262626 for selected controls. Normal text is white or #B3B3B3. Keep #E50914 for active indicators, positive switch states, the play mark and playback progress. Use darker reds on start and profile graphics. Reserve brighter text for small errors. Let artwork carry its own palette. Preserve intentional custom themes.

Use a four-point rhythm. Prefer 8 for compact gaps and artwork radii, 12 for larger cards, 16–20 for phone edges, 24–32 for sections. Let desktop margins and type adapt to available width. Lead with a single title, then short metadata, two lines of summary if there is space, then actions. Make the most likely available action white on black artwork, secondary actions charcoal. Use 2:3 covers for browsing and wide frames for episode context. Logo failure falls back to type. Never enlarge a tiny thumbnail into a full bleed background. Maintain geometry while images resolve.

## Native implementation

| Purpose | iPhone | Windows |
| --- | --- | --- |
| Shared tokens | ios/DesignSystem, system text styles, SF Symbols | app/ui/theme.slint, app/src/config.rs, bundled Plus Jakarta Sans |
| Orient and navigate | AppShell, independent tabs, viewer image, safe-area controls | MainWindow, top destinations, search, keyboard actions, profile menu |
| Decide | Home header and feature, card and progress components, Detail | BoardPage, Billboard, virtual rows, MediaCard, DetailsPage |
| Refine | Search, Discover, Library, sheets and grouped settings | Text inputs, menus, chips, lists and SettingsPage |
| Choose and watch | StreamPickerSheet, Cinema, custom captions | DetailsPage streams, PlayerPage, MPV |
| Resolve failures | Local retry, empty state, explicit cancellation | Feedback components, field errors, retry and recovery controls |

Use existing platform text sizing and avoid forcing untranslated string lengths into narrow regions. Make actions legible without hovering. Include a label, symbol or shape alongside changes of colour. Expose progress and remaining time where known. Use a single selection with a visible marker. Keep locked profiles distinguishable and leave PIN input out of ordinary selection.

Reserve short motion for feedback, roughly 100–200 ms for a press, hover or image fade, about 240 ms for a scene change. No timed Home paging. Respect motion and transparency preferences where available. Pause speculative downloads when iOS reports power or thermal pressure. Verify by changing the viewport, previewing inaccessible data and testing motion on device. These are design targets, not guarantees of contrast or measured frame rate.
