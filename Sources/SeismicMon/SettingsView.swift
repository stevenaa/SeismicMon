import SwiftUI
import SeismicCore

struct SettingsView: View {
    @Bindable var vm: SeismicMonitorViewModel

    var body: some View {
        Form {
            Section("SeedLink Server") {
                HStack(spacing: 8) {
                    TextField("Host", text: $vm.host)
                        .textFieldStyle(.roundedBorder)
                    TextField("Port", text: $vm.portString)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                }

                HStack(spacing: 8) {
                    Text("Quick Endpoints:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(SeedLinkEndpoint.allEndpoints) { endpoint in
                        Button(endpoint.host) {
                            vm.selectEndpoint(endpoint)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Section("Stream / Channel (NSLC)") {
                HStack(spacing: 10) {
                    labeledField("Network", text: $vm.network)
                    labeledField("Station", text: $vm.station)
                    labeledField("Location", text: $vm.location)
                    labeledField("Channel", text: $vm.channel)
                }

                Text("Active selector: \(vm.activeStreamTitle)")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Section("Appearance") {
                Picker("Theme", selection: $vm.appTheme) {
                    ForEach(AppThemeOption.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("2nd Station Tracking") {
                Toggle("Enable 2nd Station", isOn: $vm.secondStationEnabled)

                if vm.secondStationEnabled {
                    HStack(spacing: 8) {
                        TextField("Host", text: $vm.secondHost)
                            .textFieldStyle(.roundedBorder)
                        TextField("Port", text: $vm.secondPortString)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 80)
                    }

                    HStack(spacing: 10) {
                        labeledField("Network", text: $vm.secondNetwork)
                        labeledField("Station", text: $vm.secondStation)
                        labeledField("Location", text: $vm.secondLocation)
                        labeledField("Channel", text: $vm.secondChannel)
                    }

                    Text("2nd selector: \(vm.secondActiveStreamTitle)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button("Apply") {
                    vm.saveState()
                    vm.selectDefaultStationForActiveHost()
                    vm.refreshCatalogIfNeededForActiveHost()
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .padding(8)
        .preferredColorScheme(vm.appTheme.colorScheme)
    }

    private func labeledField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
        }
    }
}
