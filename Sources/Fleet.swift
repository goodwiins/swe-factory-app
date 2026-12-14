import SwiftUI
import Sparkle
import UserNotifications
import Network

@MainActor
final class Fleet: NSObject, ObservableObject {
    @Published var targets = [""] + (UserDefaults.standard.stringArray(forKey: "Macs") ?? []).filter(Probe.valid)
    @Published var machines: [String: Mac] = [:]
    @Published var errors: [String: String] = [:]
    @Published var updated: [String: Date] = [:]
    @Published private var schedule = PollSchedule()
    var loading: Set<String> { schedule.loading }
    @Published var acting: Set<String> = []
    @Published var notice: String?
    @Published var scope: String? = nil {
        didSet { if oldValue != scope { rebuild() } }
    }
    @Published var page: SectionID = .machines
    @Published var selection: String?
    @Published var query = ""
    @Published var filters = QueueFilter()
    @Published var board = false
    @Published var alertsEnabled = UserDefaults.standard.bool(forKey: "JobAlerts")
    @Published var requestingAlerts = false
    @Published var grouping = QueueGrouping.none
    @Published var agentOrder = AgentOrder.priority
    @Published private(set) var items: [Item] = []
    @Published private(set) var recent = RecentActivity()
    private var marks = TriageMarks()
    private var lastOffline = Set<String>()

    var offline: Set<String> {
        Set(errors.keys).union(PollSchedule.stale(updated, now: Date()))
    }

    var visible: [Mac] {
        targets.filter { scope == nil || scope == $0 }.compactMap { machines[$0] }
    }
    // Share one reconciled snapshot across badges, list, search and inspector.
    private func rebuild() {
        let previous = items.first { $0.id == selection }
        let now = Date()
        lastOffline = offline
        items = Item.combined(visible, disconnected: lastOffline).map { row in
            var item = row
            item.pinned = row.job?.finished == false && marks.pinned(row)
            item.snoozedUntil = marks.until(row, now: now)
            return item
        }
        if let previous, let replacement = previous.replacement(in: items), replacement != selection {
            selection = replacement
        }
    }

    func togglePin(_ row: Item) {
        marks.togglePin(row)
        rebuild()
    }

    func snooze(_ row: Item, minutes: Int?) {
        marks.snooze(row, until: minutes.map { Date().addingTimeInterval(Double($0) * 60) })
        rebuild()
    }

    var openJobs: [Item] { items.filter { $0.belongs(to: .queue) } }

    var sections: [RowSection] {
        var rows = items.filter { $0.belongs(to: page) && $0.matches(query) }
        if page == .queue {
            rows = filters.apply(rows)
        } else if page.showsAgents {
            rows.sort(by: agentOrder.precedes)
        } else {
            rows.sort {
                if $0.attention != $1.attention { return $0.attention }
                if $0.job?.id != $1.job?.id { return ($0.job?.id ?? "") > ($1.job?.id ?? "") }
                return $0.id < $1.id
            }
        }
        return RowSection.sections(rows, grouping: page == .queue && !board ? grouping : .none,
                                   separateOffline: page == .needs || page.showsAgents)
    }
    var filtered: [Item] { sections.flatMap(\.items) }

    func navigateAttention(forward: Bool) {
        if page != .needs { select(.needs) }
        guard let next = RowSection.nextAttention(in: filtered, after: selection, forward: forward) else {
            notice = "No current, unsnoozed items need attention in this view."
            return
        }
        selection = next
    }

    func inspect(_ change: RecentChange) {
        guard targets.contains(change.host) else { return }
        if change.subject == .mac {
            scope = change.host
            select(.machines)
            return
        }
        guard !offline.contains(change.host), let mac = machines[change.host],
              let item = change.resolve(in: mac) else {
            notice = "The original item is unavailable on \(label(change.host))."
            return
        }
        scope = change.host
        select(item.isAgent ? .agents : (item.job?.finished == true ? .history : .queue))
        selection = item.id
    }

    func select(_ section: SectionID) {
        page = section
        board = false
        filters = QueueFilter()
        selection = nil
        query = ""
    }

    func reveal(_ id: String, on host: String, verifying target: JobReference? = nil) {
        guard let mac = machines[host], mac.id == host,
              let item = Item.all(mac).first(where: { !$0.isAgent && $0.job?.id == id }),
              target == nil || (!offline.contains(host) && target?.matches(item) == true) else {
            notice = "This job is unavailable on \(label(host)). Refresh the Mac and try again."
            return
        }
        scope = host
        select(item.job?.finished == true ? .history : .queue)
        selection = item.id
    }

    func evidence<T: Decodable>(_ action: Action, on target: String) async throws -> T {
        guard targets.contains(target), !offline.contains(target) else { throw Failure("Mac offline.") }
        let data = try await request(action, target)
        if let reply = try? JSONDecoder().decode([String: String].self, from: data), let error = reply["error"] {
            throw Failure(error)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func add(_ target: String) {
        guard Probe.valid(target), !targets.contains(target) else { return }
        targets.append(target)
        save()
        refresh(only: target)
    }

    func remove(_ target: String) {
        guard !target.isEmpty else { return }
        targets.removeAll { $0 == target }
        schedule.remove(target)
        recent.remove(target)
        marks.forget(target)
        if scope == target { scope = nil }
        machines[target] = nil
        errors[target] = nil
        updated[target] = nil
        rebuild()
        save()
    }

    private func save() { UserDefaults.standard.set(Array(targets.dropFirst()), forKey: "Macs") }

    private func request(_ action: Action, _ target: String) async throws -> Data {
        #if FACTORY_GALLERY
        throw Failure("The gallery uses only synthetic data.")
        #else
        guard let script = Bundle.main.url(forResource: "probe", withExtension: "py") else {
            throw Failure("Missing Mac reader. Rebuild the app.")
        }
        return try await Task.detached {
            try Probe.run(action, on: target, script: script)
        }.value
        #endif
    }

    func refresh(force: Bool = true, only: String? = nil) {
        let now = Date()
        if lastOffline != offline || items.contains(where: { ($0.snoozedUntil ?? .distantFuture) <= now }) {
            rebuild()
        }
        for target in targets where only == nil || target == only {
            guard let read = schedule.begin(target, now: now, force: force) else { continue }
            Task {
                do {
                    let data = try await request(.snapshot, target)
                    var mac = try JSONDecoder().decode(Mac.self, from: data)
                    let received = Date()
                    guard schedule.finish(target, ticket: read, success: true, now: received) else { return }
                    mac.id = target
                    let previous = offline.contains(target) ? nil : machines[target]
                    mac.trackActivity(since: previous, now: received)
                    if previous == nil {
                        marks.clearSnoozes(on: target)
                        if machines[target] != nil && errors[target] != nil {
                            recent.connection(target, online: true, now: received)
                        }
                    }
                    let alerts = recent.observe(previous: previous, current: mac, now: received)
                    marks.reconcile(mac, now: received)
                    if alertsEnabled {
                        for event in alerts {
                            notify(event, on: mac)
                        }
                    }
                    machines[target] = mac
                    updated[target] = received
                    errors[target] = nil
                } catch {
                    guard schedule.finish(target, ticket: read, success: false, now: Date()) else { return }
                    if machines[target] != nil && errors[target] == nil {
                        recent.connection(target, online: false, now: Date())
                    }
                    errors[target] = error.localizedDescription
                }
                rebuild()
            }
        }
    }

    func start(_ runtime: String, project: String, initial: String, on target: String) {
        guard available.contains(target), let mac = machines[target],
              mac.supports("agentControls"), mac.projects.contains(project) else { return }
        let key = "pending.\(target).\(runtime).\(project)"
        let nonce = UserDefaults.standard.string(forKey: key) ?? String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        UserDefaults.standard.set(nonce, forKey: key)
        perform(.start(runtime, project, nonce, host: mac.host, initial: initial), on: target)
    }

    func perform(_ action: Action, on target: String) {
        guard available.contains(target) else { return }
        acting.insert(target)
        notice = nil
        Task {
            defer { acting.remove(target); refresh(only: target) }
            do {
                let result = try await request(action, target)
                let reply = try JSONDecoder().decode([String: String].self, from: result)
                if case .start(let kind, let repo, _, _, _) = action, reply["message"] != nil {
                    UserDefaults.standard.removeObject(forKey: "pending.\(target).\(kind).\(repo)")
                }
                notice = (reply["message"] ?? reply["error"] ?? "No confirmation from Herdr.")
            } catch {
                notice = "No confirmation. Check Herdr before retrying. " + error.localizedDescription
            }
        }
    }
}

#if !FACTORY_GALLERY
@main
struct FactoryApp: App {
    @StateObject private var fleet = Fleet()
    private let updates = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        Window("SWE Factory", id: "factory") {
            FactoryWindow()
                .environmentObject(fleet)
                .frame(minWidth: 990, minHeight: 590)
                .task {
                    UNUserNotificationCenter.current().delegate = fleet
                    fleet.refresh()
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(5)) } catch { return }
                        fleet.refresh(force: false)
                    }
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                    fleet.refresh()
                }
                .task {
                    for await path in NWPathMonitor().dropFirst() where path.status == .satisfied {
                        for target in fleet.targets where !target.isEmpty {
                            fleet.refresh(only: target)
                        }
                    }
                }
        }
        .defaultSize(width: 1210, height: 750)
        .commands {
            CommandGroup(after: .appInfo) {
                UpdateMenu(controller: updates)
            }
            CommandGroup(replacing: .newItem) {
                Button("Refresh Macs") { fleet.refresh() }.keyboardShortcut("r")
                Button("Next item needing attention") { fleet.navigateAttention(forward: true) }
                    .keyboardShortcut("]", modifiers: [.command, .option])
                Button("Previous item needing attention") { fleet.navigateAttention(forward: false) }
                    .keyboardShortcut("[", modifiers: [.command, .option])
            }
        }
    }
}
#endif

private struct UpdateMenu: View {
    let controller: SPUStandardUpdaterController
    private typealias MenuState<Value> = SwiftUI.State<Value>
    @MenuState private var available = false
    @MenuState private var automatic = false

    var body: some View {
        Button("Check for Updates…") { controller.checkForUpdates(nil) }
            .disabled(!available)
            .onReceive(controller.updater.publisher(for: \.canCheckForUpdates)) { available = $0 }
        Toggle("Install Updates Automatically", isOn: Binding(
            get: { automatic },
            set: { enabled in
                let updater = controller.updater
                if enabled && !updater.automaticallyChecksForUpdates {
                    updater.automaticallyChecksForUpdates = true
                }
                updater.automaticallyDownloadsUpdates = enabled
            }
        ))
        .onReceive(controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .combineLatest(controller.updater.publisher(for: \.automaticallyDownloadsUpdates))) {
                automatic = $0 && $1
            }
    }
}
