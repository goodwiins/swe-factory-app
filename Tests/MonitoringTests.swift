import Foundation

@main
struct MonitoringTests {
    static let now = Date(timeIntervalSince1970: 10_000)

    @MainActor
    static func main() async throws {
        try await routes()
        retries()
        refreshAfterAction()
        controlTargets()
        activity()
        mirroredAlerts()
        independentAlerts()
        triage()
        print("Per-Mac freshness, retries, activity, navigation, grouping and snoozes passed")
    }

    @MainActor
    static func routes() async throws {
        var cable = mac("cable")
        cable.accountID = String(repeating: "a", count: 64)
        var other = cable
        other.accountID = String(repeating: "b", count: 64)
        let backup = try AlternateRoute(primary: cable, address: "vpn", peer: cable.accountID)
        precondition((try? AlternateRoute(primary: cable, address: "vpn", peer: other.accountID)) == nil)
        precondition((try? AlternateRoute(primary: cable, address: "vpn", peer: nil)) == nil)
        let persisted = try JSONDecoder().decode(AlternateRoute.self, from: JSONEncoder().encode(backup))
        var tried = [String]()
        let remote = try await AlternateRoute.poll("cable", alternate: persisted, expected: nil) { address in
            tried.append(address)
            if address == "cable" { throw Failure("Disconnected") }
            return cable
        }
        precondition(remote.id == "cable" && remote.destination == "vpn" && tried == ["cable", "vpn"])
        precondition(Item.combined([remote]).filter(\.isAgent).count == 1)
        precondition(PendingLaunch(target: remote.id, runtime: "claude", project: "sample") ==
                     PendingLaunch(target: cable.id, runtime: "claude", project: "sample"))
        tried.removeAll()
        let restored = try await AlternateRoute.poll("cable", alternate: backup, expected: cable.accountID) { address in
            tried.append(address)
            return cable
        }
        precondition(tried == ["cable"] && restored.destination == "cable")
        let rejected = try? await AlternateRoute.poll("cable", alternate: backup, expected: nil) { _ in other }
        precondition(rejected == nil)
        let conflict = try? await AlternateRoute.poll("cable", alternate: persisted, expected: other.accountID) { _ in
            preconditionFailure("Conflicting saved identities must never be used")
        }
        precondition(conflict == nil)
        let disconnected = try? await AlternateRoute.poll("cable", alternate: persisted, expected: cable.accountID) { _ in
            throw Failure("No route")
        }
        precondition(disconnected == nil)
    }

    static func controlTargets() {
        let agent = Agent(id: "wA:p1", name: "Review", kind: "codex", status: "working",
                          workspace: "Sample", proof: "sample", job: nil, focused: false,
                          controlReady: true, changeSequence: 42)
        var mac = Mac(id: "remote", host: "Test", chip: "", link: "", source: "offline",
                      ram: 0, free: nil, jobs: [], agents: [agent], projects: [],
                      herdrError: nil, recordError: false)
        let target = TerminalTarget(mac: mac, agent: agent)
        func current(_ turn: Bool) -> Bool {
            target.isCurrent(on: mac, offline: false, sameTurn: turn)
        }
        precondition(!current(true) && !current(false))
        mac.probeVersion = 1
        mac.capabilities = ["agentControls"]
        precondition(current(true) && !current(false))
        mac.capabilities?.insert("terminalV1")
        precondition(current(true) && current(false))
        mac.route = "vpn"
        precondition(!current(true) && !current(false))
        mac.route = nil
        mac.accountID = "another-login"
        precondition(!current(true) && !current(false))
        mac.accountID = nil
        mac.agents[0].interactiveReady = true
        precondition(!current(true) && current(false))
        mac.agents[0].interactiveReady = nil
        precondition(!target.isCurrent(on: mac, offline: true, sameTurn: false))
        mac.agents[0].changeSequence = 43
        precondition(!current(true) && current(false))
        mac.agents[0].controlReady = false
        precondition(!current(false))
        mac.agents = [agent]
        mac.probeVersion = 2
        precondition(!current(true) && !current(false))
    }

    static func refreshAfterAction() {
        for oldSuccess in [true, false] {
            var schedule = PollSchedule()
            let before = schedule.begin("mini", now: now, force: false)!
            let local = schedule.begin("", now: now, force: false)!
            schedule.invalidate("mini")
            let after = schedule.begin("mini", now: now.addingTimeInterval(1), force: true)!
            precondition(!schedule.finish("mini", ticket: before, success: oldSuccess, now: now.addingTimeInterval(2)))
            precondition(schedule.loading == ["mini", ""])
            precondition(schedule.finish("mini", ticket: after, success: true, now: now.addingTimeInterval(3)))
            precondition(schedule.finish("", ticket: local, success: true, now: now.addingTimeInterval(4)))
            precondition(schedule.loading.isEmpty)
        }
    }

    static func retries() {
        var schedule = PollSchedule()
        var time = now
        let id = "laptop"
        for delay: TimeInterval in [15, 30, 60, 120, 120] {
            let request = schedule.begin(id, now: time, force: false)!
            precondition(schedule.begin(id, now: time, force: true) == nil)
            precondition(schedule.finish(id, ticket: request, success: false, now: time))
            let local = schedule.begin("", now: time, force: false)!
            precondition(schedule.finish("", ticket: local, success: true, now: time))
            time.addTimeInterval(delay)
            precondition(schedule.begin(id, now: time.addingTimeInterval(-1), force: false) == nil)
        }
        let manual = schedule.begin(id, now: time.addingTimeInterval(-5), force: true)!
        schedule.remove(id)
        let fresh = schedule.begin(id, now: time, force: false)!
        precondition(!schedule.finish(id, ticket: manual, success: false, now: time))
        precondition(schedule.loading == [id])
        precondition(schedule.finish(id, ticket: fresh, success: true, now: time))
        precondition(schedule.loading.isEmpty)
        precondition(schedule.begin(id, now: time.addingTimeInterval(14), force: false) == nil)
        precondition(schedule.begin(id, now: time.addingTimeInterval(15), force: false) != nil)
        let readings = ["": now, id: now.addingTimeInterval(-45), "future": now.addingTimeInterval(1)]
        precondition(PollSchedule.stale(readings, now: now) == [id, "future"])
        let sleep = schedule.begin("sleep", now: now, force: true)!
        let wake = now.addingTimeInterval(90)
        let retry = schedule.begin("sleep", now: wake, force: true)!
        precondition(!schedule.finish("sleep", ticket: sleep, success: true, now: wake))
        precondition(schedule.finish("sleep", ticket: retry, success: true, now: wake))
        let paused = schedule.begin("paused", now: now, force: true)!
        precondition(!schedule.finish("paused", ticket: paused, success: true, now: wake))
        precondition(schedule.begin("paused", now: wake, force: false) != nil)
    }

    static func job(_ state: String, repo: String = "search", identity: String? = "copy", phase: String = "pr-open") -> Job {
        Job(id: "job", title: "Update exports", issue: "DEV-214", repo: repo, phase: phase,
            hold: "", home: "", lease: "other", ci: state, pr: 87, round: 1,
            prURL: nil, issueURL: "https://linear.app/demo/issue/DEV-214", record: nil, live: true, drift: nil, identity: identity, updatedAt: nil)
    }

    static func mac(_ name: String, _ status: String = "working", proof: String = "same",
                    ci: String = "pass", error: String? = nil, identity: String? = "copy", phase: String = "pr-open",
                    source: String = "live", kind: String? = nil, decision: OwnerDecision? = nil, revision: Int? = nil,
                    ownerStatus: String? = nil) -> Mac {
        let a = Agent(id: "w1:p1", name: "Carter", kind: "Claude", status: status,
                      workspace: "exports", proof: proof, job: "job", focused: false)
        var record = job(ci, identity: identity, phase: phase)
        record.escalation = kind
        record.revision = revision
        record.ownerDecision = decision
        record.ownerStatus = ownerStatus
        return Mac(id: name, host: name, chip: "", link: "", source: source, ram: 0, free: nil,
                   jobs: [record], agents: error == nil ? [a] : [],
                   projects: [], herdrError: error, recordError: false)
    }

    static func activity() {
        var a = mac("mini")
        a.agents[0].changeSequence = 5
        a.trackActivity(since: nil, now: now)
        let later = now.addingTimeInterval(20)
        var same = a
        same.agents[0].activityLabel = "Running checks"
        same.trackActivity(since: a, now: later)
        precondition(same.agents[0].observedSince == now)
        precondition(same.agents[0].activityDetail == "Running checks")
        same.agents[0].changeSequence = 7
        same.trackActivity(since: a, now: later)
        precondition(same.agents[0].observedSince == later)
        var other = mac("laptop")
        other.agents[0].changeSequence = 5
        other.trackActivity(since: a, now: later)
        precondition(other.agents[0].observedSince == later)
        precondition(Workload(a, offline: false)?.working == 1 && Workload(other, offline: true) == nil)
        let missing = mac("mini", ci: "fail", error: "Unavailable")
        precondition(Workload(missing, offline: false) == nil)
        let blocked = mac("mini", "blocked", ci: "fail")
        let blockedRow = Item.all(blocked)[1]
        let workingRow = Item.all(other)[1]
        precondition(AgentOrder.priority.precedes(blockedRow, workingRow))
        precondition(AgentOrder.recent.precedes(workingRow, blockedRow))
        precondition(Workload(blocked, offline: false)?.blocked == 1)
        var log = RecentActivity()
        log.observe(previous: nil, current: a, now: now)
        log.observe(previous: a, current: other, now: later)
        log.observe(previous: a, current: same, now: later)
        precondition(log.events.isEmpty)
        log.observe(previous: a, current: blocked, now: later)
        log.observe(previous: blocked, current: blocked, now: later)
        precondition(log.events.map(\.message) == ["CI failed", "Agent blocked"])
        let agent = log.events[1]
        precondition(agent.resolve(in: other) == nil && agent.resolve(in: blocked)?.isAgent == true)
        precondition(agent.resolve(in: mac("mini", proof: "replacement")) == nil)
        precondition(log.events[0].resolve(in: mac("mini", identity: "different")) == nil)
        log.observe(previous: blocked, current: missing, now: later)
        log.observe(previous: missing, current: blocked, now: later)
        precondition(log.events.count == 4 && log.events.first?.message == "Herdr available")
        log.observe(previous: missing, current: mac("mini", error: "Unavailable"), now: later)
        precondition(log.events.count == 5 && log.events.first?.message == "CI recovered")
        for _ in 0...RecentActivity.limit { log.connection("mini", online: false, now: later) }
        precondition(log.events.count == RecentActivity.limit)
        log.remove("mini")
        precondition(log.events.isEmpty)
    }

    static func independentAlerts() {
        func reading(_ status: String, proof: String = "abc") -> Mac {
            var snapshot = mac("cable")
            snapshot.capabilities = ["agentControls"]
            snapshot.probeVersion = 1
            snapshot.agents = [Agent(id: "w2:p1", name: "private name", kind: "codex", status: status,
                                     workspace: "private project", proof: proof, job: nil, focused: false,
                                     controlReady: true, activityLabel: "private label")]
            return snapshot
        }
        let running = reading("working")
        for state in ["done", "blocked"] {
            var result = reading(state)
            result.route = "vpn"
            let events = AgentAlert.changes(from: running, to: result)
            precondition(events.count == 1 && events[0].blocked == (state == "blocked"))
            let encoded = try! JSONEncoder().encode(events[0])
            precondition(!String(decoding: encoded, as: UTF8.self).contains("private"))
            precondition(events[0].resolve(in: result)?.agent?.id == "w2:p1")
            precondition(events[0].resolve(in: reading(state, proof: "replaced")) == nil)
            precondition(AgentAlert.changes(from: nil, to: result).isEmpty)
            precondition(AgentAlert.changes(from: result, to: reading(state)).isEmpty)
            precondition(AgentAlert.changes(from: reading("working", proof: "other"), to: result).isEmpty)
            precondition(AgentAlert.changes(from: running, to: mac("cable", state)).isEmpty)
            result.agents[0].controlReady = false
            precondition(AgentAlert.changes(from: running, to: result).isEmpty)
            precondition(events[0].resolve(in: result) == nil)
            result = reading(state)
            result.accountID = "different"
            precondition(AgentAlert.changes(from: running, to: result).isEmpty)
            precondition(events[0].resolve(in: result) == nil)
        }
    }

    static func decisionMac(_ id: String, key: String = "a", kind: String = "POLICY", state: String = "reply",
                            phase: String = "escalated", identity: String? = "copy", status: String = "idle") -> Mac {
        mac(id, status, identity: identity, phase: phase, kind: kind,
            decision: OwnerDecision(state: state, key: String(repeating: key, count: 64),
                                    thread: state == "reply" ? "fac70a11-8c65-483a-8ad6-c0863f0aa15c" : nil))
    }

    static func mirroredAlerts() {
        let mini = decisionMac("mini")
        let laptop = decisionMac("laptop")
        var log = RecentActivity()
        let first = log.observe(previous: mac("mini", "idle"), current: mini, now: now)
        let repeated = log.observe(previous: mac("laptop", "idle"), current: laptop, now: now.addingTimeInterval(2))
        precondition(first.count == 1 && repeated.isEmpty)
        precondition(log.events.count == 1, "Mirrored escalation was recorded twice")
        let other = decisionMac("laptop", key: "b", kind: "DEFECT")
        let conflicts = Item.combined([mini, other]).filter { !$0.isAgent }
        precondition(conflicts.count == 2 && conflicts.allSatisfy { $0.decisionConflict && !$0.attention })
        let scoped = Item.combined([mini, other], scope: "mini").filter { !$0.isAgent }
        precondition(scoped.count == 1 && scoped[0].decisionConflict && !scoped[0].attention)
        let home = mac("mini", phase: "escalated", kind: "POLICY", decision: mini.jobs[0].ownerDecision, revision: 4)
        let newer = mac("laptop", phase: "escalated", kind: "POLICY", revision: 5)
        precondition(!Item.combined([home, newer]).contains(where: \.attention))
        let same = mac("laptop", phase: "escalated", kind: "POLICY", revision: 4)
        precondition(Item.combined([home, same]).filter(\.attention).count == 1)
        for (status, count) in [("captured", 0), ("processing", 0), ("checking", 1), ("decision", 1)] {
            let peer = mac("laptop", phase: "escalated", kind: "POLICY", revision: 4, ownerStatus: status)
            for order in [[home, peer], [peer, home]] {
                precondition(Item.combined(order).filter(\.attention).count == count, status)
            }
            precondition(Item.combined([home, peer], scope: "mini").filter(\.attention).count == count, status)
        }
        precondition(log.confirmedDecisions(in: conflicts, enabled: true).isEmpty && log.hasPendingDecisions)
        let agreed = Item.combined([mini, laptop])
        precondition(log.confirmedDecisions(in: agreed, enabled: true).count == 1 && !log.hasPendingDecisions)
        precondition(log.confirmedDecisions(in: agreed, enabled: true).isEmpty)
        precondition(log.observe(previous: mac("laptop"), current: other, now: now.addingTimeInterval(3)).count == 1)
        precondition(log.observe(previous: mac("laptop"), current: laptop, now: now.addingTimeInterval(65)).isEmpty)
        let single = decisionMac("solo", identity: nil)
        precondition(log.observe(previous: mac("solo", identity: nil), current: single, now: now.addingTimeInterval(66)).count == 1)
        precondition(log.observe(previous: mac("solo", identity: nil), current: single, now: now.addingTimeInterval(67)).isEmpty)
        precondition(log.confirmedDecisions(in: Item.all(single), enabled: false).isEmpty && !log.hasPendingDecisions)
        precondition(JobEvent.changes(from: mac("mini", source: "loading"), to: mini).isEmpty)
        precondition(JobEvent.changes(from: mac("mini"), to: mac("mini", "done")).isEmpty)
        precondition(JobEvent.changes(from: mac("mini"), to: mac("mini", "blocked", ci: "fail")).isEmpty)
        precondition(JobEvent.changes(from: mini, to: mini).isEmpty)
        let recorded = decisionMac("mini", key: "c", state: "recorded")
        var pending = RecentActivity()
        pending.observe(previous: mac("mini"), current: mini, now: now)
        precondition(pending.confirmedDecisions(in: conflicts, enabled: true).isEmpty && pending.hasPendingDecisions)
        precondition(pending.confirmedDecisions(in: Item.all(recorded), enabled: true).isEmpty && !pending.hasPendingDecisions)
        precondition(JobEvent.changes(from: mini, to: recorded).isEmpty)
        precondition(!Item.all(recorded)[0].attention && Item.all(recorded)[0].reasons == ["Answer recorded"])
        for (state, label) in [("captured", "Reply captured"), ("checking", "Checking decision")] {
            let quiet = decisionMac("mini", key: "e", state: state)
            let row = Item.all(quiet)[0]
            precondition(!row.attention && row.decision?.isReply == false && row.reasons == [label])
            precondition(JobEvent.changes(from: mini, to: quiet).isEmpty)
        }
        let changed = decisionMac("mini", key: "b")
        precondition(JobEvent.changes(from: mini, to: changed).count == 1)
        let pr = decisionMac("mini", key: "d", phase: "pr-open", status: "working")
        precondition(Item.all(pr)[0].lane == .needs && Item.all(pr).filter(\.attention).count == 1)
        precondition(JobEvent.changes(from: mac("mini"), to: pr).count == 1)
        let terminal = decisionMac("mini", kind: "SENSITIVE", state: "terminal")
        precondition(Item.all(terminal)[0].attention)
        precondition(!Item.all(decisionMac("mini", kind: "SENSITIVE"))[0].attention)
        precondition(!Item.all(decisionMac("mini", state: "dialog"))[0].attention)
        precondition(!Item.all(decisionMac("mini", state: "checking"))[0].attention)
        let invalid = mac("mini", phase: "escalated", kind: "POLICY",
                          decision: OwnerDecision(state: "reply", key: String(repeating: "a", count: 64)))
        precondition(!Item.all(invalid)[0].attention)
        precondition(!Item.all(decisionMac("mini", state: "unexpected"))[0].attention)
        precondition(Item.combined([mini], disconnected: ["mini"]).allSatisfy { !$0.attention })
        let data = try! JSONEncoder().encode(first[0].target)
        let target = try! JSONDecoder().decode(JobReference.self, from: data)
        precondition(target.matches(Item.all(mini)[0]))
        precondition(!target.matches(Item.all(changed)[0]) && !target.matches(Item.all(recorded)[0]))
        precondition(!target.matches(Item.all(decisionMac("mini", identity: "reused"))[0]))
    }

    static func triage() {
        let failed = Item.all(mac("mini", "idle", ci: "fail"))[0]
        precondition(failed.attentionReasons == [.failedChecks] && failed.lane == .waiting && !failed.attention)
        let a = decisionMac("mini")
        let b = decisionMac("laptop")
        var row = Item.all(a)[0]
        let peer = Item.all(b)[0]
        precondition(row.attention && row.lane == .needs)
        precondition(RowSection.sections([row, failed], grouping: .priority).count == 2)
        precondition(row.matches(" MINI   claude #87 ") && row.matches("PR 87") && !row.matches("mini codex"))
        precondition(row.replacement(in: [peer]) == peer.id)
        precondition(row.replacement(in: [peer, Item.all(decisionMac("third"))[0]]) == nil)
        precondition(Item.all(a)[1].replacement(in: Item.all(b)) == nil)
        var marks = TriageMarks()
        marks.togglePin(row)
        precondition(marks.pinned(peer) && !marks.pinned(Item.all(b)[1]))
        let fallback = Item.all(mac("mini", identity: nil))[0]
        marks.togglePin(fallback)
        marks.forget("laptop")
        precondition(marks.pinned(fallback))
        marks.forget("mini")
        precondition(!marks.pinned(fallback))
        let until = now.addingTimeInterval(900)
        marks.snooze(row, until: until)
        precondition(marks.until(row, now: now) == until && marks.until(peer, now: now) == nil)
        precondition(marks.until(row, now: until) == nil)
        let busy = mac("mini", "working", ci: "fail", phase: "escalated", kind: "POLICY", decision: row.decision)
        marks.reconcile(busy, now: now)
        precondition(marks.until(Item.all(busy)[0], now: now) == until)
        marks.reconcile(decisionMac("mini", key: "b"), now: now)
        precondition(marks.until(row, now: now) == nil)
        marks.snooze(row, until: until)
        marks.reconcile(mac("mini", "blocked", ci: "fail"), now: now)
        precondition(marks.until(row, now: now) == nil)
        marks.snooze(row, until: until)
        marks.reconcile(mac("mini", "idle", proof: "new", ci: "fail"), now: now)
        precondition(marks.until(row, now: now) == nil)
        precondition(RowSection.sections([row, peer], grouping: .host).count == 2)
        precondition(RowSection.sections([row, peer], grouping: .repository).count == 1)
        precondition(RowSection.nextAttention(in: [row, peer], after: row.id, forward: false) == peer.id)
        row.snoozedUntil = until
        precondition(row.lane == .snoozed)
        precondition(RowSection.nextAttention(in: [row, peer], after: peer.id, forward: true) == peer.id)
        precondition(RowSection.sections([row, peer], grouping: .none).last?.title == "Snoozed")
        var offline = peer
        offline.offline = true
        let sections = RowSection.sections([offline, row], grouping: .none, separateOffline: true)
        precondition(sections.map(\.title) == ["Last seen", "Snoozed"])
        precondition(!offline.countsInBadge(.needs) && !row.countsInBadge(.needs))
        precondition(RowSection.nextAttention(in: [row, offline], after: row.id, forward: true) == nil)
    }
}
