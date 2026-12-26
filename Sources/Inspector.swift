import SwiftUI

private typealias InspectorState<Value> = SwiftUI.State<Value>

struct FactStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            configuration.label.foregroundStyle(.secondary)
            Spacer(minLength: 0)
            configuration.content.multilineTextAlignment(.trailing)
        }
    }
}

struct Status: View {
    let value: String
    private var color: Color {
        switch value.lowercased() {
        case "escalated", "blocked", "fail": .orange
        case "working", "working now", "build", "review": .blue
        case "done", "pass", "merged": .green
        case "pr open": .purple
        default: .secondary
        }
    }
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(value == "PR open" ? value : value.capitalized)
        }.font(.callout.weight(.medium))
    }
}

struct ItemRow: View {
    @EnvironmentObject var fleet: Fleet
    let item: Item
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if item.pinned {
                    Image(systemName: "pin.fill").foregroundStyle(.tint).accessibilityLabel("Pinned")
                }
                if item.isAgent, let a = item.agent {
                    Status(value: item.offline ? "offline" : a.status)
                } else if let job = item.job {
                    Text(job.issue.isEmpty ? job.repo : job.issue).font(.callout.weight(.medium))
                    if let pr = job.pr { Text("#\(pr)").foregroundStyle(.secondary) }
                }
                Spacer()
                if let age = item.job?.age, !item.isAgent, item.job?.finished == false {
                    Text(elapsed(age)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(item.mac.name).lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            Text(item.heading).font(.headline).lineLimit(2)
            HStack(spacing: 8) {
                if item.isAgent, let a = item.agent {
                    Text(a.kind).foregroundStyle(.secondary)
                    if let job = item.job, !job.issue.isEmpty { Text(job.issue) }
                    Spacer()
                    Text(a.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                } else if let job = item.job {
                    Status(value: job.phaseName)
                    Spacer()
                    if !item.otherWorkers.isEmpty {
                        Text("Working · " + item.otherWorkers.map(fleet.label).joined(separator: ", ")).foregroundStyle(.blue)
                    } else if let agent = item.agent, !item.offline {
                        Text(agent.kind).lineLimit(1).foregroundStyle(.secondary)
                        if agent.status != job.phase { Status(value: agent.status) }
                    } else if !item.offline && !job.finished && !item.reasons.contains(item.activityLabel) {
                        Text(item.activityLabel).foregroundStyle(.secondary)
                    }
                }
            }.font(.callout).lineLimit(1)
            if !item.offline, let agent = item.agent, item.isAgent || item.otherWorkers.isEmpty {
                HStack(spacing: 6) {
                    if let detail = agent.activityDetail {
                        Text(detail).lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    if let since = agent.observedSince, agent.status != "unknown" {
                        Text("Seen for \(since, style: .relative)").fixedSize()
                            .help("Time since this app first saw the agent in its current state")
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            if let until = item.snoozedUntil {
                Label("Snoozed until \(until, style: .time)", systemImage: "clock")
                    .foregroundStyle(.secondary).font(.caption)
            }
            if !item.reasons.isEmpty {
                Label(item.reasons.joined(separator: " · "), systemImage: item.decision?.state == "recorded" ? "checkmark.circle" : "exclamationmark.circle.fill")
                    .lineLimit(2).foregroundStyle(item.attention ? Color.orange : Color.secondary).font(.caption.weight(.medium))
            }
            if item.offline {
                HStack(spacing: 4) {
                    Image(systemName: "wifi.slash")
                    Text("Offline")
                    if let last = fleet.updated[item.mac.id] { Text("· \(last, style: .relative) ago") }
                }.font(.caption).foregroundStyle(.secondary)
            } else if let job = item.job, !job.live && !item.isAgent {
                Text(job.phase == "unknown" ? "Session only" : "Cached job").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 8).contentShape(Rectangle())
    }
}

struct Inspector: View {
    @EnvironmentObject var fleet: Fleet
    @InspectorState private var terminal: TerminalTarget?
    @InspectorState private var operation: AgentOperation?
    let item: Item

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Label(item.mac.name, systemImage: item.mac.id.isEmpty ? "macmini" : "laptopcomputer")
                    if let job = item.job, !job.repo.isEmpty { Text("/"); Text(job.repo) }
                    Spacer()
                    Text(item.mac.link)
                }.foregroundStyle(.secondary).lineLimit(1)
                if item.offline {
                    Label(fleet.errors[item.mac.id] ?? "Waiting for a fresh reading.", systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
                    if let date = fleet.updated[item.mac.id] { Text("Last reading \(date, style: .relative) ago") }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(item.heading).font(.title.bold()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    HStack { TriageActions(item: item) }.controlSize(.small)
                }
                if item.isAgent, let agent = item.agent { agentBlock(agent) }
                if let job = item.job {
                    if item.isAgent {
                        Divider()
                        Text(job.heading).font(.title3.bold())
                    }
                    details(job)
                }
                if !item.isAgent {
                    if let agent = item.agent {
                        agentBlock(agent)
                    } else {
                        Label(item.mac.herdrError ?? (item.job?.drift == true ?
                              "The recorded workspace and current agent don’t match." : "No linked Herdr agent on this Mac."),
                              systemImage: "terminal").foregroundStyle(.secondary)
                    }
                } else if item.job == nil {
                    Text("No matching Factory job on this Mac.").foregroundStyle(.secondary)
                }
            }.padding(28).frame(maxWidth: 800, alignment: .leading)
        }
        .sheet(item: $terminal) { AgentTerminal(target: $0).environmentObject(fleet) }
        .sheet(item: $operation) { AgentOperationSheet(operation: $0).environmentObject(fleet) }
    }

    private func agentBlock(_ agent: Agent) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Image(systemName: "terminal.fill").font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.isAgent ? agent.kind : agent.heading).font(.headline)
                        Text("\(agent.name == agent.workspace && !item.isAgent ? agent.kind : agent.workspace)  ·  \(agent.id)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Status(value: item.offline ? "Last seen · \(agent.status)" : agent.status)
                }
                if let detail = agent.activityDetail, !item.offline {
                    Text(detail).font(.callout).textSelection(.enabled)
                }
                if let since = agent.observedSince, !item.offline, agent.status != "unknown" {
                    Text("Observed \(agent.status) for \(since, style: .relative)").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                HStack {
                    Button {
                        fleet.perform(.focus(host: item.mac.host, pane: agent.id, proof: agent.proof), on: item.mac.id)
                    } label: {
                        Label("Focus in Herdr on \(item.mac.name)", systemImage: "scope")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(item.mac.recordError || !fleet.available.contains(item.mac.id))
                    if agent.focused { Text("Focused").font(.caption).foregroundStyle(.secondary) }
                }
                if let reason = controlReason(agent) {
                    Text(reason).font(.callout).foregroundStyle(.secondary)
                }
                if item.isAgent && agent.controlReady == true && agent.job == nil && agent.status != "blocked" {
                    HStack {
                        Button("Open Terminal", systemImage: "terminal") {
                            terminal = TerminalTarget(mac: item.mac, agent: agent)
                        }
                        .disabled(!item.mac.supports("terminalV1"))
                        if ["idle", "done"].contains(agent.status) {
                            controlButton("Send Task", "paperplane", .prompt, agent)
                                .disabled(!agent.canPrompt || agent.sessionVerified != true)
                        }
                        if agent.status == "working" {
                            controlButton("Interrupt…", "pause.circle", .interrupt, agent)
                        }
                        controlButton("Rename…", "pencil", .rename, agent)
                    }
                    .disabled(!canControl(agent))
                    if ["idle", "done"].contains(agent.status) && agent.sessionVerified != true {
                        Text("Herdr hasn’t verified this session. Refresh before sending a follow-up.")
                            .font(.callout).foregroundStyle(.secondary)
                    } else if ["idle", "done"].contains(agent.status) && !agent.canPrompt {
                        Text("Waiting for Herdr to confirm this agent is ready for a task.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    let ref = AgentReference(pane: agent.id, proof: agent.proof)
                    if let draft = fleet.recoveredDrafts[item.mac.id]?[ref] {
                        DisclosureGroup("Unconfirmed first task") {
                            Text("Check Herdr before sending this task again.").foregroundStyle(.orange)
                            Text(verbatim: draft).textSelection(.enabled)
                            Button("Discard Draft") { fleet.recoveredDrafts[item.mac.id]?[ref] = nil }
                        }
                    }
                }
            }.padding(10)
        }
    }

    private func controlReason(_ agent: Agent) -> String? {
        if item.offline { return "Last reading only. Refresh this Mac to reconnect." }
        if agent.job != nil { return "Factory manages this agent. Its job shows any pending decision." }
        if agent.managed == true { return "Factory manages this agent. It runs a Factory loop or drives a job." }
        if item.mac.recordError || agent.controlReady != true || !item.mac.supports("agentControls") {
            return "Refresh to verify the terminal and Factory ownership before using controls."
        }
        if agent.status == "blocked" {
            return "Input and attachment are disabled. Focus in Herdr selects the pane on \(item.mac.name) for inspection. It sends no input or approval."
        }
        if agent.launchPending == true || !["idle", "done", "working"].contains(agent.status) {
            return "Waiting for Herdr to confirm that the agent has started. Refresh to check again."
        }
        if fleet.acting.contains(item.mac.id) { return "Waiting for the current action to finish." }
        return nil
    }

    private func canControl(_ agent: Agent) -> Bool {
        controlReason(agent) == nil && fleet.available.contains(item.mac.id)
    }

    private func controlButton(_ label: String, _ icon: String, _ kind: AgentOperation.Kind, _ agent: Agent) -> some View {
        Button(label, systemImage: icon) {
            operation = AgentOperation(target: TerminalTarget(mac: item.mac, agent: agent), kind: kind)
        }
        .disabled(!item.mac.supports("agentControls"))
    }

    private func jobSource(_ job: Job) -> String {
        if job.live { return "Dashboard · live" }
        return job.phase == "unknown" ? "Session record" : "Cached on \(item.mac.name)"
    }

    @ViewBuilder private func details(_ job: Job) -> some View {
        HStack(spacing: 14) {
            Status(value: job.phaseName)
            if let round = job.roundLabel { Text(round).foregroundStyle(.secondary) }
            Spacer()
            if item.decision?.isReply != true, let value = job.issueURL, let url = URL(string: value),
               url.scheme == "https", url.host == "linear.app" {
                Link(job.issue, destination: url)
            } else if !job.issue.isEmpty {
                Text(job.issue)
            }
            if let pr = job.pr {
                if let value = job.prURL, let url = URL(string: value), url.scheme == "https", url.host == "github.com" {
                    Link("PR #\(pr)", destination: url)
                } else {
                    Text("PR #\(pr)")
                }
            }
        }
        if !job.hold.isEmpty {
            Label(job.hold, systemImage: "hand.raised.fill").foregroundStyle(.orange).textSelection(.enabled)
        }
        if !job.finished && (!item.isAgent || job.phase == "escalated" || job.ownerDecision != nil || !job.hold.isEmpty) {
            JobActivity(item: item, job: job)
        }
        if let waits = job.dependencies, !waits.isEmpty {
            Dependencies(host: item.mac, waits: waits)
        }
        if let checks = job.checks, !checks.isEmpty {
            ChecksView(checks: checks, more: job.moreChecks ?? 0)
        }
        if item.mac.source != "offline" && job.phase != "unknown" {
            ReviewsView(host: item.mac.id, job: job.id, offline: item.offline)
        }
        Divider()
        VStack(spacing: 12) {
            LabeledContent("Job") { Text(job.id).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            if !job.home.isEmpty { LabeledContent("Home Mac", value: job.home) }
            if !job.lease.isEmpty { LabeledContent("Lease", value: job.lease.capitalized) }
            if item.ownerConflict {
                Label("Owner differs between Macs", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            ForEach(item.leaseReadings, id: \.mac) { reading in
                LabeledContent("Reported by " + reading.mac,
                               value: [reading.state.capitalized, reading.owner].filter { !$0.isEmpty }.joined(separator: " · "))
            }
            if !job.ci.isEmpty { LabeledContent("PR checks") { Status(value: job.ci) } }
            if let record = job.record, item.agent == nil { LabeledContent("Recorded agent", value: record) }
            LabeledContent("Job source", value: item.offline ? "Last reading" : jobSource(job))
            if let age = job.cacheAge {
                LabeledContent("Local cache age", value: elapsed(age))
            }
            if !item.otherCopies.isEmpty {
                LabeledContent("Other copies", value: item.otherCopies.joined(separator: ", "))
                    .help("Select a Mac in the filter to inspect its own copy of this job.")
            }
        }
        if item.mac.id.isEmpty && item.mac.source != "offline",
           let url = URL(string: "http://127.0.0.1:9417/#/jobs/" + job.id) {
            Link(destination: url) { Label("Open web dashboard", systemImage: "arrow.up.right.square") }
        }
    }
}
