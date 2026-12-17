// Only this process can run the native probe. It never reads HTTP requests or stdin.
import Foundation

private struct Snapshot: Encodable {
    struct Host: Encodable {
        let id, name, state: String
        let seen: Int?
        let chip, memory, source: String?
        let free: Int?
        let herdrError, recordError: Bool
    }
    struct Worker: Encodable {
        let mac, name, runtime, status: String
        let activity, job: String?
    }
    struct Ticket: Encodable {
        let mac, id, title, issue, repo, phase, lane, activity, ci: String
        let reasons, workers, checks, waits: [String]
        let pr: Int?
        let round, prURL, issueURL, decisionGuide, questionURL: String?
        let live: Bool
    }
    let demo: Bool
    let hosts: [Host]
    var jobs = [Ticket]()
    var agents = [Worker]()

    // Project just the displayed fields. Never serialize a raw Mac, SSH destination,
    // control proof, terminal target, decision, or dashboard artifact.
    init(ids: [String], readings: [String: Mac], seen: [String: Date],
         failed: Set<String>, demo: Bool, now: Date) {
        self.demo = demo
        let offline = failed.union(PollSchedule.stale(seen, now: now))
        hosts = ids.map { id in
            let mac = readings[id]
            let state = offline.contains(id) ? "offline" : (mac == nil ? "connecting" : "online")
            return Host(id: id, name: mac?.host ?? "Mac \(id)", state: state,
                        seen: seen[id].map { Int($0.timeIntervalSince1970) },
                        chip: mac?.chip, memory: mac?.memory, source: mac?.sourceName,
                        free: mac?.free, herdrError: mac?.herdrError != nil,
                        recordError: mac?.recordError == true)
        }
        let rows = Item.combined(ids.compactMap { readings[$0] }, disconnected: offline)
        for row in rows {
            if row.isAgent, let a = row.agent {
                agents.append(Worker(mac: row.mac.id, name: a.name.isEmpty ? a.kind : a.name,
                                     runtime: a.kind, status: a.status, activity: a.activityDetail,
                                     job: a.job))
            } else if row.belongs(to: .queue), let j = row.job,
                      j.id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,120}/) != nil {
                jobs.append(Ticket(mac: row.mac.id, id: j.id, title: j.heading, issue: j.issue,
                                   repo: j.repo, phase: j.phaseName, lane: row.lane.rawValue,
                                   activity: row.activityLabel, ci: j.ci, reasons: row.reasons, workers: row.otherWorkers,
                                   checks: (j.checks ?? []).map { "\($0.label) · \($0.state)" },
                                   waits: (j.dependencies ?? []).map(\.job), pr: j.pr,
                                   round: j.roundLabel, prURL: j.prURL, issueURL: j.issueURL,
                                   decisionGuide: row.decision?.guidance,
                                   questionURL: row.decision?.isReply == true ? j.questionURL?.absoluteString : nil,
                                   live: j.live && row.mac.source == "live" && !row.offline))
            }
        }
    }
}

@main @MainActor
private final class Monitor {
    var ids = [String]()
    var readings = [String: Mac]()
    var seen = [String: Date]()
    var failed = Set<String>()
    var schedule = PollSchedule()
    var demo = false
    private var lastFrame = Data()
    private var lastWrite = Date.distantPast

    func publish() throws {
        let snapshot = Snapshot(ids: ids, readings: readings, seen: seen, failed: failed,
                                demo: demo, now: Date())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(snapshot)
        if data == lastFrame, (0..<10).contains(Date().timeIntervalSince(lastWrite)) { return }
        lastFrame = data
        lastWrite = Date()
        data.append(10)
        try FileHandle.standardOutput.write(contentsOf: data)
    }

    func poll(_ id: String, target: String, script: URL) {
        guard let ticket = schedule.begin(id, now: Date(), force: false) else { return }
        Task {
            let reading = await Task.detached {
                try? JSONDecoder().decode(Mac.self, from: Probe.run(.snapshot, on: target, script: script))
            }.value
            let now = Date()
            guard schedule.finish(id, ticket: ticket, success: reading != nil, now: now) else { return }
            if var mac = reading {
                mac.id = id
                readings[id] = mac
                seen[id] = now
                failed.remove(id)
            } else {
                failed.insert(id)
            }
        }
    }

    static func main() async throws {
        let monitor = Monitor()
        let args = Array(CommandLine.arguments.dropFirst())
        let targets = [""] + args
        if args == ["--demo"] {
            monitor.demo = true
            let data = try Data(contentsOf: URL(fileURLWithPath: ".build/web-example.json"))
            for (index, var mac) in try JSONDecoder().decode([Mac].self, from: data).enumerated() {
                mac.id = String(index + 1)
                monitor.ids.append(mac.id)
                monitor.readings[mac.id] = mac
            }
        } else {
            guard args.allSatisfy(Probe.valid), Set(args).count == args.count else {
                throw Failure("Invalid or duplicate SSH target")
            }
            monitor.ids = targets.indices.map { String($0 + 1) }
        }
        let script = URL(fileURLWithPath: "Sources/probe.py")
        while true {
            if monitor.demo {
                for id in monitor.ids { monitor.seen[id] = Date() }
            } else {
                for (id, target) in zip(monitor.ids, targets) {
                    monitor.poll(id, target: target, script: script)
                }
            }
            try monitor.publish()
            try await Task.sleep(for: .seconds(monitor.demo ? 10 : 3))
        }
    }
}
