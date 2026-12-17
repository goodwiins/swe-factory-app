import Foundation

struct LaunchRequest {
    let record: LaunchRecord
    var destination: LaunchDestination?
    var opening: AgentReference?
}

extension Fleet {
    func preferredLaunchTarget() -> String? {
        if let scope { return available.contains(scope) ? scope : nil }
        if let selection {
            guard let row = items.first(where: { $0.id == selection }) else { return nil }
            return available.contains(row.mac.id) ? row.mac.id : nil
        }
        return available.count == 1 ? available.first : nil
    }

    func launchProblem(_ target: LaunchDestination) -> String? {
        let id = target.launch.target
        guard available.contains(id), let mac = machines[id] else { return "Mac unavailable. Refresh before starting." }
        guard mac.supports("agentControls") else { return "Refresh to verify Herdr and Factory ownership." }
        guard target.matches(mac) else { return "Checkout or login changed. Choose the project again." }
        guard launches.active(target.launch) == nil else { return "Check the previous launch or set it aside." }
        return TaskText.problem(launches.drafts[target] ?? "", optional: true)
    }

    // The button captures what was rendered. A picker change and Return can arrive
    // before SwiftUI has redrawn the sheet. Re-read both selection and draft here.
    func submit(_ target: LaunchDestination, current: LaunchDestination?, displayed: String) -> Bool {
        let launch = target.launch
        guard current == target, (launches.drafts[target] ?? "") == displayed,
              launchProblem(target) == nil, let mac = machines[launch.target],
              let record = launches.begin(target) else { return false }
        perform(.start(launch.runtime, launch.project, record.id, host: mac.host, checkout: target.checkout,
                       initial: displayed), on: launch.target, launch: LaunchRequest(record: record, destination: target))
        scope = launch.target
        select(.agents)
        return true
    }

    func lookupProblem(_ record: LaunchRecord) -> String? {
        let id = record.launch.target
        guard launches.records.contains(record), targets.contains(id) else {
            return "Add the original Mac again to check this launch."
        }
        if acting.contains(id) { return "Waiting for Herdr…" }
        guard let mac = machines[id], !offline.contains(id) else { return "Refresh the original Mac to reconnect." }
        guard record.belongs(to: mac) else { return "Reconnect the original Mac and login to check this launch." }
        guard mac.supports("agentControls") else { return "Refresh to verify Herdr and Factory ownership." }
        return nil
    }

    func checkLaunch(_ record: LaunchRecord, opening: AgentReference? = nil) {
        let launch = record.launch
        guard lookupProblem(record) == nil, let mac = machines[launch.target] else { return }
        if let opening {
            guard !loading.contains(mac.id), launches.checks[record.id] == opening,
                  opening.eligible(in: mac, for: record) != nil else {
                launches.feedback[record.id] = "The agent changed. Check again."
                return
            }
        }
        launches.checks[record.id] = nil
        launches.inspections[record.id] = nil
        launches.feedback[record.id] = "Checking the existing workspace…"
        perform(.recover(launch.runtime, launch.project, record.id, host: mac.host), on: mac.id,
                launch: LaunchRequest(record: record, opening: opening))
    }

    func receiveLaunch(_ request: LaunchRequest, reply: [String: String], from mac: Mac) {
        let record = request.record
        let id = record.id
        guard launches.records.contains(record), let current = machines[mac.id],
              current.accountID == mac.accountID, record.belongs(to: current),
              reply["launchID"] == nil || reply["launchID"] == id else { return }
        let outcome = LaunchOutcome(reply, expectedID: id, creating: request.destination != nil,
                                    hasTask: launches.submitted[id] != nil)
        switch outcome {
        case .rejected:
            launches.finish(record, restore: request.destination)
            notice = "No agent created. \(reply["error"] ?? "") Reopen New Agent to review your draft."
            return
        case .created:
            launches.finish(record)
            notice = reply["message"] ?? "Agent started."
            if scope == mac.id && page == .agents && selection == nil {
                pendingReveal = record
            }
            return
        case .existing(let ref):
            if request.opening == ref, !offline.contains(mac.id), current.destination == mac.destination,
               let item = ref.eligible(in: current, for: record) {
                if let text = launches.submitted[id] { recoveredDrafts[mac.id, default: [:]][ref] = text }
                launches.finish(record)
                scope = mac.id
                select(.agents)
                selection = item.id
                notice = "Opened the existing agent. Check Herdr before resending any task."
                openedLaunch = id
                return
            }
            launches.checks[id] = ref
            launches.feedback[id] = "Agent found. First task delivery unknown. No task sent on lookup."
        case .blocked(let ref):
            launches.checks[id] = nil
            launches.inspections[id] = ref
            launches.feedback[id] = "Blocked agent found. Inspect it in Herdr. This launch stays unconfirmed."
        case .taskUnconfirmed:
            launches.feedback[id] = "Agent started. First task delivery unknown. Check Herdr before sending again."
        case .uncertain:
            launches.feedback[id] = reply["error"] ?? "Launch unconfirmed. Check Herdr before retrying."
        }
        notice = (launches.feedback[id] ?? "") + " Open New Agent to review."
    }

    func inspectBlocked(_ record: LaunchRecord, reference: AgentReference) -> Bool {
        let id = record.launch.target
        guard lookupProblem(record) == nil, launches.inspections[record.id] == reference,
              !loading.contains(id), let mac = machines[id],
              let item = reference.blockedItem(in: mac, for: record) else { return false }
        scope = id
        select(.agents)
        selection = item.id
        return true
    }

    // A list refresh while a launch is in flight must not preselect a different
    // agent. An explicit selection still takes precedence over the new agent.
    func selectFirstIfNeeded(_ ids: [String]) {
        guard !ids.contains(selection ?? "") else { return }
        if page == .agents, let scope, selection == nil,
           acting.contains(scope) || pendingReveal?.launch.target == scope { return }
        selection = ids.first
    }

    func revealCreated(on mac: Mac) {
        guard let record = pendingReveal, record.launch.target == mac.id else { return }
        pendingReveal = nil
        guard record.belongs(to: mac), scope == mac.id, page == .agents, selection == nil else { return }
        let matches = Item.all(mac).filter {
            $0.isAgent && $0.agent?.name == record.name && $0.agent?.workspace == record.name
                && $0.agent?.kind == record.launch.runtime && $0.agent?.job == nil
        }
        if matches.count == 1 { selection = matches[0].id }
    }
}
