import SwiftUI
import Sparkle

@MainActor
final class Fleet: ObservableObject {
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

    var visible: [Mac] {
        targets.filter { scope == nil || scope == $0 }.compactMap { machines[$0] }
    }
    var items: [Item] { Item.combined(visible, disconnected: Set(errors.keys)) }
    var filtered: [Item] {
        items.filter { $0.belongs(to: page) && (query.isEmpty || $0.search.localizedCaseInsensitiveContains(query)) }
            .sorted {
                if $0.attention != $1.attention { return $0.attention }
                if $0.isAgent { return $0.heading.localizedStandardCompare($1.heading) == .orderedAscending }
                return ($0.job?.id ?? "") > ($1.job?.id ?? "")
            }
    }

    func select(_ section: SectionID) {
        page = section
        selection = nil
        query = ""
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
            loading.insert(target)
            Task {
                defer { loading.remove(target) }
                do {
                    let data = try await request(.snapshot, target)
                    var mac = try JSONDecoder().decode(Mac.self, from: data)
                    guard targets.contains(target) else { return }
                    mac.id = target
                    machines[target] = mac
                    updated[target] = Date()
                    errors[target] = nil
                } catch {
                    guard targets.contains(target) else { return }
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
