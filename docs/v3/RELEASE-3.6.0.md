# Releasing 3.6.0

Windows x64 and iPhone share one stable tag, v3.6.0. The unsigned IPA uses build 44 and the existing net.lycro.stremiooled identifier. Keep the prior release, tag and branch history intact.

1. Run `python3 scripts/verify_versions.py` from the repository root. Check the desktop crate, Cargo.lock, installer, iOS Info.plist and packaging script together. Review [the release notes](NOTES-3.6.0.md) and run the [browsing checks](KAI-REVIEW.md#reproducing-checks).
2. Push the reviewed commit to `release/stremio-3.6.0`. The [build workflow](../../.github/workflows/release-360.yml) compiles Windows, tests a clean launch and upgrades a disposable installation from the pinned 3.3.0 installer. Separate macOS jobs build the device IPA and launch the app in Simulator.
3. Inspect the native test results, screenshots and candidate checks. The candidate job verifies the iPhone identifier, version, build and arm64 executable, compares the updater payload byte for byte with the Windows installer and writes the SHA-256 manifest.
4. After all four jobs pass, push the same commit to `publish/stremio-3.6.0`. The [publication workflow](../../.github/workflows/publish-360.yml) requires a successful build at that commit, checks the downloaded artifacts again and publishes the installer, updater ZIP, IPA and SHA256SUMS.txt together. It rejects an existing tag or release.
5. Confirm the tag resolves to the tested commit, the release is public and marked latest, the notes match and all three public packages pass `sha256sum --check SHA256SUMS.txt`. Do not reuse a published version for fixes.
