import SwiftUI
import SeismicCore

@Observable
private final class DatabaseSearchState {
    var text: String = ""
}

struct StationDatabaseView: View {
    @Bindable var vm: SeismicMonitorViewModel
    private let searchState = DatabaseSearchState()

    private var filtered: [SeismicStation] {
        let q = searchState.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return vm.stations }
        return vm.stations.filter {
            $0.network.lowercased().contains(q) ||
            $0.station.lowercased().contains(q) ||
            $0.channel.lowercased().contains(q) ||
            $0.name.lowercased().contains(q)
        }
    }

    var body: some View {
        @Bindable var sState = searchState
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Station Database")
                        .font(.title3.bold())
                    Text("\(vm.stations.count) stations cached locally · ~/Library/Application Support/SeismicMon/stations.sqlite")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                TextField("Search...", text: $sState.text)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)

                Button {
                    vm.refreshStationCatalog()
                } label: {
                    if vm.isLoadingStations {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Refresh from Server", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(vm.isLoadingStations)
            }

            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text(vm.stations.isEmpty ? "Database is empty. Click Refresh from Server to load live stations." : "No matching stations.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(filtered) { st in
                    let isSelected = (st.id == vm.selectedStationID)
                    Button {
                        vm.selectStation(st)
                    } label: {
                        HStack(spacing: 12) {
                            Text("\(st.network).\(st.station)")
                                .font(.system(.callout, design: .monospaced).bold())
                                .foregroundStyle(isSelected ? .cyan : .primary)
                                .frame(width: 90, alignment: .leading)

                            Text("\(st.location.isEmpty ? "--" : st.location).\(st.channel)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 65, alignment: .leading)

                            Text(st.name)
                                .font(.callout)
                                .lineLimit(1)

                            Spacer()

                            Text(String(format: "%.2f, %.2f", st.latitude, st.longitude))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(isSelected ? Color.cyan.opacity(0.14) : Color.clear)
                }
                .listStyle(.bordered)
            }
        }
        .padding(16)
        .preferredColorScheme(vm.appTheme.colorScheme)
    }
}
