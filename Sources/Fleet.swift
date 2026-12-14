import SwiftUI
import Sparkle
import UserNotifications

@MainActor
final class Fleet: NSObject, ObservableObject {
    @Published var targets = [""] + (UserDefaults.standard.stringArray(forKey: "Macs") ?? []).filter(Probe.valid)
    @Published var machines: [String: Mac] = [:]
    @Published var errors: [String: String] = [:]
    @Published var updated: [String: Date] = [:]
    @Published var loading: Set<String> = []
    @Published var acting: Set<String> = []
    @Published var notice: String?
    @Published var scope: String? = nil
    @Published var page: SectionID = .machines
    @Published var selection: String?
    @Published var query = ""
    @Published var filters = QueueFilter()
    @Published var board = false
    @Published var alertsEnabled = UserDefaults.standard.bool(forKey: "JobAlerts")
    @Published var requestingAlerts = false
    private var pendingReads: [String: UUID] = [:]

    var offline: Set<String> {
        Set(errors.keys).union(updated.compactMap { id, date in
            Date().timeIntervalSince(date) > 45 ? id : nil
        })
    }

    var visible: [Mac] {
        targets.filter { scope == nil || scope == $0 }.compactMap { machines[$0] }
    }
    var items: [Item] { Item.combined(visible, disconnected: offline) }
    var openJobs: [Item] { items.filter { $0.belongs(to: .queue) } }
    var filtered: [Item] {
        let results = items.filter { $0.belongs(to: page) && (query.isEmpty || $0.search.localizedCaseInsensitiveContains(query)) }
        if page == .queue { return filters.apply(results) }
        return results.sorted {
                if $0.attention != $1.attention { return $0.attention }
                if $0.isAgent { return $0.heading.localizedStandardCompare($1.heading) == .orderedAscending }
                return ($0.job?.id ?? "") > ($1.job?.id ?? "")
            }
    }

    func select(_ section: SectionID) {
        page = section
        board = false
        filters = QueueFilter()
        selection = nil
        query = ""
    }

    func reveal(_ id: String, on host: String) {
        guard let item = machines[host].flatMap({ Item.all($0).first { !$0.isAgent && $0.job?.id == id } }) else {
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
        refresh()
    }

    func remove(_ target: String) {
        guard !target.isEmpty else { return }
        targets.removeAll { $0 == target }
        pendingReads[target] = nil
        loading.remove(target)
        if scope == target { scope = nil }
        machines[target] = nil
        errors[target] = nil
        updated[target] = nil
        save()
    }

    private func save() { UserDefaults.standard.set(Array(targets.dropFirst()), forKey: "Macs") }

    private func request(_ action: Action, _ target: String) async throws -> Data {
        guard let script = Bundle.main.url(forResource: "probe", withExtension: "py") else {
            throw Failure("Missing Mac reader. Rebuild the app.")
        }
        return try await Task.detached {
            try Probe.run(action, on: target, script: script)
        }.value
    }

    func refresh() {
        for target in targets where !loading.contains(target) {
            let read = UUID()
            pendingReads[target] = read
            loading.insert(target)
            Task {
                defer {
                    if pendingReads[target] == read {
                        pendingReads[target] = nil
                        loading.remove(target)
                    }
                }
                do {
                    let data = try await request(.snapshot, target)
                    var mac = try JSONDecoder().decode(Mac.self, from: data)
                    guard pendingReads[target] == read else { return }
                    mac.id = target
                    mac.trackActivity(since: offline.contains(target) ? nil : machines[target], now: Date())
                    if alertsEnabled && !offline.contains(target) {
                        for event in JobEvent.changes(from: machines[target], to: mac) {
                            notify(event, on: mac)
                        }
                    }
                    machines[target] = mac
                    updated[target] = Date()
                    errors[target] = nil
                } catch {
                    guard pendingReads[target] == read else { return }
                    errors[target] = error.localizedDescription
                }
            }
        }
    }

    func start(_ runtime: String, project: String, on target: String) {
        let key = "pending.\(target).\(runtime).\(project)"
        let nonce = UserDefaults.standard.string(forKey: key) ?? String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        UserDefaults.standard.set(nonce, forKey: key)
        perform(.start(runtime, project, nonce), on: target)
    }

    func perform(_ action: Action, on target: String) {
        guard available.contains(target) else { return }
        acting.insert(target)
        notice = nil
        Task {
            defer { acting.remove(target); refresh() }
            do {
                let result = try await request(action, target)
                let reply = try JSONDecoder().decode([String: String].self, from: result)
                if case .start(let kind, let repo, _) = action, reply["message"] != nil {
                    UserDefaults.standard.removeObject(forKey: "pending.\(target).\(kind).\(repo)")
                }
                notice = (reply["message"] ?? reply["error"] ?? "No confirmation from Herdr.")
            } catch {
                notice = "No confirmation. Check Herdr before retrying. " + error.localizedDescription
            }
        }
    }
}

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
                    while !Task.isCancelled {
                        fleet.refresh()
                        try? await Task.sleep(for: .seconds(15))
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
            }
        }
    }
}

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
