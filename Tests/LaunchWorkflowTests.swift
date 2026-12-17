import Foundation

@main @MainActor
struct LaunchWorkflowTests {
    static let account = String(repeating: "a", count: 64)

    static func sample(_ id: String, _ project: String, state: String = "idle",
                       name: String = "sample", proof: String = "proof") -> Mac {
        let agent = Agent(id: "w1:p1", name: name, kind: "codex", status: state, workspace: name,
                          proof: proof, job: nil, focused: false, controlReady: true, changeSequence: 1,
                          launchPending: false, interactiveReady: state == "idle", sessionVerified: true)
        return Mac(id: id, host: "Sample", chip: "", link: "", source: "offline", ram: 0, free: nil,
                   jobs: [], agents: [agent], projects: [project], herdrError: nil, recordError: false,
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

    static func ownerHoldWithoutSession() {
        let mac = sample("", "catalog")
        var job = Job(id: "sample", title: "Review", issue: "", repo: "catalog", phase: "escalated",
                      hold: "owner", home: "Home", lease: "remote", ci: "", pr: nil, round: nil,
                      prURL: nil, issueURL: nil, record: nil, live: true, drift: nil, identity: nil, updatedAt: nil)
        func item(_ job: Job) -> Item {
            Item(mac: mac, job: job, agent: nil, isAgent: false, separateAlert: false, otherCopies: [])
        }
        precondition(item(job).ownerGuidance.contains("not verified"))
        job.leaseHost = "Studio"
        var reading = item(job)
        precondition(reading.ownerGuidance.contains("Studio") && !reading.ownerGuidance.contains("Home"))
        reading.offline = true
        precondition(!reading.ownerGuidance.contains("Studio"))
        reading.leaseReadings = [LeaseReading(mac: "a", state: "remote", owner: "Studio"),
                                 LeaseReading(mac: "b", state: "remote", owner: "Laptop")]
        precondition(reading.ownerGuidance.contains("disagree"))
    }

    static func main() async throws {
        ownerHoldWithoutSession()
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
