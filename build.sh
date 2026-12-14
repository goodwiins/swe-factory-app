#!/bin/bash
# Build with Apple's Command Line Tools and the pinned dependencies.
set -euo pipefail
cd "$(dirname "$0")"
app=".build/SWE Factory.app"
contents="$app/Contents"
./Tools/fetch-sparkle.sh
mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks"
ditto .build/Sparkle/Sparkle.framework "$contents/Frameworks/Sparkle.framework"
cp .build/Sparkle/LICENSE "$contents/Resources/Sparkle-LICENSE.txt"
/bin/bash Tools/compile-app.sh
cp .build/release/Factory "$contents/MacOS/Factory"
install -m 0644 .build/checkouts/SwiftTerm/LICENSE "$contents/Resources/SwiftTerm-LICENSE.txt"
cp Sources/probe.py "$contents/Resources/"
cp Info.plist "$contents/"
mkdir -p .build/Factory.iconset
xcrun swift Tools/Icon.swift .build/Factory.iconset
iconutil -c icns .build/Factory.iconset -o "$contents/Resources/Factory.icns"
/usr/bin/plutil -lint "$contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$PWD/$app"
