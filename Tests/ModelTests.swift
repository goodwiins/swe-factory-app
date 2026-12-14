import Foundation

@main
struct ModelTests {
    static func reconciliation() {
        func job(_ n: Int, _ phase: String, live: Bool = false, repo: String = "",
                 key: String? = "copy", time: Int? = 10) -> Job {
            Job(id: "job-\(n)", title: "Same title", issue: "DEV-1", repo: repo, phase: phase,
                hold: "", home: "", lease: "", ci: "", pr: nil, round: nil, prURL: nil,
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
        let unsafe = try? Probe.run(.start("claude", "$HOME", "abc"), on: "work-laptop", script: probe)
        precondition(unsafe == nil)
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
        print("Swift probe, search, filters, cross-Mac identity and validation passed")
    }
}
