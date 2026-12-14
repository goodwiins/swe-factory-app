import SwiftUI

// The standalone Command Line Tools include the property wrapper without the SwiftUI macro plugin.
private typealias WindowState<Value> = SwiftUI.State<Value>

struct FactoryWindow: View {
    @EnvironmentObject var fleet: Fleet
    @WindowState private var add = false
    @WindowState private var launch = false
    @WindowState private var destination = ""
    @WindowState private var runtime = "codex"
    @WindowState private var project = "_"
    @WindowState private var address = ""

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { fleet.page }, set: { fleet.select($0) })) {
                let items = fleet.items
                Section("Factory") {
                    ForEach([SectionID.queue, .needs, .prs, .history]) { section in
                        Label(section.rawValue, systemImage: section.icon)
                            .badge(items.filter { $0.belongs(to: section) }.count).tag(section)
                    }
                }
                Section("Herdr") {
                    ForEach([SectionID.agents, .blocked]) { section in
                        Label(section.rawValue, systemImage: section.icon)
                            .badge(items.filter { $0.belongs(to: section) }.count).tag(section)
                    }
                }
                Section("Machines") {
                    Label("Macs", systemImage: SectionID.machines.icon)
                        .badge(fleet.targets.count).tag(SectionID.machines)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 174, ideal: 205, max: 280)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(fleet.targets, id: \.self) { id in
                        Button {
                            fleet.scope = id
                            fleet.select(.machines)
                        } label: {
                            HStack {
                                Circle().fill(fleet.color(id)).frame(width: 7, height: 7)
                                Text(fleet.label(id)).lineLimit(1)
                                Spacer()
                                Text(fleet.machines[id]?.memory ?? "—").foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    Divider()
                    Button("Add Mac", systemImage: "plus") { add = true }.buttonStyle(.plain)
                }
                .font(.callout).padding()
            }
            .navigationTitle("SWE Factory")
        } content: {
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
                        let noun = fleet.page == .needs ? "item" : (fleet.page.showsAgents ? "agent" : "job")
                        Text("\(fleet.filtered.count) \(noun)\(fleet.filtered.count == 1 ? "" : "s")")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    Divider()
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
        } detail: {
            VStack(spacing: 0) {
                if let note = fleet.notice {
                    HStack {
                        Text(note).textSelection(.enabled)
                        Spacer()
                        Button { fleet.notice = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel("Dismiss")
                    }.padding().background(.tint.opacity(0.08))
                }
                if fleet.page == .machines {
                    machine(fleet.scope ?? "")
                } else if let item = fleet.filtered.first(where: { $0.id == fleet.selection }) ?? fleet.filtered.first {
                    Inspector(item: item)
                        .id(item.id)
                } else {
                    ContentUnavailableView(fleet.query.isEmpty ? "No \(fleet.page.rawValue.lowercased())" : "No results",
                                           systemImage: fleet.page.icon,
                                           description: Text(fleet.query.isEmpty ? "Check your Macs or select a different view." : "Try a different search."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar {
                Button("New Agent", systemImage: "plus") { begin(fleet.scope ?? "") }
                    .keyboardShortcut("n")
                    .disabled(fleet.available.isEmpty || (fleet.scope.map { !fleet.available.contains($0) } ?? false))
                    .help("New Herdr agent (⌘N)")
            }
        }
        .labeledContentStyle(FactStyle())
        .sheet(isPresented: $add) { connectionSheet }
        .sheet(isPresented: $launch) { launchSheet }
    }

    private var queue: some View {
        let items = fleet.filtered
        return List(selection: $fleet.selection) {
            ForEach(items) { item in
                ItemRow(item: item).tag(item.id)
            }
        }
        .listStyle(.inset)
        .searchable(text: $fleet.query, placement: .automatic, prompt: "Jobs, issues, agents")
        .onChange(of: items.map(\.id), initial: true) { _, ids in
            if !ids.contains(fleet.selection ?? "") { fleet.selection = ids.first }
        }
    }

    private func begin(_ target: String) {
        destination = fleet.available.contains(target) ? target : (fleet.available.first ?? "")
        project = "_"
        launch = true
    }

    private func machine(_ id: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Image(systemName: id.isEmpty ? "macmini" : "laptopcomputer").font(.largeTitle).foregroundStyle(.tint)
                    VStack(alignment: .leading) {
                        Text(fleet.label(id)).font(.title.bold())
                        Text(id.isEmpty ? "This Mac" : "SSH · \(id)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Refresh") { fleet.refresh() }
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
                                LabeledContent("System memory free", value: "\(free)%")
                            }
                        }.padding(10)
                    }
                    VStack(spacing: 12) {
                        LabeledContent("Job source", value: fleet.errors[id] == nil ? mac.sourceName : "Last reading")
                        LabeledContent("Herdr", value: fleet.errors[id] == nil ? mac.herdrError ?? "Connected" : "Offline")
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
                                Status(value: agent.status)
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
            Text("The app reads status every 15 seconds over SSH. It starts agents only when you choose New Agent.")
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
                    .disabled(!Probe.valid(address) || fleet.targets.contains(address))
            }
        }.padding(26).frame(width: 420)
    }

    private var launchSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("New Herdr agent", systemImage: "terminal").font(.title2.bold())
            Picker("Mac", selection: $destination) {
                ForEach(fleet.available, id: \.self) { id in Text(fleet.label(id)).tag(id) }
            }.onChange(of: destination) { project = "_" }
            Picker("Agent", selection: $runtime) {
                Text("Codex").tag("codex")
                Text("Claude Code").tag("claude")
            }.pickerStyle(.segmented)
            Picker("Folder", selection: $project) {
                Text("Home directory").tag("_")
                ForEach(fleet.machines[destination]?.projects ?? [], id: \.self) { Text($0).tag($0) }
            }
            Text("Creates a separate workspace on \(fleet.label(destination)). The agent starts without a prompt or a Factory lease.")
                .foregroundStyle(.secondary)
            if project != "_" && fleet.machines.values.contains(where: { $0.jobs.contains { !$0.finished && $0.repo == project } }) {
                Label("Active jobs use this repository. Check the job’s lease and worktree before editing.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel") { launch = false }.keyboardShortcut(.cancelAction)
                Button("Start Agent") {
                    fleet.start(runtime, project: project, on: destination)
                    fleet.scope = destination
                    fleet.select(.agents)
                    launch = false
                }.keyboardShortcut(.defaultAction).disabled(!fleet.available.contains(destination))
            }
        }.padding(26).frame(width: 430)
    }
}

extension Fleet {
    var available: [String] {
        targets.filter { machines[$0] != nil && errors[$0] == nil && machines[$0]?.herdrError == nil && !acting.contains($0) }
    }
    func label(_ id: String) -> String { machines[id]?.name ?? (id.isEmpty ? "This Mac" : id) }
    func color(_ id: String) -> Color { errors[id] != nil ? .orange : (machines[id] == nil ? .secondary : .green) }
    var status: String {
        if !acting.isEmpty { return "Waiting for Herdr…" }
        if !errors.isEmpty { return "\(errors.count) offline · Check Macs for details" }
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
                Text("\(mac.agents.count) agents · \(mac.agents.filter { $0.status == "working" }.count) working").font(.callout)
            }
            if fleet.errors[target] != nil {
                Text("Offline").foregroundStyle(.orange)
            } else if fleet.machines[target]?.herdrError != nil {
                Text("Herdr unavailable").foregroundStyle(.orange)
            }
        }.padding(.vertical, 9)
    }
}
