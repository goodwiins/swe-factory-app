import Foundation

struct PendingLaunch: Codable, Hashable {
    let target: String
    let runtime: String
    let project: String

    var legacyKey: String { "pending.\(target).\(runtime).\(project)" }

    func accessibilityDestination(on mac: String) -> String {
        let agent = runtime == "claude" ? "Claude Code" : runtime == "codex" ? "Codex" : runtime
        return "\(mac), \(project), \(agent)"
    }
}

struct LaunchDestination: Hashable {
    let launch: PendingLaunch
    let account: String
    let checkout: String

    init?(_ mac: Mac, project: String, runtime: String) {
        guard let account = mac.accountID, !account.isEmpty, ["codex", "claude"].contains(runtime),
              mac.projects.contains(project), let checkout = mac.checkouts?[project], !checkout.isEmpty else { return nil }
        self.launch = PendingLaunch(target: mac.id, runtime: runtime, project: project)
        self.account = account
        self.checkout = checkout
    }

    func accessibilityDescription(on mac: String) -> String {
        "\(launch.accessibilityDestination(on: mac)), checkout \(checkout.prefix(8))"
    }

    func matches(_ mac: Mac) -> Bool {
        self == LaunchDestination(mac, project: launch.project, runtime: launch.runtime)
    }
}

// Only this metadata survives a restart. Even a set-aside launch remains searchable by ID.
struct LaunchRecord: Codable, Identifiable, Equatable {
    let id: String
    let launch: PendingLaunch
    let account: String?
    let checkout: String?
    var setAside = false

    var name: String { "desk-\(launch.runtime)-\(id)" }
    func belongs(to mac: Mac) -> Bool {
        launch.target == mac.id && mac.accountID != nil && (account == nil || account == mac.accountID)
    }

    // Retained launches can share a destination. Speak the ID only to distinguish them.
    func recoveryDescription(on mac: String, among records: [LaunchRecord]) -> String {
        let state = setAside ? "Set aside" : "Unconfirmed launch"
        let duplicate = records.contains { $0.launch == launch && $0.id != id }
        return "\(launch.accessibilityDestination(on: mac)), \(state)" + (duplicate ? ", \(id)" : "")
    }
}

enum LaunchOutcome: Equatable {
    case rejected, uncertain, created, taskUnconfirmed, existing(AgentReference), blocked(AgentReference)

    init(_ reply: [String: String], expectedID: String, creating: Bool, hasTask: Bool) {
        self = .uncertain
        // An older reader confirmed the workspace even when it couldn't confirm the task.
        guard reply["launchID"] == expectedID else {
            if reply["launchID"] == nil, reply["outcome"] == nil, reply["error"] == nil,
               reply["confirmedLaunch"] == expectedID, creating, !hasTask, reply["pane"] == nil,
               reply["taskUnconfirmed"] == nil { self = .created }
            return
        }
        if reply["outcome"] == "rejected", creating, reply["confirmedLaunch"] == nil,
           reply["pane"] == nil, reply["taskUnconfirmed"] == nil, reply["error"] != nil {
            self = .rejected
            return
        }
        if !creating, reply["outcome"] == "blocked", reply["confirmedLaunch"] == nil, reply["error"] == nil,
           let pane = reply["pane"], !pane.isEmpty, let proof = reply["proof"], !proof.isEmpty {
            self = .blocked(AgentReference(pane: pane, proof: proof))
            return
        }
        guard reply["error"] == nil, reply["confirmedLaunch"] == expectedID else { return }
        switch reply["outcome"] {
        case "created" where creating && reply["pane"] == nil && reply["taskUnconfirmed"] == nil:
            self = .created
        case "taskUnconfirmed": self = .taskUnconfirmed
        case "existing":
            if let pane = reply["pane"], !pane.isEmpty, let proof = reply["proof"], !proof.isEmpty {
                self = .existing(AgentReference(pane: pane, proof: proof))
            }
        default: break
        }
    }
}

struct LaunchStore {
    private let defaults: UserDefaults
    private let key = "LaunchRecords.v1"
    private(set) var records: [LaunchRecord]
    private(set) var drafts: [LaunchDestination: String] = [:]
    private(set) var submitted: [String: String] = [:]
    var requireSelection = Set<String>()
    var checks: [String: AgentReference] = [:]
    var inspections: [String: AgentReference] = [:]
    var feedback: [String: String] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        records = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([LaunchRecord].self, from: $0) } ?? []
        // An old ID has no account proof. Offer an explicit lookup only, never a retry.
        for (name, value) in defaults.dictionaryRepresentation() where name.hasPrefix("pending.") {
            guard let id = value as? String, id.wholeMatch(of: /[a-f0-9]{12}/) != nil,
                  let match = name.wholeMatch(of: /pending\.(.*)\.(codex|claude)\.([a-z0-9][a-z0-9-]{0,39})/),
                  !records.contains(where: { $0.id == id }) else { continue }
            let launch = PendingLaunch(target: String(match.1), runtime: String(match.2), project: String(match.3))
            records.append(LaunchRecord(id: id, launch: launch, account: nil, checkout: nil))
        }
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(records), forKey: key)
    }

    func active(_ launch: PendingLaunch) -> LaunchRecord? {
        records.first { $0.launch == launch && !$0.setAside }
    }

    mutating func edit(_ text: String, at target: LaunchDestination) {
        drafts[target] = text.isEmpty ? nil : text
    }

    func moveProblem(from source: LaunchDestination, to target: LaunchDestination?) -> String? {
        guard let target else { return "Choose a Factory project." }
        if source == target { return "This draft is already here." }
        if drafts[target] != nil { return "This destination already has a draft." }
        if active(target.launch) != nil { return "Check the previous launch or set it aside." }
        return nil
    }

    mutating func move(from source: LaunchDestination, to target: LaunchDestination) -> Bool {
        guard moveProblem(from: source, to: target) == nil,
              let text = drafts.removeValue(forKey: source) else { return false }
        drafts[target] = text
        return true
    }

    mutating func begin(_ target: LaunchDestination) -> LaunchRecord? {
        guard active(target.launch) == nil else { return nil }
        requireSelection.remove(target.launch.target)
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        let record = LaunchRecord(id: id, launch: target.launch, account: target.account, checkout: target.checkout)
        records.append(record)
        submitted[id] = drafts.removeValue(forKey: target)
        save()
        return record
    }

    mutating func setAside(_ record: LaunchRecord) {
        guard let index = records.firstIndex(of: record) else { return }
        records[index].setAside = true
        save()
    }

    mutating func finish(_ record: LaunchRecord, restore: LaunchDestination? = nil) {
        guard let index = records.firstIndex(of: record) else { return }
        records.remove(at: index)
        if let restore {
            requireSelection.insert(record.launch.target)
            if drafts[restore] == nil { drafts[restore] = submitted[record.id] }
        }
        submitted[record.id] = nil
        checks[record.id] = nil
        inspections[record.id] = nil
        feedback[record.id] = nil
        save()
        if defaults.string(forKey: record.launch.legacyKey) == record.id {
            defaults.removeObject(forKey: record.launch.legacyKey)
        }
    }

    mutating func forget(_ target: String) {
        drafts = drafts.filter { $0.key.launch.target != target }
        for record in records where record.launch.target == target {
            submitted[record.id] = nil
            checks[record.id] = nil
            inspections[record.id] = nil
            feedback[record.id] = nil
        }
    }
}

extension AgentReference {
    func blockedItem(in mac: Mac, for record: LaunchRecord) -> Item? {
        guard record.belongs(to: mac), mac.agents.filter({ $0.name == record.name }).count == 1,
              let item = resolve(in: mac), let agent = item.agent, agent.status == "blocked",
              agent.name == record.name, agent.workspace == record.name, agent.kind == record.launch.runtime,
              agent.launchPending != true else { return nil }
        return item
    }

    func eligible(in mac: Mac, for record: LaunchRecord) -> Item? {
        guard record.belongs(to: mac), mac.agents.filter({ $0.name == record.name }).count == 1,
              let item = resolve(in: mac), let agent = item.agent,
              agent.name == record.name, agent.workspace == record.name, agent.kind == record.launch.runtime,
              agent.launchPending != true, agent.status == "working" || agent.canPrompt else { return nil }
        return item
    }
}

enum TaskText {
    static let limit = 8192
    static func problem(_ value: String, optional: Bool = false) -> String? {
        if value.utf8.count > limit { return "Remove \(value.utf8.count - limit) bytes to fit the 8,192-byte limit." }
        if value.isEmpty && optional { return nil }
        if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Enter a task or clear the field." }
        if value.unicodeScalars.contains(where: { $0.value == 127 || ($0.value < 32 && $0.value != 9 && $0.value != 10) }) {
            return "Remove terminal control characters."
        }
        if value.prefixMatch(of: /\s*owner\s*:/.ignoresCase()) != nil {
            return "Factory reads a task that starts with “owner:” as your answer. Answer in Linear or your own terminal."
        }
        return nil
    }
}
