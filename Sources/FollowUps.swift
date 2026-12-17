import Foundation

// A turn may change between edits. A Mac, login or agent session may not.
struct FollowUpKey: Hashable {
    let mac, account: String
    let agent: AgentReference

    init?(_ target: TerminalTarget) {
        guard let account = target.mac.accountID, !account.isEmpty,
              target.agent.sessionVerified == true, target.agent.canPrompt else { return nil }
        mac = target.mac.id
        self.account = account
        agent = AgentReference(pane: target.agent.id, proof: target.agent.proof)
    }
}

struct FollowUp: Identifiable {
    let id = UUID()
    let key: FollowUpKey
    let text: String
}

// Only the live Fleet owns these values. A lost reply is never an editable draft.
struct FollowUpStore {
    private(set) var drafts: [FollowUpKey: String] = [:]
    private(set) var unconfirmed: [FollowUpKey: [FollowUp]] = [:]

    mutating func edit(_ text: String, for key: FollowUpKey) {
        drafts[key] = text.isEmpty ? nil : text
    }

    mutating func take(_ text: String, for key: FollowUpKey) -> FollowUp? {
        guard drafts[key] == text, TaskText.problem(text) == nil else { return nil }
        drafts[key] = nil
        return FollowUp(key: key, text: text)
    }

    mutating func receive(_ request: FollowUp, reply: [String: String]) {
        if reply["outcome"] == "delivered", reply["error"] == nil { return }
        if reply["outcome"] == "rejected", reply["error"] != nil, reply["message"] == nil,
           drafts[request.key] == nil {
            drafts[request.key] = request.text
        } else {
            unconfirmed[request.key, default: []].append(request)
        }
    }

    mutating func discard(_ request: FollowUp) {
        unconfirmed[request.key]?.removeAll { $0.id == request.id }
        if unconfirmed[request.key]?.isEmpty == true { unconfirmed[request.key] = nil }
    }

    mutating func forget(_ id: String) {
        drafts = drafts.filter { $0.key.mac != id }
        unconfirmed = unconfirmed.filter { $0.key.mac != id }
    }
}
