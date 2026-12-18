import SwiftUI
import SeismicCore

struct ContentView: View {
    @Bindable var vm: SeismicMonitorViewModel

    var body: some View {
        HSplitView {
            if vm.showSidebar {
                SidebarView(vm: vm)
                    .frame(minWidth: 270, idealWidth: 295, maxWidth: 340)
            }
            MainDetailView(vm: vm)
                .frame(minWidth: 640, maxWidth: .infinity, maxHeight: .infinity)
        }
        .preferredColorScheme(vm.appTheme.colorScheme)
        .onChange(of: vm.timeWindow) { _, _ in
            vm.refreshVisibleState()
        }
    }
}

private struct MainDetailView: View {
    @Bindable var vm: SeismicMonitorViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 12) {
            // Header bar
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(vm.connectionState.statusColor)
                            .frame(width: 9, height: 9)
                        Text(vm.connectionState.label)
                            .font(.subheadline.weight(.semibold))
                    }
                    if !vm.serverBanner.isEmpty {
                        Text(vm.serverBanner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if case .error(let msg) = vm.connectionState {
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Picker("Window", selection: $vm.timeWindow) {
                    ForEach(TimeWindowOption.allCases) { opt in
                        Text(opt.label).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 210)

                Toggle("Demean", isOn: $vm.demean)
                    .toggleStyle(.checkbox)

                Toggle("Auto Scale", isOn: $vm.autoScale)
                    .toggleStyle(.checkbox)

                Toggle("Sidebar", isOn: $vm.showSidebar)
                    .toggleStyle(.checkbox)

                Toggle("Spectrogram", isOn: $vm.showSpectrogram)
                    .toggleStyle(.checkbox)

                Picker("Stations", selection: $vm.trackedStationCount) {
                    ForEach(1...8, id: \.self) { count in
                        Text("\(count) \(count == 1 ? "Station" : "Stations")").tag(count)
                    }
                }
                .fixedSize()
                .help("Track 1 to 8 seismic stations simultaneously")
            }

            // Metrics strip (Latest, Peak-to-Peak, RMS, Earthquake Alert)
            MetricsStripView(vm: vm)

            if !vm.autoScale {
                HStack {
                    Text("Manual Scale (±\(Int(vm.manualHalfRange)) cts)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Slider(value: $vm.manualHalfRange, in: 50...50000)
                }
            }

            // Tab bar: Map | (Stations 1–4) | (Stations 5–8)
            let showTab1to4 = !vm.isStations1to4WindowOpen
            let showTab5to8 = vm.trackedStationCount > 4 && !vm.isStations5to8WindowOpen
            let visibleTabCount = 1 + (showTab1to4 ? 1 : 0) + (showTab5to8 ? 1 : 0)
            HStack {
                Picker("View", selection: $vm.selectedMainTab) {
                    Label("Map", systemImage: "map").tag(MainDetailTab.map)
                    if showTab1to4 {
                        Label(
                            vm.trackedStationCount > 4 ? "Stations 1–4" : "Waveforms",
                            systemImage: "waveform.path.ecg"
                        ).tag(MainDetailTab.stations1to4)
                    }
                    if showTab5to8 {
                        Label("Stations 5–8", systemImage: "waveform.path.ecg")
                            .tag(MainDetailTab.stations5to8)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: visibleTabCount == 3 ? 380 : (visibleTabCount == 2 ? 240 : 120))
                Spacer()
                if vm.selectedMainTab != .map {
                    let is5to8 = vm.selectedMainTab == .stations5to8
                    let targetWindowID = is5to8 ? "stations-5-8" : "stations-1-4"
                    Button {
                        if is5to8 {
                            vm.isStations5to8WindowOpen = true
                        } else {
                            vm.isStations1to4WindowOpen = true
                        }
                        openWindow(id: targetWindowID)
                    } label: {
                        Label("Open in Window", systemImage: "macwindow.badge.plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open this station tab in a separate window")
                }
            }

            Group {
                switch vm.selectedMainTab {
                case .map:
                    StationMapView(vm: vm)
                        .clipped()
                case .stations1to4 where !vm.isStations1to4WindowOpen:
                    WaveformStackView(vm: vm, stationRange: 0..<4)
                        .clipped()
                case .stations5to8 where !vm.isStations5to8WindowOpen:
                    WaveformStackView(vm: vm, stationRange: 4..<8)
                        .clipped()
                default:
                    StationMapView(vm: vm)
                        .clipped()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(14)
        .onChange(of: vm.trackedStationCount) { _, _ in
            vm.reconcileSelectedMainTab()
        }
        .onChange(of: vm.selectedEarthquake?.id) { _, newID in
            if newID != nil {
                vm.selectedMainTab = .map
            }
        }
    }
}

private struct ClockPanelView: View {
    private static let localTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let localDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    private static let utcTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    private static let utcDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let now = context.date
            let tzAbbr = TimeZone.current.abbreviation(for: now) ?? "LOC"

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("LOCAL (\(tzAbbr))")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                    Text(Self.localTimeFormatter.string(from: now))
                        .font(.system(.subheadline, design: .monospaced).bold())
                        .monospacedDigit()
                    Text(Self.localDateFormatter.string(from: now))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Divider()
                    .frame(height: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text("UTC")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.cyan)
                    Text(Self.utcTimeFormatter.string(from: now))
                        .font(.system(.subheadline, design: .monospaced).bold())
                        .monospacedDigit()
                    Text(Self.utcDateFormatter.string(from: now))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct SidebarView: View {
    @Bindable var vm: SeismicMonitorViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ClockPanelView()

            Divider()

            // Telemetry
            VStack(alignment: .leading, spacing: 6) {
                Text("TELEMETRY")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                telemetryRow("Status", value: vm.connectionState.label)
                telemetryRow("Renderer", value: "Metal (\(vm.gpuDeviceName))")
                telemetryRow("CPU", value: String(format: "%.1f%%", vm.cpuUsagePercent))
                telemetryRow("Memory", value: String(format: "%.1f MB", vm.memoryUsageMB))
                telemetryRow("Sample Rate", value: vm.sampleRate > 0 ? String(format: "%.1f Hz", vm.sampleRate) : "—")
                telemetryRow("Filter", value: vm.activeFilterLabel)
                telemetryRow("Encoding", value: vm.encodingName)
                telemetryRow("Packets", value: "\(vm.packetCount)")
                telemetryRow("Latency", value: vm.latencySeconds.map { String(format: "%.2f s", $0) } ?? "—")

                VStack(alignment: .leading, spacing: 4) {
                    let retention = max(1.0, vm.bufferRetentionSeconds)
                    let fraction = min(1.0, max(0.0, vm.bufferedSeconds / retention))
                    HStack {
                        Text("Buffer")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(formatBufferDuration(vm.bufferedSeconds)) / \(formatBufferDuration(retention)) · \(vm.bufferedSamples)")
                            .font(.system(.caption, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    }
                    ProgressView(value: fraction)
                        .progressViewStyle(.linear)
                        .tint(fraction >= 0.95 ? .orange : .cyan)
                        .controlSize(.small)
                }
            }

            Divider()

            // STA/LTA Trigger Log
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("STA/LTA TRIGGERS")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if vm.stats.isTriggered {
                        Text("ACTIVE")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.25), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }

                if vm.triggerEvents.isEmpty {
                    Text("No triggers detected yet (threshold 3.5x).")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(vm.triggerEvents.prefix(5)) { ev in
                        HStack {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.caption)
                            Text(formatTime(ev.startTime))
                                .font(.system(.caption, design: .monospaced))
                            Spacer()
                            Text(String(format: "%.1fx", ev.peakRatio))
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }

            Divider()

            // USGS Latest Earthquakes (Last 24 Hours) — independently scrollable
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("USGS EARTHQUAKES (24H · \(vm.filteredEarthquakes.count))")
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let updated = vm.lastEarthquakeUpdate {
                        Text(formatShortUTC(updated))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                    Button {
                        vm.refreshEarthquakes()
                    } label: {
                        if vm.isLoadingEarthquakes {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Refresh USGS 24-hour earthquake feed")
                }

                Picker("Min Magnitude", selection: $vm.earthquakeMinMagnitude) {
                    ForEach(EarthquakeMinMagnitudeOption.allCases) { opt in
                        Text(opt.label).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.mini)

                if let err = vm.earthquakeFeedError, vm.recentEarthquakes.isEmpty {
                    Text("Feed unavailable: \(err)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Spacer()
                } else if vm.recentEarthquakes.isEmpty {
                    Text("Loading recent earthquakes...")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Spacer()
                } else if vm.filteredEarthquakes.isEmpty {
                    Text("No earthquakes ≥ \(vm.earthquakeMinMagnitude.label) in last 24h.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(vm.filteredEarthquakes) { quake in
                                let isSelected = (vm.selectedEarthquake?.id == quake.id)
                                Button {
                                    vm.focusEarthquake(quake)
                                } label: {
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(String(format: "M%.1f", quake.magnitude))
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(magnitudeColor(quake.magnitude).opacity(0.20), in: RoundedRectangle(cornerRadius: 4))
                                            .foregroundStyle(magnitudeColor(quake.magnitude))

                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(quake.place)
                                                .font(.caption)
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text("\(formatShortUTC(quake.time)) · \(String(format: "%.0f km", quake.depthKm))")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.vertical, 2)
                                    .padding(.horizontal, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(isSelected ? Color.red.opacity(0.14) : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Center map on earthquake epicenter")
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(14)
    }

    private func telemetryRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.primary)
        }
    }

    private func formatBufferDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    private func formatTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f.string(from: date) + "Z"
    }

    private func magnitudeColor(_ mag: Double) -> Color {
        if mag >= 5.0 { return .red }
        if mag >= 3.5 { return .orange }
        if mag >= 2.0 { return .yellow }
        return .cyan
    }
}

private func formatShortUTC(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    f.timeZone = TimeZone(secondsFromGMT: 0)
    return f.string(from: date) + "Z"
}

private extension ConnectionState {
    var statusColor: Color {
        switch self {
        case .disconnected: return .gray
        case .connecting: return .yellow
        case .streaming: return .green
        case .error: return .red
        }
    }
}

private struct MetricsStripView: View {
    let vm: SeismicMonitorViewModel

    var body: some View {
        HStack(spacing: 10) {
            metricCard("Latest", value: formatMetric(vm.stats.latestValue), unit: "cts")
            metricCard("Peak-to-Peak", value: formatMetric(vm.stats.peakToPeak), unit: "cts")
            metricCard("RMS", value: formatMetric(vm.stats.rmsValue), unit: "cts")
            earthquakeAlertCard
        }
        .frame(height: 58)
    }

    @ViewBuilder
    private var earthquakeAlertCard: some View {
        if let alertQuake = vm.activeEarthquakeAlert {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.red)
                    Text(String(format: "ALERT · M%.1f", alertQuake.magnitude))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.red)
                    Spacer(minLength: 4)
                    Button("Focus") {
                        vm.focusEarthquake(alertQuake)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .tint(.red)
                    Button {
                        vm.dismissEarthquakeAlert()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Dismiss alert")
                }
                Text("\(alertQuake.place) · \(formatShortUTC(alertQuake.time))")
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.red.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.red.opacity(0.45), lineWidth: 1)
            )
        } else {
            metricCard(
                "Earthquake Alert",
                value: "Clear",
                unit: String(format: "≥ M%.1f", vm.alertMinMagnitude),
                accent: .secondary
            )
        }
    }

    private func metricCard(_ title: String, value: String, unit: String, accent: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(1)
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        )
    }

    private func formatMetric(_ value: Double) -> String {
        if abs(value) >= 100_000 {
            return String(format: "%.1fk", value / 1000.0)
        }
        return String(format: "%.0f", value)
    }
}

private struct WindowLifecycleObserver: NSViewRepresentable {
    let onOpen: @MainActor () -> Void
    let onClose: @MainActor () -> Void

    final class Coordinator {
        var closeObserver: NSObjectProtocol?
        weak var observedWindow: NSWindow?

        deinit {
            if let closeObserver {
                NotificationCenter.default.removeObserver(closeObserver)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            if window.isVisible {
                onOpen()
            }
            if coordinator.observedWindow !== window {
                if let existing = coordinator.closeObserver {
                    NotificationCenter.default.removeObserver(existing)
                }
                coordinator.observedWindow = window
                coordinator.closeObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.willCloseNotification,
                    object: window,
                    queue: .main
                ) { _ in
                    Task { @MainActor in
                        onClose()
                    }
                }
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct StationWindowView: View {
    @Bindable var vm: SeismicMonitorViewModel
    let stationRange: Range<Int>

    private func setWindowOpen(_ isOpen: Bool) {
        if stationRange.lowerBound == 0 {
            vm.isStations1to4WindowOpen = isOpen
        } else {
            vm.isStations5to8WindowOpen = isOpen
        }
    }

    var body: some View {
        Group {
            if stationRange.lowerBound >= vm.trackedStationCount {
                ContentUnavailableView(
                    "No Stations in This Range",
                    systemImage: "waveform.path.ecg",
                    description: Text("Increase Tracked Stations in the sidebar above \(stationRange.lowerBound) to display these stations.")
                )
            } else {
                WaveformStackView(vm: vm, stationRange: stationRange)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(12)
        .preferredColorScheme(vm.appTheme.colorScheme)
        .background(
            WindowLifecycleObserver(
                onOpen: { setWindowOpen(true) },
                onClose: { setWindowOpen(false) }
            )
        )
        .onAppear { setWindowOpen(true) }
        .onDisappear { setWindowOpen(false) }
    }
}

private struct WaveformStackView: View {
    @Bindable var vm: SeismicMonitorViewModel
    let stationRange: Range<Int>

    private var visibleExtraSlots: [TrackedStationSlot] {
        vm.activeExtraSlots.filter { stationRange.contains($0.index) }
    }

    private var showPrimary: Bool {
        stationRange.contains(0)
    }

    private var pageStationCount: Int {
        (showPrimary ? 1 : 0) + visibleExtraSlots.count
    }

    var body: some View {
        let extras = visibleExtraSlots
        let count = pageStationCount
        if count <= 2 {
            VStack(spacing: 6) {
                if showPrimary {
                    primaryWaveformPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ForEach(extras) { slot in
                    extraWaveformPane(slot)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            GeometryReader { geo in
                let totalSpacing = CGFloat(max(0, count - 1)) * 6
                let minSlotH: CGFloat = vm.showSpectrogram ? 210 : 120
                let slotHeight = max(minSlotH, (geo.size.height - totalSpacing) / CGFloat(max(1, count)))
                ScrollView {
                    LazyVStack(spacing: 6) {
                        if showPrimary {
                            primaryWaveformPane
                                .frame(height: slotHeight)
                        }
                        ForEach(extras) { slot in
                            extraWaveformPane(slot)
                                .frame(height: slotHeight)
                        }
                    }
                }
            }
        }
    }

    private var primaryWaveformPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(vm.connectionState.statusColor)
                    .frame(width: 7, height: 7)
                Text(vm.trackedStationCount > 1 ? "#1: \(vm.activeStreamTitle)" : vm.activeStreamTitle)
                    .font(.system(.caption, design: .monospaced).bold())
                    .foregroundStyle(.cyan)
                Text(vm.selectedStationName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("\(vm.connectionState.label) · \(vm.packetCount) pkts · \(vm.activeFilterLabel)")
                    .font(.system(.caption2, design: .monospaced))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                Picker("Filter", selection: $vm.filterMode) {
                    ForEach(SeismicFilterMode.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 118)
                .help("Butterworth filter for Station #1")
            }
            .padding(.horizontal, 8)
            .frame(height: 26)

            let primaryArrival = arrivalEstimate(forStationID: vm.selectedStationID)
            SeismogramCanvasView(
                samples: vm.visibleSamples,
                stats: vm.stats,
                triggerEvents: vm.triggerEvents,
                timeWindow: vm.timeWindow.rawValue,
                demean: vm.demean,
                autoScale: vm.autoScale,
                manualHalfRange: vm.manualHalfRange,
                pArrival: primaryArrival?.pArrival,
                sArrival: primaryArrival?.sArrival
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if vm.showSpectrogram {
                SpectrogramView(
                    spectrogram: vm.spectrogram,
                    timeWindow: vm.timeWindow.rawValue,
                    fftSize: $vm.spectrogramFFTSize,
                    autoScale: $vm.spectrogramAutoScale,
                    sensitivity: $vm.spectrogramSensitivity
                )
                .frame(height: vm.trackedStationCount == 1 ? 156 : 112)
                .padding(.top, 4)
            }
        }
    }

    private func extraWaveformPane(_ slot: TrackedStationSlot) -> some View {
        let accent = vm.slotColor(for: slot.index)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Circle()
                    .fill(slot.connectionState.statusColor)
                    .frame(width: 7, height: 7)
                Text("#\(slot.index + 1): \(slot.activeStreamTitle)")
                    .font(.system(.caption, design: .monospaced).bold())
                    .foregroundStyle(accent)
                Text(slot.stationName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("\(slot.connectionState.label) · \(slot.packetCount) pkts · \(slot.activeFilterLabel)")
                    .font(.system(.caption2, design: .monospaced))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                Picker("Filter", selection: Binding(
                    get: { slot.filterMode },
                    set: { vm.setSlotFilter(slot, mode: $0) }
                )) {
                    ForEach(SeismicFilterMode.allCases) { opt in
                        Text(opt.rawValue).tag(opt)
                    }
                }
                .labelsHidden()
                .controlSize(.mini)
                .frame(width: 118)
                .help("Butterworth filter for Station #\(slot.index + 1)")
            }
            .padding(.horizontal, 8)
            .frame(height: 26)

            let slotArrival = arrivalEstimate(forStationID: slot.stationID)
            SeismogramCanvasView(
                samples: slot.visibleSamples,
                stats: slot.stats,
                triggerEvents: slot.triggerEvents,
                timeWindow: vm.timeWindow.rawValue,
                demean: vm.demean,
                autoScale: vm.autoScale,
                manualHalfRange: vm.manualHalfRange,
                pArrival: slotArrival?.pArrival,
                sArrival: slotArrival?.sArrival
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if vm.showSpectrogram {
                SpectrogramView(
                    spectrogram: slot.spectrogram,
                    timeWindow: vm.timeWindow.rawValue,
                    fftSize: Binding(
                        get: { slot.spectrogramFFTSize },
                        set: { slot.spectrogramFFTSize = $0; vm.refreshSlotVisibleState(slot) }
                    ),
                    autoScale: Binding(
                        get: { slot.spectrogramAutoScale },
                        set: { slot.spectrogramAutoScale = $0; vm.refreshSlotVisibleState(slot) }
                    ),
                    sensitivity: Binding(
                        get: { slot.spectrogramSensitivity },
                        set: { slot.spectrogramSensitivity = $0; vm.refreshSlotVisibleState(slot) }
                    )
                )
                .frame(height: 112)
                .padding(.top, 4)
            }
        }
    }

    private func arrivalEstimate(forStationID id: String?) -> SeismicArrivalEstimate? {
        guard let quake = vm.selectedEarthquake,
              let id,
              let st = vm.stations.first(where: { $0.id == id }) else { return nil }
        return SeismicTravelTime.estimate(
            stationLat: st.latitude,
            stationLon: st.longitude,
            quakeLat: quake.latitude,
            quakeLon: quake.longitude,
            originTime: quake.time,
            depthKm: quake.depthKm
        )
    }
}
