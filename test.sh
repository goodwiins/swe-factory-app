#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
/usr/bin/python3 -ISB Tests/test_probe.py
/usr/bin/python3 -ISB Tests/test_release.py
/usr/bin/python3 -ISB Tests/cli_check.py
./Tools/fetch-sparkle.sh
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" -F .build/Sparkle -typecheck Sources/*.swift
models=(Sources/Model.swift Sources/JobQueue.swift Sources/Monitoring.swift Sources/Triage.swift)
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" "${models[@]}" Tests/ModelTests.swift -o .build/model-tests
.build/model-tests Tests/example.py
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" "${models[@]}" Tests/MonitoringTests.swift -o .build/monitoring-tests
.build/monitoring-tests
