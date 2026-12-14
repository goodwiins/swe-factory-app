#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=".build/SWE Factory.app"
image="SWE-Factory.dmg"
out=".build/release"
mkdir -p "$out"
stage="$(mktemp -d .build/installer.XXXXXX)"
trap '/usr/bin/python3 -ISB -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$stage"' EXIT
codesign --verify --deep --strict "$app"
cmp Info.plist "$app/Contents/Info.plist"
cmp Sources/probe.py "$app/Contents/Resources/probe.py"
cmp .build/checkouts/SwiftTerm/LICENSE "$app/Contents/Resources/SwiftTerm-LICENSE.txt"
frameworks="$PWD/$app/Contents/Frameworks"
xcrun swiftc -swift-version 6 -F "$frameworks" -framework Sparkle -Xlinker -rpath -Xlinker "$frameworks" \
    Tests/UpdaterTests.swift -o .build/updater-tests
.build/updater-tests "$PWD/$app"
ditto "$app" "$stage/SWE Factory.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -fs HFS+ -format UDZO -volname "SWE Factory" -srcfolder "$stage" "$out/$image"
hdiutil verify -quiet "$out/$image"
(cd "$out" && shasum -a 256 "$image" > "$image.sha256")
