# SWE Factory for Mac in screenshots

Follow a job from the queue to its Herdr pane, then compare the readings from two Macs.
The native app and web monitor screenshots use sample jobs, agents and connections.
The examples use simulated actions. Select any image to see it at full resolution.

[Jobs](#jobs) · [Herdr agents](#herdr-agents) · [Macs](#macs) · [Shared jobs](#shared-jobs) · [Connection problems](#connection-problems) · [Web monitor](#web-monitor)

## Jobs

### Active jobs

Choose **All Macs** to see work across machines. Each row names its Mac. Select a job to see its phase, round, lease and linked agent. **Open web dashboard** opens the local job in your browser when available.

[![Six active jobs across two Macs with a Claude Code review selected](../jobs.png)](../jobs.png)

### Kanban board

Choose the board icon to group work across Macs. A decision appears in **Needs you**. A failed check stays with its job in **Waiting**. Select a card to see the job details.

[![Working agents, attention reasons, waiting and unconfirmed jobs](board.png)](board.png)

### Filters and sorting

Filter by repository, phase, checks or activity. The selected repository has three jobs, sorted oldest first.

[![Filtered jobs with a failed export check](filters.png)](filters.png)

### Pin and group jobs

Group the list by Mac, repository or priority. A pinned job stays above the groups. Here the Mac mini is running checks on DEV-215.

[![A pinned review followed by jobs grouped by Mac](triage.png)](triage.png)

### Snooze an alert

Snoozing the decision on DEV-425 clears its badge while keeping the question in **Snoozed**. Choose **Unsnooze** to bring it back. Use **⌥⌘]** and **⌥⌘[** to step through current decisions. Pins and snoozes clear when you quit.

[![A snoozed policy decision with an Unsnooze button](snoozed.png)](snoozed.png)

### Review history

Expand review history to fetch the selected job's review rounds from its Mac. The dashboard reports the recorded verdict and flags file disagreements.

[![Expanded review round with verification and correctness verdicts](history.png)](history.png)

### Answer a decision once

Choose **Open Factory question in Linear** and use **Reply** beneath that question.
A single answer in the verified Claude Code dialog also works. Factory handles
the confirmation and label after the job moves.

[![A verified policy question with a direct link to Linear](decision.png)](decision.png)

An answer waiting for processing leaves **Needs you**. The job stays in **Active jobs**.

[![Factory has recorded the answer and needs no further reply](answer-recorded.png)](answer-recorded.png)

### Owner holds

A paused job stays visible without asking for a decision.

[![A hold with no reply requested](owner-hold.png)](owner-hold.png)

### Job alerts

The filled bell indicates that decision alerts are enabled. Alerts use the Mac name and issue ID when available.

[![Active Jobs toolbar with the alerts bell enabled](alerts.png)](alerts.png)

### Recent activity

Open the clock arrow to see the last 48 changes observed while the app is running. Select a change to inspect its Mac, job or agent. Herdr keeps its current focus.

[![Changes on two Macs including a blocked agent and a reconnection](recent.png)](recent.png)

### Offline jobs

Keep the last reading visible when a Mac loses its connection. The working count excludes disconnected agents.

[![Three retained MacBook Pro jobs marked offline with no confirmed workers](offline-jobs.png)](offline-jobs.png)

### Needs you

Only current owner decisions appear here. Check **Active jobs** for failed checks and **Blocked** for waiting agents.

[![The pending workspace decision in Needs you](needs-you.png)](needs-you.png)

### Pull requests

Select an open PR to check its status and follow the issue or PR link. The export change has a failing check even though its agent is idle.

[![PR 87 on the MacBook Pro with failed checks and its linked Linear issue](pull-requests.png)](pull-requests.png)

### Finished

Find merged, closed and abandoned jobs. The inspector keeps the last round and pull request available after the agent has left.

[![A merged job with passing checks, its PR link and a free lease](finished.png)](finished.png)

### Search one Mac

Choose a Mac above the list, then search by title, issue, repository, PR number, workspace or agent. The search field narrows the selected view.

[![Search for the word search on the MacBook Pro returning one job](search.png)](search.png)

## Herdr agents

### All agents

Find a pane by its name, runtime, workspace and host. Selecting a linked agent shows the corresponding Factory job below it.

[![Codex and Claude Code panes from both Macs with a working Codex pane selected](agents.png)](agents.png)

### Agent activity

Search for `checks mini` to find the agent running checks on the Mac mini. **Seen for** measures how long the app has observed that state. The linked Factory job is in review.

[![A Claude Code agent running checks on the Mac mini](activity.png)](activity.png)

### Last seen

The MacBook Pro has disconnected. Its three agents remain available for inspection under **Last seen**. The sidebar counts only the three live agents on the mini.

[![Three live agents and three offline agents with the focus action disabled](last-seen.png)](last-seen.png)

### Blocked

A blocked pane stays visible in **Blocked** even when it has no Factory job. Only a confirmed owner decision appears in **Needs you**.

[![A blocked Claude Code pane without a linked Factory job](blocked.png)](blocked.png)

A unique blocked launch offers **Inspect Blocked Agent**. The launch stays unconfirmed and the inspector explains where to continue.

[![A blocked launch stays unconfirmed with an Inspect Blocked Agent button](blocked-launch.png)](blocked-launch.png)

[![A blocked agent with input and attachment disabled](blocked-inspector.png)](blocked-inspector.png)

### Focus in Herdr

Focus switches to the verified pane on its own Mac. The confirmation names the pane. To interact with the terminal, use Herdr on that Mac.

[![Confirmation that Herdr focused pane w1:p1 on the MacBook Pro](focus.png)](focus.png)

### New Agent

Press **⌘N** and choose a Mac. Select one of its Factory projects, choose Codex or Claude Code, and optionally add an initial task. **Start Agent** creates a separate Herdr workspace without claiming a Factory job.

[![New Agent waiting for a Factory project selection](new-agent.png)](new-agent.png)

If the Mac has no available projects, launch stays disabled. Register a project or restore its folder on that Mac, then click **Refresh**.

[![Empty Factory project list with Refresh and a disabled Start Agent button](empty-projects.png)](empty-projects.png)

### Recover a launch

Open **New Agent** on the original Mac. **Check Previous Launch** looks up the saved ID even if you changed runtimes. **Open Existing Agent** checks the current session again. Check Herdr before sending any unconfirmed task. **Set Aside** keeps the ID available while you start separate work.

[![New Agent showing a previous Claude launch while Codex is selected](recovery.png)](recovery.png)

### Independent agent alerts

Use the bell in **All agents** to get alerts when an independent agent finishes or becomes blocked. Opening a notification checks the Mac, login and agent again before showing the inspector.

[![Independent agent inspector with notifications enabled](agent-alerts.png)](agent-alerts.png)

### Review a follow-up

After a disconnect, reopen **Send Task** on the same session. Choose **Review Draft** to edit the unsent text. If delivery was uncertain, check Herdr before sending any more input.

[![Review Draft and Discard for a verified session](follow-up.png)](follow-up.png)

## Embedded terminal

**Open Terminal** is an explicit attachment to an independent agent on the selected Mac. The header names the SSH destination and pane; **Detach and Close** leaves the agent running.

[![Embedded terminal showing a synthetic Codex review on a sample Mac](terminal.png)](terminal.png)

Run `bash Tools/capture-gallery.sh` to regenerate the decision, board, launch, recovery, follow-up, hold, blocked agent, alert, connection and terminal images. The gallery uses sample data and captures only its own windows. Full-window captures need macOS screen recording permission. The gallery has no live probe, Herdr target, notifications or updater.

### Shared repository warning

Choosing a registered project can put a second agent in a folder already in use. Check the job's lease and worktree before editing.

[![Single Factory project preselected with an active repository warning](workspace-warning.png)](workspace-warning.png)

### Session mismatch

When a recorded workspace no longer matches the current agent, the app shows the recorded name and withholds the focus action.

[![A review job with an unmatched recorded agent and no focus button](session-mismatch.png)](session-mismatch.png)

## Macs

### Two routes to one Mac

Add an alternate SSH destination on the existing Mac. The app shows which route is in use. A terminal needs a new attachment after switching.

[![Verified primary and alternate SSH connections for one Mac](routes.png)](routes.png)

### This Mac

The local view shows the processor, physical memory, free memory estimate, dashboard source and Herdr status. Select an agent to open its details.

[![Mac mini with 24 GB of memory and three Herdr agents](local.png)](local.png)

### Add a Mac

Enter a trusted SSH alias or user@address. To use Thunderbolt, choose a destination that routes through the cable.

[![Add a Mac sheet with an example SSH alias](add-mac.png)](add-mac.png)

### Remote Mac

Check the connection row to confirm the return route. Memory and agents belong to the selected machine. **Disconnect Mac** forgets the connection and leaves the agents running.

[![MacBook Pro on Thunderbolt with its own memory reading and three Herdr agents](macs.png)](macs.png)

## Shared jobs

### Inspect a cached copy

In the MacBook Pro view, DEV-201 still appears blocked. **Job source** identifies the local cache. This is the last state that Mac recorded.

[![MacBook Pro cached copy of DEV-201 waiting for a filter choice](cached-job.png)](cached-job.png)

### See the same job in All Macs

The mini's live reading shows DEV-201 has merged. **All Macs** counts it once under **Finished**. **Other copies** names the MacBook Pro so you can inspect its older record. The app leaves both job files untouched.

[![All Macs showing DEV-201 as merged with the MacBook Pro listed under Other copies](reconciled.png)](reconciled.png)

## Connection problems

### Dashboard offline

The Mac still responds over SSH. In this example the dashboard and Herdr are unavailable, so hardware readings and cached jobs remain visible while **New Agent** is disabled for that Mac.

[![Reachable MacBook Pro reporting a local cache and unavailable Herdr](cached.png)](cached.png)

### Mac disconnected

When a poll fails, the last reading stays visible. Actions on that Mac stay disabled until a successful refresh. Use **⌘R** to retry.

[![Disconnected MacBook Pro showing its last reading and a failed SSH connection](disconnected.png)](disconnected.png)

[Back to the app and setup guide](../../README.md)

## Web monitor

[Run the sample or connect your Macs](../../Web/README.md). The phone starts with a list grouped by activity. On a tablet, the Macs view shows each computer’s agents and estimated free memory side by side.

| Phone | Tablet |
| --- | --- |
| [![Phone list of eight sample jobs](web-phone.png)](web-phone.png) | [![Tablet with separate Mac mini and MacBook Pro readings](web-tablet.png)](web-tablet.png) |

The desktop board groups shared jobs once and shows who needs attention.

[![Desktop board with sample jobs in four lanes](web-desktop.png)](web-desktop.png)

Open a confirmed Factory question from your phone. Reply directly beneath the question in Linear.

[![Policy decision with a link to the exact Linear thread](web-decision.png)](web-decision.png)
