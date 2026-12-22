import SwiftUI

typealias LaunchState<Value> = SwiftUI.State<Value>

struct NewAgentSheet: View {
    @EnvironmentObject private var fleet: Fleet
    @Environment(\.dismiss) private var dismiss
    @LaunchState var destination: String?
    @LaunchState private var runtime = "codex"
    @LaunchState private var selected: LaunchDestination?
    @LaunchState private var transfer: Transfer?
    @FocusState private var taskFocused: Bool

    private struct Transfer: Identifiable {
        let id = UUID()
        let source, target: LaunchDestination
    }

    private var mac: Mac? { destination.flatMap { fleet.machines[$0] } }
    private var projects: [String] { mac?.projects ?? [] }

    private func choose(_ project: String?) {
        guard let mac, let project else { selected = nil; return }
        selected = LaunchDestination(mac, project: project, runtime: runtime)
    }

    private var reason: String? {
        guard let destination else { return "Choose the Mac where the agent will run." }
        guard fleet.available.contains(destination), let mac else {
            return fleet.acting.contains(destination) ? "Waiting for Herdr…" : "Mac unavailable. Refresh to reconnect."
        }
        guard mac.supports("agentControls") else { return "Refresh to verify Herdr and Factory ownership." }
        guard !projects.isEmpty else { return "No Factory projects on this Mac. Register a project and refresh." }
        guard let selected else { return "Choose a Factory project." }
        return fleet.launchProblem(selected)
    }

    private func label(_ target: LaunchDestination) -> String {
        let launch = target.launch
        return "\(fleet.label(launch.target)) · \(launch.project) · \(launch.runtime) · \(target.checkout.prefix(8))"
    }

    private func destinationDescription(_ target: LaunchDestination) -> String {
        target.accessibilityDescription(on: fleet.label(target.launch.target))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("New Herdr agent", systemImage: "terminal").font(.title2.bold())
                Spacer()
                if let destination {
                    Button("Refresh", systemImage: "arrow.clockwise") { fleet.refresh(only: destination) }
                        .disabled(fleet.loading.contains(destination))
                }
            }
            Picker("Mac", selection: Binding(get: { destination }, set: { value in
                selected = nil
                destination = value
            })) {
                Text("Choose a Mac").tag(nil as String?)
                ForEach(fleet.targets, id: \.self) { id in
                    Text(fleet.label(id) + (fleet.offline.contains(id) ? " · Offline" : "")).tag(Optional(id))
                }
            }
            let records = fleet.launches.records.filter { destination == nil || $0.launch.target == destination }
            if !records.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(records) { record in LaunchRecovery(record: record, close: { dismiss() }) }
                    }
                }.frame(height: records.count == 1 ? 158 : 192)
            }
            Picker("Factory project", selection: Binding(get: { selected?.launch.project }, set: { choose($0) })) {
                Text("Choose a project").tag(nil as String?)
                ForEach(projects, id: \.self) { Text($0).tag(Optional($0)) }
            }
            .disabled(projects.isEmpty)
            .accessibilityHint(Text(projects.isEmpty ? reason ?? "" : ""))
            Picker("Agent", selection: Binding(get: { runtime }, set: { kind in
                let project = selected?.launch.project
                runtime = kind
                choose(project)
            })) {
                Text("Codex").tag("codex")
                Text("Claude Code").tag("claude")
            }.pickerStyle(.segmented)
            if let selected {
                if let mac, !selected.matches(mac) {
                    Button("Choose Project Again") { choose(nil) }
                } else if fleet.launches.active(selected.launch) == nil {
                    editor(selected)
                }
                if fleet.machines.values.contains(where: { $0.jobs.contains { !$0.finished && $0.repo == selected.launch.project } }) {
                    Label("Active jobs use this project. Check the lease and worktree before editing.",
                          systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            }
            if !fleet.launches.drafts.isEmpty {
                savedDrafts
            }
            if let reason {
                Text(reason).font(.callout).foregroundStyle(.secondary).accessibilityLabel("Start unavailable. " + reason)
            }
            Divider()
            HStack {
                if let selected { Text(label(selected)).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                let rendered = selected
                let text = rendered.flatMap { fleet.launches.drafts[$0] } ?? ""
                let title = text.isEmpty ? "Start Agent" : "Start & Send Task"
                Button(title) {
                    guard let rendered, fleet.submit(rendered, current: selected, displayed: text) else { return }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(reason != nil)
                .accessibilityLabel(Text(rendered.map { "\(title), \(destinationDescription($0))" } ?? title))
                .accessibilityValue(Text(reason ?? ""))
            }
        }
        .padding(24).frame(width: 540)
        .onAppear {
            if let destination, !fleet.launches.requireSelection.contains(destination),
               projects.count == 1 && selected == nil { choose(projects.first) }
        }
        .onChange(of: reason) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
        .onChange(of: fleet.openedLaunch) { _, id in if id != nil { dismiss() } }
        .confirmationDialog("Move this draft?", isPresented: Binding(get: { transfer != nil },
            set: { if !$0 { transfer = nil } }), presenting: transfer) { move in
            Button("Move Draft") {
                guard move.target == selected, let mac, move.target.matches(mac) else { return }
                _ = fleet.launches.move(from: move.source, to: move.target)
            }
        } message: { move in
            Text("From \(label(move.source))\nTo \(label(move.target))\nReview the task before sending.")
        }
    }

    @ViewBuilder private func editor(_ target: LaunchDestination) -> some View {
        TextField("Initial task (optional)", text: Binding(get: { fleet.launches.drafts[target] ?? "" },
            set: { fleet.launches.edit($0, at: target) }), axis: .vertical)
            .id(target).lineLimit(2...4).textFieldStyle(.roundedBorder)
            .focused($taskFocused).onAppear { taskFocused = true }
            .accessibilityLabel("Initial task (optional), \(destinationDescription(target))")
        let count = fleet.launches.drafts[target]?.utf8.count ?? 0
        Text("\(count) of 8,192 bytes · Drafts stay in memory until you quit.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private var savedDrafts: some View {
        Menu("Saved drafts (\(fleet.launches.drafts.count))") {
            ForEach(fleet.launches.drafts.keys.sorted { label($0) < label($1) }, id: \.self) { source in
                Menu(label(source)) {
                    let problem = fleet.launches.moveProblem(from: source, to: selected)
                    let details = [selected.map(destinationDescription), problem].compactMap { $0 }
                    Button("Move Draft Here…") {
                        if let selected { transfer = Transfer(source: source, target: selected) }
                    }.disabled(problem != nil)
                    .accessibilityLabel("Move Draft Here, from \(destinationDescription(source))")
                    .accessibilityValue(Text(details.joined(separator: ". ")))
                    Button("Discard Draft", role: .destructive) { fleet.launches.edit("", at: source) }
                        .accessibilityLabel("Discard Draft, \(destinationDescription(source))")
                }
            }
        }.fixedSize()
    }
}

private struct LaunchRecovery: View {
    @EnvironmentObject private var fleet: Fleet
    @LaunchState private var confirm = false
    let record: LaunchRecord
    let close: () -> Void

    var body: some View {
        let target = record.launch.target
        let mac = fleet.machines[target]
        let problem = fleet.lookupProblem(record)
        let ready = problem == nil
        let context = record.recoveryDescription(on: fleet.label(target), among: fleet.launches.records)
        let lookupHint = record.account == nil
            ? "Earlier launch. Verify this Mac and login before checking."
            : "Checking only looks for this agent. It never resends a task."
        let openProblem = problem ?? (fleet.loading.contains(target) ? "Refreshing…" : "")
        GroupBox {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label(record.setAside ? "Set aside" : "Unconfirmed launch", systemImage: "clock")
                        .font(.headline)
                    Spacer()
                    Text("\(fleet.label(target)) · \(record.launch.project) · \(record.launch.runtime)")
                }
                Text(record.name).font(.caption.monospaced()).textSelection(.enabled)
                if let problem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                } else {
                    Text(fleet.launches.feedback[record.id] ?? lookupHint)
                        .font(.callout).foregroundStyle(.secondary)
                    if let draft = fleet.launches.submitted[record.id] {
                        DisclosureGroup("Review first task · delivery unknown") {
                            Text(verbatim: draft).textSelection(.enabled)
                        }
                        .accessibilityLabel("Review first task, delivery unknown, \(context)")
                    }
                }
                HStack {
                    Button("Check Previous Launch") { fleet.checkLaunch(record) }.disabled(!ready)
                        .accessibilityLabel("Check Previous Launch, \(context)")
                        .accessibilityValue(Text(problem ?? ""))
                        .accessibilityHint(Text(lookupHint))
                    if let ref = fleet.launches.checks[record.id], let mac, ref.eligible(in: mac, for: record) != nil {
                        Button("Open Existing Agent") { fleet.checkLaunch(record, opening: ref) }
                            .disabled(!ready || fleet.loading.contains(target))
                            .accessibilityLabel("Open Existing Agent, \(context)")
                            .accessibilityValue(Text(openProblem))
                    }
                    if let ref = fleet.launches.inspections[record.id], let mac, ref.blockedItem(in: mac, for: record) != nil {
                        Button("Inspect Blocked Agent") {
                            if fleet.inspectBlocked(record, reference: ref) { close() }
                        }.disabled(!ready || fleet.loading.contains(target))
                        .accessibilityLabel("Inspect Blocked Agent, \(context)")
                        .accessibilityValue(Text(openProblem))
                    }
                    Spacer()
                    if !record.setAside {
                        Button("Set Aside…") { confirm = true }.disabled(fleet.acting.contains(target))
                            .accessibilityLabel("Set Aside, \(context)")
                            .accessibilityValue(Text(fleet.acting.contains(target) ? "Waiting for Herdr…" : ""))
                            .confirmationDialog("Set aside this launch?", isPresented: $confirm) {
                                Button("Set Aside") { fleet.launches.setAside(record) }
                            } message: {
                                Text("The agent may still be running. Its ID stays available for checks. Starting a new agent is a separate step.")
                            }
                    }
                }
            }.padding(6).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
