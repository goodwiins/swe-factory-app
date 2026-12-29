---
name: verify
description: Run this app's local verification steps from AGENTS.md (test suite, PTY and SSH checks, dashboard check against an engine checkout, build and package) and report both revisions with every failure, retry and skip.
disable-model-invocation: true
argument-hint: "[engine-checkout-path] [--quick]"
---

# Verify SWE Factory for Mac

Run local verification only. Never install the app, publish a release, attach
to a real Herdr session, or change live jobs. Use synthetic jobs, fake Herdr
sockets and disposable loopback SSH, which the checks below already do.

Arguments: `$ARGUMENTS`

- The first path argument is the engine checkout. Default:
  `../swe-factory` relative to this repository. It must contain
  `ui/factory_ui/server.py`.
- `--quick` runs steps 1 to 3 only and skips build and packaging.

## 1. Record the revisions

From this repository's root, record for this repo and the engine checkout:

```bash
git rev-parse HEAD && git branch --show-current && git status --short
git -C <engine> rev-parse HEAD && git -C <engine> branch --show-current && git -C <engine> status --short
```

Note uncommitted changes in either one: the results describe the working
tree, not the commit.

## 2. Pick the checks the change needs

Compare against the base branch (`git diff --name-only main...HEAD` plus
uncommitted files):

| Changed files | Extra check |
| --- | --- |
| `Sources/AgentTerminal.swift`, `Sources/TerminalSession.swift`, `Tests/pty_check.py` | PTY over loopback SSH (step 3b) |
| Job IDs, dashboard routes, `probe.py` dashboard code, `Tests/dashboard_check.py` | Dashboard check (step 3c), required |
| SwiftUI views (`Window.swift`, `JobBoard.swift`, `Inspector.swift`, `MonitoringViews.swift`, `Gallery.swift`) | Screenshot gallery (step 5) |

Run the dashboard check whenever the engine checkout exists, even when not
required. Say when it was optional.

## 3. Run the checks in order

Run each command from the repository root. Run long steps in the background
and wait for them; `./test.sh` compiles several Swift binaries.

a. App suite: `./test.sh`
b. Terminal changes only: `/usr/bin/python3 -ISB Tests/pty_check.py --swift --ssh`.
   It starts a disposable loopback `sshd`. If `sshd` cannot start, record a
   skip with the error. Do not count it as a pass.
c. Dashboard: `python3 -ISB Tests/dashboard_check.py <engine>`

If a step fails, read the output and decide whether the failure is real or
flaky. Retry a step at most once, and only for a failure that looks like
timing or the environment. Record the retry and both results. Never edit a
test to make it pass during verification.

## 4. Build and package (skip with `--quick`)

Run in this order. Packaging needs the bundle from the build:

```bash
./build.sh
./Tools/package.sh
```

These check the app bundle, the SwiftTerm license, Sparkle startup and the
local disk image. Leave the disk image in `.build/release/`. Do not open,
mount or install it.

## 5. UI changes only

Run `bash Tools/capture-gallery.sh` and check that `docs/screenshots/` shows
sample data only. List the changed screenshots.

## 6. Report

End with this table. Do not shorten it.

```
Revisions
  app:    <sha> <branch> <clean|dirty: files>
  engine: <sha> <branch> <clean|dirty: files>   (or: not found at <path>)

Step                         Result    Notes
./test.sh                    pass/fail
pty_check --swift --ssh      pass/fail/skip/not needed
dashboard_check              pass/fail/skip   required|optional
build.sh                     pass/fail/skipped (--quick)
package.sh                   pass/fail/skipped (--quick)
capture-gallery              pass/fail/not needed

Retries: <step: first result, then second result> or none
Failures: <step: shortest decisive error line> or none
```

Quote each failure's shortest decisive error line exactly. If anything
failed or was skipped, say plainly that verification is incomplete.
