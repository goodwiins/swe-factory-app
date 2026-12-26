import Foundation

@main @MainActor
struct LaunchWorkflowTests {
    static let account = String(repeating: "a", count: 64)

    static func sample(_ id: String, _ project: String, state: String = "idle",
                       name: String = "sample", proof: String = "proof", jobs: [Job] = []) -> Mac {
        let agent = Agent(id: "w1:p1", name: name, kind: "codex", status: state, workspace: name,
                          proof: proof, job: nil, focused: false, controlReady: true, changeSequence: 1,
                          launchPending: false, interactiveReady: state == "idle", sessionVerified: true)
        return Mac(id: id, host: "Sample", chip: "", link: "", source: jobs.isEmpty ? "offline" : "live", ram: 0, free: nil,
                   jobs: jobs, agents: [agent], projects: [project], herdrError: nil, recordError: false,
                   probeVersion: 1, capabilities: ["agentControls"], checkouts: [project: "original"],
                   accountID: id.isEmpty ? account : String(repeating: "b", count: 64))
    }

    static func followUpDraftIdentity() async throws {
        let fleet = Fleet()
        let id = "laptop"
        let laptop = sample(id, "payments")
        func operation(_ mac: Mac) -> AgentOperation {
            AgentOperation(target: TerminalTarget(mac: mac, agent: mac.agents[0]), kind: .prompt)
        }
        let original = operation(laptop)
        let key = FollowUpKey(original.target)!
        let text = "Private unsent task " + UUID().uuidString
        fleet.targets = [id]
        fleet.machines = [id: laptop]
        fleet.updated[id] = Date()
        var calls = 0
        var response = ["outcome": "rejected", "error": "Changed"]
        fleet.transport = { action, route, account in
            guard let args = action.input else { throw Failure("Fixture stopped") }
            precondition(route == "vpn" && account == laptop.accountID)
            precondition(args.first == "prompt" && args.last == text && args[5] == "2")
            calls += 1
            return try JSONEncoder().encode(response)
        }
        let full = String(repeating: "é", count: 4096)
        precondition(original.problem(full) == nil && original.problem(full + "a") != nil)
        precondition(original.problem(" ") != nil && original.problem("\u{1b}") != nil)
        fleet.followUps.edit(text, for: key)
        fleet.errors[id] = "Offline"
        precondition(!fleet.sendOperation(original, value: text))
        fleet.errors[id] = nil
        var next = laptop
        next.route = "vpn"
        next.agents[0].changeSequence = 2
        fleet.machines[id] = next
        precondition(!fleet.sendOperation(original, value: text))
        let rename = AgentOperation(target: original.target, kind: .rename)
        for name in ["factory", "factory-2", "merge", "review", "fjob-sample"] {
            precondition(rename.problem(name)?.contains("reserves") == true)
        }
        precondition(rename.problem("review-notes") == nil && rename.problem("Notes") != nil)
        let current = operation(next)
        precondition(fleet.isCurrent(current) && FollowUpKey(current.target) == key)
        precondition(fleet.followUps.drafts[key] == text && calls == 0)
        var replacement = next
        replacement.accountID = account
        for other in [replacement, sample(id, "payments", proof: "another-session"), sample("", "payments")] {
            precondition(fleet.followUps.drafts[FollowUpKey(operation(other).target)!] == nil)
        }
        replacement.agents[0].sessionVerified = false
        precondition(FollowUpKey(operation(replacement).target) == nil)
        precondition(!String(describing: UserDefaults.standard.dictionaryRepresentation()).contains(text))

        func sendOnce() async {
            fleet.errors[id] = nil
            precondition(fleet.sendOperation(current, value: text))
            precondition(!fleet.sendOperation(current, value: text))
            while !fleet.acting.isEmpty || !fleet.loading.isEmpty { await Task.yield() }
        }
        await sendOnce()
        precondition(calls == 1 && fleet.followUps.drafts[key] == text)
        response = ["error": "Connection lost"]
        await sendOnce()
        precondition(calls == 2 && fleet.followUps.drafts.isEmpty)
        let uncertain = fleet.followUps.unconfirmed[key]!.first!
        precondition(uncertain.text == text)
        fleet.followUps.edit(text, for: key)
        response = ["outcome": "delivered"]
        await sendOnce()
        precondition(calls == 3 && fleet.followUps.drafts.isEmpty && fleet.followUps.unconfirmed[key]?.count == 1)
        fleet.followUps.discard(uncertain)
        precondition(fleet.followUps.unconfirmed.isEmpty)
        fleet.followUps.edit(text, for: key)
        fleet.followUps.receive(uncertain, reply: ["outcome": "uncertain"])
        fleet.followUps.forget(id)
        precondition(fleet.followUps.drafts.isEmpty && fleet.followUps.unconfirmed.isEmpty)
        print("Follow-up disconnect, turn review, pane reuse, login, rejection, unknown and delivery passed")
    }

    static func decisionWorkflow() async throws {
        func job(hold: String = "", url: String = "https://linear.app/demo/issue/DEV-34",
                 phase: String = "escalated") -> Job {
            Job(id: "sample", title: "Review", issue: "DEV-34", repo: "catalog", phase: phase,
                hold: hold, home: "Home", lease: "free", ci: "", pr: nil, round: nil,
                prURL: nil, issueURL: url, record: nil, live: true, drift: nil, identity: nil, updatedAt: nil,
                escalation: "POLICY", ownerDecision: OwnerDecision(state: "reply", key: account,
                    thread: "fac70a11-8c65-483a-8ad6-c0863f0aa15c"))
        }
        try await notificationRouting(job())
        let held = Item.all(sample("laptop", "catalog", jobs: [job(hold: "paused")]))[0]
        precondition(!held.attention && held.ownerGuidance?.contains("No reply requested") == true)
        precondition(job(url: "https://linear.app/demo/issue/DEV-35").questionURL == nil)
        precondition(job(url: "https://linear.app@elsewhere.test/demo/issue/DEV-34").questionURL == nil)
        let mac = sample("laptop", "catalog", jobs: [job()])
        var row = Item.all(mac)[0]
        precondition(row.attention && row.ownerGuidance?.contains("Reply") == true)
        let fleet = Fleet()
        fleet.targets = [mac.id]
        fleet.machines[mac.id] = mac
        fleet.updated[mac.id] = Date()
        var count = 0
        fleet.transport = { action, destination, accountID in
            count += 1
            precondition(action.arguments == ["question", "sample", account])
            precondition(action.input == nil && destination == mac.id && accountID == mac.accountID)
            return try JSONSerialization.data(withJSONObject: ["state": "reply", "key": account,
                "thread": "fac70a11-8c65-483a-8ad6-c0863f0aa15c"])
        }
        let destination = try await fleet.verifiedQuestion(for: row)
        precondition(destination.absoluteString == "https://linear.app/demo/issue/DEV-34#comment-fac70a11-8c65-483a-8ad6-c0863f0aa15c")
        var answered = job()
        answered.ownerDecision = OwnerDecision(state: "recorded", key: account)
        fleet.machines[mac.id] = sample(mac.id, "catalog", jobs: [answered])
        do {
            _ = try await fleet.verifiedQuestion(for: row)
            preconditionFailure("Opened a stale question")
        } catch {}
        precondition(count == 2)
        for (status, text) in [("captured", "verifying"), ("processing", "has your answer"),
                               ("checking", "is checking"), ("decision", "hasn’t confirmed")] {
            var pending = job()
            pending.ownerDecision = nil
            pending.ownerStatus = status
            let quiet = Item.all(sample(mac.id, "catalog", jobs: [pending]))[0]
            precondition(!quiet.attention && quiet.ownerGuidance?.contains(text) == true)
            var review = job(phase: "pr-open")
            review.ownerDecision = nil
            review.ownerStatus = status
            let progress = Item.all(sample(mac.id, "catalog", jobs: [review]))[0]
            precondition(!progress.attention)
            precondition(status == "decision" ? progress.ownerGuidance == nil
                         : progress.ownerGuidance?.contains(text) == true)
        }
        row.offline = true
        precondition(row.decision == nil && !row.attention)
        row.leaseReadings = [LeaseReading(mac: "a", state: "remote", owner: "Studio"),
                             LeaseReading(mac: "b", state: "remote", owner: "Laptop")]
        precondition(row.ownerGuidance?.contains("disagree") == true)
        print("Owner decisions, thread routing, stale-link rejection and quiet holds passed")
    }

    static func notificationRouting(_ job: Job) async throws {
        let host = "sample-laptop"
        let laptop = sample(host, "catalog", state: "done")
        let alert = AgentAlert.changes(from: sample(host, "catalog", state: "working"), to: laptop)[0]
        // Keep the fixture's verified account in this process only.
        UserDefaults.standard.register(defaults: ["VerifiedAccounts": [host: laptop.accountID!]])
        for scenario in ["current", "reused", "vanished", "failed", "job", "removed",
                         "jobThenAgent", "recentJob", "recentMac", "recentUnavailable", "section"] {
            let fleet = Fleet()
            fleet.alertsEnabled = false
            fleet.agentAlertsEnabled = false
            fleet.targets = ["", host]
            fleet.machines = ["": sample("", "catalog", state: "done", jobs: [job]), host: laptop]
            fleet.updated = ["": Date(), host: Date()]
            var polls = 0
            fleet.transport = { action, route, _ in
                guard case .snapshot = action, route == host else { throw Failure("Unexpected request") }
                polls += 1
                if scenario == "failed" { throw Failure("Disconnected") }
                let agent: [String: Any] = ["id": "w1:p1", "name": "sample", "kind": "codex", "status": "done",
                                            "workspace": "sample", "proof": scenario == "reused" ? "other" : "proof",
                                            "focused": false, "controlReady": true]
                return try JSONSerialization.data(withJSONObject: [
                    "host": "Sample", "chip": "", "link": "", "source": "live", "ram": 0, "jobs": [],
                    "agents": scenario == "vanished" ? [] : [agent], "projects": ["catalog"],
                    "recordError": false, "accountID": laptop.accountID!, "probeVersion": 1,
                    "capabilities": ["agentControls"]
                ])
            }
            let reference = JobReference(job, decisionKey: account)
            if scenario == "jobThenAgent" {
                fleet.reveal(job.id, on: "", verifying: reference)
                precondition(fleet.selection == "/job/" + job.id)
            }
            fleet.inspectAgent(alert, on: host)
            precondition(fleet.loading == [host])
            precondition(fleet.selection == (scenario == "jobThenAgent" ? "/job/" + job.id : nil))
            // Both clicks happen before the first poll can complete.
            if scenario == "removed" { fleet.inspectAgent(alert, on: "removed") }
            if scenario == "job" {
                fleet.reveal(job.id, on: "", verifying: reference)
                precondition(fleet.selection == "/job/" + job.id)
            }
            if scenario.hasPrefix("recent") {
                let subject: RecentChange.Subject = scenario == "recentMac" ? .mac : .job(reference)
                fleet.inspect(RecentChange(host: scenario == "recentUnavailable" ? host : "",
                                           subject: subject, name: "Sample", message: "Updated", at: Date()))
            }
            if scenario == "section" { fleet.select(.history) }
            while !fleet.loading.isEmpty { await Task.yield() }
            precondition(polls == 1)
            if scenario == "current" || scenario == "jobThenAgent" {
                precondition(fleet.scope == host && fleet.selection == host + "/agent/w1:p1")
            } else if scenario == "job" || scenario == "recentJob" {
                precondition(fleet.scope == "" && fleet.selection == "/job/" + job.id,
                             "Older poll replaced the selected job")
            } else if scenario == "recentMac" {
                precondition(fleet.scope == "" && fleet.page == .machines && fleet.selection == nil)
            } else if scenario == "section" {
                precondition(fleet.page == .history && fleet.selection == nil)
            } else {
                precondition(fleet.selection == nil && fleet.scope == nil && fleet.notice != nil,
                             "Unexpected agent opened after \(scenario)")
            }
        }
        print("Fresh agent alert routing and stale targets passed")
    }

    static func main() async throws {
        try await decisionWorkflow()
        try await followUpDraftIdentity()
        let suite = "test.launch.workflow." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("123456abcdef", forKey: "pending.laptop.claude.removed")
        let fleet = Fleet()
        fleet.launches = LaunchStore(defaults: defaults)
        let local = sample("", "catalog")
        let laptop = sample("laptop", "payments")
        fleet.targets = ["", "laptop"]
        precondition(fleet.alternateSetupReason(for: "laptop")?.contains("refresh") == true)
        do {
            try await fleet.verifyAlternate("laptop-vpn", for: "laptop")
            preconditionFailure("An unpaired laptop must establish its identity first")
        } catch {}
        fleet.machines = ["": local, "laptop": laptop]
        precondition(fleet.alternateSetupReason(for: "laptop") == nil)
        fleet.updated = ["": Date(), "laptop": Date()]
        fleet.scope = "laptop"
        fleet.scope = nil
        fleet.selection = "laptop/agent/w1:p1"
        precondition(fleet.preferredLaunchTarget() == "laptop")
        fleet.errors["laptop"] = "Offline"
        precondition(fleet.preferredLaunchTarget() == nil)
        precondition(fleet.alternateSetupReason(for: "laptop") != nil)
        fleet.selection = "laptop/agent/removed"
        precondition(fleet.preferredLaunchTarget() == nil)
        fleet.errors["laptop"] = nil
        let legacy = fleet.launches.records.first!
        precondition(legacy.launch.runtime == "claude" && fleet.lookupProblem(legacy) == nil)
        precondition(LaunchDestination(laptop, project: legacy.launch.project, runtime: "claude") == nil)
        fleet.errors["laptop"] = "Disconnected"
        precondition(fleet.lookupProblem(legacy)?.contains("Refresh") == true)
        fleet.errors["laptop"] = nil
        let a = LaunchDestination(local, project: "catalog", runtime: "codex")!
        let b = LaunchDestination(laptop, project: "payments", runtime: "codex")!
        let c = LaunchDestination(laptop, project: "payments", runtime: "claude")!
        let task = "Run the catalog migration only on Studio."
        fleet.launches.edit(task, at: a)
        var requests = [[String]]()
        fleet.transport = { action, address, account in
            guard let args = action.input else { throw Failure("No polling in fixture") }
            precondition(address == "laptop" && account == laptop.accountID)
            requests.append(args)
            return try JSONEncoder().encode(["outcome": "rejected", "launchID": args[3], "error": "Moved"])
        }
        precondition(!fleet.submit(a, current: b, displayed: task))
        precondition(!fleet.submit(b, current: b, displayed: task))
        precondition(fleet.launches.drafts[b] == nil && fleet.launches.drafts[a] == task && requests.isEmpty)
        precondition(fleet.launches.move(from: a, to: b))
        precondition(!fleet.submit(b, current: c, displayed: task))
        fleet.machines["laptop"]?.checkouts = ["payments": "moved"]
        precondition(!fleet.submit(b, current: b, displayed: task))
        fleet.machines["laptop"] = laptop
        precondition(fleet.submit(b, current: b, displayed: task))
        precondition(!fleet.submit(b, current: b, displayed: task))
        fleet.selectFirstIfNeeded(["laptop/agent/other"])
        precondition(fleet.selection == nil)
        let first = fleet.launches.active(b.launch)!
        while !fleet.acting.isEmpty || !fleet.loading.isEmpty { await Task.yield() }
        precondition(requests == [["start", "codex", "payments", first.id, "Sample", "original", task]])
        precondition(fleet.launches.active(b.launch) == nil && fleet.launches.drafts[b] == task)

        fleet.errors["laptop"] = nil
        let second = fleet.launches.begin(b)!
        fleet.receiveLaunch(LaunchRequest(record: first, destination: b),
                            reply: ["launchID": first.id, "outcome": "rejected", "error": "late"], from: laptop)
        precondition(fleet.launches.active(b.launch) == second)
        let ref = AgentReference(pane: "w1:p1", proof: "proof")
        let found = ["launchID": second.id, "confirmedLaunch": second.id, "outcome": "existing",
                     "pane": ref.pane, "proof": ref.proof]
        let ready = sample("laptop", "payments", name: second.name)
        fleet.machines["laptop"] = ready
        fleet.receiveLaunch(LaunchRequest(record: second), reply: found, from: ready)
        precondition(fleet.launches.checks[second.id] == ref)
        fleet.machines["laptop"] = sample("laptop", "payments", state: "blocked", name: second.name)
        fleet.checkLaunch(second, opening: ref)
        fleet.receiveLaunch(LaunchRequest(record: second, opening: ref), reply: found, from: ready)
        precondition(fleet.launches.active(b.launch) == second && requests.count == 1)
        precondition(fleet.launches.submitted[second.id] == task)
        let blocked = sample("laptop", "payments", state: "blocked", name: second.name)
        fleet.receiveLaunch(LaunchRequest(record: second),
                            reply: ["launchID": second.id, "outcome": "blocked", "pane": ref.pane, "proof": ref.proof],
                            from: blocked)
        precondition(fleet.launches.checks[second.id] == nil && fleet.launches.inspections[second.id] == ref)
        let locked = TerminalTarget(mac: blocked, agent: blocked.agents[0])
        precondition(!locked.isCurrent(on: blocked, offline: false, sameTurn: false))
        precondition(!fleet.sendOperation(AgentOperation(target: locked, kind: .prompt), value: "No input"))
        fleet.machines["laptop"]?.agents.append(blocked.agents[0])
        precondition(!fleet.inspectBlocked(second, reference: ref))
        fleet.machines["laptop"] = blocked
        for _ in 0..<2 {
            fleet.selection = nil
            precondition(fleet.inspectBlocked(second, reference: ref))
            precondition(fleet.selection == "laptop/agent/w1:p1")
        }
        precondition(fleet.launches.active(b.launch) == second && requests.count == 1)
        fleet.selection = nil
        fleet.launches.setAside(second)
        precondition(fleet.launches.active(b.launch) == nil)
        precondition(LaunchStore(defaults: defaults).records.contains { $0.id == second.id })
        let third = fleet.launches.begin(b)!
        fleet.receiveLaunch(LaunchRequest(record: third, destination: b),
                            reply: ["launchID": third.id, "outcome": "created", "confirmedLaunch": third.id],
                            from: laptop)
        fleet.selectFirstIfNeeded(["laptop/agent/other"])
        precondition(fleet.selection == nil)
        fleet.revealCreated(on: sample("laptop", "payments", name: third.name))
        precondition(fleet.selection == "laptop/agent/w1:p1")
        fleet.launches.forget("laptop")
        precondition(fleet.launches.submitted.isEmpty && fleet.launches.checks.isEmpty)
        print("Launch target, intercepted submit, rejection, late reply and blocked recovery passed")
    }
}
