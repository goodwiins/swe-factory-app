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
        case .rename: value.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_-]{0,31}/) != nil
            && !value.lowercased().hasPrefix("fjob-")
        }
    }
}

struct AgentOperationSheet: View {
    @EnvironmentObject private var fleet: Fleet
    @Environment(\.dismiss) private var dismiss
    @OperationState private var value = ""
    let operation: AgentOperation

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
                Text("Use up to 32 letters, digits, underscores or hyphens. Factory agents cannot be renamed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(operation.verb) {
                    fleet.perform(.control(operation.kind.rawValue, host: target.mac.host, pane: target.agent.id,
                                           proof: target.agent.proof, state: target.agent.status,
                                           sequence: target.agent.changeSequence, value: value),
                                  on: target.mac.id)
                    dismiss()
                }
                .disabled(!operation.valid(value) || !fleet.available.contains(target.mac.id))
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(26)
        .frame(width: 450)
    }
}
