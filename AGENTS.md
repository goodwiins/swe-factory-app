# Developing SWE Factory for Mac

Work directly in `swe-factory-app`. Keep the SWE Factory plugin disabled and
do not invoke its installed skills. The separate `swe-factory` repository owns
the engine, job records, leases, and dashboard. Check both branches before
changing a shared interface. Keep each repository's changes in its own commit.

## Agent controls

- `Sources/Fleet.swift` owns per-Mac polling and actions. Preserve each Mac's
  agent list, memory, and last known state on disconnect. Mark stale data,
  disable actions, and discard polls that started before an action completed.
- `Sources/Model.swift` runs the standalone `Sources/probe.py` locally or via
  trusted SSH. Keep the probe compatible with system Python. Send task text
  and names through standard input. Keep them out of SSH command strings.
- Before input or attachment, recheck the selected Mac, pane, stable terminal,
  session, turn, readiness, and Factory ownership on the destination. Allow
  controls only for independent agents. Never submit approvals for blocked
  jobs. Prompt idle or done agents. Confirm before sending Escape to a working
  turn. Do not kill the process.
- Keep `PendingLaunch` scoped to the Mac, runtime, and project. Preserve the
  launch ID on an ambiguous result. Hold the destination lock for that ID
  while checking existing workspaces and creating an agent. Confirm a retry
  only for one matching workspace and agent with a valid pane and terminal.
  Accept working agents or idle/done agents with `interactive_ready`.
- Compare the first task's destination with the original Herdr start response
  immediately before dispatch. If the session or turn changes, report the
  uncertainty. Never resend the task when recovering an existing launch.
- `Sources/AgentTerminal.swift` and `Sources/TerminalSession.swift` handle
  SwiftTerm and the PTY. Require explicit attachment, propagate resize, and
  detach on close or disconnect. Never reconnect or replay input automatically.
  Keep terminal content out of polling, logs, notifications, and disk storage.

## Verification

Use synthetic jobs, fake Herdr sockets, and disposable loopback SSH. Never
attach to a real session or change live jobs during tests.

Run `./test.sh` for the app suite. For terminal changes, follow it with
`/usr/bin/python3 -ISB Tests/pty_check.py --swift --ssh`. Run `./build.sh`
before `./Tools/package.sh` to verify the app bundle, SwiftTerm license,
Sparkle startup, and local disk image. Keep installs and releases separate
from local verification.

For dashboard changes, keep job IDs consistent in Swift, Python, and the
engine's browser routes. Match the whole ID against
`[A-Za-z0-9][A-Za-z0-9._-]{0,120}`. Run
`python3 -ISB Tests/dashboard_check.py /path/to/swe-factory` with the engine
checkout under review. This exercises job lists, review history, and decisions
over loopback. Record both revisions, failures, retries, and skips.

For UI changes, maintain [the screenshot gallery](docs/screenshots/README.md)
using sample data only. Run `bash Tools/capture-gallery.sh` for the terminal
and launch views. See [verification coverage](docs/agent-controls-verification.md)
for the limits of the isolated tests.
