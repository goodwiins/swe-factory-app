import SwiftUI

private typealias MonitorState<Value> = SwiftUI.State<Value>

struct RecentActivityButton: View {
    @EnvironmentObject var fleet: Fleet
    @MonitorState private var showing = false

    var body: some View {
        Button("Recent activity", systemImage: "clock.arrow.circlepath") { showing.toggle() }
            .help("Recent changes on all Macs")
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Recent activity").font(.headline)
                        Spacer()
                        Text("All Macs").foregroundStyle(.secondary)
                    }.padding()
                    Divider()
                    if fleet.recent.events.isEmpty {
                        ContentUnavailableView("No changes yet", systemImage: "clock",
                                               description: Text("Job, agent and connection changes will appear here while the app is open."))
                            .frame(height: 180)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(fleet.recent.events) { change in
                                    Button {
                                        showing = false
                                        fleet.inspect(change)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack {
                                                Text(change.message).fontWeight(.medium)
                                                Spacer()
                                                Text(change.at, style: .time).foregroundStyle(.secondary)
                                            }
                                            Text([fleet.label(change.host), change.name].filter { !$0.isEmpty }.joined(separator: " · "))
                                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        .padding(.horizontal).padding(.vertical, 10)
                                        .contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    Divider()
                                }
                            }
                        }.frame(height: min(384, CGFloat(fleet.recent.events.count) * 62))
                    }
                }.frame(width: 360)
            }
    }
}

struct SidebarMac: View {
    @EnvironmentObject var fleet: Fleet
    let id: String

    var body: some View {
        let mac = fleet.machines[id]
        let offline = fleet.offline.contains(id)
        Button {
            fleet.scope = id
            fleet.select(.machines)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Circle().fill(fleet.color(id)).frame(width: 7, height: 7)
                    Text(fleet.label(id)).lineLimit(1).fontWeight(.medium)
                    Spacer(minLength: 2)
                    Text(mac?.memory ?? "—").foregroundStyle(.secondary).fixedSize()
                }
                Group {
                    if offline {
                        if let last = fleet.updated[id] {
                            Text("Offline · \(last, style: .relative) ago")
                        } else {
                            Text("Offline")
                        }
                    } else {
                        if let load = Workload(mac, offline: offline) {
                            Text(load.label).monospacedDigit()
                        } else {
                            Text(mac == nil ? "Connecting…" : "Herdr unavailable")
                        }
                        if let free = mac?.free { Text("\(free)% memory free") }
                    }
                }
                .font(.caption)
                .foregroundStyle(offline || mac?.herdrError != nil ? Color.orange : .secondary)
                .padding(.leading, 13)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .help("Show details for \(fleet.label(id))")
    }
}

struct TriageActions: View {
    @EnvironmentObject var fleet: Fleet
    let item: Item

    var body: some View {
        if !item.isAgent && item.job?.finished == false {
            Button(item.pinned ? "Unpin" : "Pin", systemImage: item.pinned ? "pin.slash" : "pin") {
                fleet.togglePin(item)
            }.help("Keep this job at the top of the list while the app is open")
        }
        if let until = item.snoozedUntil {
            Button("Unsnooze", systemImage: "bell") {
                fleet.snooze(item, minutes: nil)
            }.help("Snoozed until \(until.formatted(date: .omitted, time: .shortened))")
        } else if item.belongs(to: .needs) && !item.offline {
            Menu("Snooze", systemImage: "clock") {
                ForEach([15, 60, 240], id: \.self) { minutes in
                    Button(minutes == 15 ? "15 minutes" : (minutes == 60 ? "1 hour" : "4 hours")) {
                        fleet.snooze(item, minutes: minutes)
                    }
                }
            }
            .fixedSize()
            .help("Move this alert to Snoozed until the time expires or its state changes")
        }
    }
}
