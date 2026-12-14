import SwiftUI

struct QueueControls: View {
    @EnvironmentObject var fleet: Fleet

    var body: some View {
        let open = fleet.openJobs
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                Button {
                    fleet.filters.activity = nil
                } label: { Text("\(open.count) open").fontWeight(.medium) }
                .buttonStyle(.plain)
                Button {
                    fleet.filters.activity = fleet.filters.activity == .working ? nil : .working
                } label: {
                    Label("\(open.filter { $0.activity == .working }.count) working", systemImage: "waveform")
                        .fontWeight(.medium)
                }
                .buttonStyle(.plain).labelStyle(.titleAndIcon).foregroundStyle(Color.accentColor)
                .help("Show jobs with a working agent on a connected Mac")
                Spacer(minLength: 0)
                Menu {
                    Picker("Activity", selection: $fleet.filters.activity) {
                        Text("All activity").tag(Activity?.none)
                        ForEach(Activity.allCases, id: \.self) { state in
                            Text("\(state.rawValue) (\(open.filter { $0.activity == state }.count))").tag(Optional(state))
                        }
                    }
                    options("Repository", open.compactMap { $0.job?.repo }, $fleet.filters.repo)
                    options("Phase", open.compactMap { $0.job?.phase }, $fleet.filters.phase)
                    options("PR checks", open.compactMap { $0.job?.ci }, $fleet.filters.ci)
                    Divider()
                    Button("Reset filters") { fleet.filters = QueueFilter() }
                } label: {
                    Label("Filters", systemImage: fleet.filters.hasFilters ?
                          "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .fixedSize().help("Filter by activity, repository, phase and checks")
                Menu {
                    Picker("Sort jobs", selection: $fleet.filters.order) {
                        ForEach(QueueOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.inline)
                    if !fleet.board {
                        Divider()
                        Picker("Group by", selection: $fleet.grouping) {
                            ForEach(QueueGrouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    }
                } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
                .fixedSize().help("Sort and group jobs")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).labelStyle(.iconOnly)
            .font(.callout)
            if fleet.filters != QueueFilter() {
                let f = fleet.filters
                HStack {
                    Text([f.activity?.rawValue, f.repo, f.phase, f.ci, f.order == .attention ? nil : f.order.rawValue]
                        .compactMap { $0 }.map { $0.isEmpty ? "None" : $0 }.joined(separator: " · "))
                        .lineLimit(2).font(.caption)
                    Spacer()
                    Button("Reset") { fleet.filters = QueueFilter() }.buttonStyle(.link)
                }
            }
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func options(_ title: String, _ values: [String], _ choice: Binding<String?>) -> some View {
        Picker(title, selection: choice) {
            Text("All").tag(String?.none)
            ForEach(Set(values).sorted(), id: \.self) { value in
                Text(value.isEmpty ? "None" : value).tag(Optional(value))
            }
        }
    }
}

struct JobBoard: View {
    @EnvironmentObject var fleet: Fleet
    var body: some View {
        let rows = fleet.filtered
        let lanes = JobLane.allCases.filter { $0 != .snoozed || rows.contains { $0.lane == .snoozed } }
        VStack(spacing: 0) {
            HStack {
                Picker("Mac", selection: $fleet.scope) {
                    Text("All Macs").tag(String?.none)
                    ForEach(fleet.targets, id: \.self) { Text(fleet.label($0)).tag(Optional($0)) }
                }.fixedSize().labelsHidden()
                QueueControls().frame(maxWidth: 355)
                Spacer()
                Text(fleet.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Button { fleet.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).accessibilityLabel("Refresh Macs")
            }.padding(.horizontal).padding(.vertical, 4)
            Divider()
            GeometryReader { canvas in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(lanes, id: \.self) { lane in
                            column(lane, rows: rows.filter { $0.lane == lane })
                                .frame(width: max(232, (canvas.size.width - 20) / CGFloat(lanes.count) - 12))
                        }
                    }.padding(.horizontal, 16)
                }
            }.background(.quaternary.opacity(0.35))
        }
        .searchable(text: $fleet.query, prompt: "Jobs, issues, agents")
    }

    private func column(_ lane: JobLane, rows: [Item]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(lane.rawValue, systemImage: lane.icon)
                Spacer()
                Text("\(rows.count)").monospacedDigit().foregroundStyle(.secondary)
            }.font(.headline).padding(.vertical, 15)
            ScrollView {
                LazyVStack(spacing: 10) {
                    if rows.isEmpty {
                        Text("No jobs").font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.vertical, 18)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
                    }
                    ForEach(rows) { item in
                        Button {
                            fleet.selection = item.id
                            fleet.board = false
                        } label: {
                            ItemRow(item: item).padding(.horizontal, 12).padding(.vertical, 4)
                                .background(.background, in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.separator.opacity(0.35)))
                        }.buttonStyle(.plain)
                        .contextMenu { TriageActions(item: item) }
                    }
                }.padding(.bottom, 14)
            }
        }
    }
}
