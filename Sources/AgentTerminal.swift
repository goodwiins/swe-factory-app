import SwiftUI
import SwiftTerm

struct AgentTerminal: View {
    @EnvironmentObject private var fleet: Fleet
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = TerminalSession()
    let target: TerminalTarget

    private var reachable: Bool {
        fleet.targets.contains(target.mac.id) && target.isCurrent(on: fleet.machines[target.mac.id],
            offline: fleet.offline.contains(target.mac.id), sameTurn: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(target.agent.heading) on \(target.mac.name)").font(.headline)
                    Text("\(target.mac.id.isEmpty ? "Local Mac" : target.mac.destination) · \(target.agent.id)")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Detach and Close") {
                    session.close()
                    dismiss()
                }
            }
            Text(session.status).font(.callout).foregroundStyle(.secondary)
            if reachable && !session.closed {
                TerminalSurface(target: target, session: session)
            } else {
                ContentUnavailableView("Detached", systemImage: "terminal",
                                       description: Text("Close this window and select the agent again to reconnect."))
            }
            Text("Herdr: Control-B, then Q to detach. Closing the terminal does not stop the agent.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(minWidth: 660, idealWidth: 860, minHeight: 410, idealHeight: 560)
        .onChange(of: reachable, initial: true) { _, reachable in
            if !reachable {
                session.close("Detached: Mac disconnected or agent state changed.")
            }
        }
        .onDisappear { session.close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            session.close("Detached because this Mac is going to sleep.")
        }
    }
}

private struct TerminalSurface: NSViewRepresentable {
    let target: TerminalTarget
    let session: TerminalSession

    func makeCoordinator() -> TerminalSession { session }

    func makeNSView(context: Context) -> TerminalView {
        let view = TerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
        view.nativeBackgroundColor = .black
        view.nativeForegroundColor = .white
        view.suspendsRenderingWhenNotVisible = false
        Task { @MainActor [weak view] in
            guard let view else { return }
            #if FACTORY_GALLERY
            session.open(view, proof: target.agent.proof, executable: "/bin/sh", args: ["-c",
                "sleep 1; printf '\\036factory-pty-v1:\(target.agent.proof)\\037\\033[1;36mCodex · Review workspace\\033[0m\\n\\n> Review the sample search index change.\\n\\n  Checked the pagination tests and query plan.\\n  12 sample tests passed. No regressions found.\\n\\n> '; read -r ignored"])
            #else
            do {
                guard let script = Bundle.main.url(forResource: "probe", withExtension: "py") else {
                    throw Failure("Missing Mac reader. Rebuild the app.")
                }
                let command = try Probe.attachment(on: target.mac.destination, host: target.mac.host, pane: target.agent.id,
                                                   proof: target.agent.proof, script: script, account: target.mac.accountID)
                session.open(view, proof: target.agent.proof, executable: command.executable, args: command.args)
            } catch {
                session.close("Detached: " + error.localizedDescription)
            }
            #endif
        }
        return view
    }

    func updateNSView(_ view: TerminalView, context: Context) {}

    static func dismantleNSView(_ view: TerminalView, coordinator: TerminalSession) {
        coordinator.close()
    }
}
