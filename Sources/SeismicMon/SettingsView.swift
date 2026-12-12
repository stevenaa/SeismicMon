import SwiftUI
import SeismicCore

struct SettingsView: View {
    @Bindable var vm: SeismicMonitorViewModel

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $vm.appTheme) {
                    ForEach(AppThemeOption.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("Earthquake Alert") {
                Stepper(
                    String(format: "Alert Threshold: M%.1f+", vm.alertMinMagnitude),
                    value: $vm.alertMinMagnitude,
                    in: 2.0...8.0,
                    step: 0.5
                )
            }

            Section("Tracked Stations (Up to 4)") {
                Stepper("Tracked Stations: \(vm.trackedStationCount)", value: $vm.trackedStationCount, in: 1...4)

                stationBlock(
                    title: "Station #1 · \(vm.activeStreamTitle)",
                    accent: vm.slotColor(for: 0),
                    host: $vm.host,
                    portString: $vm.portString,
                    network: $vm.network,
                    station: $vm.station,
                    location: $vm.location,
                    channel: $vm.channel
                )

                ForEach(vm.activeExtraSlots) { slot in
                    @Bindable var bSlot = slot
                    stationBlock(
                        title: "Station #\(slot.index + 1) · \(slot.activeStreamTitle)",
                        accent: vm.slotColor(for: slot.index),
                        host: $bSlot.host,
                        portString: $bSlot.portString,
                        network: $bSlot.network,
                        station: $bSlot.station,
                        location: $bSlot.location,
                        channel: $bSlot.channel
                    )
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

    private func stationBlock(
        title: String,
        accent: Color,
        host: Binding<String>,
        portString: Binding<String>,
        network: Binding<String>,
        station: Binding<String>,
        location: Binding<String>,
        channel: Binding<String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(accent)

            HStack(spacing: 8) {
                TextField("Host", text: host)
                    .textFieldStyle(.roundedBorder)
                TextField("Port", text: portString)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
            }

            HStack(spacing: 10) {
                labeledField("Network", text: network)
                labeledField("Station", text: station)
                labeledField("Location", text: location)
                labeledField("Channel", text: channel)
            }
        }
        .padding(.vertical, 4)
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
