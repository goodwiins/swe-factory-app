import Foundation
import os

struct Job: Decodable, Identifiable {
    let id, title, issue, repo, phase, hold, home, lease, ci: String
    let pr, round: Int?
    let prURL, issueURL, record: String?
    let live: Bool
    let drift: Bool?
    let identity: String?
    let updatedAt: Int?
    var revision: Int?
    var maxRounds, age, cacheAge, heartbeat, moreChecks: Int?
    var leaseHost, escalation: String?
    var ownerDecision: OwnerDecision?
    var ownerStatus: String?
    var dependencies: [JobDependency]?
    var checks: [CheckRun]?
    var finished: Bool { ["closed", "merged", "abandoned"].contains(phase) }
    var heading: String { title.isEmpty ? id : title }
    var phaseName: String { phase == "pr-open" ? "PR open" : phase.capitalized }

    // One whole record must cover all evidence from the other copy. This is
    // asymmetric: missing checks must never displace a reported CI failure.
    func covers(_ other: Job, bothOnline: Bool) -> Bool {
        let fresh = bothOnline && live && other.live
        let remoteView = fresh && !home.isEmpty && lease == "free" && other.lease == "remote"
        let noChecks = fresh && pr != nil && other.ci.isEmpty && (other.checks ?? []).isEmpty
            && (other.moreChecks ?? 0) == 0 && !ci.isEmpty
        return (other.ownerDecision == nil || ownerDecision == other.ownerDecision) &&
            phase == other.phase && round == other.round && home == other.home && hold == other.hold &&
            (ci == other.ci || noChecks) && pr == other.pr && (lease == other.lease || remoteView) &&
            drift == other.drift && reasons.filter { !noChecks || $0 != .failedChecks } == other.reasons
    }
}

struct Agent: Decodable, Identifiable {
    let id, name, kind, status, workspace, proof: String
    let job: String?
    let focused: Bool
    var controlReady: Bool? = nil
    var managed: Bool? = nil
    var observedSince: Date?
    var activityLabel: String?
    var changeSequence: UInt64?
    var launchPending: Bool?
    var interactiveReady: Bool?
    var sessionVerified: Bool?
    var canPrompt: Bool {
        job == nil && controlReady == true && launchPending != true && interactiveReady == true
            && ["idle", "done"].contains(status)
    }
    var heading: String { name.isEmpty ? "\(kind) · \(id)" : name }
}

struct Mac: Decodable, Identifiable {
    var id = ""
    let host, chip, link, source: String
    let ram: Int64
    let free: Int?
    let jobs: [Job]
    var agents: [Agent]
    let projects: [String]
    let herdrError: String?
    let recordError: Bool
    var probeVersion: Int? = nil
    var capabilities: Set<String>? = nil
    var checkouts: [String: String]? = nil
    var accountID: String? = nil
    // The configured primary stays the logical Mac ID across route switches.
    var route: String? = nil
    var destination: String { route ?? id }
    enum CodingKeys: String, CodingKey {
        case host, chip, link, ram, free, source, jobs, agents, projects, herdrError, recordError
        case probeVersion, capabilities, checkouts, accountID
    }
    func supports(_ capability: String) -> Bool {
        probeVersion == 1 && capabilities?.contains(capability) == true && herdrError == nil && !recordError
    }
    var name: String { id.isEmpty ? host : id }
    var memory: String { ram == 0 ? "RAM unknown" : "\(ram / 1_073_741_824) GB" }
    var sourceName: String {
        switch source {
        case "live": "Dashboard · live"
        case "cache": "Dashboard · cached"
        case "loading": "Dashboard · refreshing"
        default: "Local cache · dashboard offline"
        }
    }
}

struct TerminalTarget: Identifiable {
    let id = UUID()
    let mac: Mac
    let agent: Agent

    func isCurrent(on current: Mac?, offline: Bool, sameTurn: Bool) -> Bool {
        guard !offline, let current, current.id == mac.id, current.host == mac.host,
              current.accountID == mac.accountID, current.destination == mac.destination,
              current.supports(sameTurn ? "agentControls" : "terminalV1") else { return false }
        return current.agents.contains { candidate in
            candidate.id == agent.id && candidate.proof == agent.proof && candidate.job == nil
                && candidate.controlReady == true && candidate.launchPending != true
                && ["idle", "done", "working"].contains(candidate.status)
                && (!sameTurn || candidate.sameObservation(as: agent))
        }
    }
}

enum SectionID: String, CaseIterable, Identifiable {
    case queue = "Active jobs", needs = "Needs you", prs = "Pull requests", history = "Finished"
    case agents = "All agents", blocked = "Blocked", machines = "Macs"
    var id: Self { self }
    var icon: String {
        switch self {
        case .queue: "tray.full"
        case .needs: "hand.raised"
        case .prs: "arrow.triangle.pull"
        case .history: "checkmark.circle"
        case .agents: "terminal"
        case .blocked: "pause.circle"
        case .machines: "desktopcomputer"
        }
    }
    var showsAgents: Bool { self == .agents || self == .blocked }
}

struct LeaseReading {
    let mac, state, owner: String
}

struct Item: Identifiable {
    let mac: Mac
    let job: Job?
    let agent: Agent?
    let isAgent: Bool
    let otherCopies: [String]
    var offline = false
    var otherWorkers: [String] = []
    var leaseReadings: [LeaseReading] = []
    var ownerConflict: Bool {
        Set(leaseReadings.map(\.owner).filter { !$0.isEmpty }).count > 1
    }
    var pinned = false
    var snoozedUntil: Date?
    var id: String { mac.id + (isAgent ? "/agent/" + (agent?.id ?? "") : "/job/" + (job?.id ?? "")) }
    var decisionConflict = false
    var decision: OwnerDecision? {
        guard !offline, !ownerConflict, !decisionConflict, mac.source == "live" else { return nil }
        return job?.currentDecision
    }
    var attention: Bool { !isAgent && decision?.needsOwner == true }
    var heading: String { isAgent ? agent?.heading ?? "" : job?.heading ?? "" }
    var search: String {
        [mac.name, job?.title, job?.id, job?.repo, job?.issue, job?.phase,
         job?.pr.map { "#\($0)" }, agent?.kind, agent?.name, agent?.workspace, agent?.status]
            .compactMap { $0 }.joined(separator: " ") + " " + searchDetails
    }

    func belongs(to section: SectionID) -> Bool {
        if isAgent {
            return section == .agents || (section == .blocked && agent?.status == "blocked")
        }
        guard let job else { return false }
        switch section {
        case .queue: return !job.finished
        case .needs: return attention && !job.finished
        case .prs: return !job.finished && job.pr != nil
        case .history: return job.finished
        default: return false
        }
    }

    static func combined(_ macs: [Mac], disconnected: Set<String> = [], scope: String? = nil) -> [Item] {
        let rows = reconciled(macs, disconnected: disconnected, scope: scope)
        return rows.map { row in
            var item = row
            item.offline = disconnected.contains(item.mac.id)
            // The selected Factory record and the working Herdr pane may live on different Macs.
            if !item.isAgent, let job = item.job, let identity = job.identity, !item.otherCopies.isEmpty {
                item.otherWorkers = macs.compactMap { peer in
                    guard peer.id != item.mac.id, item.otherCopies.contains(peer.name), !disconnected.contains(peer.id),
                          peer.herdrError == nil, peer.jobs.contains(where: { $0.identity == identity && $0.id == job.id }),
                          peer.agents.contains(where: { $0.job == job.id && $0.status == "working" }) else { return nil }
                    return peer.id
                }
            }
            return item
        }
    }

    private static func reconciled(_ macs: [Mac], disconnected: Set<String>, scope: String?) -> [Item] {
        let visible = macs.filter { scope == nil || $0.id == scope }
        guard macs.count > 1 else { return visible.flatMap(all) }
        // The probe hashes the complete job identity. Never group by a label,
        // ticket, or repo alone. Recompute from snapshots on every refresh.
        typealias Copy = (host: String, name: String, job: Job)
        var groups: [String: [Copy]] = [:]
        for mac in macs {
            for job in mac.jobs {
                guard let key = job.identity, !key.isEmpty else { continue }
                groups[key, default: []].append((mac.id, mac.name, job))
            }
        }
        var hidden: [String: Set<String>] = [:]
        var others: [String: [String]] = [:]
        var readings: [String: [LeaseReading]] = [:]
        var conflicts = Set<String>()
        for (key, copies) in groups where copies.count > 1 {
            let repos = Set(copies.map { $0.job.repo }.filter { !$0.isEmpty })
            guard repos.count <= 1 else { continue }
            // A retained reading after an SSH failure can still carry live=true.
            var best = copies.filter { $0.job.live && !disconnected.contains($0.host) }
            if best.isEmpty {
                let times = copies.compactMap { $0.job.updatedAt }
                if times.count == copies.count, let latest = times.max() {
                    best = copies.filter { $0.job.updatedAt == latest }
                } else {
                    best = copies
                }
            }
            if best.count > 1 && best.allSatisfy({ $0.job.live && !disconnected.contains($0.host) }) {
                readings[key] = best.sorted { $0.host < $1.host }.map {
                    LeaseReading(mac: $0.name, state: $0.job.lease, owner: $0.job.leaseHost ?? "")
                }
            }
            let owners = Set(best.compactMap { $0.job.leaseHost }.filter { !$0.isEmpty })
            // A second dashboard may not have the receipt, but a different
            // live phase, question or reply must withhold the call to action.
            if let first = best.first(where: { $0.job.ownerDecision != nil })?.job, best.contains(where: { copy in
                let peer = copy.job
                // Only the home Mac may have a question receipt. A newer
                // shared record elsewhere may already contain an answer.
                if peer.ownerDecision == nil, let rev = first.revision, let newer = peer.revision, newer > rev {
                    return true
                }
                // The home Mac may still show the question after another Mac has read
                // the answer. "checking" can last on a Mac without the receipt.
                if peer.ownerDecision == nil, first.ownerDecision?.needsOwner == true,
                   ["captured", "processing"].contains(peer.ownerStatus ?? "") {
                    return true
                }
                return peer.phase != first.phase || peer.round != first.round || peer.pr != first.pr ||
                    peer.home != first.home || peer.hold != first.hold ||
                    (peer.ownerDecision != nil && peer.ownerDecision != first.ownerDecision)
            }) { conflicts.insert(key) }
            // Filtering to one Mac must preserve evidence that another Mac disagrees.
            if scope != nil { continue }
            let complete = best.sorted { $0.host < $1.host }.first { candidate in
                owners.count <= 1 && best.allSatisfy { other in
                    candidate.job.covers(other.job, bothOnline: !disconnected.contains(candidate.host)
                        && !disconnected.contains(other.host))
                }
            }
            let keep = complete.map { [$0.host] } ?? best.map(\.host)
            for copy in copies where !keep.contains(copy.host) {
                hidden[copy.host, default: []].insert(copy.job.id)
                others[key, default: []].append(copy.name)
            }
        }
        return visible.flatMap { rows(for: $0, excluding: hidden[$0.id] ?? [], others: others, readings: readings) }
            .map { row in
                var item = row
                item.decisionConflict = conflicts.contains(row.job?.identity ?? "")
                return item
            }
    }

    static func all(_ mac: Mac) -> [Item] {
        rows(for: mac, excluding: [], others: [:])
    }

    private static func rows(for mac: Mac, excluding hidden: Set<String>, others: [String: [String]],
                             readings: [String: [LeaseReading]] = [:]) -> [Item] {
        let jobs = mac.jobs.compactMap { job -> Item? in
            guard !hidden.contains(job.id) else { return nil }
            return Item(mac: mac, job: job, agent: mac.agents.first { $0.job == job.id }, isAgent: false,
                        otherCopies: others[job.identity ?? ""]?.sorted() ?? [],
                        leaseReadings: readings[job.identity ?? ""] ?? [])
        }
        let agents = mac.agents.map { a in
            // Keep focus proofs on the Mac that owns the pane.
            let linked = mac.jobs.first { $0.id == a.job }
            return Item(mac: mac, job: linked, agent: a, isAgent: true,
                        otherCopies: [],
                        leaseReadings: readings[linked?.identity ?? ""] ?? [])
        }
        return jobs + agents
    }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct AgentReference: Codable, Hashable {
    let pane, proof: String

    func resolve(in mac: Mac) -> Item? {
        guard mac.supports("agentControls") else { return nil }
        return Item.all(mac).first { item in
            item.isAgent && item.agent?.id == pane && item.agent?.proof == proof
                && item.agent?.controlReady == true && item.agent?.job == nil
        }
    }
}

enum Action: Sendable {
    case snapshot, hardware, history(String), decision(String, String, String), question(String, String)
    case focus(host: String, pane: String, proof: String)
    case start(String, String, String, host: String, checkout: String, initial: String)
    case recover(String, String, String, host: String)
    case control(String, host: String, pane: String, proof: String, state: String, sequence: UInt64?, value: String)

    var input: [String]? {
        switch self {
        case .focus(let host, let pane, let proof): ["focus", host, pane, proof]
        case .start(let kind, let repo, let nonce, let host, let checkout, let initial):
            ["start", kind, repo, nonce, host, checkout, initial]
        case .recover(let kind, let repo, let nonce, let host): ["recover", kind, repo, nonce, host]
        case .control(let action, let host, let pane, let proof, let state, let sequence, let value):
            [action, host, pane, proof, state, sequence.map(String.init) ?? "", value]
        default: nil
        }
    }

    var arguments: [String] {
        switch self {
        case .snapshot: ["snapshot"]
        case .hardware: ["hardware"]
        case .history(let job): ["history", job]
        case .decision(let job, let kind, let key): ["decision", job, kind, key]
        case .question(let job, let key): ["question", job, key]
        case .focus, .start, .recover, .control: ["input"]
        }
    }
}

struct Probe {
    // SSH joins remote command arguments with spaces. No raw user text, labels
    // or paths belong in the remote command. The destination is a separate argv.
    static func valid(_ target: String) -> Bool {
        target.count <= 150 && target.wholeMatch(of: /(?:[A-Za-z0-9_][A-Za-z0-9_.-]*@)?[A-Za-z0-9][A-Za-z0-9_.-]*/) != nil
    }

    static let sshOptions = ["-a", "-x", "-o", "PermitLocalCommand=no",
                             "-S", "none", "-o", "ConnectTimeout=5", "-o", "BatchMode=yes",
                             "-o", "StrictHostKeyChecking=yes", "-o", "ClearAllForwardings=yes",
                             "-o", "ForwardAgent=no", "-o", "ServerAliveInterval=5", "-o", "ServerAliveCountMax=2"]

    static func remoteReader(_ script: URL) throws -> [String] {
        let encoded = try Data(contentsOf: script).base64EncodedString()
        return ["/usr/bin/python3", "-ISB", "-c",
                "'import base64; exec(compile(base64.b64decode(\"\(encoded)\"), \"probe.py\", \"exec\"))'"]
    }

    private static func binding(_ account: String?) throws -> [String] {
        guard let account else { return [] }
        guard account.wholeMatch(of: /[a-f0-9]{64}/) != nil else { throw Failure("Invalid Mac identity.") }
        return ["bound", account]
    }

    static func attachment(on target: String, host: String, pane: String, proof: String, script: URL,
                           account: String? = nil) throws
        -> (executable: String, args: [String]) {
        guard !host.isEmpty, !host.utf8.contains(0),
              pane.wholeMatch(of: /w[A-Za-z0-9]{1,20}:p[A-Za-z0-9]{1,20}/) != nil,
              proof.wholeMatch(of: /[a-f0-9]{64}/) != nil else { throw Failure("Invalid terminal target.") }
        let prefix = try binding(account)
        let args = prefix + ["attach", host, pane, proof]
        if target.isEmpty {
            return ("/usr/bin/python3", ["-ISB", script.path] + args)
        }
        guard valid(target) else { throw Failure("Invalid saved SSH destination.") }
        let quotedHost = "'" + host.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return ("/usr/bin/ssh", ["-tt", "-e", "none"]
                + sshOptions + ["--", target]
                + (try remoteReader(script)) + prefix + ["attach", quotedHost, pane, proof])
    }

    static func run(_ action: Action, on target: String, script: URL, timeout: TimeInterval? = nil,
                    account: String? = nil) throws -> Data {
        let task = Process()
        var args = action.arguments
        let validArguments: Bool
        switch action {
        case .question(let id, let key), .decision(let id, _, let key):
            validArguments = id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,120}/) != nil
                && key.wholeMatch(of: /[0-9a-f]{64}/) != nil
                && (args.count == 3 || ["defect", "policy"].contains(args[2]))
        case .history(let id):
            validArguments = id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]{0,120}/) != nil
        default:
            validArguments = args.allSatisfy { $0.wholeMatch(of: /[a-z0-9_][a-z0-9_-]{0,63}/) != nil }
        }
        guard validArguments else {
            throw Failure("Invalid action.")
        }
        args = try binding(account) + args
        if target.isEmpty {
            task.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            task.arguments = ["-ISB", script.path] + args
            task.standardInput = FileHandle.nullDevice
        } else {
            guard valid(target) else { throw Failure("Enter an SSH alias or user@address.") }
            task.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
            let reader = try action.input == nil ? ["/usr/bin/python3", "-ISB", "-"] : remoteReader(script)
            task.arguments = ["-T"] + sshOptions + ["--", target] + reader + args
            if action.input == nil { task.standardInput = try FileHandle(forReadingFrom: script) }
        }
        let inputPipe = Pipe()
        let input = try action.input.map { try JSONEncoder().encode($0) }
        if let input {
            guard input.count <= 65536 else { throw Failure("Action payload is too large.") }
            guard fcntl(inputPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
                throw Failure("Could not open a safe input pipe.")
            }
            task.standardInput = inputPipe
        }
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        // ssh turns SIGTERM into exit status 255, so the exit status alone cannot identify a timeout.
        let expired = OSAllocatedUnfairLock(initialState: false)
        let deadline = DispatchWorkItem {
            if task.isRunning {
                expired.withLock { $0 = true }
                task.terminate()
            }
        }
        let limit = timeout ?? (action.input?.first == "start" ? 80 : 25)
        DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: deadline)
        defer { deadline.cancel() }
        if let input {
            defer { try? inputPipe.fileHandleForWriting.close() }
            try inputPipe.fileHandleForWriting.write(contentsOf: input)
        }
        var output = Data()
        while let part = try pipe.fileHandleForReading.read(upToCount: 65536), !part.isEmpty {
            guard output.count + part.count <= 8 * 1024 * 1024 else {
                task.terminate()
                throw Failure("Mac returned more than 8 MB.")
            }
            output.append(part)
        }
        task.waitUntilExit()
        guard !expired.withLock({ $0 }) else {
            throw Failure("\(target.isEmpty ? "This Mac" : target) did not answer within \(Int(limit)) seconds. Check Herdr and the connection, then refresh.")
        }
        guard task.terminationStatus == 0 else {
            if !target.isEmpty && task.terminationStatus != 255 { throw Failure("The status reader on \(target) failed. Check Python 3 and the Command Line Tools.") }
            throw Failure(target.isEmpty ? "Check that the Command Line Tools are installed." :
                          "Check the Thunderbolt connection, trusted SSH login and Python 3 on \(target).")
        }
        return output
    }
}
