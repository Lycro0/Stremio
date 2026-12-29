# Implementation map

Read [the design rules](DESIGN-SYSTEM.md) and [architecture](ARCHITECTURE.md) before changing either client. [Testing](TESTING.md) records how far each path was exercised.

| User task | Windows | iPhone |
| --- | --- | --- |
| Choose a viewer | Profile grid, selection and lock indicators, profile menu | Viewer chooser, optional PIN references, picture crop and viewer switching |
| Find a title | Top navigation, search, manual spotlight, shelf controls, targeted Discover repair | Home, Clips, Search, My Stremio, manual featured selection, IMDb ID and URL routing |
| Decide what to watch | Feature context, artwork fallbacks, save and resume actions, episode imagery | Progress and remaining time, ranked rows from appropriate catalogues, episode search, spoiler option |
| Choose a stream | Language inference and ranking helpers, player preferences | Source quality and size controls, conservative language matching, metadata badges |
| Watch | Timeline and volume controls, player layout, audio and caption restoration | Gesture and layout changes, manual next episode, overlapping text, timing and rate correction |
| Manage media | Library and add-on filters, download states, safer resume and removal | Library and provider refinements, viewer-scoped new downloads and reconciliation |
| Tune the client | Group navigation, input feedback and focus treatment | Grouped searchable settings, profile-aware controls, motion and artwork policies |

## Engineering boundaries

- Use real provider metadata for rankings, badges and available actions. Missing metadata remains unknown. A catalogue integration does not prove an account is connected for scrobbling.
- Design changes reuse native components and existing playback libraries. The interfaces share hierarchy and contrast, with desktop keyboard and pointer affordances and phone gestures and sheets.
- Tests, temporary render inputs, software OpenGL staging and simulator launch arguments stay separate from the distributed application.
- Access to services, signing identities, external displays, real media, network paths and hardware decoders is environment-dependent. A local logic test cannot certify these paths.

## Commit guide

The history following the Discover repair separates versioning and delivery, iPhone viewer entry, artwork, content discovery, caption handling, download safety, stream selection and desktop integration. Compare `git diff v2.0.3..release/stremio-3.0.0` for the release delta. The development branch can contain later validation records. Use the release tag to reproduce a published build.
