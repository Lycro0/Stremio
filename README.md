# Stremio Native OLED

Unofficial Windows x64 build by Lycro0. Distributed under GPL-3.0.

[Download the latest Windows installer](https://github.com/Lycro0/stremio-native-oled/releases/latest) | [Build status](https://github.com/Lycro0/stremio-native-oled/actions/workflows/release.yml)

Run the unsigned StremioSetup EXE to update the existing Stremio Native installation. It shares the same Windows profile and app directory. Requires x64 with AVX2. Choose **OLED Red** in the theme editor if you previously customized your theme.

Discord activity uses MPV events for episode changes, pause, resume, buffering, seeks and speed changes. While paused, activity shows a fixed position without a running timer. Enable Discord Rich Presence in settings and use the Discord desktop client.

Pushing a version tag such as `v1.0.6` builds the installer and updater ZIP and publishes both with SHA-256 checksums. Keep the tag aligned with the version in `app/Cargo.toml`. The Windows runtime uses a compatible MPV 2.7 binary with the original 2.5 API bindings.

## Building on Windows

Use the pinned Rust toolchain, Visual Studio 2022 C++ tools, Windows SDK, libclang 20 and Inno Setup 6. Clone with submodules. Follow the [Windows workflow](.github/workflows/release.yml) for vcpkg flags and the release environment. Run `setup\create_setup.cmd` to package the application.

## License

Modified Windows distribution by Lycro0, 15 December 2026. Based on Stremio Native 1.0.6, copyright 2026 perpetus and contributors. See [GPL-3.0](LICENSE) and bundled third-party notices.
