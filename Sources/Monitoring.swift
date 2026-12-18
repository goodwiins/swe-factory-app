import Foundation

/// Each poll has one owner. Removing and re-adding an alias retires the old
/// request, including its error and completion, even if the process is still exiting.
struct PollSchedule {
    static let interval: TimeInterval = 15
    static let staleAfter = interval * 3
    private struct Request {
        let id = UUID()
        let started: Date
        func current(at now: Date) -> Bool {
            (0..<PollSchedule.staleAfter).contains(now.timeIntervalSince(started))
        }
    }
    private var pending: [String: Request] = [:]
    private var next: [String: Date] = [:]
    private var failures: [String: Int] = [:]

    var loading: Set<String> { Set(pending.keys) }

    mutating func begin(_ id: String, now: Date, force: Bool) -> UUID? {
        if let request = pending[id] {
            guard !request.current(at: now) else { return nil }
        } else if !force, let due = next[id], now < due, due.timeIntervalSince(now) <= 120 {
            return nil
        }
        let ticket = Request(started: now)
        pending[id] = ticket
        next[id] = now.addingTimeInterval(Self.interval)
        return ticket.id
    }

    mutating func finish(_ id: String, ticket: UUID, success: Bool, now: Date) -> Bool {
        guard let request = pending[id], request.id == ticket else { return false }
        pending[id] = nil
        // A result that waited across a sleep cannot establish live workload.
        guard request.current(at: now) else {
            next[id] = nil
            return false
        }
        if success {
            failures[id] = nil
        } else if !id.isEmpty {
            let exponent = min(failures[id, default: 0], 3)
            next[id] = now.addingTimeInterval(Self.interval * Double(1 << exponent))
            failures[id] = exponent + 1
        }
        return true
    }

    mutating func invalidate(_ id: String) {
        pending[id] = nil
        next[id] = nil
    }

    mutating func remove(_ id: String) {
        invalidate(id)
        failures[id] = nil
    }

    static func stale(_ updated: [String: Date], now: Date) -> Set<String> {
        Set(updated.compactMap { id, date in
            let age = now.timeIntervalSince(date)
            return age >= staleAfter || age < 0 ? id : nil
        })
    }
}

struct RouteIdentity: Decodable { let accountID: String? }

struct AlternateRoute: Codable, Equatable {
    let address, account: String

    init(primary: Mac, address: String, peer: String?) throws {
        guard !primary.id.isEmpty, Probe.valid(address), address != primary.id,
              let account = primary.accountID, account.wholeMatch(of: /[a-f0-9]{64}/) != nil,
              peer == account else {
            throw Failure("Both connections must reach the same Mac and login.")
        }
        self.address = address
        self.account = account
    }

    // Only snapshots may use a fallback. The selected route is pinned for every action.
    @MainActor
    static func poll(_ id: String, alternate: Self?, expected: String?,
                     read: (String) async throws -> Mac) async throws -> Mac {
        let routes = [id] + (alternate.map { [$0.address] } ?? [])
        if let expected, let alternate, alternate.account != expected {
            throw Failure("The saved alternate belongs to another Mac or login. Remove it and verify again.")
        }
        let account = expected ?? alternate?.account
        var failures = [String]()
        for route in routes {
            do {
                var mac = try await read(route)
                guard account == nil || account == mac.accountID else {
                    throw Failure("The Mac or login changed on \(route).")
                }
                mac.id = id
                mac.route = route
                return mac
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        throw Failure(failures.joined(separator: " "))
    }
}

struct Workload: Equatable {
    let working, blocked: Int

    init?(_ mac: Mac?, offline: Bool) {
        guard !offline, let mac, mac.herdrError == nil else { return nil }
        working = mac.agents.filter { $0.status == "working" }.count
        blocked = mac.agents.filter { $0.status == "blocked" }.count
    }

    var label: String { "\(working) working · \(blocked) blocked" }
}

extension Agent {
    var activityDetail: String? {
        if launchPending == true { return "Starting" }
        guard let activityLabel, !activityLabel.isEmpty,
              activityLabel.caseInsensitiveCompare(status) != .orderedSame else { return nil }
        return activityLabel
    }

    func sameObservation(as previous: Agent) -> Bool {
        proof == previous.proof && id == previous.id && status == previous.status &&
        launchPending == previous.launchPending && changeSequence == previous.changeSequence &&
        interactiveReady == previous.interactiveReady && sessionVerified == previous.sessionVerified
    }
}

/// Recent changes are ephemeral. Destinations describe the original subject;
/// the inspector resolves them against fresh data and never focuses a terminal.
struct RecentChange: Identifiable {
    enum Subject: Equatable {
        case mac
        case job(JobReference)
        case agent(pane: String, proof: String)
    }

    let id = UUID()
    let host: String
    let subject: Subject
    let name: String
    let message: String
    let at: Date

    func resolve(in mac: Mac) -> Item? {
        guard host == mac.id else { return nil }
        return Item.all(mac).first { item in
            switch subject {
            case .mac: return false
            case let .job(target): return target.matches(item)
            case let .agent(pane, proof):
                return item.isAgent && item.agent?.id == pane && item.agent?.proof == proof
            }
        }
    }
}

// Notification payloads carry no agent names, tasks, activity labels or terminal text.
struct AgentAlert: Codable {
    let target: AgentReference
    let account: String?
    let host: String
    let blocked: Bool

    func resolve(in mac: Mac) -> Item? {
        guard mac.accountID == account, mac.host == host else { return nil }
        return target.resolve(in: mac)
    }

    static func changes(from previous: Mac?, to current: Mac) -> [Self] {
        guard let previous, previous.id == current.id, previous.host == current.host,
              previous.accountID == current.accountID, previous.supports("agentControls"),
              current.supports("agentControls") else { return [] }
        return current.agents.compactMap { agent in
            guard ["blocked", "done"].contains(agent.status), agent.controlReady == true,
                  agent.launchPending != true, agent.job == nil,
                  let old = previous.agents.first(where: { $0.id == agent.id && $0.proof == agent.proof }),
                  old.job == nil, old.controlReady == true, old.launchPending != true,
                  old.status != "unknown", old.status != agent.status else { return nil }
            return Self(target: AgentReference(pane: agent.id, proof: agent.proof), account: current.accountID,
                        host: current.host, blocked: agent.status == "blocked")
        }
    }
}

struct RecentActivity {
    private(set) var events: [RecentChange] = []
    static let limit = 48

    // A question can arrive at different times on two Macs. The runtime
    // changes its key for a new ask, a different head or a follow-up.
    private struct Question {
        let host: String
        let event: JobEvent

        func matches(_ ref: JobReference, on mac: String) -> Bool {
            event.target == ref && (host == mac || ref.identity?.isEmpty == false)
        }
    }
    private var decisions: [Question] = []
    private var pending: [Question] = []
    var hasPendingDecisions: Bool { !pending.isEmpty }

    // A Mac may report a new question one poll before its peer. Wait for a
    // consistent reading. Drop the event if the answer arrives in the meantime.
    mutating func confirmedDecisions(in rows: [Item], enabled: Bool) -> [(JobEvent, Item)] {
        var ready: [(JobEvent, Item)] = []
        pending = pending.filter { candidate in
            guard enabled, let row = rows.first(where: { item in
                guard !item.isAgent, !item.offline, let job = item.job,
                      let decision = job.currentDecision, decision.needsOwner else { return false }
                return candidate.matches(JobReference(job, decisionKey: decision.key), on: item.mac.id)
            }) else { return false }
            if row.decisionConflict || row.ownerConflict { return true }
            if row.attention { ready.append((candidate.event, row)) }
            return false
        }
        return ready
    }

    mutating func remove(_ host: String) {
        events.removeAll { $0.host == host }
        decisions.removeAll { $0.host == host }
        pending.removeAll { $0.host == host }
    }

    mutating func connection(_ id: String, online: Bool, now: Date) {
        add([RecentChange(host: id, subject: .mac, name: "", message: online ? "Reconnected" : "Connection lost", at: now)])
    }

    private mutating func add(_ changes: [RecentChange]) {
        guard !changes.isEmpty else { return }
        events = Array((changes + events).prefix(Self.limit))
    }

    @discardableResult
    mutating func observe(previous: Mac?, current: Mac, now: Date) -> [JobEvent] {
        guard let previous, previous.id == current.id else { return [] }
        var changes: [RecentChange] = []
        let id = current.id
        var mirrored = Set<String>()
        let alerts = JobEvent.changes(from: previous, to: current).filter { alert in
            let ref = alert.target
            if decisions.contains(where: { $0.matches(ref, on: id) }) {
                mirrored.insert(ref.id)
                return false
            }
            let question = Question(host: id, event: alert)
            decisions.append(question)
            if decisions.count > 512 { decisions.removeFirst() }
            pending.append(question)
            return true
        }
        let healthy = current.herdrError == nil && previous.herdrError == nil
        if (current.herdrError == nil) != (previous.herdrError == nil) {
            changes.append(RecentChange(host: id, subject: .mac, name: "",
                                        message: current.herdrError == nil ? "Herdr available" : "Herdr unavailable", at: now))
        }
        for job in current.jobs {
            guard let old = previous.jobs.first(where: { $0.id == job.id }),
                  JobReference(old) == JobReference(job) else { continue }
            func record(_ message: String) {
                changes.append(RecentChange(host: id, subject: .job(JobReference(job)),
                                            name: job.issue.isEmpty ? job.heading : job.issue, message: message, at: now))
            }
            if healthy && !previous.recordError && !current.recordError && (old.drift == true) != (job.drift == true) {
                record(job.drift == true ? "Agent mismatch" : "Mismatch cleared")
            }
            guard old.live && job.live && current.source == "live" && previous.source == "live" else { continue }
            if !mirrored.contains(job.id) {
                if old.phase != job.phase { record("\(old.phaseName) → \(job.phaseName)") }
                else if let alert = alerts.first(where: { $0.target.id == job.id }) { record(alert.message) }
                else if job.currentDecision?.state == "recorded" && old.currentDecision != job.currentDecision {
                    record("Answer recorded")
                } else if !job.finished && job.hold != old.hold { record(job.hold.isEmpty ? "Hold cleared" : "On hold") }
            }
            if job.ci == "fail" && old.ci != "fail" && !old.ci.isEmpty { record("CI failed") }
            if job.ci == "pass" && old.ci == "fail" { record("CI recovered") }
        }
        if healthy {
            for agent in current.agents where ["blocked", "done"].contains(agent.status) {
                guard let before = previous.agents.first(where: { $0.id == agent.id && $0.proof == agent.proof }),
                      before.status != agent.status && before.status != "unknown" else { continue }
                changes.append(RecentChange(host: id, subject: .agent(pane: agent.id, proof: agent.proof),
                                            name: agent.heading, message: agent.status == "done" ? "Agent finished" : "Agent blocked", at: now))
            }
        }
        add(changes)
        return alerts
    }
}
