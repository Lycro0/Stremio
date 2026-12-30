# Stremio 3.0.0 release procedure

The [first production run](https://github.com/Lycro0/Stremio/actions/runs/52632676384) targets `915028fdbf4ae82a5e7aea03416e14ba759e023e`. A workflow start is not publication. See the [release notes](NOTES.md) for installation, upgrade and signing details.

1. Verify ancestry from 2.0.3 and the Discover fix. Confirm that v3.0.0 is unused. Run the [local checks](TESTING.md).
2. Push a reviewed commit to `release/stremio-3.0.0`. The [production workflow](../../.github/workflows/release-300.yml) uses read access. It stages the Windows installer, updater ZIP and iPhone IPA, validates both archives, compares the updater member and generates SHA256SUMS.txt.
3. Review Windows test and smoke results, runtime files, crash pattern, upgrade and launch observations. Check the device build, framework checks and Simulator results. Inspect safe screenshots. Resolve confirmed release blockers and rebuild on a new commit. A validation-only branch cannot qualify for promotion.
4. Promote only the exact successful SHA by pushing it to `publish/stremio-3.0.0`. The [publication workflow](../../.github/workflows/publish-300.yml) requires all four successful jobs on the production branch, repeats artifact checks and rejects an existing v3.0.0 tag or release.
5. Verify the stable latest release, exact tag target, release notes and four uploaded assets. Download again and run `sha256sum --check SHA256SUMS.txt`. Compare the updater member `stremio-installer.exe` with the standalone installer. Inspect the packaged plist, arm64 binaries and icon files. SHA-256 provides an integrity check. Both builds are unsigned.
6. If publication is interrupted, inspect release and tag state before retrying. Preserve all prior releases and tags. Resolve a deployed defect in a new version. Keep private accounts, test data, logs and hosted screenshots out of public artifacts.

## Distribution identities

| Item | Required value |
| --- | --- |
| Windows installer | StremioSetup-v3.0.0-x64.exe |
| Windows updater | stremio-native-v3.0.0-x86_64-pc-windows-msvc.zip |
| iPhone | Stremio-3.0.0.ipa |
| iPhone identity | net.lycro.stremiooled, version 3.0.0, build 40 |
| Integrity | SHA256SUMS.txt |

## Publication record

[Version 3.0.0](https://github.com/Lycro0/Stremio/releases/tag/v3.0.0) was published as the latest stable release from `d869cf1f3d02163d21c3f06cc6f252c69eadd36f`. [Build](https://github.com/Lycro0/Stremio/actions/runs/52648656685) and [publication](https://github.com/Lycro0/Stremio/actions/runs/52653785745) passed. The tag resolved to the tested SHA. The 2.0.3 tag still resolved to its original commit.

All four public downloads returned HTTP 200. The published notes matched NOTES.md. GitHub asset digests matched the candidate manifest and its own SHA-256. Independent downloads passed all three checksum comparisons, the updater member matched the installer byte for byte, and the installer file and product versions both read 3.0.0.0. Inspected the public IPA again. See [verification](TESTING.md) and the [public checksums](https://github.com/Lycro0/Stremio/releases/download/v3.0.0/SHA256SUMS.txt).
