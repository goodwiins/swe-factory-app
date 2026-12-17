import SwiftUI

private typealias EvidenceState<Value> = SwiftUI.State<Value>

extension Item {
    var ownerGuidance: String {
        if ownerConflict { return "The Macs disagree about the lease. Verify ownership in Factory before continuing." }
        guard !offline, let job, job.live, job.lease != "stale",
              let host = job.leaseHost, !host.isEmpty else {
            return "Owner not verified. Check the job ID in Factory and continue in the owner session."
        }
        return "Lease reported on \(host). Use the job ID to continue in the Factory owner session."
    }
}

struct JobActivity: View {
    @EnvironmentObject var fleet: Fleet
    let item: Item
    let job: Job

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Activity", systemImage: "waveform").font(.headline)
                    Spacer()
                    Status(value: item.activity.rawValue)
                }
                if item.attention {
                    Text(item.reasons.joined(separator: " · ")).foregroundStyle(.orange)
                }
                if job.phase == "escalated" || !job.hold.isEmpty {
                    Text(item.ownerGuidance).foregroundStyle(.secondary)
                    HStack {
                        Text(job.id).font(.callout.monospaced()).textSelection(.enabled)
                        Spacer()
                        Button("Copy Job ID") {
                            let board = NSPasteboard.general
                            board.clearContents()
                            board.setString(job.id, forType: .string)
                        }
                    }
                }
                if job.phase == "escalated" {
                    if let kind = job.escalation?.lowercased(), ["defect", "policy"].contains(kind),
                       !item.offline && item.mac.source != "offline" {
                        DecisionView(host: item.mac.id, job: job.id, kind: kind)
                            .id("\(kind)-\(job.round ?? 0)-\(job.updatedAt ?? 0)")
                    }
                }
                ForEach(item.otherWorkers, id: \.self) { host in
                    Button("View working agent on \(fleet.label(host))") { fleet.reveal(job.id, on: host) }
                        .buttonStyle(.link)
                }
                if let age = job.age { LabeledContent("Job age", value: elapsed(age)) }
                if let updated = job.updatedAt, updated < 253402300800 {
                    LabeledContent("Last recorded change") {
                        Text("\(Date(timeIntervalSince1970: Double(updated)), style: .relative) ago")
                            .help(Date(timeIntervalSince1970: Double(updated)).formatted())
                    }
                }
                if let owner = job.leaseHost, !owner.isEmpty { LabeledContent("Lease owner", value: owner) }
                if let beat = job.heartbeat {
                    LabeledContent("Heartbeat at last reading", value: "\(elapsed(beat)) ago")
                }
                if let last = fleet.updated[item.mac.id] {
                    LabeledContent("Last reading") { Text(last, style: .time) }
                }
            }.padding(8)
        }
    }
}

struct Dependencies: View {
    @EnvironmentObject var fleet: Fleet
    let host: Mac
    let waits: [JobDependency]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Waiting on", systemImage: "arrow.triangle.branch").font(.headline)
            ForEach(waits.indices, id: \.self) { index in
                let wait = waits[index]
                let upstream = host.jobs.first { $0.id == wait.job }
                if let upstream {
                    Button { fleet.reveal(wait.job, on: host.id) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text([upstream.issue, upstream.heading].filter { !$0.isEmpty }.joined(separator: " · "))
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Status(value: upstream.phaseName)
                            Image(systemName: "chevron.right")
                        }
                    }.buttonStyle(.link)
                } else {
                    Text(wait.job).textSelection(.enabled)
                    Text("No record on \(host.name)").foregroundStyle(.secondary)
                }
                if !wait.kind.isEmpty { Text(wait.kind).font(.caption).foregroundStyle(.secondary) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChecksView: View {
    let checks: [CheckRun]
    let more: Int
    @EvidenceState private var expanded = false
    private var failures: [CheckRun] { checks.filter { $0.state == "fail" } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DisclosureGroup("PR checks (\(checks.count + more))", isExpanded: $expanded) {
                let remaining = checks.filter { $0.state != "fail" }
                ForEach(remaining.indices, id: \.self) { row(remaining[$0]) }
                if more > 0 { Text("\(more) more on GitHub").foregroundStyle(.secondary) }
            }
            ForEach(failures.indices, id: \.self) { row(failures[$0]) }
        }
    }

    private func row(_ check: CheckRun) -> some View {
        HStack(alignment: .firstTextBaseline) {
            let label = check.label.isEmpty ? "Unnamed check" : check.label
            if let raw = check.url, let url = URL(string: raw), url.scheme == "https", url.host == "github.com" {
                Link(label, destination: url)
            } else { Text(label) }
            Spacer()
            Status(value: check.state)
        }.font(.callout)
    }
}

struct ReviewsView: View {
    @EnvironmentObject var fleet: Fleet
    let host: String
    let job: String
    let offline: Bool
    @EvidenceState private var expanded = false
    @EvidenceState private var history: ReviewHistory?
    @EvidenceState private var error: String?
    @EvidenceState private var reload = 0

    var body: some View {
        DisclosureGroup("Review history", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                if offline {
                    Text("Reconnect this Mac to refresh reviews.").foregroundStyle(.secondary)
                } else if let error {
                    Text(error).foregroundStyle(.secondary)
                } else if history == nil {
                    ProgressView().controlSize(.small)
                }
                if let history {
                    if history.rounds.isEmpty { Text("No review rounds recorded.").foregroundStyle(.secondary) }
                    ForEach(history.rounds.indices, id: \.self) { index in
                        round(history.rounds[index])
                    }
                }
                if !offline && (error != nil || history != nil) {
                    Button("Refresh reviews") { reload += 1 }.buttonStyle(.link)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        }
        .task(id: "\(host)/\(job)/\(expanded)/\(offline)/\(reload)") {
            guard expanded, !offline else { return }
            history = nil
            error = nil
            do {
                let result: ReviewHistory = try await fleet.evidence(.history(job), on: host)
                guard result.id == job else { throw Failure("Review history does not match this job.") }
                if !Task.isCancelled { history = result }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private func round(_ round: ReviewHistory.Round) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Round \(round.round)").font(.headline)
            if !round.verdict.isEmpty {
                LabeledContent(round.shadow ? "Shadow verification" : "Verification", value: round.verdict)
                if !round.why.isEmpty { Text(round.why).textSelection(.enabled).foregroundStyle(.secondary) }
            }
            ForEach(round.reviews.indices, id: \.self) { index in
                let review = round.reviews[index]
                LabeledContent(review.lens) {
                    if review.mismatch {
                        Text("\(review.state) · File says \(review.file)").foregroundStyle(.orange)
                    } else {
                        Text(review.state.isEmpty ? (review.file.isEmpty ? "No verdict" : "\(review.file) · File only") : review.state)
                    }
                }
            }
            Divider()
        }.font(.callout)
    }
}

private struct DecisionView: View {
    private struct Decision: Decodable { let id, explanation: String }
    @EnvironmentObject var fleet: Fleet
    let host: String
    let job: String
    let kind: String
    @EvidenceState private var expanded = false
    @EvidenceState private var explanation: String?

    var body: some View {
        DisclosureGroup("Recorded decision on \(fleet.label(host))", isExpanded: $expanded) {
            if let explanation {
                Text(verbatim: explanation).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            } else { ProgressView().controlSize(.small) }
        }
        .task(id: expanded) {
            explanation = nil
            guard expanded else { return }
            do {
                let result: Decision = try await fleet.evidence(.decision(job, kind), on: host)
                guard result.id == job else { throw Failure("Decision does not match this job.") }
                if !Task.isCancelled { explanation = result.explanation }
            } catch {
                if !Task.isCancelled { explanation = error.localizedDescription }
            }
        }
    }
}
