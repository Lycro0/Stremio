#!/bin/bash
# Keep local development on the installed tool. Hosted builds use the same
# upstream release and presets on both architectures, without building Homebrew.
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true ]]; then
  command -v xcodegen >/dev/null || brew install xcodegen
  exec xcodegen "$@"
fi
dir=$(mktemp -d "$RUNNER_TEMP/generator.XXXXXX")
trap 'rm -rf "$dir"' EXIT
curl -fsSL --retry 4 --max-time 120 \
  https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip -o "$dir/xcodegen.zip"
echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  $dir/xcodegen.zip" | shasum -a 256 -c -
unzip -q "$dir/xcodegen.zip" -d "$dir"
"$dir/xcodegen/bin/xcodegen" "$@"
