#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
/usr/bin/python3 -ISB Tests/test_probe.py
/usr/bin/python3 -ISB Tests/test_decisions.py
/usr/bin/python3 -ISB Tests/test_release.py
xcrun swiftc Tools/verify-release.swift -o .build/verify-release
xcrun swift Tests/UpdateSignatures.swift .build/verify-release
/usr/bin/python3 -ISB Tests/cli_check.py
./Tools/fetch-sparkle.sh
/bin/bash Tools/compile-app.sh
models=(Sources/Launch.swift Sources/Model.swift Sources/JobQueue.swift Sources/Monitoring.swift Sources/Triage.swift)
terminal_objects=(.build/release/SwiftTerm.o)
if [[ ! -f "${terminal_objects[0]}" ]]; then
    terminal_objects=(.build/release/SwiftTerm.build/*.swift.o)
fi
target="$(uname -m)-apple-macos14.0"

# No application entry point, real reader, or live agent in the workflow fixture.
workflow=()
for source in Sources/*.swift; do
    if [[ "$source" != Sources/Gallery.swift ]]; then workflow+=("$source"); fi
done

# Compile the four test programs at once. Run them one at a time: the terminal
# checks measure deadlines, and a shell's background jobs ignore SIGINT.
xcrun swiftc -swift-version 6 -target "$target" -I .build/release -I .build/release/Modules \
    "${terminal_objects[@]}" "${models[@]}" Sources/TerminalSession.swift Tests/TerminalTests.swift -o .build/terminal-tests &
compiles=($!)
xcrun swiftc -swift-version 6 -target "$target" "${models[@]}" Tests/ModelTests.swift -o .build/model-tests &
compiles+=($!)
xcrun swiftc -swift-version 6 -target "$target" "${models[@]}" Tests/MonitoringTests.swift -o .build/monitoring-tests &
compiles+=($!)
xcrun swiftc -swift-version 6 -target "$target" -I .build/release -I .build/release/Modules \
    "${terminal_objects[@]}" -F .build/Sparkle -framework Sparkle -Xlinker -rpath -Xlinker "$PWD/.build/Sparkle" \
    -D FACTORY_GALLERY -D WORKFLOW_TESTS "${workflow[@]}" Tests/LaunchWorkflowTests.swift -o .build/workflow-tests &
compiles+=($!)
# wait with several IDs reports only the last one.
failed=0
for compile in "${compiles[@]}"; do wait "$compile" || failed=1; done
if [[ "$failed" = 1 ]]; then exit 1; fi

/usr/bin/python3 -ISB Tests/pty_check.py --swift
.build/model-tests Tests/example.py
.build/monitoring-tests
.build/workflow-tests
