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

extension Job {
    var reasons: [String] {
        var values = [String]()
        if phase == "escalated" {
            values.append(escalation.flatMap { $0.isEmpty ? nil : "\($0.capitalized) decision" } ?? "Escalated")
        }
        if phase == "blocked" {
            let count = dependencies?.count ?? 0
            values.append(count == 0 ? "Blocked" : "Waiting on \(count) job\(count == 1 ? "" : "s")")
        }
        if !hold.isEmpty { values.append("On hold") }
        if ci == "fail" { values.append("CI failed") }
        if lease == "stale" { values.append("Stale lease") }
        if drift == true { values.append("Agent mismatch") }
        return values
    }
    var roundLabel: String? {
        guard let round else { return nil }
        return "Round \(round)" + (maxRounds.map { " of \($0)" } ?? "")
    }
}

extension Mac {
    mutating func trackActivity(since previous: Mac?, now: Date) {
        for index in agents.indices {
            let current = agents[index]
            let prior = previous?.agents.first {
                $0.id == current.id && $0.proof == current.proof && $0.status == current.status
            }
            agents[index].observedSince = prior?.observedSince ?? now
        }
    }
}

enum Activity: String, CaseIterable {
    case working = "Working now", waiting = "Waiting", unknown = "Unknown", offline = "Offline"
}

enum JobLane: String, CaseIterable {
    case working = "Working now", needs = "Needs you", waiting = "Waiting", unknown = "Unconfirmed"
    var icon: String {
        switch self {
        case .working: "waveform"
        case .needs: "hand.raised"
        case .waiting: "clock"
        case .unknown: "questionmark.circle"
        }
    }
}

extension Item {
    var reasons: [String] {
        var values = job?.reasons ?? []
        if agent?.status == "blocked" { values.append("Agent blocked") }
        return values
    }
    var activity: Activity {
        if !otherWorkers.isEmpty { return .working }
        if offline { return .offline }
        guard mac.herdrError == nil else { return .unknown }
        switch agent?.status {
        case "working": return .working
        case "idle", "done", "blocked": return .waiting
        default: return .unknown
        }
    }
    var lane: JobLane {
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

struct JobEvent: Equatable {
    let job: String
    let message: String

    // Compare successive healthy readings of the same Mac. No startup or reconnect flood.
    static func changes(from old: Mac?, to new: Mac) -> [JobEvent] {
        guard let old, old.id == new.id else { return [] }
        var result = [JobEvent]()
        for job in new.jobs {
            guard let previous = old.jobs.first(where: { $0.id == job.id }),
                  previous.identity == job.identity else { continue }
            if job.live && previous.live && !job.finished &&
                ((job.phase == "escalated" && previous.phase != "escalated") ||
                 (!job.hold.isEmpty && job.hold != previous.hold)) {
                result.append(JobEvent(job: job.id, message: "Decision needed"))
                continue
            }
            guard old.herdrError == nil, new.herdrError == nil,
                  let agent = new.agents.first(where: { $0.job == job.id }),
                  let before = old.agents.first(where: { $0.job == job.id && $0.id == agent.id && $0.proof == agent.proof }),
                  before.status != agent.status, before.status != "unknown" else { continue }
            if agent.status == "done" || agent.status == "blocked" {
                result.append(JobEvent(job: job.id, message: agent.status == "done" ? "Agent finished" : "Agent needs input"))
            }
        }
        return result
    }
}
