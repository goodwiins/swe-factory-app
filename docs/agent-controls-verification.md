# Agent controls handoff

Local work on `codex/agent-controls`, based on `bf3bf1a` (0.4.0 build 6). No version or release metadata changes.

- `./test.sh` runs probe, release, Swift model, monitoring and SwiftTerm checks. The installed Herdr 0.9.1 CLI used a temporary fake API socket. The CLI test skips when this version is absent.
- Fifty synthetic changes between list and dispatch covered identity, state, sequence, launch and Factory ownership. All were rejected before an action or attach. These are deterministic changes in a test double, separate from real simultaneous-client trials.
- `/usr/bin/python3 -ISB Tests/pty_check.py --swift --ssh` runs the same SwiftTerm session class used by the app. A real OpenSSH client connects to a disposable loopback server with temporary keys and a synthetic Herdr. Each of twenty fresh sessions checks its own input identifier, 100 KiB via SwiftTerm's paste API and a 101 × 37 resize before the test cuts the connection. The test also rejects input before verification and attempts to reopen the closed session.
- Canary tests check captured stdout and stderr, test-directory files, displayed session status and the normal snapshot. The terminal delegate discards notification, title, link and clipboard requests. The tests do not inspect the system notification database, macOS unified logs, or the agent's own storage.
- The release verification tool accepts a synthetic Ed25519-signed feed and image and rejects same-length modifications to either. The test uses an ephemeral key. A live Sparkle installation and Apple notarization remain unverified.
- `./build.sh` and `./Tools/package.sh`: pinned SwiftTerm license, ad-hoc app signature, Sparkle framework and startup check, and local DMG verification. No update-feed signing, notarization, or release was performed.
- `bash Tools/capture-gallery.sh`: native terminal and launch-sheet captures from compiled-in sample data. The temporary gallery app uses a separate bundle ID and cannot call the live reader.

## Launch recovery and dashboard follow-up

On the post-PR #3 tree, `Tests/test_probe.py` covers a replaced session,
changed turn, readiness lost before dispatch, invalid retry targets and
overlapping workspace creation. A separate check with two Python processes
sharing a temporary home and fake Herdr observed one workspace creation
request and one deferred retry. The empty lock file contains no task text.
This coordinates probes using the same launch ID on the same Mac. Herdr
still has no atomic compare-and-send operation.

`Tests/cli_check.py` exercises first-task delivery and retry without replay for
Claude and Codex against the Herdr 0.9.1 CLI with a disposable socket. The
fixture omits the false pending flag as Herdr does.

`python3 -ISB Tests/dashboard_check.py /path/to/swe-factory` passed against
engine commit `d375fbb`. It checks six synthetic IDs, including uppercase,
dot, underscore and length boundaries, through the dashboard's actual HTTP
list, history and decision routes. It uses a temporary job tree, loopback
server and fake command runner. Older dashboards may still omit those jobs.

## Reader compatibility

Snapshot version 1 advertises `agentControls` and `terminalV1` when Herdr inventory and Factory ownership checks succeed. A missing Factory installation is supported. Unknown or absent versions leave the inventory readable and disable the new controls. These flags describe the bundled reader. They do not negotiate a private engine API or guarantee that a particular terminal will accept a client.

The target checks the host, workspace, pane, terminal, session, ownership and current state. A final `herdr agent get` and record read narrow the interval between inventory and action. Herdr 0.9.1 provides no atomic compare-and-send for these commands. The attachment uses the stable terminal ID without takeover. The view waits for a proof-bound reader marker and subsequent client output before enabling input. The marker confirms reader verification only. Herdr decides who owns input.

## Remaining release checks

Use disposable runtimes on both Macs.

Status: not run. Version 0.5.0 shipped before these checks had evidence. On 2026-12-16 the owner accepted that risk. The checks below have no recorded results. Run them before relying on these controls, and record the evidence here.

1. Run 50 simultaneous-client trials with a second Herdr viewer, including changing turns and replacing the selected agent. Require zero misdirected input or unintended takeover.
2. Exercise keyboard input and a 100 KiB paste through the macOS UI on each host. Verify the receiving bytes and that a blocked job never receives a management action.
3. Interrupt the actual network connection twenty times, including while input is pending. Confirm the process survives and that reconnect requires a fresh user action with no duplicate input.
4. Confirm sleep, window close and offline transitions detach. Verify canaries are absent from actual notifications, app logs and persisted app data.

No live agents or jobs were opened or modified. The installed app was not replaced.

## Launch workflow maintenance

Based on app `d8e3e73`. The review fixture in `Tests/LaunchWorkflowTests.swift`
uses the production submit handler with synthetic Macs and an intercepted
transport. It checks switching projects immediately before submission, an
explicit draft move, rejection before creation, an older reply arriving late,
and a blocked agent between lookup and opening. Model tests cover older
pending IDs, account changes, persistence and the UTF-8 limit.

The reader tests simulate lost replies after workspace creation, agent start
and prompt submission. The fake socket accepts prompts and renames without
putting text in the CLI arguments. No lookup created a workspace or resent
a task. A socket-path check initially disagreed with Herdr when using a custom
config file or XDG config directory. The corrected resolver matched the CLI
for both cases, the default socket and a named session.

The six-job dashboard fixture failed against the earlier engine `a29870b`,
which only accepts date-prefixed job IDs. It passed against engine main
`0618cfe` with history and decisions. After installing the missing Playwright
browsers, all 12 web checks passed. The macOS checks include the synthetic
gallery and 20 forced disconnects on disposable loopback SSH connections.

The first maintenance PR build hit a Swift 6.3.3 compiler crash generating
the project picker binding. An explicit setter closure fixed the build on the
same toolchain at app revision `c9a119d`. Both Mac and web CI passed.
The 0.6 tests exercise a cold alternate connection, a mismatched login,
an expired turn, reuse of a pane, an unsent draft and a lost follow-up reply.
Read-only lookup requires a unique matching blocked workspace and agent.
An inspection leaves the pending ID in place. The owner view also covers
offline and conflicting readings.

Real travel between connections, simultaneous physical clients, VoiceOver,
notification delivery and installed upgrades remain unverified.

## Factory-managed agents and owner answers

Based on app `dfb8b4b`. The reader tests cover each reserved loop name in the
agent name and the workspace label, a session that holds a job's lease without
a job-sessions record, handoffs, finished jobs and lapsed leases. They also
cover an agent without a session reference, a recent unreadable job record, an
unreadable jobs folder, and a lease taken between the list and the action. Each managed case locked the
agent, and no action reached the fake Herdr. The reader and the app both reject
task text that starts with `owner:` in any case or spacing.

The lease check reads only the job records on the selected Mac. Herdr still has
no atomic compare-and-send operation, so a lease taken after the final check is
not caught.
The session reference that Herdr reports for a live Codex agent was not observed.

`./test.sh` checks passed with no skips, run separately in parallel. The owner
then ran `Tests/pty_check.py --swift --ssh` twice. Both runs passed, each with 20
forced disconnects on a disposable loopback SSH server.
