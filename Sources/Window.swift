import SwiftUI

// The standalone Command Line Tools include the property wrapper without the SwiftUI macro plugin.
typealias WindowState<Value> = SwiftUI.State<Value>

struct FactoryWindow: View {
    @EnvironmentObject var fleet: Fleet
    @WindowState private var add = false
    @WindowState private var launch: LaunchTarget?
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
            }
            if fleet.page == .queue || fleet.page == .needs {
                Button(fleet.alertsEnabled ? "Disable decision alerts" : "Enable decision alerts",
                       systemImage: fleet.alertsEnabled ? "bell.fill" : "bell") {
                    fleet.setAlerts(!fleet.alertsEnabled)
                }
                .disabled(fleet.requestingAlerts)
                .help(fleet.alertsEnabled ? "Turn off decision alerts" : "Notify only when Factory needs a new owner decision")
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
            Button("New Agent", systemImage: "plus") { begin(fleet.preferredLaunchTarget()) }
                .keyboardShortcut("n")
                .help("New Herdr agent (⌘N)")
        }
        .labeledContentStyle(FactStyle())
        .sheet(isPresented: $add) { connectionSheet }
        .sheet(item: $launch) { target in
            NewAgentSheet(destination: target.target).environmentObject(fleet)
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
                    let noun = fleet.page == .needs ? "decision" : (fleet.page.showsAgents ? "agent" : "job")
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
                if !fleet.query.isEmpty || fleet.filters.hasFilters {
                    ContentUnavailableView("No results", systemImage: fleet.page.icon, description: Text("Try a different search."))
                } else if fleet.page == .needs {
                    let waiting = fleet.targets.contains { id in
                        (fleet.scope == nil || fleet.scope == id) &&
                            (fleet.offline.contains(id) || fleet.machines[id]?.source != "live")
                    }
                    let unverified = fleet.items.contains {
                        !$0.isAgent && ($0.decisionConflict ||
                            ($0.job?.phase == "escalated" && $0.job?.hold.isEmpty == true && $0.decision == nil))
                    }
                    ContentUnavailableView(waiting ? "Waiting for live readings" :
                        (unverified ? "No confirmed decisions" : "No decisions pending"),
                        systemImage: waiting ? "arrow.clockwise" : "checkmark.circle",
                        description: Text(unverified ? "Active jobs has escalations awaiting confirmation." :
                            "Active jobs shows progress, holds and checks."))
                } else {
                    ContentUnavailableView("No \(fleet.page.rawValue.lowercased())", systemImage: fleet.page.icon,
                                           description: Text("Check your Macs or select a different view."))
                }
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
            fleet.selectFirstIfNeeded(ids)
        }
    }

    private func begin(_ target: String?) {
        launch = LaunchTarget(target: target)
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
                LabeledContent("Alternate", value: fleet.alternates[id]?.address ?? "None")
                if let mac = fleet.machines[id] {
                    LabeledContent(fleet.offline.contains(id) ? "Last used" : "In use", value: mac.destination)
                    if let date = fleet.updated[id] {
                        LabeledContent("Last verified", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                }
                Text("Only monitoring switches automatically. Reopen terminals after a switch.")
                    .font(.callout).foregroundStyle(.secondary)
                if fleet.alternates[id] != nil {
                    Button("Remove Alternate") { fleet.forgetAlternate(for: id) }
                        .disabled(fleet.acting.contains(id))
                } else {
                    let reason = fleet.alternateSetupReason(for: id)
                    Text(reason ?? "Before unplugging the cable, verify a second SSH destination for this Mac and login.")
                        .font(.callout)
                    if reason == nil && !address.isEmpty && !fleet.canAdd(address) {
                        Text("Use a valid SSH destination that isn’t already saved.").foregroundStyle(.orange)
                    }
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
                        }.disabled(!fleet.canAdd(address) || reason != nil)
                    }.disabled(fleet.acting.contains(id))
                    if let error { Text(error).foregroundStyle(.orange) }
                }
            }.padding(10)
        }.labeledContentStyle(FactStyle())
    }
}

private struct LaunchTarget: Identifiable {
    let id = UUID()
    let target: String?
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
