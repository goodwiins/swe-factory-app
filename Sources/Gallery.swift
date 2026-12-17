#if FACTORY_GALLERY
import SwiftUI

@main
struct GalleryApp: App {
    @StateObject private var fleet = Fleet()

    private let remote = "macbook-pro.local"
    private var jobWindow: Bool {
        ["--needs-you", "--snoozed", "--board", "--job-alerts"].contains(where: CommandLine.arguments.contains)
    }
    private var fullWindow: Bool { jobWindow || CommandLine.arguments.contains("--alerts") }
    private var agent: Agent {
        let pending = CommandLine.arguments.contains("--blocked-launch")
        let blocked = pending || CommandLine.arguments.contains("--blocked-inspector")
        let name = "desk-codex-0123456789ab"
        return Agent(id: "w2:p1", name: pending ? name : "Index review", kind: "codex",
                     status: blocked ? "blocked" : "idle", workspace: pending ? name : "Search index",
                     proof: String(repeating: "a", count: 64), job: nil, focused: false, controlReady: true,
                     interactiveReady: !blocked, sessionVerified: true)
    }

    init() {
        if CommandLine.arguments.contains("--recovery") {
            UserDefaults.standard.register(defaults: ["pending..claude.example": "0123456789ab"])
        }
        if CommandLine.arguments.contains("--blocked-launch") {
            UserDefaults.standard.register(defaults: ["pending.\(remote).codex.example": "0123456789ab"])
        }
        let laptop = sample(remote)
        let alternate = try! AlternateRoute(primary: laptop, address: "macbook-vpn", peer: laptop.accountID)
        UserDefaults.standard.register(defaults: ["Macs": [remote],
            "AlternateRoutes": try! JSONEncoder().encode([remote: alternate])])
        let samples = Fleet()
        samples.targets = ["", remote]
        samples.machines = ["": sample(""), remote: laptop]
        samples.scope = remote
        samples.select(.agents)
        samples.selection = remote + "/agent/" + agent.id
        samples.agentAlertsEnabled = true
        if CommandLine.arguments.contains("--blocked-launch"), let record = samples.launches.records.first {
            samples.receiveLaunch(LaunchRequest(record: record), reply: ["launchID": record.id,
                "outcome": "blocked", "pane": agent.id, "proof": agent.proof], from: laptop)
        }
        if CommandLine.arguments.contains("--follow-up") {
            let key = FollowUpKey(TerminalTarget(mac: laptop, agent: agent))!
            samples.followUps.edit("Check how the index handles duplicate entries.", for: key)
        }
        if jobWindow {
            // Use the same synthetic jobs as the phone and tablet gallery.
            let data = try! Data(contentsOf: Bundle.main.url(forResource: "jobs", withExtension: "json")!)
            var macs = try! JSONDecoder().decode([Mac].self, from: data)
            macs[1].id = remote
            samples.machines = ["": macs[0], remote: macs[1]]
            samples.updated = ["": Date(), remote: Date()]
            samples.scope = nil
            let board = CommandLine.arguments.contains("--board")
            samples.select(board || CommandLine.arguments.contains("--job-alerts") ? .queue : .needs)
            samples.board = board
            samples.alertsEnabled = true
            let pending = samples.items.first { $0.attention }!
            samples.selection = pending.id
            if CommandLine.arguments.contains("--snoozed") { samples.snooze(pending, minutes: 60) }
        }
        if CommandLine.arguments.contains("--routes") { samples.updated[remote] = Date() }
        _fleet = StateObject(wrappedValue: samples)
    }

    private func decisionJob(recorded: Bool = false) -> Job {
        let route = OwnerDecision(state: recorded ? "recorded" : "reply", key: String(repeating: "a", count: 64),
                                  thread: recorded ? nil : "fac70a11-8c65-483a-8ad6-c0863f0aa15c")
        return Job(id: "2026-12-17-imports", title: "Choose how to handle duplicate imports",
                   issue: "DEV-425", repo: "search", phase: "escalated", hold: "", home: "Sample-MacBook-Pro",
                   lease: "", ci: "", pr: nil, round: 2, prURL: nil, issueURL: "https://linear.app/demo/issue/DEV-425",
                   record: nil, live: true, drift: nil, identity: nil, updatedAt: nil, escalation: "POLICY", ownerDecision: route)
    }

    private func sample(_ id: String) -> Mac {
        let shared = CommandLine.arguments.contains("--shared-project")
        let single = shared || CommandLine.arguments.contains("--recovery")
        let projects = CommandLine.arguments.contains("--no-projects") ? [] : (single ? ["example"] : ["example", "search"])
        let jobs = shared && id.isEmpty ? [
            Job(id: "2026-01-01-search", title: "Review search index", issue: "", repo: "example", phase: "coding",
                hold: "", home: "Sample-Studio", lease: "", ci: "", pr: nil, round: nil, prURL: nil, issueURL: nil,
                record: nil, live: true, drift: nil, identity: nil, updatedAt: nil)
        ] : []
        return Mac(id: id, host: id.isEmpty ? "Sample-Studio" : "Sample-MacBook-Pro", chip: "Apple M5 Pro",
            link: id.isEmpty ? "This Mac" : "Thunderbolt", source: "live", ram: 48 * 1024 * 1024 * 1024,
            free: 65, jobs: jobs, agents: id.isEmpty ? [] : [agent], projects: projects,
            herdrError: nil, recordError: false, probeVersion: 1, capabilities: ["agentControls", "terminalV1"],
            checkouts: ["example": "afb12568", "search": "103464a8"], accountID: String(repeating: id.isEmpty ? "a" : "b", count: 64))
    }

    var body: some Scene {
        Window("SWE Factory Gallery", id: "gallery") {
            Group {
                if CommandLine.arguments.contains("--launch-sheet") {
                    NewAgentSheet(destination: "").fixedSize()
                } else if CommandLine.arguments.contains("--blocked-launch") {
                    NewAgentSheet(destination: remote).fixedSize()
                } else if CommandLine.arguments.contains("--routes") {
                    AlternateConnection(id: remote).padding(20).frame(width: 460).fixedSize()
                } else if CommandLine.arguments.contains("--follow-up") {
                    AgentOperationSheet(operation: AgentOperation(
                        target: TerminalTarget(mac: sample(remote), agent: agent), kind: .prompt)).fixedSize()
                } else if CommandLine.arguments.contains("--blocked-inspector") {
                    Inspector(item: Item.all(sample(remote))[0]).frame(width: 580, height: 385)
                } else if CommandLine.arguments.contains("--decision") || CommandLine.arguments.contains("--answer-recorded") {
                    let job = decisionJob(recorded: CommandLine.arguments.contains("--answer-recorded"))
                    let row = Item(mac: sample(remote), job: job, agent: nil, isAgent: false, otherCopies: [])
                    JobActivity(item: row, job: job).padding(20).frame(width: 492).fixedSize(horizontal: false, vertical: true)
                } else if CommandLine.arguments.contains("--owner-hold") {
                    let job = Job(id: "2026-01-01-search", title: "Review search index", issue: "", repo: "example",
                                  phase: "escalated", hold: "Policy review", home: "Sample-Studio", lease: "remote",
                                  ci: "", pr: nil, round: nil, prURL: nil, issueURL: nil, record: nil, live: true,
                                  drift: nil, identity: nil, updatedAt: nil, leaseHost: "Sample-Studio", escalation: "policy")
                    let row = Item(mac: sample(remote), job: job, agent: nil, isAgent: false, otherCopies: [])
                    JobActivity(item: row, job: job).padding(20).frame(width: 492).fixedSize(horizontal: false, vertical: true)
                } else if fullWindow {
                    FactoryWindow().frame(minWidth: 990, minHeight: 590)
                } else {
                    AgentTerminal(target: TerminalTarget(mac: sample(remote), agent: agent))
                        .frame(width: 820, height: 480)
                }
            }
            .allowsHitTesting(false)
            .environmentObject(fleet)
            .background { if !fullWindow { Color(nsColor: .windowBackgroundColor) } }
            .task {
                guard let output = ProcessInfo.processInfo.environment["GALLERY_OUTPUT"] else { return }
                try? await Task.sleep(for: .seconds(2))
                guard let window = NSApp.windows.first(where: { $0.canBecomeMain }),
                      let view = window.contentView else { exit(1) }
                if fullWindow || CommandLine.arguments.contains("--terminal") {
                    if fullWindow {
                        window.styleMask.remove(.fullSizeContentView)
                        window.setContentSize(NSSize(width: 1290, height: 730))
                    }
                    // Keep the gallery out of the Stage Manager shelf during capture.
                    window.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle, .canJoinAllApplications]
                    window.level = .floating
                    window.orderFrontRegardless()
                    try? await Task.sleep(for: .seconds(1))
                    guard window.windowNumber > 0 else { exit(1) }
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", "-o", "-l", String(window.windowNumber), output]
                    do { try capture.run() } catch { exit(1) }
                    capture.waitUntilExit()
                    guard capture.terminationStatus == 0, let frame = NSImage(contentsOfFile: output),
                          frame.size.width >= window.frame.width * 0.9 else {
                        print("Could not capture the full gallery window.")
                        exit(1)
                    }
                    exit(0)
                }
                let size = view.bounds.size
                guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil,
                    pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bytesPerRow: 0, bitsPerPixel: 0) else { exit(1) }
                bitmap.size = size
                guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { exit(1) }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                NSColor.windowBackgroundColor.setFill()
                view.bounds.fill()
                view.displayIgnoringOpacity(view.bounds, in: context)
                NSGraphicsContext.restoreGraphicsState()
                guard let image = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
                do { try image.write(to: URL(fileURLWithPath: output)) } catch { exit(1) }
                exit(0)
            }
        }
        .windowResizability(fullWindow ? .contentMinSize : .contentSize)
    }
}
#endif
