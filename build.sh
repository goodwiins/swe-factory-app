#!/bin/bash
# Build with Apple's Command Line Tools and the pinned Sparkle framework.
set -euo pipefail
cd "$(dirname "$0")"
app=".build/SWE Factory.app"
contents="$app/Contents"
./Tools/fetch-sparkle.sh
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks"
ditto .build/Sparkle/Sparkle.framework "$contents/Frameworks/Sparkle.framework"
cp .build/Sparkle/LICENSE "$contents/Resources/Sparkle-LICENSE.txt"
xcrun swiftc -swift-version 6 -O -target "$(uname -m)-apple-macos14.0" \
    -F .build/Sparkle -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    Sources/*.swift -o "$contents/MacOS/Factory"
cp Sources/probe.py "$contents/Resources/"
cp Info.plist "$contents/"
mkdir -p .build/Factory.iconset
xcrun swift Tools/Icon.swift .build/Factory.iconset
iconutil -c icns .build/Factory.iconset -o "$contents/Resources/Factory.icns"
/usr/bin/plutil -lint "$contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$PWD/$app"
