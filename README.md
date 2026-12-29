# Stremio Native OLED

Independent Windows x64 and iPhone builds by Lycro0. Distributed under GPL-3.0.

[Download the latest stable release](https://github.com/Lycro0/Stremio/releases/latest) | [Build status](https://github.com/Lycro0/Stremio/actions/workflows/release-300.yml)

Run the unsigned StremioSetup EXE to update the existing Stremio Native installation. It shares the same Windows profile and app directory. Requires x64 with AVX2. Choose **OLED Red** in the theme editor if you previously customized your theme.

Discord activity uses MPV events for episode changes, pause, resume, buffering, seeks and speed changes. While paused, activity shows a fixed position without a running timer. Enable Discord Rich Presence in settings and use the Discord desktop client.

## iPhone

The unsigned IPA is for sideloading on iOS 16 and later. Retain your signing identity and bundle identifier when upgrading. Build on macOS with Xcode using `bash ios/build.sh`. See the [3.0.0 notes](docs/v3/NOTES.md), [architecture](docs/v3/ARCHITECTURE.md) and [release process](docs/v3/RELEASE.md).

## Building on Windows

Use the pinned Rust toolchain, Visual Studio 2022 C++ tools, Windows SDK, libclang 22.1.8 and Inno Setup 6. Clone with submodules. Follow the [Windows workflow](.github/workflows/release-300.yml) for vcpkg flags and the release environment. Run `setup\create_setup.cmd` to package the application.

## License

Modified Windows distribution by Lycro0, 15 December 2026. Based on Stremio Native 1.0.6, copyright 2026 perpetus and contributors. See [GPL-3.0](LICENSE) and bundled third-party notices.
