# SWE Factory for Mac

Use one native window to see which jobs need attention, find their Herdr agents
and launch independent Codex or Claude Code sessions on a Mac you choose.
Each Mac runs its own processes and uses its own RAM. The connection can use
Thunderbolt networking, Ethernet or Wi-Fi.

**[Download SWE Factory for Apple silicon](https://github.com/goodwiins/swe-factory-app/releases/latest/download/SWE-Factory.dmg)** · [Release notes](https://github.com/goodwiins/swe-factory-app/releases/latest) · [Build status](https://github.com/goodwiins/swe-factory-app/actions/workflows/macos.yml)

**[Open the web monitor guide](Web/README.md)** to follow jobs, agents and memory from a phone or tablet. This optional read-only companion runs on a host Mac and includes a local sample mode.

## Install and update

1. Open the downloaded disk image on a Mac with macOS 14 or later. Drag **SWE Factory** to **Applications**, then eject the disk image.
2. Press **⌘ Space**, type **SWE Factory**, and press **Return**. The reader uses Apple's system Python. If Command Line Tools are missing, run `xcode-select --install` once.
3. Automatic updates are on by default. While the app is open, Sparkle checks daily and downloads verified releases in the background. Quit SWE Factory normally to finish installing a ready update. macOS may ask for permission.

Use **SWE Factory → Check for Updates…** to update sooner. Turn off **SWE Factory → Install Updates Automatically** on either Mac to review updates before installing. Each Mac remembers its own choice.

The first download is ad hoc signed and has no Apple notarization. Review [Apple's first-open guidance](https://support.apple.com/en-us/102445) if macOS asks for confirmation.

**On 0.2.0 or an older build?** Quit SWE Factory and replace it in its original folder once using the download above. Version 0.2.0 had an updater startup error. In-app checks work starting with 0.2.1.

You can install and update from GitHub away from your desk. Monitoring another Mac still requires a trusted SSH route to it, such as a private network connection when the cable is disconnected.

[![Six sample jobs across a Mac mini and MacBook Pro with a Claude Code review selected](docs/jobs.png)](docs/screenshots/README.md#active-jobs)

You can use the agent and Mac views with Herdr alone. Connecting a SWE
Factory installation adds jobs and job-to-agent matching.

## Screenshots

[Explore the screenshot gallery](docs/screenshots/README.md) of the native app with sample data.

[![Active Jobs board with working, attention, waiting and unconfirmed lanes](docs/screenshots/board.png)](docs/screenshots/README.md#kanban-board)

| [Track jobs and decisions](docs/screenshots/README.md#jobs) | [Find and focus Herdr agents](docs/screenshots/README.md#herdr-agents) |
| --- | --- |
| [![A job waiting for input](docs/screenshots/needs-you.png)](docs/screenshots/README.md#needs-you) | [![Agents running on both Macs](docs/screenshots/agents.png)](docs/screenshots/README.md#all-agents) |
| **[Connect a second Mac](docs/screenshots/README.md#macs)** | **[Compare shared jobs](docs/screenshots/README.md#shared-jobs)** |
| [![Remote memory, Thunderbolt connection and agents](docs/screenshots/macs.png)](docs/screenshots/README.md#remote-mac) | [![A merged job with a cached copy on another Mac](docs/screenshots/reconciled.png)](docs/screenshots/README.md#see-the-same-job-in-all-macs) |

[Start an agent](docs/screenshots/README.md#new-agent) · [Open an embedded terminal](docs/screenshots/README.md#embedded-terminal) · [Check a connection](docs/screenshots/README.md#connection-problems)

### Manage independent agents

- **[New Agent](docs/screenshots/README.md#new-agent)** opens a separate Herdr workspace in a Factory project on the selected Mac. An optional initial task is sent only after Herdr confirms the new agent and the reader verifies its identity and state.
- Select an independent agent in **All agents** or its Mac's agent list. **Send Task** requires an idle or finished agent ready for input. **Interrupt…** asks before sending Escape to a running turn. **Rename…** changes only the Herdr name.
- Unsent follow-ups stay in memory for the same verified Mac, login and agent session. Reopen **Send Task** and choose **Review Draft** or **Discard**. A changed turn requires a fresh review. If Herdr cannot identify the session, follow-ups stay disabled. A lost reply keeps a separate, read-only copy under **Delivery unknown**. Check Herdr before sending again.
- **Inspect Blocked Agent** opens the details of one matching blocked launch without clearing its ID. **Focus in Herdr** selects the pane on the destination Mac. Factory holds stay visible in **Active jobs**.
- **Open Terminal** explicitly attaches to the selected Herdr terminal over a live PTY, locally or through a saved SSH connection. **Detach and Close** leaves the agent running. A disconnected terminal never reconnects automatically. The app doesn't record the stream or send it to notifications; the agent and Herdr retain their own normal history.
- Factory-managed, blocked, offline, and unverified agents cannot use these controls. Factory-managed includes its dispatch, merge and review loops and any session that holds a job’s lease. A task cannot start with `owner:`, because Factory reads that form as your answer to a question. If a turn changes or the Mac disconnects while a task or confirmation sheet is open, close the sheet and select the agent again. Sleep detaches the terminal. After an unconfirmed action, check Herdr before trying again. The app does not resend actions or approve jobs.

## Build from source

On a Mac with macOS 14 or later and Swift 6 Command Line Tools, run the
following from the repository root.

```sh
./build.sh
open ".build/SWE Factory.app"
```

The first build downloads [Sparkle](https://sparkle-project.org/) and checks its pinned SHA-256 digest. The resulting bundle is ad hoc signed and can be copied to
`~/Applications`. It runs the included Python reader with the system
`/usr/bin/python3`. A full Xcode installation is unnecessary.

Use `./test.sh` for the app suite. To check the one-reply contract against
a trusted engine checkout that supports it, run the following with the
repositories side by side. The checks use synthetic jobs, a local dashboard
and a fake Linear store.

```sh
/usr/bin/python3 -ISB Tests/dashboard_check.py ../swe-factory
/usr/bin/python3 -ISB Tests/one_reply_check.py ../swe-factory
```

## Connect a Mac

1. Connect the two Macs and verify the desired IP route. For Thunderbolt,
   use the IP of the destination Mac's Thunderbolt interface or an SSH alias
   for that address. Keep existing network services in place.
2. Use a trusted, noninteractive SSH login to the destination. Apple's
   [Remote Login guide](https://support.apple.com/guide/mac-help/allow-a-remote-computer-to-access-your-mac-mchlp1066/mac)
   explains how to give a specific account access. The app cannot accept
   a new host key, enroll an account or prompt for a password.
3. Choose **Add Mac** and enter the SSH alias or `user@address`. The Macs
   view shows the destination's return route, chip, physical memory, and
   system-wide free percentage from `memory_pressure -Q`. The percentage is
   the system's estimate, not a guarantee of available capacity. The
   interface name alone does not indicate the negotiated cable speed.
4. For a second route, open that Mac’s **SSH connections**, enter the
   alternate destination and choose **Verify & Add**. Use the cable as the
   preferred connection and a private network alias as the alternate. Both
   must reach the same Mac and login. The app checks a digest of the platform
   UUID and user ID. It keeps one row, one set of agents and one launch
   history for the pair. A failed primary poll tries the alternate. The next
   poll starts with the preferred connection again. A route change detaches
   an open terminal. Reopen it yourself after checking the destination.

The app sends its reader over SSH stdin on each poll. It installs no service
on the other Mac. Each destination needs `/usr/bin/python3` and the tools
for the features you use. Each healthy Mac refreshes independently every
15 seconds while the window is open. After a failed poll the app keeps the
previous reading, disables actions on that Mac and backs off remote retries
up to two minutes. Wake, network recovery and manual refresh bypass the wait.
**Disconnect Mac** removes the destination without stopping work on it.

## Monitoring and triage

- Each Mac in the sidebar shows its own RAM, free memory estimate and live
  working and blocked counts. Select it for the connection, dashboard source,
  Herdr availability and last reading. Offline agents remain inspectable
  under **Last seen**. The agent and **Needs you** badges exclude offline readings.
- Use the clock arrow in the toolbar for the last 48 changes across Macs.
  Select an entry to inspect the original job, agent or Mac. The app checks
  the current identity first and leaves Herdr focus alone. Only changes seen
  between consecutive readings are available. Brief transitions can be missed.
- In **Active jobs**, use the sort menu to group the list by priority, Mac or
  repository. Choose **Pin** in the inspector or the row menu to keep a job
  at the top. A shared job can keep its selection across Macs when exactly
  one copy matches its full identity and repository.
- **Snooze** moves a current decision to **Snoozed** for 15 minutes, one hour
  or four hours. A new question or a break in polling ends the snooze. Ordinary
  agent and CI updates leave it in place. Choose **Unsnooze** to bring it back
  earlier. Pins, snoozes and recent activity stay in memory and disappear on
  quit. They leave Factory
  decisions, leases and Herdr state unchanged.
- Use **⌥⌘]** and **⌥⌘[** to step through current unsnoozed items in
  **Needs you**. Search accepts words in any order, such as `mini claude #87`.
  The agent sort menu offers priority, recent activity and name. **Seen for**
  measures how long the app has observed the current status. An optional
  activity label comes from Herdr metadata. The reader does not request
  terminal contents.

## Answer a decision once

**Needs you** lists live decisions that require you. With a one-reply Factory
runtime, a policy or defect decision can appear on an escalated job or an open
draft PR. Choose **Open Factory question in Linear**, then **Reply** directly
under that question. Write your answer in plain language. A separate comment
on the issue stays part of the discussion.

You can also run `/swe-factory answers` on the job’s Mac in Claude Desktop’s
**Code** tab or the interactive Claude Code CLI. Answer the verified question
in one place. Factory confirms the decision in the thread and clears the label
after the job moves. A captured or recorded answer leaves **Needs you** while
Factory verifies and processes it. An explicit follow-up can bring it back.

Sensitive or unclassified decisions, extra grants, waivers and an interrupted
owner resolution require the owner’s terminal on the job’s Mac. The app never
posts answers, changes labels or grants permissions.

The app checks for the runtime’s confirmation of the exact question before
offering a Linear link. A missing receipt, a stale reading or conflicting
Macs can leave the job in **Active jobs** without a reply button. On an
older runtime, use the job’s existing Factory instructions until it supports
one-reply questions. [See the decision screens](docs/screenshots/README.md#answer-a-decision-once).

## Active jobs

**Open** counts unfinished Factory jobs on the selected Macs. **Working** counts
open jobs with a linked Herdr agent reporting work on a reachable Mac. Select
the working count to narrow the list. Idle, done and blocked agents are waiting.
A missing link leaves activity unknown. The board groups each job once. An
unsnoozed decision takes priority over agent activity. Select a card to return
to its inspector.

- Filter by agent activity, repository, phase and PR checks. Sort by attention,
  job age or the last recorded update. Counts above the filters cover the selected
  Macs. The result count reflects filters and search.
- Follow a dependency to its job on the same Mac. Failed checks are visible
  immediately. Expand **PR checks** for the remaining checks. Expand **Review
  history** to fetch verdicts and verification from that Mac over the existing
  connection. Refresh reviews separately when needed.
- For a confirmed defect or policy decision, expand **View question** to read
  the section addressed to you. The app checks that the job, revision, round
  and question still match. The board cannot approve, retry or move a job.
- A failed refresh or a reading at least 45 seconds old marks the Mac offline.
  Its last snapshot remains visible, agent actions turn off and its workers stop
  contributing to live counts. Herdr status duration starts when the app observes
  that state and resets after a gap. Job change times come from the local record.
- Select the **bell** in **Active jobs** or **Needs you** to opt in to new
  decision notifications. Leave the window open. The app compares consecutive
  live readings and skips old alerts on startup or reconnect. Two Macs
  reporting the same question for a verified shared job produce one alert.
  Selecting it checks that the same decision is still pending.
- The **bell** in **All agents** independently enables alerts when an
  independent agent needs input or finishes. Alerts start off. Opening an
  alert refreshes the Mac and checks the original agent before showing its
  inspector. The notification never focuses Herdr or attaches a terminal.

## Jobs and agents

- **Jobs** reads the optional SWE Factory web dashboard on each Mac
  at `http://127.0.0.1:9417/api/jobs`. The server stays bound to loopback.
  Start your existing dashboard on each Mac where you want live job state
  and PR checks. If it is unavailable, the reader falls back to local
  job caches and session records. The app labels the source.
- **All Macs** counts a shared job once when its ID, Linear issue, branch
  and creation time match. A live reading takes precedence. With only cached
  data, the app uses the newest known update. Conflicting live states,
  missing identity fields and ambiguous matches stay separate. **Other copies**
  lists Macs with another copy. Select a Mac to inspect its original reading.
  A free lease at home and a remote reading elsewhere can describe the
  same job. The inspector shows both readings. **Owner differs between Macs**
  means the reported owner names disagree. Check Factory before acting.
- **Active jobs** shows holds, blocked jobs, failing checks, stale leases
  and unmatched session records. **Blocked** lists blocked agents. A blocked
  agent stays visible even when its job has finished on another Mac. An offline
  Herdr daemon does not establish that a workspace has gone away.
- **All agents** includes unnamed Herdr panes. The app looks for the Herdr
  CLI at `~/.local/bin/herdr`, `/opt/homebrew/bin/herdr` or
  `/usr/local/bin/herdr`. Have a Herdr session running on each target.
  The integration targets the Herdr 0.9.1 CLI. It matches a Factory record
  only when the workspace ID, label and unique agent name agree. Factory job
  IDs can contain up to 121 ASCII letters, digits, dots, underscores and
  hyphens, starting with a letter or digit.
- **Focus in Herdr** rechecks the Mac, pane, terminal and agent session before
  switching focus. Herdr may mark a completed agent as seen. Herdr 0.9.1
  handles verification and focus separately. If the returned identity differs,
  the app reports unconfirmed focus. Check Herdr before trying again.
- After an agent action, the app requests a fresh reading from that Mac and
  discards any earlier poll still in flight.
- **New Agent** (⌘N) lists Factory projects that have a folder on the selected
  Mac. When browsing all Macs, the selected agent supplies the destination.
  If the Mac is offline, choose a destination explicitly.
  Switching Macs clears the project choice. Drafts stay with the original
  Mac, login, project, checkout and runtime until you quit. To transfer one,
  choose a project with an empty task field and use **Saved drafts → Move Draft Here**.
  Review both destinations before confirming.
  If the list is empty, check the project's registration and folder on that
  Mac, then click **Refresh**. Older installations without a profiles directory
  can use their built-in project when its checkout is present.
- Launch requires a signed-in runtime and a project that still exists on
  the destination Mac. The agent shares the checkout with other work there.
  It gets a separate, unfocused workspace without claiming a Factory lease or
  creating a worktree. A verified refusal before creation leaves the draft
  editable. If a reply is lost, reopen **New Agent** on the same Mac and use
  **Check Previous Launch**. It looks for the original agent without creating
  a workspace or resending text. Both runtimes remain visible, even if the
  project is removed. **Open Existing Agent** rechecks the agent. Finding an
  agent cannot establish whether it received the first task. Check Herdr.
  **Set Aside** lets you start separately while retaining the unresolved ID.
  The old workspace may still be running. Only the ID and destination metadata
  survive quitting the app.
  The destination Mac serializes attempts with the same launch ID using an
  empty lock file in `~/Library/Caches/SWE Factory/launches`. A retry can
  confirm one matching agent that is working or ready for input. If the
  session, terminal or turn changes before the first task, check Herdr
  before sending anything manually.

Task text reaches the reader on standard input. Prompts and renames use the
[Herdr socket API](https://herdr.dev/tui/docs/socket-api/) on the selected Mac.
The app stores SSH destinations, account fingerprints, alert preferences and
identifiers for unconfirmed launches in its preferences. If enabled, macOS notifications can show Mac names
and issue IDs. The app does not save job snapshots or terminal contents to disk.
Its use of SSH honors the local user's SSH configuration and disables agent
forwarding. Only add Macs you trust.

## Verification

```sh
./test.sh
# Optional cross-repository check with a local engine checkout and synthetic jobs.
python3 -ISB Tests/dashboard_check.py ../swe-factory
# Optional: test a real SSH PTY with a disposable loopback sshd and fake agent.
/usr/bin/python3 -ISB Tests/pty_check.py --swift --ssh
# Optional read-only connection check after the tests build the Swift client.
.build/model-tests Sources/probe.py work-laptop
```

Build with Swift 6.2 or later. SwiftPM locks SwiftTerm; Sparkle remains a pinned framework.
The default tests use a temporary Factory tree, a loopback HTTP fixture,
a disposable Herdr API socket when Herdr 0.9.1 is present, isolated SwiftTerm PTYs, and signed update fixtures.
The optional SSH test uses a loopback server and twenty forced disconnects. The separate hardware check reads hardware only.
See [verification coverage](docs/agent-controls-verification.md) for the remaining hardware tests. The [app plan](PLAN.md)
describes the architecture and follow-up work.

With Herdr 0.9.1 installed, the suite also exercises its CLI against a
temporary Unix socket and synthetic responses, including the Claude Code
and Codex launch sequences. Other CLI versions skip this protocol check.

## Publish a release

GitHub Actions tests and packages pull requests and pushes to `main` on a hosted Apple silicon runner. To publish, increase both `CFBundleShortVersionString` (major.minor.patch) and `CFBundleVersion` (integer build number) in `Info.plist`, update [release notes](docs/release-notes.md), and land the change on `main`. An unchanged version runs CI only. You can retry from [Actions](https://github.com/goodwiins/swe-factory-app/actions/workflows/macos.yml) using **Run workflow** on `main`.

The release job uses the tested artifact and the `mac-release` environment, restricted to `main`. The environment's `SPARKLE_PRIVATE_KEY` must match `SUPublicEDKey` in the app. Keep that key stable across versions. The job checks both signatures, then publishes a version tag, disk image, SHA-256 file and signed Sparkle feed together. The feed uses a stable latest-release URL and points to the specific version's disk image.
