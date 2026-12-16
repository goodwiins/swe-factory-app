import Foundation

@main
struct ModelTests {
    static func launchRecovery() {
        let suite = "test.launch." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let launch = PendingLaunch(target: "sample", runtime: "codex", project: "demo")
        let first = "123456abcdef"
        defaults.set(first, forKey: "pending.sample.codex.demo")
        for _ in 0..<20 {
            let reopened = UserDefaults(suiteName: suite)!
            precondition(launch.begin(in: reopened) == first)
        }
        precondition(PendingLaunch(target: "other", runtime: "codex", project: "demo").pendingID(in: defaults) == nil)
        for reply in [["error": "Unconfirmed"], ["message": "Workspace exists"],
                      ["confirmedLaunch": "different"], ["confirmedLaunch": first, "error": "Conflict"]] {
            launch.finish(first, reply: reply, in: defaults)
            precondition(launch.begin(in: defaults) == first)
        }
        launch.finish(first, reply: ["confirmedLaunch": first], in: defaults)
        let second = launch.begin(in: defaults)
        precondition(second != first)
        launch.finish(first, reply: ["confirmedLaunch": first], in: defaults)
        precondition(launch.begin(in: defaults) == second)
        launch.finish(second, reply: ["confirmedLaunch": second, "taskUnconfirmed": "true"], in: defaults)
        precondition(launch.pendingID(in: defaults) == second)
        precondition(launch.replace(first, in: defaults) == nil)
        precondition(PendingLaunch.projects(on: "sample", runtime: "codex", in: defaults) == ["demo"])
        precondition(PendingLaunch.projects(on: "sample", runtime: "claude", in: defaults).isEmpty)
        let third = launch.replace(second, in: defaults)!
        precondition(third != second && launch.pendingID(in: defaults) == third)
        let recovery = Action.recover("codex", "demo", third, host: "Sample")
        precondition(recovery.arguments == ["input"] && recovery.input == ["recover", "codex", "demo", third, "Sample"])
    }

    static func reconciliation() {
        func job(_ n: Int, _ phase: String, live: Bool = false, repo: String = "",
                 key: String? = "copy", time: Int? = 10, home: String = "", lease: String = "") -> Job {
            Job(id: "job-\(n)", title: "Same title", issue: "DEV-1", repo: repo, phase: phase,
                hold: "", home: home, lease: lease, ci: "", pr: nil, round: nil, prURL: nil,
                issueURL: nil, record: nil, live: live, drift: nil,
                identity: key.map { "\($0)-\(n)" }, updatedAt: time)
        }
        func host(_ id: String, _ jobs: [Job], _ agents: [Agent] = []) -> Mac {
            Mac(id: id, host: id, chip: "", link: "", source: jobs.contains(where: \.live) ? "live" : "offline",
                ram: 0, free: nil, jobs: jobs, agents: agents, projects: [], herdrError: nil, recordError: false)
        }
        let local = host("", (0..<69).map { job($0, $0 < 38 ? "merged" : "review", live: true, repo: "demo") })
        let laptop = host("laptop", (0..<54).map { job($0, $0 < 19 ? "blocked" : "review") })
        let machines = [local, laptop]
        func count(_ items: [Item], _ section: SectionID) -> Int {
            items.filter { $0.belongs(to: section) }.count
        }
        precondition(count(machines.flatMap(Item.all), .queue) == 85)
        for order in [machines, [laptop, local]] {
            let result = Item.combined(order)
            precondition(count(result, .queue) == 31 && count(result, .history) == 38)
            precondition(count(result, .needs) == 0 && result.allSatisfy { $0.mac.id.isEmpty })
            precondition(result.filter { $0.otherCopies == ["laptop"] }.count == 54)
        }
        precondition(count(Item.all(laptop), .queue) == 54 && count(Item.all(laptop), .needs) == 19)
        precondition(Item.all(laptop).allSatisfy { $0.otherCopies.isEmpty })
        let old = host("old", [job(1, "blocked")])
        let newer = host("new", [job(1, "merged", time: 20)])
        for order in [[old, newer], [newer, old]] {
            precondition(Item.combined(order).map(\.mac.id) == ["new"])
        }
        let current = host("main", [job(1, "merged", live: true, repo: "demo")])
        let same = host("second", current.jobs)
        let home = host("studio", [job(1, "review", live: true, home: "studio", lease: "free")])
        let away = host("laptop", [job(1, "review", live: true, home: "studio", lease: "remote")])
        for order in [[home, away], [away, home]] {
            let grouped = Item.combined(order)
            precondition(grouped.count == 1 && grouped[0].mac.id == "studio")
            precondition(grouped[0].leaseReadings.map(\.state) == ["remote", "free"])
            precondition(Item.combined(order, disconnected: ["studio"]).first?.mac.id == "laptop")
        }
        var owned = job(1, "review", live: true, home: "studio", lease: "other")
        owned.leaseHost = "studio"
        let firstOwner = host("studio", [owned])
        owned.leaseHost = "laptop"
        let secondOwner = host("laptop", [owned])
        for order in [[firstOwner, secondOwner], [secondOwner, firstOwner]] {
            let conflict = Item.combined(order)
            precondition(conflict.count == 2 && conflict.allSatisfy { $0.ownerConflict && $0.belongs(to: .needs) })
            precondition(Item.combined(order, disconnected: ["studio"]).allSatisfy { !$0.ownerConflict })
        }
        for order in [[current, same], [same, current]] {
            precondition(Item.combined(order).map(\.mac.id) == ["main"])
        }
        let ambiguous = host("third", [job(1, "merged", repo: "other")])
        precondition(Item.combined([current, old, ambiguous]).count == 3)
        for other in [job(1, "review", live: true), job(1, "review", repo: "other"),
                      job(1, "review", key: nil), job(1, "review", key: "different"), job(2, "review")] {
            precondition(Item.combined([current, host("peer", [other])]).count == 2)
        }
        precondition(Item.combined([old, host("peer", [job(1, "merged")])]).count == 2)
        precondition(Item.combined([old, host("peer", [job(1, "merged", time: nil)])]).count == 2)
        let reconnected = host("peer", [job(1, "review", live: true)])
        for order in [[current, reconnected], [reconnected, current]] {
            precondition(Item.combined(order, disconnected: ["main"]).map(\.mac.id) == ["peer"])
            precondition(Item.combined(order).count == 2)
        }

        let agents = [true, false].map { linked in
            Agent(id: linked ? "w2:p1" : "w2:p2", name: "helper", kind: "Codex", status: "blocked",
                  workspace: "example", proof: "host-specific", job: linked ? "job-1" : nil, focused: false)
        }
        let peer = host("peer", old.jobs, agents)
        let result = Item.combined([current, peer])
        precondition(count(result, .queue) == 0 && count(result, .agents) == 2 && count(result, .blocked) == 2)
        let alerts = result.filter { $0.belongs(to: .needs) }
        precondition(alerts.count == 2 && alerts.allSatisfy { $0.isAgent && $0.mac.id == "peer" })
        precondition(count(Item.all(peer), .needs) == 2)
        precondition(count(Item.all(host("peer", current.jobs, agents)), .needs) == 2)

        func agent(_ status: String, _ proof: String = "same") -> Agent {
            Agent(id: "w3:p1", name: "review", kind: "Codex", status: status, workspace: "review",
                  proof: proof, job: "job-1", focused: false)
        }
        var first = job(1, "review", live: true, repo: "demo", time: 123)
        first.age = 80
        var other = job(2, "blocked", live: true, repo: "reader", time: 456)
        other.age = 390
        other.dependencies = [JobDependency(job: first.id, kind: "build")]
        let a = host("a", [first, other])
        var b = host("b", [first], [agent("working")])
        let rows = Item.combined([a, b]).filter { $0.belongs(to: .queue) }
        precondition(rows.count == 2 && rows[0].otherWorkers == ["b"] && rows[0].lane == .working)
        precondition(rows[1].lane == .needs && rows[1].reasons == ["Waiting on 1 job"])
        precondition(QueueFilter(activity: .working).apply(rows).map(\.job?.id) == [first.id])
        precondition(QueueFilter(repo: "reader", phase: "blocked").apply(rows).count == 1)
        precondition(QueueFilter(ci: "fail").apply(rows).isEmpty)
        for sort in [QueueOrder.attention, .recent, .oldest] {
            precondition(QueueFilter(order: sort).apply(rows).first?.job?.id == other.id)
        }
        precondition(QueueFilter(order: .newest).apply(rows).first?.job?.id == first.id)
        precondition(Item.combined([a,b], disconnected: ["b"]).first?.activity == .unknown)
        let lost = Item.combined([b], disconnected: ["b"])
        precondition(lost[0].activity == .offline && lost[0].lane == .unknown)
        precondition(Item.combined([b])[0].activity == .working)
        let t = Date()
        b.trackActivity(since: nil, now: t)
        var still = b
        still.trackActivity(since: b, now: t.addingTimeInterval(15))
        precondition(still.agents[0].observedSince == t)
        var done = host("b", [first], [agent("done")])
        done.trackActivity(since: b, now: t.addingTimeInterval(20))
        precondition(done.agents[0].observedSince != t)
        precondition(JobEvent.changes(from: b, to: done).map(\.message) == ["Agent finished"])
        precondition(JobEvent.changes(from: done, to: done).isEmpty)
        precondition(JobEvent.changes(from: nil, to: done).isEmpty)
        precondition(JobEvent.changes(from: b, to: host("b", [first], [agent("done","replaced")])).isEmpty)
        precondition(JobEvent.changes(from: b, to: host("b", [first], [agent("blocked")])).count == 1)
        let escalation = host("b", [job(1, "escalated", live: true, repo: "demo")])
        precondition(JobEvent.changes(from: b, to: escalation).map(\.message) == ["Decision needed"])
        precondition(JobEvent.changes(from: b, to: host("b", [job(1, "escalated", repo: "demo")])).isEmpty)
        precondition(JobEvent.changes(from: b, to: host("b", [job(1, "escalated", live: true, repo: "other")])).isEmpty)
    }

    static func main() throws {
        let args = CommandLine.arguments
        let probe = URL(fileURLWithPath: args[1])
        if args.count > 2 {
            for id in ["", args[2]] {
                let data = try Probe.run(.hardware, on: id, script: probe)
                print(String(decoding: data, as: UTF8.self))
            }
            return
        }
        for id in ["work-laptop", "dev@192.0.2.23", "mac.local"] { precondition(Probe.valid(id)) }
        for id in ["", "-t", "a b", "user@-host", "host;cmd", "a\nb"] { precondition(!Probe.valid(id)) }
        let task = "Don't expand $(uname);\nuse this literally."
        let launch = Action.start("claude", "demo", "0123456789ab", host: "Sample", checkout: "fixture", initial: task)
        precondition(launch.arguments == ["input"] && launch.input?.last == task)
        let inputReply = try Probe.run(launch, on: "", script: probe)
        let received = try JSONDecoder().decode([String].self, from: inputReply)
        precondition(received == launch.input)
        let proof = String(repeating: "a", count: 64)
        launchRecovery()
        let focus = Action.focus(host: "Sample's Mac", pane: "wA:p1", proof: proof)
        precondition(focus.arguments == ["input"])
        let focusData = try Probe.run(focus, on: "", script: probe)
        let focusRequest = try JSONDecoder().decode([String].self, from: focusData)
        precondition(focusRequest == ["focus", "Sample's Mac", "wA:p1", proof])
        let rename = Action.control("rename", host: "Sample", pane: "wA:p1", proof: proof,
                                    state: "idle", sequence: 42, value: "review")
        precondition(rename.arguments == ["input"] && rename.input?.suffix(3) == ["idle", "42", "review"])
        let localAttach = try Probe.attachment(on: "", host: "Sample", pane: "wA:p1", proof: proof, script: probe)
        precondition(localAttach.executable == "/usr/bin/python3" && localAttach.args.suffix(4) == ["attach", "Sample", "wA:p1", proof])
        let remoteAttach = try Probe.attachment(on: "work-laptop", host: "Sample's Mac", pane: "wA:p1", proof: proof, script: probe)
        precondition(remoteAttach.executable == "/usr/bin/ssh" && remoteAttach.args.contains("-tt") && remoteAttach.args.contains("StrictHostKeyChecking=yes"))
        precondition(remoteAttach.args.suffix(4) == ["attach", "'Sample'\\''s Mac'", "wA:p1", proof])
        let bound = try Probe.attachment(on: "vpn", host: "Sample", pane: "wA:p1", proof: proof,
                                         script: probe, account: proof)
        precondition(bound.args.suffix(6) == ["bound", proof, "attach", "'Sample'", "wA:p1", proof])
        precondition((try? Probe.attachment(on: "vpn", host: "Sample", pane: "wA:p1", proof: proof,
                                            script: probe, account: "bad")) == nil)
        precondition((try? Probe.attachment(on: "work-laptop", host: "Sample", pane: "wA:p1; exit", proof: proof, script: probe)) == nil)
        for job in ["A", "GOO-1234", "demo_1.2", String(repeating: "x", count: 121)] {
            _ = try Probe.run(.history(job), on: "", script: probe)
            _ = try Probe.run(.decision(job, "policy"), on: "", script: probe)
        }
        for bad in [Action.history("../bad"), .history("-bad"), .history(String(repeating: "x", count: 122)),
                    .decision("job/other", "policy"), .decision("2026-12-14-ok", "not allowed")] {
            let rejected = try? Probe.run(bad, on: "", script: probe)
            precondition(rejected == nil)
        }
        for option in ["-a", "-x", "PermitLocalCommand=no"] {
            precondition(Probe.sshOptions.contains(option) && remoteAttach.args.filter { $0 == option }.count == 1)
        }
        let slow = FileManager.default.temporaryDirectory.appendingPathComponent("factory-slow-\(UUID().uuidString).py")
        try Data("import time\ntime.sleep(30)\n".utf8).write(to: slow)
        defer { try? FileManager.default.removeItem(at: slow) }
        do {
            _ = try Probe.run(.snapshot, on: "", script: slow, timeout: 1)
            preconditionFailure("A reader that never answers must fail")
        } catch {
            precondition(error.localizedDescription.contains("did not answer"), error.localizedDescription)
        }
        let data = try Probe.run(.snapshot, on: "", script: probe)
        let local = try JSONDecoder().decode(Mac.self, from: data)
        var remote = local
        remote.id = "work-laptop"
        reconciliation()
        let all = Item.combined([local, remote])
        precondition(Set(all.map(\.id)).count == all.count)
        precondition(all.filter { $0.belongs(to: .queue) }.count == 6)
        precondition(all.filter { $0.belongs(to: .needs) }.count == 2)
        precondition(all.filter { $0.belongs(to: .prs) }.count == 2)
        precondition(all.filter { $0.belongs(to: .history) }.count == 2)
        precondition(all.filter { $0.belongs(to: .agents) }.count == 6)
        precondition(all.filter { $0.belongs(to: .blocked) }.count == 2)
        precondition(all.filter { $0.search.contains("DEV-204") && $0.agent != nil }.count == 4)
        print("Swift probe, search, job filters, board, offline activity, alerts and cross-Mac identity passed")
    }
}
