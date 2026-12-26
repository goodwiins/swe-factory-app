import SwiftUI

private typealias OperationState<Value> = SwiftUI.State<Value>

struct AgentOperation: Identifiable {
    enum Kind: String { case prompt, interrupt, rename }
    var id: UUID { target.id }
    let target: TerminalTarget
    let kind: Kind

    var title: String {
        switch kind {
        case .prompt: "Send a follow-up task"
        case .interrupt: "Interrupt running turn?"
        case .rename: "Rename independent agent"
        }
    }

    var verb: String {
        switch kind {
        case .prompt: "Send Task"
        case .interrupt: "Send Escape"
        case .rename: "Rename"
        }
    }

    func problem(_ value: String) -> String? {
        switch kind {
        case .prompt: return value.isEmpty ? "Enter a task to send." : TaskText.problem(value)
        case .interrupt: return value.isEmpty ? nil : "Only Escape can interrupt a turn."
        case .rename:
            if value.wholeMatch(of: /fjob-.*|factory(-[0-9]+)?|merge|review/) != nil {
                return "Factory reserves this name for its own agents. Choose another."
            }
            return value.wholeMatch(of: /[a-z][a-z0-9_-]{0,31}/) != nil
                ? nil : "Start with a lowercase letter. Use up to 32 lowercase letters, digits, underscores or hyphens."
        }
    }
}

extension Fleet {
    func isCurrent(_ operation: AgentOperation) -> Bool {
        let target = operation.target
        guard targets.contains(target.mac.id), target.mac.accountID != nil,
              target.isCurrent(on: machines[target.mac.id], offline: offline.contains(target.mac.id),
                               sameTurn: true) else { return false }
        switch operation.kind {
        case .prompt: return FollowUpKey(target) != nil
        case .interrupt: return target.agent.status == "working"
        case .rename: return true
        }
    }

    func sendOperation(_ operation: AgentOperation, value: String) -> Bool {
        let target = operation.target
        guard isCurrent(operation), available.contains(target.mac.id), operation.problem(value) == nil else { return false }
        var request: FollowUp?
        if operation.kind == .prompt {
            guard let key = FollowUpKey(target), let draft = followUps.take(value, for: key) else { return false }
            request = draft
        }
        perform(.control(operation.kind.rawValue, host: target.mac.host, pane: target.agent.id,
                         proof: target.agent.proof, state: target.agent.status,
                         sequence: target.agent.changeSequence, value: value), on: target.mac.id, followUp: request)
        return true
    }
}

struct AgentOperationSheet: View {
    @EnvironmentObject private var fleet: Fleet
    @Environment(\.dismiss) private var dismiss
    @OperationState private var value = ""
    @OperationState private var expired = false
    @OperationState private var editing = false
    @FocusState private var focused: Bool
    let operation: AgentOperation

    private var current: Bool { !expired && fleet.isCurrent(operation) }
    private var problem: String? {
        guard current else { return "The Mac, agent or turn changed. Close this sheet and select the agent again." }
        guard fleet.available.contains(operation.target.mac.id) else { return "Wait for the current action to finish." }
        if operation.kind == .prompt, let key = FollowUpKey(operation.target),
           !editing, fleet.followUps.drafts[key] != nil { return "Review or discard the saved draft before sending." }
        return operation.problem(value)
    }

    var body: some View {
        let target = operation.target
        VStack(alignment: .leading, spacing: 16) {
            Text(operation.title).font(.title2.bold())
            Text("\(target.agent.heading) on \(target.mac.name) · \(target.agent.id)")
                .foregroundStyle(.secondary)
            if current {
                switch operation.kind {
                case .prompt:
                    if let key = FollowUpKey(target) { editor(key) }
                case .interrupt:
                    Text("Sends Escape to the agent. It does not kill the process or stop its workspace.")
                case .rename:
                    TextField("New name", text: $value).focused($focused)
                }
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(current ? Color.secondary : .orange)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(operation.verb) {
                    if problem == nil, fleet.sendOperation(operation, value: value) { dismiss() }
                }
                .disabled(problem != nil)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(26)
        .frame(width: 470)
        .onChange(of: current, initial: true) { _, valid in
            if !valid { expired = true }
        }
        .onChange(of: problem) { _, reason in
            if let reason { AccessibilityNotification.Announcement(reason).post() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            expired = true
        }
    }

    @ViewBuilder private func editor(_ key: FollowUpKey) -> some View {
        if let attempts = fleet.followUps.unconfirmed[key], !attempts.isEmpty {
            DisclosureGroup("Delivery unknown (\(attempts.count))") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Check Herdr before sending again.").foregroundStyle(.orange)
                        ForEach(attempts) { request in
                            Text(verbatim: request.text).textSelection(.enabled)
                            Button("Discard Copy") { fleet.followUps.discard(request) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 150)
            }
        }
        if !editing, fleet.followUps.drafts[key] != nil {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Unsent task for this session", systemImage: "doc.text").font(.headline)
                    Text("The agent may have moved to a new turn. Check the task before sending.")
                    HStack {
                        Button("Review Draft") {
                            guard current, let text = fleet.followUps.drafts[key] else { return }
                            value = text
                            editing = true
                            focused = true
                        }
                        Button("Discard", role: .destructive) { fleet.followUps.edit("", for: key) }
                    }
                }.padding(6)
            }
        } else {
            TextField("Task", text: Binding(get: { value }, set: { text in
                guard current else { return }
                editing = true
                value = text
                fleet.followUps.edit(text, for: key)
            }), axis: .vertical)
                .lineLimit(4...8).focused($focused).textFieldStyle(.roundedBorder)
            Text("\(value.utf8.count) of 8,192 bytes · Drafts stay in memory until you quit.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
