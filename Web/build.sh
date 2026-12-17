#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/web-icons Web/public
/usr/bin/python3 -ISB Web/tests/sample.py > .build/web-example.json
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" \
    Sources/{Model,JobQueue,Monitoring,Triage}.swift Web/Monitor.swift -o .build/web-monitor
xcrun swift Tools/Icon.swift .build/web-icons
for size in 180 192 512; do
    sips -z "$size" "$size" .build/web-icons/icon_512x512.png --out "Web/public/$size.png" >/dev/null
done
cd Web
npm run build
