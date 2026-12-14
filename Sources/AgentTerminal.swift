import SwiftUI
import SwiftTerm

private typealias TerminalState<Value> = SwiftUI.State<Value>

struct TerminalTarget: Identifiable {
    let id = UUID()
    let mac: Mac
    let agent: Agent
}

struct AgentTerminal: View {
    @EnvironmentObject private var fleet: Fleet
    @Environment(\.dismiss) private var dismiss
    @TerminalState private var status = "Verifying agent and opening PTY…"
    @TerminalState private var disconnected = false
    let target: TerminalTarget

    private var reachable: Bool {
        fleet.targets.contains(target.mac.id) && !fleet.offline.contains(target.mac.id)
            && fleet.machines[target.mac.id]?.host == target.mac.host
            && fleet.machines[target.mac.id]?.herdrError == nil
            && fleet.machines[target.mac.id]?.recordError == false
            && fleet.machines[target.mac.id]?.agents.contains {
                $0.id == target.agent.id && $0.proof == target.agent.proof && $0.controlReady == true
                    && $0.launchPending != true && ["idle", "done", "working"].contains($0.status)
            } == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(target.agent.heading) on \(target.mac.name)").font(.headline)
                    Text("\(target.mac.id.isEmpty ? "Local Mac" : target.mac.id) · \(target.agent.id)")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Detach and Close") { dismiss() }
            }
            Text(status).font(.callout).foregroundStyle(.secondary)
            if reachable && !disconnected {
                TerminalSurface(target: target, status: $status)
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
            if !reachable && !disconnected {
                disconnected = true
                status = "Detached: Mac disconnected or agent identity changed."
            }
        }
    }
}

private final class PrivateTerminalView: LocalProcessTerminalView {
    var acceptsInput = false

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        if acceptsInput { super.send(source: source, data: data) }
    }
}

private final class TerminalIO: NSObject, TerminalViewDelegate {
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        (source as? PrivateTerminalView)?.sizeChanged(source: source, newCols: newCols, newRows: newRows)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        (source as? PrivateTerminalView)?.send(source: source, data: data)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {}
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    func bell(source: TerminalView, style: BellStyle) {}
    func clipboardCopy(source: TerminalView, content: Data) {}
    func clipboardRead(source: TerminalView) -> Data? { nil }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func progressReport(source: TerminalView, report: Terminal.ProgressReport) {}
    func notification(source: TerminalView, title: String, body: String) {}
}

private struct TerminalSurface: NSViewRepresentable {
    let target: TerminalTarget
    @Binding var status: String

    final class Coordinator: NSObject, LocalProcessTerminalViewDelegate {
        @Binding var status: String
        var closed = false
        var ended = false
        var streaming = false
        let io = TerminalIO()

        init(status: Binding<String>) { _status = status }

        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func output(from view: PrivateTerminalView) {
            guard !closed && !ended && !streaming else { return }
            streaming = true
            view.acceptsInput = true
            view.window?.makeFirstResponder(view)
            status = "PTY streaming"
        }

        func processFailedToStart(source: TerminalView, error: LocalProcessError) {
            ended = true
            if !closed { status = "Detached: could not launch the attachment client." }
        }

        func processTerminated(source: TerminalView, exitCode: Int32?) {
            ended = true
            (source as? PrivateTerminalView)?.acceptsInput = false
            if !closed {
                status = exitCode == 0 ? "Detached. Agent left running." : "Detached: client ended or could not attach. See terminal for details."
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(status: $status) }

    func makeNSView(context: Context) -> PrivateTerminalView {
        let view = PrivateTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
        view.nativeBackgroundColor = .black
        view.nativeForegroundColor = .white
        view.suspendsRenderingWhenNotVisible = false
        let coordinator = context.coordinator
        view.processDelegate = coordinator
        view.terminalDelegate = coordinator.io
        view.setProcessOutputHandler { [weak view, weak coordinator] in
            Task { @MainActor in
                if let view { coordinator?.output(from: view) }
            }
        }
        Task { @MainActor [weak view, weak coordinator] in
            guard let view, let coordinator, !coordinator.closed else { return }
            #if FACTORY_GALLERY
            view.startProcess(executable: "/bin/sh", args: ["-c",
                "sleep 1; printf '\\033[1;36mCodex · Review workspace\\033[0m\\n\\n> Review the sample search index change.\\n\\n  Checked the pagination tests and query plan.\\n  12 sample tests passed. No regressions found.\\n\\n> '; read -r ignored"])
            #else
            do {
                guard let script = Bundle.main.url(forResource: "probe", withExtension: "py") else {
                    throw Failure("Missing Mac reader. Rebuild the app.")
                }
                let command = try Probe.attachment(on: target.mac.id, host: target.mac.host, pane: target.agent.id,
                                                   proof: target.agent.proof, script: script)
                view.startProcess(executable: command.executable, args: command.args)
            } catch {
                coordinator.status = "Detached: " + error.localizedDescription
            }
            #endif
        }
        return view
    }

    func updateNSView(_ view: PrivateTerminalView, context: Context) {}

    static func dismantleNSView(_ view: PrivateTerminalView, coordinator: Coordinator) {
        coordinator.closed = true
        view.acceptsInput = false
        view.setProcessOutputHandler(nil)
        view.terminate()
    }
}
