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
        let shared = CommandLine.arguments.contains("--shared-project")
        let projects = CommandLine.arguments.contains("--no-projects") ? [] : (shared ? ["example"] : ["example", "search"])
        let jobs = shared && id.isEmpty ? [
            Job(id: "2026-01-01-search", title: "Review search index", issue: "", repo: "example", phase: "coding",
                hold: "", home: "Sample-Studio", lease: "", ci: "", pr: nil, round: nil, prURL: nil, issueURL: nil,
                record: nil, live: true, drift: nil, identity: nil, updatedAt: nil)
        ] : []
        return Mac(id: id, host: id.isEmpty ? "Sample-Studio" : "Sample-MacBook-Pro", chip: "Apple M5 Pro",
            link: id.isEmpty ? "This Mac" : "Thunderbolt", source: "live", ram: 48 * 1024 * 1024 * 1024,
            free: 65, jobs: jobs, agents: id.isEmpty ? [] : [agent], projects: projects,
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
