#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcrun swift build --disable-automatic-resolution --configuration release --product Factory \
    -Xswiftc -F -Xswiftc "$PWD/.build/Sparkle" \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks "$@"
