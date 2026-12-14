import AppKit
import Combine
import SwiftTerm

@MainActor
final class TerminalSession: NSObject, ObservableObject, TerminalViewDelegate, @preconcurrency LocalProcessDelegate {
    @Published private(set) var status = "Verifying agent and opening PTY…"
    @Published private(set) var closed = false
    private(set) var streaming = false
    private weak var view: TerminalView?
    private var process: LocalProcess?
    private var marker = Data()
    private var pending = Data()
    private var timeout: Task<Void, Never>?

    func open(_ view: TerminalView, proof: String, executable: String, args: [String]) {
        guard !closed, process == nil else { return }
        self.view = view
        marker = Data("\u{1e}factory-pty-v1:\(proof)\u{1f}".utf8)
        view.terminalDelegate = self
        let client = LocalProcess(delegate: self, dispatchQueue: .main)
        process = client
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            self?.close("Detached: terminal did not respond in time.")
        }
        client.startProcess(executable: executable, args: args)
    }

    func close(_ message: String = "Detached.") {
        guard !closed else { return }
        streaming = false
        closed = true
        status = message
        timeout?.cancel()
        view?.terminalDelegate = nil
        pending = Data()
        process?.terminate()
        process = nil
    }

    func dataReceived(slice: ArraySlice<UInt8>) {
        guard !closed, let view else { return }
        if streaming {
            view.feed(byteArray: slice)
            return
        }
        pending.append(contentsOf: slice)
        guard let boundary = pending.range(of: marker) else {
            pending = Data(pending.suffix(marker.count - 1))
            return
        }
        guard boundary.upperBound < pending.endIndex else { return }
        let firstOutput = Array(pending[boundary.upperBound...])
        pending = Data()
        timeout?.cancel()
        streaming = true
        status = "PTY streaming"
        view.feed(byteArray: firstOutput[...])
        view.window?.makeFirstResponder(view)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        guard streaming, source === view else { return }
        process?.send(data: data) { [weak self] result in
            if case .failure = result {
                Task { @MainActor in self?.close("Detached: terminal input was not confirmed.") }
            }
        }
    }

    func getWindowSize() -> winsize {
        guard let view else { return winsize() }
        let size = view.terminalDimensions
        let scale = view.window?.backingScaleFactor ?? 1
        return winsize(ws_row: UInt16(clamping: size.rows), ws_col: UInt16(clamping: size.cols),
                       ws_xpixel: UInt16(clamping: Int(view.bounds.width * scale)),
                       ws_ypixel: UInt16(clamping: Int(view.bounds.height * scale)))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        var size = getWindowSize()
        _ = process?.updateWindowSize(&size)
    }

    func processFailedToStart(_ source: LocalProcess, error: LocalProcessError) {
        close("Detached: could not launch the attachment client.")
    }

    func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        close(streaming && exitCode == 0 ? "Detached." : "Detached: connection ended or target unavailable. Refresh and check Herdr.")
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
