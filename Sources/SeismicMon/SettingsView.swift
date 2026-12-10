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

            Section("Multi-Station Tracking (Up to 4)") {
                Stepper("Tracked Stations: \(vm.trackedStationCount)", value: $vm.trackedStationCount, in: 1...4)

                if vm.trackedStationCount > 1 {
                    ForEach(vm.activeExtraSlots) { slot in
                        @Bindable var bSlot = slot
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Station #\(slot.index + 1) · \(slot.activeStreamTitle)")
                                .font(.caption.bold())
                                .foregroundStyle(vm.slotColor(for: slot.index))

                            HStack(spacing: 8) {
                                TextField("Host", text: $bSlot.host)
                                    .textFieldStyle(.roundedBorder)
                                TextField("Port", text: $bSlot.portString)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 80)
                            }

                            HStack(spacing: 10) {
                                labeledField("Network", text: $bSlot.network)
                                labeledField("Station", text: $bSlot.station)
                                labeledField("Location", text: $bSlot.location)
                                labeledField("Channel", text: $bSlot.channel)
                            }
                        }
                        .padding(.vertical, 4)
                    }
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
        .frame(minWidth: 520, idealWidth: 560, maxWidth: .infinity, minHeight: 420, idealHeight: 580, maxHeight: .infinity)
        .padding(8)
        .background(ResizableSettingsWindowAccessor())
        .preferredColorScheme(vm.appTheme.colorScheme)
    }

    private struct ResizableSettingsWindowAccessor: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            DispatchQueue.main.async {
                if let window = view.window {
                    window.styleMask.insert(.resizable)
                }
            }
            return view
        }

        func updateNSView(_ nsView: NSView, context: Context) {}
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
