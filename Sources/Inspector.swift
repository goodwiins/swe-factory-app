import SwiftUI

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
        case "working", "build", "review": .blue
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
    let item: Item
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if item.isAgent, let a = item.agent {
                    Status(value: a.status)
                } else if let job = item.job {
                    Text(job.issue.isEmpty ? job.repo : job.issue).font(.callout.weight(.medium))
                    if let pr = job.pr { Text("#\(pr)").foregroundStyle(.secondary) }
                }
                Spacer()
                if item.attention { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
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
                    if let agent = item.agent {
                        Text(agent.kind).foregroundStyle(.secondary)
                        if agent.status != job.phase { Status(value: agent.status) }
                    }
                }
            }
        }.padding(.vertical, 8).contentShape(Rectangle())
    }
}

struct Inspector: View {
    @EnvironmentObject var fleet: Fleet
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
                if let message = fleet.errors[item.mac.id] {
                    Label(message, systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
                    if let date = fleet.updated[item.mac.id] { Text("Last reading \(date, style: .relative) ago") }
                }
                Text(item.heading).font(.title.bold()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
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
                    Status(value: agent.status)
                }
                Divider()
                HStack {
                    Button {
                        fleet.perform(.focus(agent.proof), on: item.mac.id)
                    } label: {
                        Label("Focus in Herdr on \(item.mac.name)", systemImage: "scope")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!fleet.available.contains(item.mac.id))
                    if agent.focused { Text("Focused").font(.caption).foregroundStyle(.secondary) }
                }
            }.padding(10)
        }
    }

    private func jobSource(_ job: Job) -> String {
        if job.live { return "Dashboard · live" }
        return job.phase == "unknown" ? "Session record" : "Cached on \(item.mac.name)"
    }

    @ViewBuilder private func details(_ job: Job) -> some View {
        HStack(spacing: 14) {
            Status(value: job.phaseName)
            if let round = job.round { Text("Round \(round)").foregroundStyle(.secondary) }
            Spacer()
            if let value = job.issueURL, let url = URL(string: value), url.scheme == "https", url.host == "linear.app" {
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
        Divider()
        VStack(spacing: 12) {
            LabeledContent("Job") { Text(job.id).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            if !job.home.isEmpty { LabeledContent("Home Mac", value: job.home) }
            if !job.lease.isEmpty { LabeledContent("Lease", value: job.lease.capitalized) }
            if !job.ci.isEmpty { LabeledContent("PR checks") { Status(value: job.ci) } }
            if let record = job.record, item.agent == nil { LabeledContent("Recorded agent", value: record) }
            LabeledContent("Job source", value: fleet.errors[item.mac.id] == nil ? jobSource(job) : "Last reading")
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
