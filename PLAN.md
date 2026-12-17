# SWE Factory Mac app plan

## First release

The operator should be able to answer three questions from the same window.

1. **Which Mac has capacity?** Show the connection, system memory and agent
   activity separately for each Mac. A MacBook Pro on Thunderbolt runs its
   own workers. The Mac mini continues to work if the laptop disconnects.
2. **What needs attention?** Show the Factory phase and lease beside Herdr's
   agent status. A job in review can have an idle agent. A completed agent
   does not imply a merged job. Keep those states distinct and show where
   each reading came from.
3. **Where can I act?** Select a job, check the issue and PR, and focus the
   verified agent on its host. Start an independent Codex or Claude Code
   session on a chosen Mac without automatically prompting it.

## Responsibility boundaries

| Component | Responsibility |
| --- | --- |
| SwiftUI window | Mac selection, status, search, explicit launch, task, interrupt and rename controls, and embedded terminal for independent agents |
| Existing dashboard | Read-only live jobs, leases, PR checks, Linear and GitHub links |
| Per-Mac Python reader | Fetch dashboard data or cached jobs, check session records, sample memory, revalidate agent controls, and start an explicit Herdr attach client |
| Herdr | Workspaces, panes, agent processes and terminal interaction |
| SWE Factory | Job ownership, handoff, verification, approval and publication |

Keep the dashboard read-only. Use SSH for a trusted peer and send the same
reader to both hosts. This avoids distributing a continuously running service
to every worker. The deployment and checks are in the [Mac guide](README.md).

## Delivery order

The app and engine share a roadmap and retain separate repositories and releases. The app must remain usable with Herdr alone. Keep public fixtures synthetic and define the public contract independently of private implementation details.

| Milestone | Acceptance criteria |
| --- | --- |
| 0.5 | Complete the [agent controls checks](docs/agent-controls-verification.md) on disposable agents, including physical disconnects and simultaneous clients. |
| 0.6 | Verify one Mac and account across preferred and alternate routes. Recover lost launches without replay, retain uncertain drafts in memory, check the selected checkout and input readiness, show lease disagreements and offer independent agent alerts. Verify a cable interruption while a terminal is open. |
| Engine compatibility | Extend the reader capability checks to the engine API. Run contract fixtures for current and previous versions in both repositories and test a Mac with Herdr alone. |
| Recovery | Exercise twenty upgrades with existing jobs and agents. Require preserved identities, no lost work and no replay. Specify behavior during Linear outages before enabling job creation. |
| 0.7 | Introduce engine-authorized job creation and open the verified owner decision flow. Repeated submissions with the same request ID must resolve to one job. Reject decisions without a valid lease and owner. No approval through terminal input. |
| 0.8 | Show source, destination and lease before explicit handoff. Require engine confirmation before showing the new owner. Test a network partition and a lost response. Only one Mac may hold a valid lease. |
| 0.9 and 1.0 | Add multi-terminal navigation and templates after recovery and authorization checks pass. Verify upgrade compatibility and signed distribution before general release. |

## Hardware acceptance and follow-up

- **Confirm real launches in a disposable project.** Start one session of
  each runtime, observe it on the correct host, focus it and disconnect the
  cable. Check recovery without a duplicate workspace or automatic retry.
- **Confirm the embedded terminal with disposable runtimes.** Check that local
  detach and a remote network interruption leave the agent running and that
  reopening never replays input. Keep decisions in the authorized Factory flow.
- **Measure before changing the backend.** Measure refresh latency, SSH
  overhead and CPU use with both Macs active. Consider a shared Rust service
  if multiple clients need a continuous Herdr event stream or polling costs
  become material. Keep SwiftUI for native navigation and accessibility.
  [Sheprd](https://github.com/sheprd-labs/sheprd) demonstrates a Rust/GPUI
  Herdr client. [AgentDeck-RS](https://github.com/JasonBates/agentdeck-rs)
  demonstrates a Rust service with browser clients. The
  [official Herdr app](https://github.com/herdrdev/herdr-app) targets
  herdr-core. Validate compatibility with existing workspaces before any
  migration.
