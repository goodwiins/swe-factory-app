#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
/usr/bin/python3 -ISB Tests/test_probe.py
/usr/bin/python3 -ISB Tests/test_release.py
/usr/bin/python3 -ISB Tests/cli_check.py
./Tools/fetch-sparkle.sh
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" -F .build/Sparkle -typecheck Sources/*.swift
xcrun swiftc -swift-version 6 -target "$(uname -m)-apple-macos14.0" Sources/Model.swift Sources/JobQueue.swift Tests/ModelTests.swift -o .build/model-tests
.build/model-tests Tests/example.py
