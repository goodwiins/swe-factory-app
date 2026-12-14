#!/bin/bash
# Verify the pinned binary distribution before using either its framework or tools.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.11.0
digest=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
mkdir -p .build
archive=".build/Sparkle-$version.tar.xz"
if [[ ! -f "$archive" ]]; then
    temp="$(mktemp .build/sparkle.XXXXXX)"
    trap 'rm "$temp"' EXIT
    curl --fail --silent --show-error --location --retry 3 --proto '=https' --proto-redir '=https' \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$temp"
    echo "$digest  $temp" | shasum -a 256 -c -
    mv "$temp" "$archive"
    trap - EXIT
fi
echo "$digest  $archive" | shasum -a 256 -c -
mkdir -p .build/Sparkle
tar -xJf "$archive" -C .build/Sparkle Sparkle.framework bin LICENSE
