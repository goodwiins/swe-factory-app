#if FACTORY_GALLERY
import SwiftUI

@main
struct GalleryApp: App {
    @StateObject private var fleet = Fleet()

    private let remote = "macbook-pro.local"
    private let agent = Agent(id: "w2:p1", name: "Index review", kind: "codex", status: "idle",
                              workspace: "Search index", proof: String(repeating: "a", count: 64), job: nil,
                              focused: false, controlReady: true)

    init() {
        let samples = Fleet()
        samples.targets = ["", remote]
        samples.machines = ["": sample(""), remote: sample(remote)]
        _fleet = StateObject(wrappedValue: samples)
    }

    private func sample(_ id: String) -> Mac {
        Mac(id: id, host: id.isEmpty ? "Sample-Studio" : "Sample-MacBook-Pro", chip: "Apple M5 Pro",
            link: id.isEmpty ? "This Mac" : "Thunderbolt", source: "live", ram: 48 * 1024 * 1024 * 1024,
            free: 65, jobs: [], agents: id.isEmpty ? [] : [agent], projects: ["example"],
            herdrError: nil, recordError: false, probeVersion: 1, capabilities: ["agentControls", "terminalV1"])
    }

    var body: some Scene {
        Window("SWE Factory Gallery", id: "gallery") {
            Group {
                if CommandLine.arguments.contains("--launch-sheet") {
                    FactoryWindow().frame(width: 1060, height: 660)
                } else {
                    AgentTerminal(target: TerminalTarget(mac: sample(remote), agent: agent))
                        .frame(width: 820, height: 480)
                }
            }
            .allowsHitTesting(false)
            .environmentObject(fleet)
        }
        .windowResizability(.contentSize)
    }
}
#endif
