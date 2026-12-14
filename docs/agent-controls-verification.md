# Agent controls handoff

Local work on `codex/agent-controls`, based on `bf3bf1a` (0.4.0 build 6). No version or release metadata changes.

- `./test.sh`: Python probe and release tests, Herdr 0.9.1 CLI against a temporary fake API socket, isolated PTY input/output and resize, plus Swift model and monitoring suites.
- `/usr/bin/python3 -ISB Tests/pty_check.py --ssh`: real OpenSSH client and a disposable loopback server with temporary keys. Checked strict host verification, interactive traffic, resize, and explicit detach with a fake Herdr. PTY hangup was exercised separately with the remote-style shell command.
- `./build.sh` and `./Tools/package.sh`: pinned SwiftTerm license, ad-hoc app signature, Sparkle framework and startup check, and local DMG verification. No update-feed signing, notarization, or release was performed.
- `bash Tools/capture-gallery.sh`: native terminal and launch-sheet captures from compiled-in sample data. The temporary gallery app uses a separate bundle ID and cannot call the live reader.

Still to verify with disposable real agents on two Macs: Herdr's viewer/input-owner contention, SwiftUI keyboard and paste through SSH, and server-side survival and input loss under a physical network interruption. The app never requests takeover. Herdr's agent commands do not make the snapshot check and mutation atomic; the app rechecks immediately before issuing the command, and Herdr independently rejects prompt submissions to blocked agents. Interactive terminal access is restricted to independent agents and is torn down when monitoring observes a lost connection or incompatible agent state.

No live agents or jobs were opened or modified. The installed app was not replaced.
