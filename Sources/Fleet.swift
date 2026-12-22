import SwiftUI
import Sparkle
import UserNotifications
import Network

@MainActor
final class Fleet: NSObject, ObservableObject {
    @Published var targets = [""] + (UserDefaults.standard.stringArray(forKey: "Macs") ?? []).filter(Probe.valid)
    @Published var machines: [String: Mac] = [:]
    @Published private(set) var alternates: [String: AlternateRoute] = {
        guard let data = UserDefaults.standard.data(forKey: "AlternateRoutes"),
              let routes = try? JSONDecoder().decode([String: AlternateRoute].self, from: data) else { return [:] }
        let primary = UserDefaults.standard.stringArray(forKey: "Macs") ?? []
        return routes.filter { primary.contains($0.key) && Probe.valid($0.value.address)
            && !primary.contains($0.value.address) }
    }()
    @Published var errors: [String: String] = [:]
    @Published var updated: [String: Date] = [:]
    @Published private var schedule = PollSchedule()
    var loading: Set<String> { schedule.loading }
    @Published var acting: Set<String> = []
    @Published var notice: String?
    @Published var launches = LaunchStore()
    @Published var followUps = FollowUpStore()
    @Published var openedLaunch: String?
    var pendingReveal: LaunchRecord?
    private var accounts = UserDefaults.standard.dictionary(forKey: "VerifiedAccounts") as? [String: String] ?? [:]
    #if WORKFLOW_TESTS
    var transport: ((Action, String, String?) async throws -> Data)?
    #endif
    @Published var recoveredDrafts: [String: [AgentReference: String]] = [:]
    @Published var scope: String? = nil {
        didSet { if oldValue != scope { rebuild() } }
    }
    @Published var page: SectionID = .machines
    @Published var selection: String?
    @Published var query = ""
    @Published var filters = QueueFilter()
    @Published var board = false
    @Published var alertsEnabled = UserDefaults.standard.bool(forKey: "JobAlerts")
    @Published var agentAlertsEnabled = UserDefaults.standard.bool(forKey: "AgentAlerts")
    private var pendingInspection: (id: String, alert: AgentAlert)?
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

    func reconciledItems(on host: String? = nil) -> [Item] {
        Item.combined(targets.compactMap { machines[$0] }, disconnected: offline, scope: host)
    }
    // Share one reconciled snapshot across badges, list, search and inspector.
    private func rebuild() {
        let previous = items.first { $0.id == selection }
        let now = Date()
        lastOffline = offline
        items = reconciledItems(on: scope).map { row in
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
        // Even an unavailable Recent Activity item supersedes an earlier alert.
        pendingInspection = nil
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

    func inspectAgent(_ alert: AgentAlert, on id: String) {
        guard targets.contains(id) else {
            pendingInspection = nil
            notice = "This Mac is no longer connected."
            return
        }
        pendingInspection = (id, alert)
        schedule.invalidate(id)
        refresh(only: id)
    }

    func select(_ section: SectionID) {
        pendingInspection = nil
        page = section
        board = false
        filters = QueueFilter()
        selection = nil
        query = ""
    }

    func reveal(_ id: String, on host: String, verifying target: JobReference? = nil) {
        // A late agent poll must not override a newer job request.
        pendingInspection = nil
        guard let item = reconciledItems(on: host).first(where: { !$0.isAgent && $0.job?.id == id }),
              target == nil || (!offline.contains(host) && target?.matches(item) == true) else {
            notice = "This job is unavailable on \(label(host)). Refresh the Mac and try again."
            return
        }
        scope = host
        select(item.job?.finished == true ? .history : .queue)
        selection = item.id
    }

    func evidence<T: Decodable>(_ action: Action, on target: String) async throws -> T {
        guard targets.contains(target), !offline.contains(target), let mac = machines[target] else { throw Failure("Mac offline.") }
        let data = try await request(action, mac.destination, account: mac.accountID)
        if let reply = try? JSONDecoder().decode([String: String].self, from: data), let error = reply["error"] {
            throw Failure(error)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func canAdd(_ address: String) -> Bool {
        Probe.valid(address) && !targets.contains(address) && !alternates.values.contains { $0.address == address }
    }

    func add(_ target: String) {
        guard canAdd(target) else { return }
        targets.append(target)
        save()
        refresh(only: target)
    }

    func remove(_ target: String) {
        guard !target.isEmpty, !acting.contains(target) else { return }
        alternates[target] = nil
        targets.removeAll { $0 == target }
        schedule.remove(target)
        recent.remove(target)
        marks.forget(target)
        launches.forget(target)
        if pendingReveal?.launch.target == target { pendingReveal = nil }
        accounts[target] = nil
        UserDefaults.standard.set(accounts, forKey: "VerifiedAccounts")
        recoveredDrafts[target] = nil
        followUps.forget(target)
        if pendingInspection?.id == target { pendingInspection = nil }
        if scope == target { scope = nil }
        machines[target] = nil
        errors[target] = nil
        updated[target] = nil
        rebuild()
        save()
    }

    private func save() {
        UserDefaults.standard.set(Array(targets.dropFirst()), forKey: "Macs")
        UserDefaults.standard.set(try? JSONEncoder().encode(alternates), forKey: "AlternateRoutes")
    }

    func alternateSetupReason(for id: String) -> String? {
        guard !id.isEmpty, targets.contains(id), let mac = machines[id], mac.destination == id,
              let account = mac.accountID, account.wholeMatch(of: /[a-f0-9]{64}/) != nil,
              !offline.contains(id) else {
            return "Connect to \(id) and refresh first. Verify the alternate before disconnecting the cable."
        }
        if acting.contains(id) { return "Waiting for the current action to finish." }
        return nil
    }

    func verifyAlternate(_ address: String, for id: String) async throws {
        if let reason = alternateSetupReason(for: id) { throw Failure(reason) }
        guard canAdd(address), alternates[id] == nil, let primary = machines[id] else {
            throw Failure("Use a different SSH destination that isn’t already saved.")
        }
        acting.insert(id)
        defer { acting.remove(id) }
        let data = try await request(.hardware, address)
        let peer = try JSONDecoder().decode(RouteIdentity.self, from: data)
        guard canAdd(address), machines[id]?.accountID == primary.accountID else {
            throw Failure("Connections changed during verification. Try again.")
        }
        alternates[id] = try AlternateRoute(primary: primary, address: address, peer: peer.accountID)
        save()
        schedule.invalidate(id)
        refresh(only: id)
    }

    func forgetAlternate(for id: String) {
        guard !acting.contains(id), let old = alternates.removeValue(forKey: id) else { return }
        if machines[id]?.destination == old.address {
            errors[id] = "Alternate removed. Checking the primary connection."
            rebuild()
        }
        save()
        schedule.invalidate(id)
        refresh(only: id)
    }

    private func request(_ action: Action, _ target: String, account: String? = nil,
                         timeout: TimeInterval? = nil) async throws -> Data {
        #if WORKFLOW_TESTS
        if let transport { return try await transport(action, target, account) }
        #endif
        #if FACTORY_GALLERY
        throw Failure("The gallery uses only synthetic data.")
        #else
        guard let script = Bundle.main.url(forResource: "probe", withExtension: "py") else {
            throw Failure("Missing Mac reader. Rebuild the app.")
        }
        return try await Task.detached {
            try Probe.run(action, on: target, script: script, timeout: timeout, account: account)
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
                    let alternate = alternates[target]
                    var mac = try await AlternateRoute.poll(target, alternate: alternate,
                                                           expected: accounts[target] ?? machines[target]?.accountID) { address in
                        let data = try await self.request(.snapshot, address, timeout: alternate == nil ? nil : 20)
                        return try JSONDecoder().decode(Mac.self, from: data)
                    }
                    if let account = mac.accountID,
                       let duplicate = targets.first(where: { $0 != target && machines[$0]?.accountID == account }) {
                        throw Failure("This Mac is already listed as \(label(duplicate)). Use its alternate connection instead.")
                    }
                    guard let account = mac.accountID, account.wholeMatch(of: /[a-f0-9]{64}/) != nil,
                          accounts[target] == nil || accounts[target] == account else {
                        throw Failure("Mac or login could not be verified. Check the connection before reconnecting.")
                    }
                    let received = Date()
                    guard schedule.finish(target, ticket: read, success: true, now: received) else { return }
                    mac.id = target
                    if accounts[target] == nil {
                        accounts[target] = account
                        UserDefaults.standard.set(accounts, forKey: "VerifiedAccounts")
                    }
                    let previous = offline.contains(target) ? nil : machines[target]
                    mac.trackActivity(since: previous, now: received)
                    if previous == nil {
                        marks.clearSnoozes(on: target)
                        if machines[target] != nil && errors[target] != nil {
                            recent.connection(target, online: true, now: received)
                        }
                    }
                    recent.observe(previous: previous, current: mac, now: received)
                    marks.reconcile(mac, now: received)
                    if agentAlertsEnabled {
                        for event in AgentAlert.changes(from: previous, to: mac) {
                            notify(event, on: mac)
                        }
                    }
                    machines[target] = mac
                    updated[target] = received
                    errors[target] = nil
                    if recent.hasPendingDecisions {
                        let rows = reconciledItems()
                        let alerts = recent.confirmedDecisions(in: rows, enabled: alertsEnabled)
                        for (event, row) in alerts where marks.until(row, now: received) == nil {
                            notify(event, on: row.mac)
                        }
                    }
                    revealCreated(on: mac)
                } catch {
                    guard schedule.finish(target, ticket: read, success: false, now: Date()) else { return }
                    if machines[target] != nil && errors[target] == nil {
                        recent.connection(target, online: false, now: Date())
                    }
                    errors[target] = error.localizedDescription
                }
                rebuild()
                if let pending = pendingInspection, pending.id == target {
                    pendingInspection = nil
                    guard !offline.contains(target), let mac = machines[target],
                          let item = pending.alert.resolve(in: mac) else {
                        notice = "The original agent is unavailable on \(label(target))."
                        return
                    }
                    scope = target
                    select(.agents)
                    selection = item.id
                }
            }
        }
    }

    func perform(_ action: Action, on target: String, launch: LaunchRequest? = nil, followUp: FollowUp? = nil) {
        guard available.contains(target), let mac = machines[target], let account = mac.accountID else { return }
        acting.insert(target)
        notice = nil
        Task {
            defer {
                schedule.invalidate(target)
                acting.remove(target)
                refresh(only: target)
            }
            let reply: [String: String]
            do {
                let result = try await request(action, mac.destination, account: account)
                reply = try JSONDecoder().decode([String: String].self, from: result)
            } catch {
                reply = ["error": "No confirmation. Check Herdr before retrying. " + error.localizedDescription]
            }
            if let launch {
                receiveLaunch(launch, reply: reply, from: mac)
            } else if let followUp {
                followUps.receive(followUp, reply: reply)
                if followUps.unconfirmed[followUp.key]?.contains(where: { $0.id == followUp.id }) == true {
                    notice = "Delivery unconfirmed. Check Herdr before sending again. Review the text in Send Task."
                } else {
                    notice = reply["error"] ?? reply["message"] ?? "Task sent to Herdr."
                }
            } else {
                notice = reply["message"] ?? reply["error"] ?? "No confirmation from Herdr."
            }
        }
    }
}

#if !FACTORY_GALLERY && !WORKFLOW_TESTS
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
