#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Tools/fetch-sparkle.sh
/bin/bash Tools/compile-app.sh -Xswiftc -DFACTORY_GALLERY
dir="$(mktemp -d .build/gallery.XXXXXX)"
app="$dir/SWE Factory Gallery.app/Contents"
pid=""
trap 'if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$dir"' EXIT
mkdir -p "$app/MacOS" "$app/Frameworks"
cp Info.plist "$app/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier app.swefactory.synthetic-gallery' "$app/Info.plist"
cp .build/release/Factory "$app/MacOS/Factory"
ditto .build/Sparkle/Sparkle.framework "$app/Frameworks/Sparkle.framework"
codesign --force --sign - "$dir/SWE Factory Gallery.app"
xcrun swiftc Tools/GalleryWindow.swift -o "$dir/window"
for shot in terminal new-agent; do
    if [[ "$shot" == new-agent ]]; then
        "$app/MacOS/Factory" --launch-sheet &
    else
        "$app/MacOS/Factory" &
    fi
    pid=$!
    window="$("$dir/window" "$pid")"
    sleep 2
    /usr/sbin/screencapture -x -o -l "$window" "$dir/$shot.png"
    kill "$pid"
    wait "$pid" 2>/dev/null || true
    pid=""
done
cp "$dir/terminal.png" "$dir/new-agent.png" docs/screenshots/
