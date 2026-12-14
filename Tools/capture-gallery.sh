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
for shot in terminal new-agent empty-projects workspace-warning; do
    case "$shot" in
        terminal) args=(--terminal) ;;
        new-agent) args=(--launch-sheet) ;;
        empty-projects) args=(--launch-sheet --no-projects) ;;
        workspace-warning) args=(--launch-sheet --shared-project) ;;
    esac
    "$app/MacOS/Factory" "${args[@]}" &
    pid=$!
    window="$("$dir/window" "$pid")"
    sleep 2
    /usr/sbin/screencapture -x -o -l "$window" "$dir/$shot.png"
    kill "$pid"
    wait "$pid" 2>/dev/null || true
    pid=""
done
cp "$dir/"*.png docs/screenshots/
