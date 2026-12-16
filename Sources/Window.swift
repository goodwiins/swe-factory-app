import SwiftUI

// The standalone Command Line Tools include the property wrapper without the SwiftUI macro plugin.
private typealias WindowState<Value> = SwiftUI.State<Value>

struct FactoryWindow: View {
    @EnvironmentObject var fleet: Fleet
    @WindowState private var add = false
    #if FACTORY_GALLERY
    @WindowState private var launch: LaunchTarget? = LaunchTarget(id: "")
    #else
    @WindowState private var launch: LaunchTarget?
    #endif
    @WindowState private var address = ""

    var body: some View {
        Group {
            if fleet.board && fleet.page == .queue {
                NavigationSplitView {
                    sidebar
                } detail: {
                    VStack(spacing: 0) {
                        banner
                        JobBoard()
                    }
                    .navigationTitle("Active jobs")
                }
            } else {
                NavigationSplitView {
                    sidebar
                } content: {
                    contentPane
                } detail: {
                    detailPane
                }
            }
        }
        .toolbar {
            RecentActivityButton()
            if fleet.page == .queue {
                Button(fleet.board ? "List" : "Board", systemImage: fleet.board ? "list.bullet" : "rectangle.split.3x1") {
                    fleet.board.toggle()
                }
                .help(fleet.board ? "Show list" : "Show Kanban board")
                Button(fleet.alertsEnabled ? "Disable job alerts" : "Enable job alerts",
                       systemImage: fleet.alertsEnabled ? "bell.fill" : "bell") {
                    fleet.setAlerts(!fleet.alertsEnabled)
                }
                .disabled(fleet.requestingAlerts)
                .help(fleet.alertsEnabled ? "Turn off job alerts" : "Notify when an agent finishes or needs input, or a job needs a decision")
            }
            if fleet.page.showsAgents {
                Button(fleet.agentAlertsEnabled ? "Disable independent agent alerts" : "Enable independent agent alerts",
                       systemImage: fleet.agentAlertsEnabled ? "bell.fill" : "bell") {
                    fleet.setAlerts(!fleet.agentAlertsEnabled, independent: true)
                }
                .disabled(fleet.requestingAlerts)
                .help(fleet.agentAlertsEnabled ? "Turn off independent agent alerts" :
                        "Notify when an independent agent finishes or needs input")
            }
            Button("New Agent", systemImage: "plus") { begin(fleet.scope ?? fleet.available.first ?? "") }
                .keyboardShortcut("n")
                .disabled(fleet.available.isEmpty || (fleet.scope.map { !fleet.available.contains($0) } ?? false))
                .help("New Herdr agent (⌘N)")
        }
        .labeledContentStyle(FactStyle())
        .sheet(isPresented: $add) { connectionSheet }
        .sheet(item: $launch) { target in
            NewAgentSheet(destination: target.id).environmentObject(fleet)
        }
    }

    private var sidebar: some View {
        List(selection: Binding(get: { fleet.page }, set: { fleet.select($0) })) {
            let items = fleet.items
            Section("Factory") {
                ForEach([SectionID.queue, .needs, .prs, .history]) { section in
                    Label(section.rawValue, systemImage: section.icon)
                        .badge(items.filter { $0.countsInBadge(section) }.count).tag(section)
                }
            }
            Section("Herdr") {
                ForEach([SectionID.agents, .blocked]) { section in
                    Label(section.rawValue, systemImage: section.icon)
                        .badge(items.filter { $0.countsInBadge(section) }.count).tag(section)
                }
            }
            Section("Machines") {
                Label("Macs", systemImage: SectionID.machines.icon)
                    .badge(fleet.targets.count).tag(SectionID.machines)
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 185, ideal: 215, max: 280)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if fleet.targets.count > 3 {
                    ScrollView { macSummaries }.frame(height: 183)
                } else {
                    macSummaries
                }
                Divider()
                Button("Add Mac", systemImage: "plus") { add = true }.buttonStyle(.plain)
            }
            .font(.callout).padding()
        }
        .navigationTitle("SWE Factory")
    }

    private var macSummaries: some View {
        VStack(spacing: 12) {
            ForEach(fleet.targets, id: \.self) { id in SidebarMac(id: id) }
        }
    }

    private var contentPane: some View {
        VStack(spacing: 0) {
            if fleet.page == .machines {
                List(selection: $fleet.scope) {
                    ForEach(fleet.targets, id: \.self) { id in
                        MacRow(target: id).tag(id)
                    }
                }
                .listStyle(.inset)
            } else {
                HStack {
                    Picker("Mac", selection: $fleet.scope) {
                        Text("All Macs").tag(nil as String?)
                        ForEach(fleet.targets, id: \.self) { id in Text(fleet.label(id)).tag(Optional(id)) }
                    }.pickerStyle(.menu).labelsHidden().fixedSize()
                    Spacer()
                    if fleet.page.showsAgents {
                        Menu {
                            Picker("Sort agents", selection: $fleet.agentOrder) {
                                ForEach(AgentOrder.allCases, id: \.self) { order in Text(order.rawValue).tag(order) }
                            }.pickerStyle(.inline)
                        } label: {
                            Label("Sort agents", systemImage: "arrow.up.arrow.down")
                        }
                        .menuStyle(.borderlessButton).labelStyle(.iconOnly).fixedSize()
                        .help("Sort agents by \(fleet.agentOrder.rawValue.lowercased())")
                    }
                    let noun = fleet.page == .needs ? "item" : (fleet.page.showsAgents ? "agent" : "job")
                    let results = fleet.filtered
                    let retained = fleet.page.showsAgents || fleet.page == .needs ? results.filter(\.offline).count : 0
                    let snoozed = fleet.page == .needs ? results.filter { $0.snoozedUntil != nil }.count : 0
                    Group {
                        if fleet.page == .needs && (retained > 0 || snoozed > 0) {
                            Text("\(results.count - retained - snoozed) current · \(results.count) total")
                        } else if retained > 0 {
                            Text("\(results.count - retained) live · \(retained) last seen")
                        } else {
                            Text("\(results.count) \(noun)\(results.count == 1 ? "" : "s")")
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                Divider()
                if fleet.page == .queue { QueueControls(); Divider() }
                queue
            }
            Divider()
            HStack {
                if !fleet.loading.isEmpty { ProgressView().controlSize(.small) }
                Text(fleet.status).lineLimit(2)
                Spacer()
                Button { fleet.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                }.buttonStyle(.plain).help("Refresh Macs (⌘R)")
            }
            .foregroundStyle(.secondary).font(.caption).padding(12)
        }
        .navigationTitle(fleet.page.rawValue)
        .navigationSplitViewColumnWidth(min: 285, ideal: 360, max: 520)
    }

    @ViewBuilder private var banner: some View {
        if let note = fleet.notice {
            HStack {
                Text(note).textSelection(.enabled)
                Spacer()
                Button { fleet.notice = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).accessibilityLabel("Dismiss")
            }.padding().background(.tint.opacity(0.08))
        }
    }

    private var detailPane: some View {
        VStack(spacing: 0) {
            banner
            if fleet.page == .machines {
                machine(fleet.scope ?? "")
            } else if let item = fleet.filtered.first(where: { $0.id == fleet.selection }) ?? fleet.filtered.first {
                Inspector(item: item)
                    .id(item.id)
            } else {
                ContentUnavailableView(fleet.query.isEmpty && !fleet.filters.hasFilters ? "No \(fleet.page.rawValue.lowercased())" : "No results",
                                       systemImage: fleet.page.icon,
                                       description: Text(fleet.query.isEmpty && !fleet.filters.hasFilters ? "Check your Macs or select a different view." : "Try a different search."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var queue: some View {
        let sections = fleet.sections
        let items = sections.flatMap(\.items)
        return List(selection: $fleet.selection) {
            ForEach(sections) { section in
                Section {
                    ForEach(section.items) { item in
                        ItemRow(item: item).tag(item.id)
                            .contextMenu { TriageActions(item: item) }
                    }
                } header: {
                    if let title = section.title { Text("\(title) · \(section.items.count)") }
                }
            }
        }
        .listStyle(.inset)
        // Rebuild the native table when a filter also reorders its selected row.
        // Otherwise AppKit can re-enter its selection delegate during the update.
        .id(fleet.filters)
        .id(fleet.grouping)
        .id(fleet.agentOrder)
        .id(fleet.query)
        .searchable(text: $fleet.query, placement: .automatic, prompt: "Jobs, issues, agents")
        .task(id: items.map(\.id)) {
            let ids = items.map(\.id)
            guard !Task.isCancelled else { return }
            if !ids.contains(fleet.selection ?? "") { fleet.selection = ids.first }
        }
    }

    private func begin(_ target: String) {
        guard fleet.available.contains(target) else { return }
        launch = LaunchTarget(id: target)
    }

    private func machine(_ id: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Image(systemName: id.isEmpty ? "macmini" : "laptopcomputer").font(.largeTitle).foregroundStyle(.tint)
                    VStack(alignment: .leading) {
                        Text(fleet.label(id)).font(.title.bold())
                        Text(id.isEmpty ? "This Mac" : "SSH · \(fleet.machines[id]?.destination ?? id)")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Refresh") { fleet.refresh(only: id) }
                }
                if let error = fleet.errors[id] {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let mac = fleet.machines[id] {
                    GroupBox {
                        VStack(spacing: 12) {
                            LabeledContent("Processor", value: mac.chip)
                            LabeledContent("Connection", value: mac.link)
                            LabeledContent("Memory", value: mac.memory)
                            if let free = mac.free {
                                ProgressView(value: Double(free), total: 100).accessibilityLabel("Free memory")
                                LabeledContent(fleet.offline.contains(id) ? "Memory free at last reading" : "System memory free", value: "\(free)%")
                            }
                        }.padding(10)
                    }
                    VStack(spacing: 12) {
                        if let load = Workload(mac, offline: fleet.offline.contains(id)) {
                            LabeledContent("Agents", value: load.label)
                        }
                        LabeledContent("Job source", value: fleet.offline.contains(id) ? "Last reading" : mac.sourceName)
                        LabeledContent("Herdr", value: fleet.offline.contains(id) ? "Offline" : mac.herdrError ?? "Connected")
                        if let date = fleet.updated[id] { LabeledContent("Last reading") { Text(date, style: .time) } }
                        if mac.recordError { Label("Some Factory session records could not be read.", systemImage: "exclamationmark.triangle") }
                    }
                    Divider()
                    HStack {
                        Button("Active jobs (\(mac.jobs.filter { !$0.finished }.count))") { fleet.scope = id; fleet.select(.queue) }
                        Button("Agents (\(mac.agents.count))") { fleet.scope = id; fleet.select(.agents) }
                        Spacer()
                        Button("New Agent") { begin(id) }
                            .buttonStyle(.borderedProminent).disabled(!fleet.available.contains(id))
                    }
                }
                if !id.isEmpty {
                    AlternateConnection(id: id).id(id)
                }
                if let mac = fleet.machines[id], !mac.agents.isEmpty {
                    Divider()
                    Text("Herdr agents").font(.headline)
                    ForEach(mac.agents.sorted { $0.status == "blocked" && $1.status != "blocked" }.prefix(6)) { agent in
                        Button {
                            fleet.scope = id
                            fleet.select(.agents)
                            fleet.selection = id + "/agent/" + agent.id
                        } label: {
                            HStack {
                                Image(systemName: "terminal").foregroundStyle(.secondary)
                                Text(agent.heading).lineLimit(1)
                                Spacer()
                                Status(value: fleet.offline.contains(id) ? "Last seen · \(agent.status)" : agent.status)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if mac.agents.count > 6 {
                        Button("View all agents") { fleet.scope = id; fleet.select(.agents) }
                    }
                }
                if !id.isEmpty {
                    Button("Disconnect Mac") { fleet.remove(id) }
                        .disabled(fleet.acting.contains(id)).help("Forgets this connection. Agents keep running.")
                }
            }
            .padding(30).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var connectionSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Add a Mac", systemImage: "laptopcomputer").font(.title2.bold())
            Text("Use an SSH alias or user@address with an existing trusted login. For Thunderbolt, choose the other Mac’s Thunderbolt IP address.")
            TextField("SSH destination", text: $address, prompt: Text("work-laptop")).textFieldStyle(.roundedBorder)
            Text("Status updates every 15 seconds over SSH. Agent controls and terminals run only when requested.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { add = false }.keyboardShortcut(.cancelAction)
                Button("Connect") {
                    fleet.add(address)
                    fleet.scope = address
                    fleet.select(.machines)
                    address = ""
                    add = false
                }.keyboardShortcut(.defaultAction)
                    .disabled(!fleet.canAdd(address))
            }
        }.padding(26).frame(width: 420)
    }
}

struct AlternateConnection: View {
    @EnvironmentObject var fleet: Fleet
    @WindowState private var address = ""
    @WindowState private var error: String?
    let id: String

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Label("SSH connections", systemImage: "network").font(.headline)
                LabeledContent("Preferred", value: id)
                if let alternate = fleet.alternates[id] {
                    LabeledContent("Alternate", value: alternate.address)
                    if let mac = fleet.machines[id] {
                        LabeledContent(fleet.offline.contains(id) ? "Last used" : "In use", value: mac.destination)
                    }
                    Button("Remove Alternate") { fleet.forgetAlternate(for: id) }
                        .disabled(fleet.acting.contains(id))
                } else {
                    Text("Add a trusted SSH destination for the same Mac and login. Only monitoring switches automatically. Reopen terminals after a switch.")
                        .font(.callout).foregroundStyle(.secondary)
                    HStack {
                        TextField("Alternate SSH destination", text: $address).textFieldStyle(.roundedBorder)
                        Button("Verify & Add") {
                            let candidate = address
                            error = nil
                            Task {
                                do {
                                    try await fleet.verifyAlternate(candidate, for: id)
                                    address = ""
                                } catch { self.error = error.localizedDescription }
                            }
                        }.disabled(!fleet.canAdd(address) || fleet.machines[id]?.accountID == nil)
                    }.disabled(fleet.acting.contains(id))
                    if let error { Text(error).foregroundStyle(.orange) }
                }
            }.padding(10)
        }.labeledContentStyle(FactStyle())
    }
}

private struct LaunchTarget: Identifiable {
    let id: String
}

private struct NewAgentSheet: View {
    @EnvironmentObject var fleet: Fleet
    @Environment(\.dismiss) private var dismiss
    @WindowState var destination: String
    @WindowState private var runtime = "codex"
    @WindowState private var project: String?
    @WindowState private var initialTask = ""
    @WindowState private var selectedCheckout: String?
    @WindowState private var confirmAnother = false
    @WindowState private var replacing: String?

    private var task: String { initialTask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : initialTask }
    private var controlsAvailable: Bool { fleet.machines[destination]?.supports("agentControls") == true }
    private var projects: [String] {
        let pending = PendingLaunch.projects(on: destination, runtime: runtime)
        return Set((fleet.machines[destination]?.projects ?? []) + pending).sorted()
    }
    private var selectedProject: String? { project.flatMap { projects.contains($0) ? $0 : nil } }
    private var launch: PendingLaunch? {
        selectedProject.map { PendingLaunch(target: destination, runtime: runtime, project: $0) }
    }
    private var checkout: String? { selectedProject.flatMap { fleet.machines[destination]?.checkouts?[$0] } }
    private var ready: Bool { controlsAvailable && fleet.available.contains(destination) }

    private func start(replacing nonce: String? = nil) {
        guard let launch, let checkout, checkout == selectedCheckout,
              fleet.start(launch, checkout: checkout, initial: nonce == nil ? task : "", replacing: nonce) else { return }
        fleet.scope = destination
        fleet.select(.agents)
        dismiss()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("New Herdr agent", systemImage: "terminal").font(.title2.bold())
            Picker("Mac", selection: $destination) {
                ForEach(fleet.targets, id: \.self) { id in Text(fleet.label(id)).tag(id) }
            }.onChange(of: destination, initial: true) {
                project = projects.count == 1 ? projects.first : nil
                selectedCheckout = checkout
            }
            if projects.isEmpty {
                HStack {
                    Label("No Factory projects available on \(fleet.label(destination)).", systemImage: "folder.badge.questionmark")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Refresh") { fleet.refresh(only: destination) }
                        .disabled(fleet.loading.contains(destination))
                }
            } else {
                Picker("Factory project", selection: $project) {
                    Text("Choose a project").tag(nil as String?)
                    ForEach(projects, id: \.self) { name in
                        let pending = PendingLaunch(target: destination, runtime: runtime, project: name)
                        Text(pending.pendingID() == nil ? name : name + " · Check launch").tag(Optional(name))
                    }
                }.onChange(of: project) { selectedCheckout = checkout }
            }
            Picker("Agent", selection: $runtime) {
                Text("Codex").tag("codex")
                Text("Claude Code").tag("claude")
            }.pickerStyle(.segmented)
            if let launch, let nonce = launch.pendingID() {
                recovery(launch, nonce: nonce)
            } else {
                TextField("Initial task (optional)", text: $initialTask, axis: .vertical)
                    .lineLimit(2...5).textFieldStyle(.roundedBorder)
                Text("Opens a new Herdr workspace in the selected project on \(fleet.label(destination)). Factory leases stay unchanged.")
                    .foregroundStyle(.secondary)
            }
            if selectedProject != nil && selectedCheckout != checkout {
                Text("The Factory checkout changed. Choose the project again.").foregroundStyle(.orange)
            }
            if !controlsAvailable {
                Text("Agent controls are unavailable. Refresh and check the Mac’s connection and Factory records.")
                    .font(.callout).foregroundStyle(.orange)
            }
            if let selectedProject, fleet.machines.values.contains(where: { $0.jobs.contains { !$0.finished && $0.repo == selectedProject } }) {
                Label("Active jobs use this repository. Check the job’s lease and worktree before editing.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let launch, let nonce = launch.pendingID() {
                    Button("Start Another Agent…") {
                        replacing = nonce
                        confirmAnother = true
                    }
                    .disabled(!ready || checkout == nil || checkout != selectedCheckout)
                    .confirmationDialog("Start another agent?", isPresented: $confirmAnother) {
                        Button("Start Without a Task", role: .destructive) {
                            if let replacing, replacing == nonce { start(replacing: replacing) }
                        }
                    } message: {
                        Text("The previous agent may still be running. This replaces the saved launch ID and discards its draft. No task will be sent.")
                    }
                } else {
                    Button(task.isEmpty ? "Start Agent" : "Start & Send Task") { start() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!ready || checkout == nil || checkout != selectedCheckout || initialTask.utf8.count > 8192)
                }
            }
        }.padding(26).frame(width: 480)
            .onChange(of: projects) { if selectedProject == nil { project = nil } }
    }

    private func recovery(_ launch: PendingLaunch, nonce: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Label("Previous launch unconfirmed", systemImage: "exclamationmark.triangle").font(.headline)
                Text("desk-\(runtime)-\(nonce)").font(.callout.monospaced()).textSelection(.enabled)
                Text("Checking only looks for the existing agent. It never sends a task.").foregroundStyle(.secondary)
                if let draft = fleet.launchDrafts[nonce] {
                    DisclosureGroup("First task saved in memory") {
                        Text(verbatim: draft).textSelection(.enabled).lineLimit(5)
                    }
                }
                if let notice = fleet.notice { Text(notice).font(.callout) }
                HStack {
                    Button("Check Previous Launch") { fleet.checkLaunch(launch, nonce: nonce) }
                        .disabled(!ready)
                    if let ref = fleet.launchChecks[nonce], let mac = fleet.machines[destination],
                       ref.resolve(in: mac) != nil {
                        Button("Open Existing Agent") {
                            if fleet.openLaunch(launch, nonce: nonce) { dismiss() }
                        }.buttonStyle(.borderedProminent).disabled(!ready || fleet.loading.contains(destination))
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
        }
    }
}

extension Fleet {
    var available: [String] {
        targets.filter { machines[$0] != nil && !offline.contains($0) && machines[$0]?.herdrError == nil && !acting.contains($0) }
    }
    func label(_ id: String) -> String { machines[id]?.name ?? (id.isEmpty ? "This Mac" : id) }
    func color(_ id: String) -> Color { offline.contains(id) ? .orange : (machines[id] == nil ? .secondary : .green) }
    var status: String {
        if !acting.isEmpty { return "Waiting for Herdr…" }
        if !offline.isEmpty { return "\(offline.count) offline · Check Macs for details" }
        if !loading.isEmpty { return "Updating Macs…" }
        if machines.values.contains(where: { $0.herdrError != nil }) { return "Herdr unavailable · Check Macs" }
        let count = machines.count
        return "\(count) Mac\(count == 1 ? "" : "s") connected · Refreshes every 15s"
    }
}

struct MacRow: View {
    @EnvironmentObject var fleet: Fleet
    let target: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Circle().fill(fleet.color(target)).frame(width: 8, height: 8)
                Text(fleet.label(target)).font(.headline)
                Spacer()
                Text(fleet.machines[target]?.memory ?? "").monospacedDigit()
            }
            if let mac = fleet.machines[target] {
                Text("\(mac.chip) · \(mac.link)").foregroundStyle(.secondary)
                if let load = Workload(mac, offline: fleet.offline.contains(target)) {
                    Text(load.label).font(.callout)
                } else if fleet.offline.contains(target) {
                    Text("\(mac.agents.count) agents at last reading").font(.callout)
                }
            }
            if fleet.offline.contains(target) {
                Text("Offline").foregroundStyle(.orange)
            } else if fleet.machines[target]?.herdrError != nil {
                Text("Herdr unavailable").foregroundStyle(.orange)
            }
        }.padding(.vertical, 9)
    }
}
