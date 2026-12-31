# Stremio Native OLED

Independent Windows x64, iPhone and Android TV builds by Lycro0. Distributed under GPL-3.0.

[Download the latest stable release](https://github.com/Lycro0/Stremio/releases/latest) | [Build status](https://github.com/Lycro0/Stremio/actions/workflows/release-420.yml)

Run the unsigned StremioSetup EXE to update the existing Stremio Native installation. It shares the same Windows profile and app directory. Requires x64 with AVX2. Choose **OLED Red** in the theme editor if you previously customized your theme.

Discord activity uses MPV events for episode changes, pause, resume, buffering, seeks and speed changes. While paused, activity shows a fixed position without a running timer. Enable Discord Rich Presence in settings and use the Discord desktop client.

## Browsing in 4.2

Home keeps the selected feature in place while new catalogues arrive and gives playing previews about 20 seconds. Personalization favors lists containing saved or watched titles. Switch it off in Settings for an even mix. Full dates and rating icons are shown when the source has the information.

See [TV installation and playback](tv/README.md) for the new Fire OS and Android TV edition.

iPhone Home now has a full-width cinematic feature with native muted previews, ratings, a synopsis and swipe navigation. In Clips tap the video to pause, use the expand control to change the crop or drag the timeline to seek. Preloading, looping and display options live in Settings.

Both apps look up trailers and reviews by title and release year on Rotten Tomatoes. Fandango supplies streaming previews and TMDB provides additional community scores. This product uses TMDB data and is not endorsed or certified by TMDB. Availability varies by title and region. No generated artwork or bundled videos.

Home shuffles unseen catalog titles by default. Disable shuffle to choose the featured row. Use Ctrl+K for search and customize shortcuts in Settings. Titles rotate automatically and play available trailers muted when previews are enabled. Hover a poster to take over the preview. Use the slider for sound and scroll the summary while the actions remain visible. On a series page, the season header offers Resume or the first unwatched episode when you have viewing history. Episode search understands names, air dates, E03 and S01E03.

On Windows, Page Up and Page Down scroll the active list. Home and End jump to its bounds. Turn on Scroll Lock for smaller steps with Up and Down. Editing fields and the player retain their own controls.

Enhanced title details use Cinemeta Live, TMDB images and [TVmaze](https://www.tvmaze.com/api). You can turn off these additional lookups in Settings. See the [Kai review](docs/v3/KAI-REVIEW.md) for attribution, data sources and limitations.

## iPhone

See [iPhone browsing and ratings](docs/v3/IPHONE-BROWSING.md) for the new screens, trailer controls and optional ratings providers.

The unsigned IPA is for sideloading on iOS 16 and later. Retain your signing identity and bundle identifier when upgrading. Build on macOS with Xcode using `bash ios/build.sh`. See the [4.2.0 notes](docs/v4/NOTES-4.2.0.md), [architecture](docs/v3/ARCHITECTURE.md) and [release process](docs/v4/RELEASE-4.2.0.md).

## Building on Windows

Use the pinned Rust toolchain, Visual Studio 2022 C++ tools, Windows SDK, libclang 22.1.8 and Inno Setup 6. Clone with submodules. Follow the [Windows workflow](.github/workflows/release-420.yml) for vcpkg flags and the release environment. Run `setup\create_setup.cmd` to package the application.

## License

Modified Windows distribution by Lycro0, 15 December 2026. Based on Stremio Native 1.0.6, copyright 2026 perpetus and contributors. See [GPL-3.0](LICENSE) and bundled third-party notices.
