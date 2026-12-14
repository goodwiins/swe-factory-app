import Foundation

enum QueueGrouping: String, CaseIterable {
    case none = "No grouping", priority = "Priority", host = "Mac", repository = "Repository"
}

enum AgentOrder: String, CaseIterable {
    case priority = "Priority", recent = "Recent activity", name = "Name"

    func precedes(_ a: Item, _ b: Item) -> Bool {
        if a.offline != b.offline { return !a.offline }
        if self == .priority {
            let ranks = ["blocked", "done", "working", "idle", "unknown"]
            let left = ranks.firstIndex(of: a.agent?.status ?? "") ?? ranks.count
            let right = ranks.firstIndex(of: b.agent?.status ?? "") ?? ranks.count
            if left != right { return left < right }
        }
        if self != .name {
            let left = a.agent?.observedSince ?? .distantPast
            let right = b.agent?.observedSince ?? .distantPast
            if left != right { return left > right }
        }
        let result = a.heading.localizedStandardCompare(b.heading)
        return result == .orderedSame ? a.id < b.id : result == .orderedAscending
    }
}

extension Item {
    func countsInBadge(_ section: SectionID) -> Bool {
        guard belongs(to: section) else { return false }
        if section == .needs { return !offline && snoozedUntil == nil }
        return !section.showsAgents || !offline
    }

    func matches(_ query: String) -> Bool {
        if query.isEmpty { return true }
        let fields = [search, agent?.activityDetail ?? "", agent?.id ?? "", job?.pr.map { "PR #\($0)" } ?? ""]
            .joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { fields.localizedCaseInsensitiveContains(String($0)) }
    }

    /// A shared job can move to another Mac's better reading. Never cross
    /// machines for agent selection or when the job matches more than one row.
    func replacement(in rows: [Item]) -> String? {
        if rows.contains(where: { $0.id == id }) { return id }
        guard !isAgent, let job, let key = job.identity, !key.isEmpty else { return nil }
        let matches = rows.filter { !$0.isAgent && $0.job?.identity == key && $0.job?.repo == job.repo }
        return matches.count == 1 ? matches.first?.id : nil
    }
}

struct TriageMarks {
    // A pin follows a logical job. Snoozes apply only to one Mac's precise alert.
    private enum Pin: Hashable {
        case shared(String, String)
        case local(String, String)
    }

    private struct Evidence: Equatable {
        let identity, repo, phase, hold, ci, lease, proof, status: String?
        let round, pr: Int?
        let reasons: [AttentionReason]
        let sequence: UInt64?
        let live: Bool?

        init(_ item: Item) {
            let job = item.job
            identity = job?.identity
            repo = job?.repo
            phase = job?.phase
            hold = job?.hold
            ci = job?.ci
            lease = job?.lease
            round = job?.round
            pr = job?.pr
            reasons = item.attentionReasons
            proof = item.agent?.proof
            status = item.agent?.status
            sequence = item.agent?.changeSequence
            live = job?.live
        }
    }

    private struct Snooze {
        let host: String
        let evidence: Evidence
        let until: Date
    }

    private var pins = Set<Pin>()
    private var snoozes: [String: Snooze] = [:]

    private func pin(_ item: Item) -> Pin? {
        guard !item.isAgent, let job = item.job else { return nil }
        if let key = job.identity, !key.isEmpty { return .shared(key, job.repo) }
        return .local(item.mac.id, job.id)
    }

    func pinned(_ item: Item) -> Bool { pin(item).map(pins.contains) ?? false }

    mutating func togglePin(_ item: Item) {
        guard let key = pin(item) else { return }
        if !pins.insert(key).inserted { pins.remove(key) }
    }

    mutating func snooze(_ item: Item, until: Date?) {
        snoozes[item.id] = until.map { Snooze(host: item.mac.id, evidence: Evidence(item), until: $0) }
    }

    func until(_ item: Item, now: Date) -> Date? {
        guard !item.offline, let snooze = snoozes[item.id], snooze.until > now,
              snooze.evidence == Evidence(item) else { return nil }
        return snooze.until
    }

    mutating func reconcile(_ mac: Mac, now: Date) {
        guard snoozes.values.contains(where: { $0.host == mac.id }) else { return }
        let rows = Item.all(mac)
        snoozes = snoozes.filter { key, value in
            value.host != mac.id || (value.until > now && rows.contains {
                $0.id == key && $0.attention && Evidence($0) == value.evidence
            })
        }
    }

    mutating func clearSnoozes(on host: String) {
        snoozes = snoozes.filter { $0.value.host != host }
    }

    mutating func forget(_ host: String) {
        clearSnoozes(on: host)
        pins = pins.filter {
            if case .local(host, _) = $0 { return false }
            return true
        }
    }
}

struct RowSection: Identifiable {
    let id: String
    let title: String?
    let items: [Item]

    static func sections(_ rows: [Item], grouping: QueueGrouping, separateOffline: Bool = false) -> [RowSection] {
        let active = rows.filter { $0.snoozedUntil == nil && (!separateOffline || !$0.offline) }
        let normal = active.filter { !$0.pinned }
        var result = [RowSection]()
        func append(_ id: String, _ title: String?, _ items: [Item]) {
            if !items.isEmpty { result.append(RowSection(id: id, title: title, items: items)) }
        }
        append("pinned", "Pinned", active.filter(\.pinned))
        switch grouping {
        case .none:
            append("normal", result.isEmpty ? nil : "Other", normal)
        case .priority:
            append("attention", "Needs you", normal.filter(\.attention))
            append("rest", "Other jobs", normal.filter { !$0.attention })
        case .host, .repository:
            let groups = Dictionary(grouping: normal) { grouping == .host ? $0.mac.id : $0.job?.repo ?? "" }
            for key in groups.keys.sorted() {
                guard let items = groups[key], let first = items.first else { continue }
                let title = grouping == .host ? first.mac.name : (key.isEmpty ? "No repository" : key)
                append("group/" + key, title, items)
            }
        }
        if separateOffline { append("offline", "Last seen", rows.filter(\.offline)) }
        append("snoozed", "Snoozed", rows.filter { $0.snoozedUntil != nil })
        return result
    }

    static func nextAttention(in rows: [Item], after selection: String?, forward: Bool) -> String? {
        let ids = rows.filter { $0.countsInBadge(.needs) }.map(\.id)
        guard let selection, let index = ids.firstIndex(of: selection) else { return forward ? ids.first : ids.last }
        return ids[(index + (forward ? 1 : -1) + ids.count) % ids.count]
    }
}
