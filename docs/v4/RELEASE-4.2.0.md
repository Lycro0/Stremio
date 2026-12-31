# Releasing 4.2.0

Run `python3 scripts/verify_versions.py` from the repository root. The Windows package and installer and the unsigned iPhone IPA use version 4.2.0. The iPhone bundle identifier stays net.lycro.stremiooled and the build number is 47.

1. The [native workflow](../../.github/workflows/release-420.yml) builds from `release/stremio-4.2.0`. Check the Windows tests, desktop launch, upgrade from the pinned 4.1.0 installer, iPhone suites, simulator and candidate job. Verify the iPhone package contains the rating assets. Run `scripts/test_cinematic_navigation.py` and `scripts/test_billboard_timing.py` with Python Slint 1.17.1b2 and a display.
2. Follow the [TV build instructions](../../tv/README.md). The signed package goes only on the TV candidate branch. The [TV workflow](../../.github/workflows/tv-420.yml) checks the certificate and alignment, compares each payload with the clean build, installs the package on an emulator and tests remote navigation.
3. Pin both tested commits in the [publication workflow](../../.github/workflows/publish-420.yml). Review the [release notes](NOTES-4.2.0.md). Only push to `publish/stremio-4.2.0` after the two builds pass. The workflow compares the published source tree with each build, verifies hashes and the Windows archive contents, checks for an existing tag or release, then publishes all five assets together.
4. Check the public tag, latest-release status and all four downloads against SHA256SUMS.txt.
