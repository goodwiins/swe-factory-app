#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Tools/fetch-sparkle.sh
/bin/bash Tools/compile-app.sh -Xswiftc -DFACTORY_GALLERY
dir="$(mktemp -d .build/gallery.XXXXXX)"
app="$dir/SWE Factory Gallery.app/Contents"
pid=""
trap 'if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi; rm -rf "$dir"' EXIT
mkdir -p "$app/MacOS" "$app/Frameworks" "$app/Resources"
/usr/bin/python3 -ISB Web/tests/sample.py > "$app/Resources/jobs.json"
cp Info.plist "$app/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier app.swefactory.synthetic-gallery' "$app/Info.plist"
cp .build/release/Factory "$app/MacOS/Factory"
ditto .build/Sparkle/Sparkle.framework "$app/Frameworks/Sparkle.framework"
codesign --force --sign - "$dir/SWE Factory Gallery.app"
for shot in terminal new-agent empty-projects workspace-warning recovery routes agent-alerts follow-up blocked-inspector blocked-launch owner-hold decision answer-recorded needs-you board snoozed alerts; do
    if ! grep -Fq "]($shot.png)" docs/screenshots/README.md; then
        echo "Add $shot.png to the screenshot gallery index." >&2
        exit 1
    fi
    case "$shot" in
        terminal) args=(--terminal) ;;
        new-agent) args=(--launch-sheet) ;;
        empty-projects) args=(--launch-sheet --no-projects) ;;
        workspace-warning) args=(--launch-sheet --shared-project) ;;
        recovery) args=(--launch-sheet --recovery) ;;
        routes) args=(--routes) ;;
        agent-alerts) args=(--alerts) ;;
        alerts) args=(--job-alerts) ;;
        follow-up|blocked-inspector|blocked-launch|owner-hold|decision|answer-recorded|needs-you|board|snoozed) args=("--$shot") ;;
    esac
    GALLERY_OUTPUT="$PWD/$dir/$shot.png" "$app/MacOS/Factory" "${args[@]}" &
    pid=$!
    wait "$pid"
    pid=""
done
cp "$dir/"*.png docs/screenshots/
