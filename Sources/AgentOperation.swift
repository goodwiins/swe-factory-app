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

    func valid(_ value: String) -> Bool {
        switch kind {
        case .prompt: !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= 8192
        case .interrupt: value.isEmpty
        case .rename: value.wholeMatch(of: /[a-z][a-z0-9_-]{0,31}/) != nil
            && !value.hasPrefix("fjob-")
        }
    }
}

struct AgentOperationSheet: View {
    @EnvironmentObject private var fleet: Fleet
    @Environment(\.dismiss) private var dismiss
    @OperationState private var value = ""
    @OperationState private var expired = false
    let operation: AgentOperation

    private var current: Bool {
        let target = operation.target
        return (operation.kind != .prompt || target.agent.canPrompt)
            && fleet.targets.contains(target.mac.id) && target.isCurrent(on: fleet.machines[target.mac.id],
            offline: fleet.offline.contains(target.mac.id), sameTurn: true)
    }

    var body: some View {
        let target = operation.target
        VStack(alignment: .leading, spacing: 16) {
            Text(operation.title).font(.title2.bold())
            Text("\(target.agent.heading) on \(target.mac.name) · \(target.agent.id)")
                .foregroundStyle(.secondary)
            switch operation.kind {
            case .prompt:
                TextField("Task", text: $value, axis: .vertical).lineLimit(4...8)
            case .interrupt:
                Text("Sends Escape to the agent. It does not kill the process or stop its workspace.")
            case .rename:
                TextField("New name", text: $value)
                Text("Start with a lowercase letter. Use up to 32 lowercase letters, digits, underscores or hyphens. Factory reserves the fjob- prefix.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if expired || !current {
                Text("The Mac, agent or turn changed. Close this sheet and select the agent again.")
                    .foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(operation.verb) {
                    guard current && !expired else { return }
                    fleet.perform(.control(operation.kind.rawValue, host: target.mac.host, pane: target.agent.id,
                                           proof: target.agent.proof, state: target.agent.status,
                                           sequence: target.agent.changeSequence, value: value),
                                  on: target.mac.id)
                    dismiss()
                }
                .disabled(expired || !current || !operation.valid(value) || !fleet.available.contains(target.mac.id))
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(26)
        .frame(width: 450)
        .onChange(of: current, initial: true) { _, valid in
            if !valid { expired = true }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            expired = true
        }
    }
}
