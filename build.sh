#!/bin/bash
# Build with just Apple's Command Line Tools, including the system Python.
set -euo pipefail
cd "$(dirname "$0")"
app=".build/SWE Factory.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
xcrun swiftc -swift-version 6 -O -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$contents/MacOS/Factory"
cp Sources/probe.py "$contents/Resources/"
cp Info.plist "$contents/"
mkdir -p .build/Factory.iconset
xcrun swift Tools/Icon.swift .build/Factory.iconset
iconutil -c icns .build/Factory.iconset -o "$contents/Resources/Factory.icns"
/usr/bin/plutil -lint "$contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$PWD/$app"
