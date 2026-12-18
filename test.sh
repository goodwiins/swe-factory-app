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
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" -I .build/release -I .build/release/Modules \
    "${terminal_objects[@]}" "${models[@]}" Sources/TerminalSession.swift Tests/TerminalTests.swift -o .build/terminal-tests
/usr/bin/python3 -ISB Tests/pty_check.py --swift
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" "${models[@]}" Tests/ModelTests.swift -o .build/model-tests
.build/model-tests Tests/example.py
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" "${models[@]}" Tests/MonitoringTests.swift -o .build/monitoring-tests
.build/monitoring-tests

# No application entry point, real reader, or live agent in the workflow fixture.
workflow=()
for source in Sources/*.swift; do
    if [[ "$source" != Sources/Gallery.swift ]]; then workflow+=("$source"); fi
done
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" -I .build/release -I .build/release/Modules \
    "${terminal_objects[@]}" -F .build/Sparkle -framework Sparkle -Xlinker -rpath -Xlinker "$PWD/.build/Sparkle" \
    -D FACTORY_GALLERY -D WORKFLOW_TESTS "${workflow[@]}" Tests/LaunchWorkflowTests.swift -o .build/workflow-tests
.build/workflow-tests
