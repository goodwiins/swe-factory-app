import Foundation

struct JobDependency: Decodable { let job, kind: String }
struct CheckRun: Decodable {
    let name, workflow, state: String
    let url: String?
    var label: String { [workflow, name].filter { !$0.isEmpty }.joined(separator: " / ") }
}

struct ReviewHistory: Decodable {
    struct Review: Decodable {
        let lens, state, file: String
        let mismatch: Bool
    }
    struct Round: Decodable {
        let round: Int
        let verdict, why: String
        let shadow: Bool
        let reviews: [Review]
    }
    let id: String
    let rounds: [Round]
}

func elapsed(_ seconds: Int) -> String {
    if seconds < 60 { return "\(seconds)s" }
    if seconds < 3600 { return "\(seconds / 60)m" }
    if seconds < 86400 { return "\(seconds / 3600)h" }
    return "\(seconds / 86400)d"
}

enum AttentionReason: Equatable {
    case decision(String?), blocked([String]), hold, failedChecks, staleLease, mismatch, agentBlocked, ownerConflict

    var label: String {
        switch self {
        case let .decision(kind): kind.flatMap { $0.isEmpty ? nil : "\($0.capitalized) decision" } ?? "Escalated"
        case let .blocked(jobs): jobs.isEmpty ? "Blocked" : "Waiting on \(jobs.count) job\(jobs.count == 1 ? "" : "s")"
        case .hold: "On hold"
        case .failedChecks: "CI failed"
        case .staleLease: "Stale lease"
        case .mismatch: "Agent mismatch"
        case .agentBlocked: "Agent blocked"
        case .ownerConflict: "Owner differs between Macs"
        }
    }
}

extension Job {
    var reasons: [AttentionReason] {
        var values = [AttentionReason]()
        if phase == "escalated" { values.append(.decision(escalation)) }
        if phase == "blocked" { values.append(.blocked(dependencies?.map(\.job).sorted() ?? [])) }
        if !hold.isEmpty { values.append(.hold) }
        if ci == "fail" { values.append(.failedChecks) }
        if lease == "stale" { values.append(.staleLease) }
        if drift == true { values.append(.mismatch) }
        return values
    }
    var roundLabel: String? {
        guard let round else { return nil }
        return "Round \(round)" + (maxRounds.map { " of \($0)" } ?? "")
    }
}

extension Mac {
    mutating func trackActivity(since previous: Mac?, now: Date) {
        let priorAgents = previous?.id == id && previous?.herdrError == nil ? previous?.agents : nil
        for index in agents.indices {
            let current = agents[index]
            let prior = priorAgents?.first { current.sameObservation(as: $0) }
            agents[index].observedSince = prior?.observedSince ?? now
        }
    }
}

enum Activity: String, CaseIterable {
    case working = "Working now", waiting = "Waiting", unknown = "Unknown", offline = "Offline"
}

enum JobLane: String, CaseIterable {
    case working = "Working now", needs = "Needs you", waiting = "Waiting", unknown = "Unconfirmed"
    case snoozed = "Snoozed"
    var icon: String {
        switch self {
        case .working: "waveform"
        case .needs: "hand.raised"
        case .waiting: "clock"
        case .unknown: "questionmark.circle"
        case .snoozed: "clock.badge"
        }
    }
}

extension Item {
    var attentionReasons: [AttentionReason] {
        var values = job?.reasons ?? []
        if ownerConflict { values.append(.ownerConflict) }
        if agent?.status == "blocked" { values.append(.agentBlocked) }
        return values
    }
    var reasons: [String] { attentionReasons.map(\.label) }
    var activity: Activity {
        if !otherWorkers.isEmpty { return .working }
        if offline { return .offline }
        guard mac.herdrError == nil else { return .unknown }
        switch agent?.status {
        case "working": return .working
        case "idle", "done", "blocked": return .waiting
        case nil where waitingReason != nil: return .waiting
        default: return .unknown
        }
    }
    private var waitingReason: String? {
        guard !isAgent, !offline, mac.source == "live", mac.herdrError == nil, !mac.recordError,
              let job, job.live, job.record == nil, job.drift != true, !job.finished else { return nil }
        if job.lease == "free" { return "No active lease" }
        if job.lease == "remote" { return "Remote job" }
        if job.phase == "pr-open" && job.lease.isEmpty { return "PR open" }
        return nil
    }

    var activityLabel: String {
        if activity == .offline { return "Mac offline" }
        if activity == .working { return Activity.working.rawValue }
        if let agent { return agent.status == "unknown" ? "Agent status unavailable" : agent.status.capitalized }
        if let reason = reasons.first { return reason }
        if mac.herdrError != nil { return "Herdr unavailable" }
        if mac.recordError { return "Records unavailable" }
        if job?.live != true || mac.source != "live" { return "Cached reading" }
        return waitingReason ?? "No linked agent"
    }

    var lane: JobLane {
        if snoozedUntil != nil { return .snoozed }
        if activity == .working { return .working }
        if activity == .offline { return .unknown }
        if attention { return .needs }
        return activity == .waiting ? .waiting : .unknown
    }
    var searchDetails: String {
        let checks = job?.checks?.map(\.label) ?? []
        let waits = job?.dependencies?.map(\.job) ?? []
        return (reasons + [activity.rawValue, job?.ci ?? "", job?.hold ?? ""] + checks + waits).joined(separator: " ")
    }
}

enum QueueOrder: String, CaseIterable {
    case attention = "Attention first", recent = "Recently updated", oldest = "Oldest first", newest = "Newest first"
}

struct QueueFilter: Hashable {
    var repo: String?
    var phase: String?
    var ci: String?
    var activity: Activity?
    var order = QueueOrder.attention
    var hasFilters: Bool { repo != nil || phase != nil || ci != nil || activity != nil }

    func apply(_ items: [Item]) -> [Item] {
        items.filter { item in
            guard let job = item.job else { return false }
            return (repo == nil || job.repo == repo) && (phase == nil || job.phase == phase)
                && (ci == nil || job.ci == ci) && (activity == nil || item.activity == activity)
        }.sorted { left, right in
            switch order {
            case .attention:
                if left.attention != right.attention { return left.attention }
            case .recent:
                let a = left.job?.updatedAt ?? 0, b = right.job?.updatedAt ?? 0
                if a != b { return a > b }
            case .oldest, .newest:
                if left.job?.age != right.job?.age {
                    guard let a = left.job?.age else { return false }
                    guard let b = right.job?.age else { return true }
                    return order == .oldest ? a > b : a < b
                }
            }
            if left.job?.id != right.job?.id { return (left.job?.id ?? "") > (right.job?.id ?? "") }
            return left.id < right.id
        }
    }
}

struct JobReference: Codable, Hashable {
    let id, repo, issue: String
    let identity, agentProof: String?

    init(_ job: Job, agentProof: String? = nil) {
        id = job.id
        repo = job.repo
        issue = job.issue
        identity = job.identity
        self.agentProof = agentProof
    }

    func matches(_ item: Item) -> Bool {
        guard !item.isAgent, let job = item.job else { return false }
        return self == JobReference(job, agentProof: agentProof == nil ? nil : item.agent?.proof)
    }
}

struct JobEvent: Equatable {
    let target: JobReference
    let message: String

    // Compare successive healthy readings of the same Mac. No startup or reconnect flood.
    static func changes(from old: Mac?, to new: Mac) -> [JobEvent] {
        guard let old, old.id == new.id else { return [] }
        var result = [JobEvent]()
        for job in new.jobs {
            guard let previous = old.jobs.first(where: { $0.id == job.id }),
                  JobReference(previous) == JobReference(job) else { continue }
            if old.source == "live" && new.source == "live" && job.live && previous.live && !job.finished &&
                ((job.phase == "escalated" && previous.phase != "escalated") ||
                 (!job.hold.isEmpty && job.hold != previous.hold)) {
                result.append(JobEvent(target: JobReference(job), message: "Decision needed"))
                continue
            }
            guard old.herdrError == nil, new.herdrError == nil,
                  let agent = new.agents.first(where: { $0.job == job.id }),
                  let before = old.agents.first(where: { $0.job == job.id && $0.id == agent.id && $0.proof == agent.proof }),
                  before.status != agent.status, before.status != "unknown" else { continue }
            if agent.status == "done" || agent.status == "blocked" {
                result.append(JobEvent(target: JobReference(job, agentProof: agent.proof),
                                       message: agent.status == "done" ? "Agent finished" : "Agent needs input"))
            }
        }
        return result
    }
}
