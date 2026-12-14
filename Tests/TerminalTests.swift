import AppKit
import SwiftTerm

@main
@MainActor
struct TerminalTests {
    static func until(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw Failure("Terminal test timed out") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static func main() async throws {
        _ = NSApplication.shared
        let args = CommandLine.arguments
        let proof = args[1]
        let attempts = Int(args[2])!
        let executable = args[3]
        let command = Array(args.dropFirst(4))
        let rejected = TerminalSession()
        let rejectedView = TerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        rejected.open(rejectedView, proof: proof, executable: "/bin/sh",
                      args: ["-c", "printf 'PREAMBLE\\036factory-pty-v1:wrong\\037OUT-CANARY'; exit 1"])
        try await until { rejected.closed }
        precondition(!rejected.streaming && !rejected.status.contains("CANARY"))
        precondition(!rejectedView.visibleRowsText(0..<3).joined().contains("CANARY"))
        let cancelled = TerminalSession()
        let cancelledView = TerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        cancelled.open(cancelledView, proof: proof, executable: "/bin/sh", args: ["-c", "read -r ignored"])
        cancelled.close()
        cancelled.dataReceived(slice: Array("\u{1e}factory-pty-v1:\(proof)\u{1f}OUT-CANARY".utf8)[...])
        precondition(cancelled.closed && !cancelled.streaming)
        precondition(!cancelledView.visibleRowsText(0..<3).joined().contains("CANARY"))
        let payload = String(repeating: "SAMPLE-TASK-1234", count: 6400)
        precondition(payload.utf8.count == 102400)
        for trial in 1...attempts {
            let session = TerminalSession()
            let view = TerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
            session.open(view, proof: proof, executable: executable, args: command)
            view.send(txt: "EARLY")
            try await until { session.streaming || session.closed }
            guard session.streaming else { throw Failure("Failed to start test terminal") }
            try await until { view.visibleRowsText(0..<3).joined().contains("SAMPLE READY") }
            precondition(!view.visibleRowsText(0..<3).joined().contains("PREAMBLE"))
            view.resize(cols: 101, rows: 37)
            session.sizeChanged(source: view, newCols: 101, newRows: 37)
            view.send(txt: "trial-\(trial)\n")
            view.pasteText(payload)
            try await until { session.closed || view.visibleRowsText(0..<5).joined().contains("VERIFIED \(trial) END") }
            guard !session.closed else { throw Failure("Input or resize mismatch") }
            precondition(view.visibleRowsText(0..<5).joined().contains("VERIFIED \(trial) END"))
            precondition(session.status == "PTY streaming")
            if attempts == 1 {
                view.send([2, 113])
            } else {
                FileHandle.standardOutput.write(Data("disconnect\n".utf8))
            }
            try await until { session.closed }
            precondition(!session.streaming && !session.status.contains("CANARY"))
            view.send(txt: "LATE")
            session.open(view, proof: proof, executable: executable, args: command)
            precondition(session.closed && !session.streaming)
        }
    }
}
