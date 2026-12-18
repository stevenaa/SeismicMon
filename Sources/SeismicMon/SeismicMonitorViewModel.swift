import AppKit
import Foundation
import Metal
import Observation
import SeismicCore
import SwiftUI
import UniformTypeIdentifiers

public enum MainDetailTab: String, Hashable, Sendable {
    case map
    case stations1to4
    case stations5to8
}

public struct SavedExtraSlot: Codable, Sendable {
    public let index: Int
    public var host: String
    public var portString: String
    public var network: String
    public var station: String
    public var location: String
    public var channel: String
    public var stationName: String
    public var stationID: String?
    public var filterModeRaw: String?
    public var spectrogramFFTSizeRaw: Int?
    public var spectrogramAutoScale: Bool?
    public var spectrogramSensitivity: Double?
}

@MainActor
@Observable
public final class TrackedStationSlot: Identifiable {
    public let index: Int // 1...7 (represents stations #2..#8)
    public nonisolated var id: Int { index }

    public var host: String
    public var portString: String
    public var network: String
    public var station: String
    public var location: String
    public var channel: String
    public var stationName: String
    public var stationID: String?
    public var filterMode: SeismicFilterMode = .auto
    public var spectrogramFFTSize: SpectrogramFFTSizeOption = .fft128
    public var spectrogramAutoScale: Bool = true
    public var spectrogramSensitivity: Double = 0.0

    public var connectionState: ConnectionState = .disconnected
    public var packetCount: Int = 0
    public var sampleRate: Double = 0
    public var encodingName: String = "—"
    public var activeFilterLabel: String = "Auto"
    public var latencySeconds: Double?
    public var visibleSamples: [WaveformSample] = []
    public var spectrogram: SpectrogramData = .empty
    public var stats: WaveformStats = .empty
    public var isTriggered: Bool = false
    public var triggerEvents: [SeismicTriggerEvent] = []

    let pipeline = SeismicPipelineActor()
    var seedLinkClient: SeedLinkClient?
    var streamTask: Task<Void, Never>?
    var streamGeneration: Int = 0

    public var activeStreamTitle: String {
        let loc = location.trimmingCharacters(in: .whitespaces)
        let locDisplay = loc.isEmpty ? "--" : loc
        return "\(network.uppercased()).\(station.uppercased()).\(locDisplay).\(channel.uppercased())"
    }

    public init(
        index: Int,
        host: String = SeedLinkEndpoint.earthScope.host,
        portString: String = "443",
        network: String = "IU",
        station: String = "COLA",
        location: String = "00",
        channel: String = "BHZ",
        stationName: String = "Select Station"
    ) {
        self.index = index
        self.host = host
        self.portString = portString
        self.network = network
        self.station = station
        self.location = location
        self.channel = channel
        self.stationName = stationName
        self.stationID = "\(network).\(station).\(location).\(channel)"
    }
}

public enum ConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case streaming
    case error(String)

    public var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting"
        case .streaming: return "Streaming"
        case .error: return "Error"
        }
    }

    public var isActive: Bool {
        switch self {
        case .connecting, .streaming: return true
        case .disconnected, .error: return false
        }
    }
}

public enum AppThemeOption: String, CaseIterable, Identifiable, Sendable {
    case system = "System"
    case dark = "Dark"
    case light = "Light"

    public var id: String { rawValue }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }

    @MainActor
    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .dark: return NSAppearance(named: .darkAqua)
        case .light: return NSAppearance(named: .aqua)
        }
    }
}

public enum EarthquakeMinMagnitudeOption: Double, CaseIterable, Identifiable, Sendable {
    case all = -10.0
    case m2_0 = 2.0
    case m3_0 = 3.0
    case m4_0 = 4.0
    case m5_0 = 5.0

    public var id: Double { rawValue }
    public var label: String {
        switch self {
        case .all: return "All"
        case .m2_0: return "M2+"
        case .m3_0: return "M3+"
        case .m4_0: return "M4+"
        case .m5_0: return "M5+"
        }
    }
}

public enum MapStyleOption: String, CaseIterable, Identifiable, Sendable {
    case mutedStandard = "Muted"
    case standard = "Standard"
    case dark = "Dark"
    case satellite = "Satellite"
    case terrain = "Terrain"
    case ocean = "Ocean"

    public var id: String { rawValue }
}

public enum SpectrogramFFTSizeOption: Int, CaseIterable, Identifiable, Sendable {
    case fft64 = 64
    case fft128 = 128
    case fft256 = 256
    case fft512 = 512
    case fft1024 = 1024

    public var id: Int { rawValue }
    public var label: String { "\(rawValue) pt" }
}

public enum StationSortOption: String, CaseIterable, Identifiable, Sendable {
    case network = "Network"
    case station = "Station"
    case state = "State / Region"
    case country = "Country"
    case name = "Name"
    case latitude = "Latitude"
    case longitude = "Longitude"

    public var id: String { rawValue }
}

public enum WaveformSpeedOption: Double, CaseIterable, Identifiable, Sendable {
    case half = 0.5
    case realTime = 1.0
    case double = 2.0
    case quadruple = 4.0
    case instant = 0.0

    public var id: Double { rawValue }

    public var label: String {
        switch self {
        case .half: return "0.5×"
        case .realTime: return "1× (Drum)"
        case .double: return "2×"
        case .quadruple: return "4×"
        case .instant: return "Instant"
        }
    }
}

public enum TimeWindowOption: TimeInterval, CaseIterable, Identifiable, Sendable {
    case thirtySeconds = 30
    case oneMinute = 60
    case fiveMinutes = 300
    case tenMinutes = 600

    public var id: TimeInterval { rawValue }

    public var label: String {
        switch self {
        case .thirtySeconds: return "30s"
        case .oneMinute: return "1m"
        case .fiveMinutes: return "5m"
        case .tenMinutes: return "10m"
        }
    }
}

public struct PacketLogEntry: Identifiable, Sendable {
    public let id = UUID()
    public let receivedAt: Date
    public let sequenceHex: String
    public let streamCode: String
    public let sampleCount: Int
    public let sampleRate: Double
    public let encoding: String
    public let recordStartTime: Date
    public let bytes: Int
}

@MainActor
@Observable
public final class SeismicMonitorViewModel {
    // Source configuration
    public var host: String = SeedLinkEndpoint.earthScope.host {
        didSet {
            saveState()
            rebuildDisplayedStations()
        }
    }
    public var portString: String = "443" { didSet { saveState() } }
    public var network: String = "IU" { didSet { saveState() } }
    public var station: String = "ANMO" { didSet { saveState() } }
    public var location: String = "00" { didSet { saveState() } }
    public var channel: String = "BHZ" { didSet { saveState() } }
    public var selectedStationName: String = "Albuquerque, New Mexico, USA" { didSet { saveState() } }

    // Map & station catalog (backed by local SQLite database)
    public var stations: [SeismicStation] = [] { didSet { rebuildDisplayedStations() } }
    public private(set) var displayedStations: [SeismicStation] = []
    public private(set) var displayedStationsVersion: Int = 0
    public var selectedStationID: String? = "IU.ANMO.00.BHZ" { didSet { saveState() } }
    public var stationSearchText: String = "" { didSet { saveState(); rebuildDisplayedStations() } }
    public var stationSortOption: StationSortOption = .network { didSet { saveState(); rebuildDisplayedStations() } }
    public var stationSortAscending: Bool = true { didSet { saveState(); rebuildDisplayedStations() } }
    public var showStationList: Bool = false { didSet { saveState() } }
    public var isLoadingStations: Bool = false
    public var showSidebar: Bool = true { didSet { saveState() } }
    public var selectedMainTab: MainDetailTab = .stations1to4
    public var isStations1to4WindowOpen: Bool = false { didSet { reconcileSelectedMainTab() } }
    public var isStations5to8WindowOpen: Bool = false { didSet { reconcileSelectedMainTab() } }

    public func reconcileSelectedMainTab() {
        switch selectedMainTab {
        case .map:
            break
        case .stations1to4:
            if isStations1to4WindowOpen {
                if trackedStationCount > 4 && !isStations5to8WindowOpen {
                    selectedMainTab = .stations5to8
                } else {
                    selectedMainTab = .map
                }
            }
        case .stations5to8:
            if trackedStationCount <= 4 || isStations5to8WindowOpen {
                if !isStations1to4WindowOpen {
                    selectedMainTab = .stations1to4
                } else {
                    selectedMainTab = .map
                }
            }
        }
    }
    public var showStationMap: Bool = true { didSet { saveState() } }
    public var showStationsOnMap: Bool = true { didSet { saveState() } }
    public var showSpectrogram: Bool = true { didSet { saveState(); refreshVisibleState() } }
    public var spectrogramFFTSize: SpectrogramFFTSizeOption = .fft128 { didSet { saveState(); refreshPrimaryVisibleState() } }
    public var spectrogramAutoScale: Bool = true { didSet { saveState(); refreshPrimaryVisibleState() } }
    public var spectrogramSensitivity: Double = 0.0 { didSet { saveState(); refreshPrimaryVisibleState() } }
    public var showFaultLines: Bool = true { didSet { saveState() } }
    public var showPlateBoundaries: Bool = true { didSet { saveState() } }
    public var showEarthquakes: Bool = true { didSet { saveState() } }
    public var mapStyle: MapStyleOption = .mutedStandard { didSet { saveState() } }
    public var mapCacheVersion: Int = 0

    // Display configuration
    public var appTheme: AppThemeOption = .dark { didSet { saveState(); applyAppAppearance() } }
    public var timeWindow: TimeWindowOption = .fiveMinutes { didSet { saveState() } }
    public var filterMode: SeismicFilterMode = .auto { didSet { saveState(); refreshPrimaryVisibleState() } }
    public var demean: Bool = true { didSet { saveState() } }
    public var autoScale: Bool = true { didSet { saveState() } }
    public var manualHalfRange: Double = 2000 { didSet { saveState() } }

    // Multi-station tracking (1 to 4 stations)
    public var trackedStationCount: Int = 1 {
        didSet {
            let clamped = min(8, max(1, trackedStationCount))
            if clamped != trackedStationCount {
                trackedStationCount = clamped
                return
            }
            if activeTargetSlotIndex >= trackedStationCount {
                activeTargetSlotIndex = 0
            }
            saveState()
            for slot in extraSlots {
                if slot.index < trackedStationCount {
                    if connectionState.isActive && !slot.connectionState.isActive {
                        startSlotLiveSeedLink(slot)
                    }
                } else if slot.connectionState.isActive {
                    stopSlotLiveSeedLink(slot)
                }
            }
        }
    }
    public var activeTargetSlotIndex: Int = 0
    public let extraSlots: [TrackedStationSlot] = [
        TrackedStationSlot(index: 1, network: "IU", station: "COLA", location: "00", channel: "BHZ", stationName: "College Outpost, Alaska"),
        TrackedStationSlot(index: 2, network: "IU", station: "HRV", location: "00", channel: "BHZ", stationName: "Oak Ridge, Massachusetts"),
        TrackedStationSlot(index: 3, network: "IU", station: "KONO", location: "00", channel: "BHZ", stationName: "Kongsberg, Norway"),
        TrackedStationSlot(index: 4, network: "IU", station: "TATO", location: "00", channel: "BHZ", stationName: "Taipei, Taiwan"),
        TrackedStationSlot(index: 5, network: "US", station: "MVCO", location: "00", channel: "BHZ", stationName: "Mesa Verde, Colorado"),
        TrackedStationSlot(index: 6, host: SeedLinkEndpoint.geofon.host, network: "GE", station: "RGN", location: "", channel: "HHZ", stationName: "Ruegen, Germany"),
        TrackedStationSlot(index: 7, network: "IU", station: "MAJO", location: "00", channel: "BHZ", stationName: "Matsushiro, Japan")
    ]

    public var activeExtraSlots: [TrackedStationSlot] {
        Array(extraSlots.prefix(max(0, trackedStationCount - 1)))
    }

    public func slotColor(for index: Int) -> Color {
        switch index {
        case 0: return .cyan
        case 1: return .green
        case 2: return .orange
        case 3: return .purple
        case 4: return .pink
        case 5: return .yellow
        case 6: return .mint
        default: return .indigo
        }
    }

    // Live state
    public private(set) var connectionState: ConnectionState = .disconnected
    public private(set) var serverBanner: String = ""
    public private(set) var packetCount: Int = 0
    public private(set) var sampleRate: Double = 0
    public private(set) var encodingName: String = "—"
    public private(set) var activeFilterLabel: String = "Auto"
    public private(set) var lastPacketTime: Date?
    public private(set) var latencySeconds: Double?
    public private(set) var bufferedSamples: Int = 0
    public private(set) var bufferedSeconds: TimeInterval = 0
    public private(set) var bufferRetentionSeconds: TimeInterval = 600
    public private(set) var visibleSamples: [WaveformSample] = []
    public private(set) var spectrogram: SpectrogramData = .empty
    public private(set) var stats: WaveformStats = .empty
    public private(set) var isPrimaryTriggered: Bool = false
    public private(set) var triggerEvents: [SeismicTriggerEvent] = []
    public private(set) var logs: [String] = []
    public private(set) var recentPackets: [PacketLogEntry] = []
    public private(set) var totalBytesReceived: Int = 0
    public private(set) var totalSamplesReceived: Int = 0
    public private(set) var latestInfoXML: String = ""

    private let pipeline = SeismicPipelineActor()
    private var seedLinkClient: SeedLinkClient?
    private var streamTask: Task<Void, Never>?
    private var streamGeneration: Int = 0
    private var playoutTask: Task<Void, Never>?

    public private(set) var gpuDeviceName: String = "Metal GPU"
    public private(set) var cpuUsagePercent: Double = 0
    public private(set) var memoryUsageMB: Double = 0
    public private(set) var recentEarthquakes: [USGSEarthquake] = []
    public var earthquakeMinMagnitude: EarthquakeMinMagnitudeOption = .all {
        didSet {
            saveState()
            earthquakesVersion &+= 1
        }
    }
    public var filteredEarthquakes: [USGSEarthquake] {
        guard earthquakeMinMagnitude != .all else { return recentEarthquakes }
        let minMag = earthquakeMinMagnitude.rawValue
        return recentEarthquakes.filter { $0.magnitude >= minMag }
    }
    public private(set) var earthquakesVersion: Int = 0
    public var selectedEarthquake: USGSEarthquake?
    public var activeEarthquakeAlert: USGSEarthquake?
    public var alertMinMagnitude: Double = 5.0 { didSet { saveState(); recheckEarthquakeAlertForThreshold() } }
    public private(set) var isLoadingEarthquakes: Bool = false
    public private(set) var lastEarthquakeUpdate: Date?
    public private(set) var earthquakeFeedError: String?
    private var alertedEarthquakeIDs: Set<String> = []
    private var isRestoringState = false

    private enum StateKeys {
        static let host = "seismicmon.host"
        static let port = "seismicmon.port"
        static let network = "seismicmon.network"
        static let station = "seismicmon.station"
        static let location = "seismicmon.location"
        static let channel = "seismicmon.channel"
        static let selectedStationName = "seismicmon.selectedStationName"
        static let selectedStationID = "seismicmon.selectedStationID"
        static let stationSearchText = "seismicmon.stationSearchText"
        static let stationSortOption = "seismicmon.stationSortOption"
        static let stationSortAscending = "seismicmon.stationSortAscending"
        static let showStationList = "seismicmon.showStationList"
        static let showSidebar = "seismicmon.showSidebar"
        static let showStationMap = "seismicmon.showStationMap"
        static let showStationsOnMap = "seismicmon.showStationsOnMap"
        static let showSpectrogram = "seismicmon.showSpectrogram"
        static let spectrogramFFTSize = "seismicmon.spectrogramFFTSize"
        static let spectrogramAutoScale = "seismicmon.spectrogramAutoScale"
        static let spectrogramSensitivity = "seismicmon.spectrogramSensitivity"
        static let showFaultLines = "seismicmon.showFaultLines"
        static let showPlateBoundaries = "seismicmon.showPlateBoundaries"
        static let showEarthquakes = "seismicmon.showEarthquakes"
        static let earthquakeMinMagnitude = "seismicmon.earthquakeMinMagnitude"
        static let alertMinMagnitude = "seismicmon.alertMinMagnitude"
        static let useSatelliteMap = "seismicmon.useSatelliteMap"
        static let mapStyle = "seismicmon.mapStyle"
        static let appTheme = "seismicmon.appTheme"
        static let timeWindow = "seismicmon.timeWindow"
        static let filterMode = "seismicmon.filterMode"
        static let demean = "seismicmon.demean"
        static let autoScale = "seismicmon.autoScale"
        static let manualHalfRange = "seismicmon.manualHalfRange"
        static let wasStreaming = "seismicmon.wasStreaming"
        static let secondStationEnabled = "seismicmon.secondStationEnabled"
        static let trackedStationCount = "seismicmon.trackedStationCount"
        static let extraSlots = "seismicmon.extraSlots"
    }

    public init() {
        restoreState()
        applyAppAppearance()
        let cachedStations = StationDatabase.shared.loadStations()
        if !cachedStations.isEmpty {
            self.stations = cachedStations
            appendLog("Loaded \(cachedStations.count) stations from local database.")
        }
        let cachedQuakes = StationDatabase.shared.loadEarthquakes()
        if !cachedQuakes.isEmpty {
            self.recentEarthquakes = cachedQuakes
            self.earthquakesVersion &+= 1
        }
        rebuildDisplayedStations()
        Task.detached(priority: .utility) { [weak self] in
            let name = MTLCreateSystemDefaultDevice()?.name ?? "Software"
            await MainActor.run {
                self?.gpuDeviceName = name
            }
        }
        startResourceMonitor()
        startEarthquakeFeedRefresh()

        let hasGeofon = cachedStations.contains {
            $0.endpoint.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == SeedLinkEndpoint.geofon.host
        }
        if !hasGeofon {
            Task { [weak self] in
                guard let fetched = try? await SeismicStationCatalog.fetchStations(for: .geofon),
                      !fetched.isEmpty else { return }
                await Task.detached(priority: .utility) {
                    StationDatabase.shared.replaceStations(fetched, forHost: SeedLinkEndpoint.geofon.host)
                }.value
                await MainActor.run {
                    guard let self else { return }
                    let nonGeofon = self.stations.filter {
                        $0.endpoint.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != SeedLinkEndpoint.geofon.host
                    }
                    self.stations = nonGeofon + fetched
                    self.appendLog("Saved \(fetched.count) GEOFON stations to local database.")
                }
            }
        }
    }

    public func saveState(wasStreamingOverride: Bool? = nil) {
        guard !isRestoringState else { return }
        let defaults = UserDefaults.standard
        defaults.set(host, forKey: StateKeys.host)
        defaults.set(portString, forKey: StateKeys.port)
        defaults.set(network, forKey: StateKeys.network)
        defaults.set(station, forKey: StateKeys.station)
        defaults.set(location, forKey: StateKeys.location)
        defaults.set(channel, forKey: StateKeys.channel)
        defaults.set(selectedStationName, forKey: StateKeys.selectedStationName)
        defaults.set(selectedStationID, forKey: StateKeys.selectedStationID)
        defaults.set(stationSearchText, forKey: StateKeys.stationSearchText)
        defaults.set(stationSortOption.rawValue, forKey: StateKeys.stationSortOption)
        defaults.set(stationSortAscending, forKey: StateKeys.stationSortAscending)
        defaults.set(showStationList, forKey: StateKeys.showStationList)
        defaults.set(showSidebar, forKey: StateKeys.showSidebar)
        defaults.set(showStationMap, forKey: StateKeys.showStationMap)
        defaults.set(showStationsOnMap, forKey: StateKeys.showStationsOnMap)
        defaults.set(showSpectrogram, forKey: StateKeys.showSpectrogram)
        defaults.set(spectrogramFFTSize.rawValue, forKey: StateKeys.spectrogramFFTSize)
        defaults.set(spectrogramAutoScale, forKey: StateKeys.spectrogramAutoScale)
        defaults.set(spectrogramSensitivity, forKey: StateKeys.spectrogramSensitivity)
        defaults.set(showFaultLines, forKey: StateKeys.showFaultLines)
        defaults.set(showPlateBoundaries, forKey: StateKeys.showPlateBoundaries)
        defaults.set(showEarthquakes, forKey: StateKeys.showEarthquakes)
        defaults.set(earthquakeMinMagnitude.rawValue, forKey: StateKeys.earthquakeMinMagnitude)
        defaults.set(alertMinMagnitude, forKey: StateKeys.alertMinMagnitude)
        defaults.set(mapStyle.rawValue, forKey: StateKeys.mapStyle)
        defaults.set(appTheme.rawValue, forKey: StateKeys.appTheme)
        defaults.set(timeWindow.rawValue, forKey: StateKeys.timeWindow)
        defaults.set(filterMode.rawValue, forKey: StateKeys.filterMode)
        defaults.set(demean, forKey: StateKeys.demean)
        defaults.set(autoScale, forKey: StateKeys.autoScale)
        defaults.set(manualHalfRange, forKey: StateKeys.manualHalfRange)
        defaults.set(trackedStationCount, forKey: StateKeys.trackedStationCount)
        let savedSlots = extraSlots.map {
            SavedExtraSlot(
                index: $0.index,
                host: $0.host,
                portString: $0.portString,
                network: $0.network,
                station: $0.station,
                location: $0.location,
                channel: $0.channel,
                stationName: $0.stationName,
                stationID: $0.stationID,
                filterModeRaw: $0.filterMode.rawValue,
                spectrogramFFTSizeRaw: $0.spectrogramFFTSize.rawValue,
                spectrogramAutoScale: $0.spectrogramAutoScale,
                spectrogramSensitivity: $0.spectrogramSensitivity
            )
        }
        if let encoded = try? JSONEncoder().encode(savedSlots) {
            defaults.set(encoded, forKey: StateKeys.extraSlots)
        }
        if let wasStreamingOverride {
            defaults.set(wasStreamingOverride, forKey: StateKeys.wasStreaming)
        }
    }

    private func restoreState() {
        isRestoringState = true
        defer { isRestoringState = false }
        let defaults = UserDefaults.standard

        if let v = defaults.string(forKey: StateKeys.host), !v.isEmpty {
            host = (v == "rtserve.iris.washington.edu") ? SeedLinkEndpoint.earthScope.host : v
        }
        if let v = defaults.string(forKey: StateKeys.port), !v.isEmpty {
            portString = (v == "18000") ? "443" : v
        }
        if let v = defaults.string(forKey: StateKeys.network), !v.isEmpty { network = v }
        if let v = defaults.string(forKey: StateKeys.station), !v.isEmpty { station = v }
        if defaults.object(forKey: StateKeys.location) != nil {
            location = defaults.string(forKey: StateKeys.location) ?? ""
        }
        if let v = defaults.string(forKey: StateKeys.channel), !v.isEmpty { channel = v }
        if let v = defaults.string(forKey: StateKeys.selectedStationName), !v.isEmpty { selectedStationName = v }
        if defaults.object(forKey: StateKeys.selectedStationID) != nil {
            selectedStationID = defaults.string(forKey: StateKeys.selectedStationID)
        }
        if let v = defaults.string(forKey: StateKeys.stationSearchText) { stationSearchText = v }
        if let rawSort = defaults.string(forKey: StateKeys.stationSortOption),
           let opt = StationSortOption(rawValue: rawSort) {
            stationSortOption = opt
        }
        if defaults.object(forKey: StateKeys.stationSortAscending) != nil {
            stationSortAscending = defaults.bool(forKey: StateKeys.stationSortAscending)
        }
        if defaults.object(forKey: StateKeys.showStationList) != nil {
            showStationList = defaults.bool(forKey: StateKeys.showStationList)
        }
        if defaults.object(forKey: StateKeys.showSidebar) != nil {
            showSidebar = defaults.bool(forKey: StateKeys.showSidebar)
        }
        if defaults.object(forKey: StateKeys.showStationMap) != nil {
            showStationMap = defaults.bool(forKey: StateKeys.showStationMap)
        }
        if defaults.object(forKey: StateKeys.showStationsOnMap) != nil {
            showStationsOnMap = defaults.bool(forKey: StateKeys.showStationsOnMap)
        }
        if defaults.object(forKey: StateKeys.showSpectrogram) != nil {
            showSpectrogram = defaults.bool(forKey: StateKeys.showSpectrogram)
        }
        let savedFFT = defaults.integer(forKey: StateKeys.spectrogramFFTSize)
        if let fftOpt = SpectrogramFFTSizeOption(rawValue: savedFFT) {
            spectrogramFFTSize = fftOpt
        }
        if defaults.object(forKey: StateKeys.spectrogramAutoScale) != nil {
            spectrogramAutoScale = defaults.bool(forKey: StateKeys.spectrogramAutoScale)
        }
        if defaults.object(forKey: StateKeys.spectrogramSensitivity) != nil {
            spectrogramSensitivity = defaults.double(forKey: StateKeys.spectrogramSensitivity)
        }
        if defaults.object(forKey: StateKeys.showFaultLines) != nil {
            showFaultLines = defaults.bool(forKey: StateKeys.showFaultLines)
        }
        if defaults.object(forKey: StateKeys.showPlateBoundaries) != nil {
            showPlateBoundaries = defaults.bool(forKey: StateKeys.showPlateBoundaries)
        }
        if defaults.object(forKey: StateKeys.showEarthquakes) != nil {
            showEarthquakes = defaults.bool(forKey: StateKeys.showEarthquakes)
        }
        if defaults.object(forKey: StateKeys.earthquakeMinMagnitude) != nil {
            let savedMag = defaults.double(forKey: StateKeys.earthquakeMinMagnitude)
            if let magOpt = EarthquakeMinMagnitudeOption(rawValue: savedMag) {
                earthquakeMinMagnitude = magOpt
            }
        }
        if defaults.object(forKey: StateKeys.alertMinMagnitude) != nil {
            let savedAlert = defaults.double(forKey: StateKeys.alertMinMagnitude)
            if savedAlert >= 2.0 && savedAlert <= 8.0 {
                alertMinMagnitude = savedAlert
            }
        }
        if let rawStyle = defaults.string(forKey: StateKeys.mapStyle) {
            if let styleOpt = MapStyleOption(rawValue: rawStyle) {
                mapStyle = styleOpt
            } else if rawStyle == "Hybrid" || rawStyle == "Hybrid 3D" {
                mapStyle = .satellite
            }
        } else if defaults.object(forKey: StateKeys.useSatelliteMap) != nil {
            mapStyle = defaults.bool(forKey: StateKeys.useSatelliteMap) ? .satellite : .mutedStandard
        }
        if let rawTheme = defaults.string(forKey: StateKeys.appTheme),
           let themeOpt = AppThemeOption(rawValue: rawTheme) {
            appTheme = themeOpt
        }
        let savedWin = defaults.double(forKey: StateKeys.timeWindow)
        if let winOpt = TimeWindowOption(rawValue: savedWin) {
            timeWindow = winOpt
        }
        if let rawFilter = defaults.string(forKey: StateKeys.filterMode),
           let filterOpt = SeismicFilterMode(rawValue: rawFilter) {
            filterMode = filterOpt
        }
        if defaults.object(forKey: StateKeys.demean) != nil {
            demean = defaults.bool(forKey: StateKeys.demean)
        }
        if defaults.object(forKey: StateKeys.autoScale) != nil {
            autoScale = defaults.bool(forKey: StateKeys.autoScale)
        }
        let savedRange = defaults.double(forKey: StateKeys.manualHalfRange)
        if savedRange >= 50 {
            manualHalfRange = savedRange
        }
        if defaults.object(forKey: StateKeys.trackedStationCount) != nil {
            trackedStationCount = min(8, max(1, defaults.integer(forKey: StateKeys.trackedStationCount)))
        } else if defaults.bool(forKey: StateKeys.secondStationEnabled) {
            trackedStationCount = 2
        }
        if let data = defaults.data(forKey: StateKeys.extraSlots),
           let decoded = try? JSONDecoder().decode([SavedExtraSlot].self, from: data) {
            for item in decoded {
                if let slot = extraSlots.first(where: { $0.index == item.index }) {
                    slot.host = item.host
                    slot.portString = (item.portString == "18000") ? "443" : item.portString
                    slot.network = item.network
                    slot.station = item.station
                    slot.location = item.location
                    slot.channel = item.channel
                    slot.stationName = item.stationName
                    slot.stationID = item.stationID
                    if let raw = item.filterModeRaw, let mode = SeismicFilterMode(rawValue: raw) {
                        slot.filterMode = mode
                    }
                    if let rawFFT = item.spectrogramFFTSizeRaw,
                       let fft = SpectrogramFFTSizeOption(rawValue: rawFFT) {
                        slot.spectrogramFFTSize = fft
                    }
                    if let auto = item.spectrogramAutoScale {
                        slot.spectrogramAutoScale = auto
                    }
                    if let sens = item.spectrogramSensitivity {
                        slot.spectrogramSensitivity = sens
                    }
                }
            }
        }
    }

    public var activeStreamTitle: String {
        let loc = location.trimmingCharacters(in: .whitespaces)
        let locDisplay = loc.isEmpty ? "--" : loc
        return "\(network.uppercased()).\(station.uppercased()).\(locDisplay).\(channel.uppercased())"
    }

    public func selectStation(_ st: SeismicStation) {
        if activeTargetSlotIndex > 0, activeTargetSlotIndex < trackedStationCount {
            assignStation(st, toSlotIndex: activeTargetSlotIndex)
            return
        }
        selectedStationID = st.id
        host = st.endpoint.host
        portString = (st.endpoint.port == 0 || st.endpoint.port == 18000) ? "443" : String(st.endpoint.port)
        network = st.network
        station = st.station
        location = st.location
        channel = st.channel
        selectedStationName = st.name
    }

    public func assignStation(_ st: SeismicStation, toSlotIndex slotIndex: Int) {
        guard let slot = extraSlots.first(where: { $0.index == slotIndex }) else { return }
        slot.stationID = st.id
        slot.host = st.endpoint.host
        slot.portString = (st.endpoint.port == 0 || st.endpoint.port == 18000) ? "443" : String(st.endpoint.port)
        slot.network = st.network
        slot.station = st.station
        slot.location = st.location
        slot.channel = st.channel
        slot.stationName = st.name
        saveState()
        if slot.index < trackedStationCount && connectionState.isActive {
            startSlotLiveSeedLink(slot)
        }
    }

    public func selectStationByID(_ id: String?) {
        guard let id, let match = stations.first(where: { $0.id == id }) else { return }
        selectStation(match)
    }

    public func focusEarthquake(_ quake: USGSEarthquake) {
        selectedEarthquake = quake
        if !showStationMap {
            showStationMap = true
        }
    }

    public func selectEndpoint(_ endpoint: SeedLinkEndpoint) {
        host = endpoint.host
        portString = String(endpoint.port)
        selectDefaultStationForActiveHost()
        refreshCatalogIfNeededForActiveHost()
    }

    public func selectDefaultStationForActiveHost() {
        let activeHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hostStations = stations.filter {
            $0.endpoint.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == activeHost
        }
        let currentMatchesHost = hostStations.contains {
            $0.network.caseInsensitiveCompare(network) == .orderedSame &&
            $0.station.caseInsensitiveCompare(station) == .orderedSame
        }
        guard !currentMatchesHost else { return }

        if let preset = StationPreset.defaults.first(where: { $0.endpoint.host.lowercased() == activeHost }) {
            network = preset.network
            station = preset.station
            location = preset.location
            channel = preset.channel
            selectedStationName = "\(preset.title) · \(preset.region)"
            selectedStationID = "\(preset.network).\(preset.station).\(preset.location).\(preset.channel)"
        } else if let first = hostStations.first {
            selectStation(first)
        }
    }

    public func refreshCatalogIfNeededForActiveHost() {
        let activeHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !activeHost.isEmpty else { return }
        let hasStationsForHost = stations.contains {
            $0.endpoint.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == activeHost
        }
        if !hasStationsForHost {
            refreshStationCatalog()
        }
    }

    public func clearStationDatabase() {
        stations = []
        Task.detached(priority: .utility) {
            StationDatabase.shared.clearStations()
        }
        appendLog("Cleared station database.")
    }

    public func refreshStationCatalog(for explicitEndpoint: SeedLinkEndpoint? = nil) {
        guard !isLoadingStations else { return }
        let targetHost = (explicitEndpoint?.host ?? host).trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPort = explicitEndpoint?.port ?? (UInt16(portString.trimmingCharacters(in: .whitespaces)) ?? 443)
        let endpoint = explicitEndpoint ?? SeedLinkEndpoint(name: targetHost, host: targetHost, port: targetPort)
        isLoadingStations = true
        appendLog("Fetching all live stations from \(targetHost) SeedLink + FDSNWS...")
        Task {
            do {
                let fetched = try await SeismicStationCatalog.fetchStations(for: endpoint)
                if !fetched.isEmpty {
                    let otherHostStations = self.stations.filter {
                        $0.endpoint.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != targetHost.lowercased()
                    }
                    self.stations = otherHostStations + fetched
                    await Task.detached(priority: .utility) {
                        StationDatabase.shared.replaceStations(fetched, forHost: targetHost)
                    }.value
                    self.appendLog("Saved \(fetched.count) live stations for \(targetHost) to local database.")
                    let currentMatches = fetched.contains {
                        $0.network.caseInsensitiveCompare(self.network) == .orderedSame &&
                        $0.station.caseInsensitiveCompare(self.station) == .orderedSame
                    }
                    if !currentMatches {
                        self.selectDefaultStationForActiveHost()
                    }
                } else {
                    self.appendLog("No live stations returned by \(targetHost).")
                }
            } catch {
                self.appendLog("Station catalog fetch failed: \(error.localizedDescription)")
            }
            self.isLoadingStations = false
        }
    }

    private func rebuildDisplayedStations() {
        let activeHost = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hostStations: [SeismicStation]
        if activeHost.isEmpty {
            hostStations = stations
        } else {
            hostStations = stations.filter {
                $0.endpoint.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == activeHost
            }
        }

        let query = stationSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base: [SeismicStation]
        if query.isEmpty {
            base = hostStations
        } else {
            base = hostStations.filter {
                $0.station.lowercased().contains(query) ||
                $0.network.lowercased().contains(query) ||
                $0.name.lowercased().contains(query)
            }
        }

        let asc = stationSortAscending
        displayedStations = base.sorted { a, b in
            let ordered: Bool
            switch stationSortOption {
            case .network:
                ordered = (a.network, a.station) < (b.network, b.station)
            case .station:
                ordered = (a.station, a.network) < (b.station, b.network)
            case .state:
                let cmp = a.stateOrRegion.localizedCaseInsensitiveCompare(b.stateOrRegion)
                ordered = cmp == .orderedSame
                    ? (a.station < b.station)
                    : (cmp == .orderedAscending)
            case .country:
                let cmp = a.country.localizedCaseInsensitiveCompare(b.country)
                ordered = cmp == .orderedSame
                    ? (a.stateOrRegion.localizedCaseInsensitiveCompare(b.stateOrRegion) == .orderedAscending)
                    : (cmp == .orderedAscending)
            case .name:
                ordered = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .latitude:
                ordered = a.latitude > b.latitude
            case .longitude:
                ordered = a.longitude < b.longitude
            }
            return asc ? ordered : !ordered
        }
        displayedStationsVersion &+= 1
    }

    private func applyAppAppearance() {
        NSApp?.appearance = appTheme.nsAppearance
    }

    private func startResourceMonitor() {
        Task.detached(priority: .utility) { [weak self] in
            let sampler = ProcessMetricsSampler()
            while !Task.isCancelled {
                let usage = sampler.sample()
                await MainActor.run {
                    self?.cpuUsagePercent = usage.cpuPercent
                    self?.memoryUsageMB = usage.memoryMB
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    public func refreshEarthquakes() {
        guard !isLoadingEarthquakes else { return }
        isLoadingEarthquakes = true
        earthquakeFeedError = nil
        Task {
            do {
                let quakes = try await USGSEarthquakeService.fetchLast24Hours()
                let merged = await Task.detached(priority: .utility) {
                    StationDatabase.shared.mergeEarthquakes(quakes)
                }.value
                self.recentEarthquakes = merged
                self.earthquakesVersion &+= 1
                self.lastEarthquakeUpdate = Date()
                self.checkForMajorEarthquakeAlert(in: merged)
            } catch {
                self.earthquakeFeedError = error.localizedDescription
                self.appendLog("USGS feed error: \(error.localizedDescription)")
            }
            self.isLoadingEarthquakes = false
        }
    }

    public func dismissEarthquakeAlert() {
        activeEarthquakeAlert = nil
    }

    private func recheckEarthquakeAlertForThreshold() {
        guard !isRestoringState else { return }
        if let active = activeEarthquakeAlert, active.magnitude < alertMinMagnitude {
            activeEarthquakeAlert = nil
        }
        if activeEarthquakeAlert == nil {
            if let newest = recentEarthquakes.first(where: { $0.magnitude >= alertMinMagnitude && !alertedEarthquakeIDs.contains($0.id) }) {
                alertedEarthquakeIDs.insert(newest.id)
                activeEarthquakeAlert = newest
            }
        }
    }

    private func checkForMajorEarthquakeAlert(in quakes: [USGSEarthquake]) {
        let newMajor = quakes.filter { $0.magnitude >= alertMinMagnitude && !alertedEarthquakeIDs.contains($0.id) }
        guard !newMajor.isEmpty else { return }
        for q in newMajor {
            alertedEarthquakeIDs.insert(q.id)
        }
        if let newest = newMajor.first {
            activeEarthquakeAlert = newest
            appendLog(String(format: "EARTHQUAKE ALERT: M%.1f — %@", newest.magnitude, newest.place))
            if let sound = NSSound(named: NSSound.Name("Glass")) ?? NSSound(named: NSSound.Name("Ping")) {
                sound.play()
            } else {
                NSSound.beep()
            }
            NSApp?.requestUserAttention(.informationalRequest)
        }
    }

    private func startEarthquakeFeedRefresh() {
        Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshEarthquakes()
                try? await Task.sleep(nanoseconds: 60_000_000_000) // 1 minute
            }
        }
    }

    public func toggleConnection() {
        if connectionState.isActive {
            disconnect()
        } else {
            connect()
        }
    }

    public func connect() {
        disconnect()
        visibleSamples = []
        spectrogram = .empty
        stats = .empty
        triggerEvents = []
        packetCount = 0
        sampleRate = 0
        encodingName = "—"
        lastPacketTime = nil
        latencySeconds = nil
        bufferedSamples = 0
        bufferedSeconds = 0
        serverBanner = ""
        recentPackets = []
        totalBytesReceived = 0
        totalSamplesReceived = 0
        latestInfoXML = ""

        Task {
            await pipeline.reset()
            for slot in extraSlots {
                await slot.pipeline.reset()
            }
        }

        startLiveSeedLink()
        for slot in activeExtraSlots {
            startSlotLiveSeedLink(slot)
        }
        startPlayoutLoop()
        saveState(wasStreamingOverride: true)
    }

    public func disconnect() {
        playoutTask?.cancel()
        playoutTask = nil
        streamTask?.cancel()
        streamTask = nil
        seedLinkClient?.disconnect()
        seedLinkClient = nil
        for slot in extraSlots {
            stopSlotLiveSeedLink(slot)
        }
        saveState(wasStreamingOverride: false)
        if case .error = connectionState {
            // keep error visible until next connect
        } else {
            connectionState = .disconnected
        }
        if isPrimaryTriggered { isPrimaryTriggered = false }
        for slot in extraSlots where slot.isTriggered { slot.isTriggered = false }
    }

    public func clearBuffer() {
        visibleSamples = []
        spectrogram = .empty
        stats = .empty
        if isPrimaryTriggered { isPrimaryTriggered = false }
        triggerEvents = []
        bufferedSamples = 0
        bufferedSeconds = 0
        for slot in extraSlots {
            slot.visibleSamples = []
            slot.spectrogram = .empty
            slot.stats = .empty
            if slot.isTriggered { slot.isTriggered = false }
            slot.triggerEvents = []
        }
        Task {
            await pipeline.reset()
            for slot in extraSlots {
                await slot.pipeline.reset()
            }
        }
    }

    public func clearMapCache() {
        MapTileCache.shared.clear()
        mapCacheVersion &+= 1
        appendLog("Cleared map tile cache.")
    }

    // MARK: - Private Streaming

    private func startLiveSeedLink() {
        guard let port = UInt16(portString.trimmingCharacters(in: .whitespaces)), !host.isEmpty else {
            connectionState = .error("Invalid host or port")
            appendLog("Error: Invalid host or port.")
            return
        }

        streamGeneration &+= 1
        let gen = streamGeneration
        connectionState = .connecting
        let client = SeedLinkClient()
        self.seedLinkClient = client

        let net = network
        let sta = station
        let loc = location
        let chan = channel
        let activeHost = host.trimmingCharacters(in: .whitespaces)

        streamTask = Task { [weak self] in
            guard let self else { return }
            let watchdog = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard !Task.isCancelled else { return }
                let shouldCheckFallback = await MainActor.run {
                    guard let self, self.connectionState == .streaming, self.packetCount == 0 else { return false }
                    return true
                }
                if shouldCheckFallback,
                   let found = await SeismicStationCatalog.lookupBestChannel(network: net, station: sta, host: activeHost),
                   (found.location != loc || found.channel != chan) {
                    await MainActor.run {
                        guard let self, self.connectionState == .streaming, self.packetCount == 0 else { return }
                        self.location = found.location
                        self.channel = found.channel
                        self.selectedStationID = "\(net).\(sta).\(found.location).\(found.channel)"
                        if let idx = self.stations.firstIndex(where: { $0.network == net && $0.station == sta }) {
                            let old = self.stations[idx]
                            let updated = SeismicStation(
                                network: old.network,
                                station: old.station,
                                location: found.location,
                                channel: found.channel,
                                name: old.name,
                                latitude: old.latitude,
                                longitude: old.longitude,
                                endpoint: old.endpoint
                            )
                            self.stations[idx] = updated
                            StationDatabase.shared.replaceStations(self.stations)
                        }
                        let locDisplay = found.location.isEmpty ? "--" : found.location
                        self.appendLog("No packets on \(net).\(sta).\(loc.isEmpty ? "--" : loc).\(chan) — switching to active channel \(locDisplay).\(found.channel)...")
                        self.streamTask?.cancel()
                        self.seedLinkClient?.disconnect()
                        self.startLiveSeedLink()
                    }
                    return
                }

                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.connectionState == .streaming, self.packetCount == 0 else { return }
                    self.appendLog("No packets after 20s — \(net).\(sta).\(loc.isEmpty ? "--" : loc).\(chan) may be offline or on a different channel (try Load All Live Stations).")
                }
            }
            defer { watchdog.cancel() }
            do {
                let events = client.stream(
                    host: activeHost,
                    port: port,
                    network: net,
                    station: sta,
                    location: loc,
                    channel: chan,
                    backfillSeconds: 120
                )
                for try await event in events {
                    if Task.isCancelled { break }
                    await self.handleSeedLinkEvent(event)
                }
                if !Task.isCancelled && self.streamGeneration == gen && self.connectionState.isActive {
                    self.connectionState = .disconnected
                    self.appendLog("Stream ended.")
                }
            } catch is CancellationError {
                if self.streamGeneration == gen {
                    self.connectionState = .disconnected
                }
            } catch {
                if self.streamGeneration == gen {
                    self.connectionState = .error(error.localizedDescription)
                    self.appendLog("Error: \(error.localizedDescription)")
                }
            }
        }
    }

    private func handleSeedLinkEvent(_ event: SeedLinkEvent) async {
        switch event {
        case .connected(let banner):
            serverBanner = banner
            connectionState = .streaming
            appendLog("Connected: \(banner)")
        case .record(let seqHex, let record):
            if connectionState != .streaming {
                connectionState = .streaming
            }
            recordPacketMetadata(sequenceHex: seqHex, record: record, packetBytes: 520)
            await ingestRecord(record)
        case .infoXML(let xml):
            latestInfoXML = xml
            appendLog("Received SLINFO XML (\(xml.count) chars)")
        case .statusMessage(let msg):
            appendLog(msg)
        }
    }

    private func recordPacketMetadata(sequenceHex: String, record: MiniSEEDRecord, packetBytes: Int) {
        totalBytesReceived += packetBytes
        totalSamplesReceived += record.samples.count
        let entry = PacketLogEntry(
            receivedAt: Date(),
            sequenceHex: sequenceHex,
            streamCode: record.streamID.description,
            sampleCount: record.samples.count,
            sampleRate: record.sampleRate,
            encoding: record.encoding.description,
            recordStartTime: record.startTime,
            bytes: packetBytes
        )
        recentPackets.insert(entry, at: 0)
        if recentPackets.count > 100 {
            recentPackets.removeLast()
        }
    }

    private func ingestRecord(_ record: MiniSEEDRecord) async {
        await pipeline.enqueue(record)
    }

    private func stopSlotLiveSeedLink(_ slot: TrackedStationSlot) {
        slot.streamGeneration &+= 1
        slot.streamTask?.cancel()
        slot.streamTask = nil
        slot.seedLinkClient?.disconnect()
        slot.seedLinkClient = nil
        slot.connectionState = .disconnected
    }

    private func startSlotLiveSeedLink(_ slot: TrackedStationSlot) {
        stopSlotLiveSeedLink(slot)
        guard let port = UInt16(slot.portString.trimmingCharacters(in: .whitespaces)),
              !slot.host.trimmingCharacters(in: .whitespaces).isEmpty else {
            slot.connectionState = .error("Invalid host or port")
            return
        }

        slot.visibleSamples = []
        slot.stats = .empty
        slot.triggerEvents = []
        slot.packetCount = 0
        slot.sampleRate = 0
        slot.encodingName = "—"
        slot.latencySeconds = nil

        slot.streamGeneration &+= 1
        let gen = slot.streamGeneration
        slot.connectionState = .connecting

        let client = SeedLinkClient()
        slot.seedLinkClient = client
        let net = slot.network
        let sta = slot.station
        let loc = slot.location
        let chan = slot.channel
        let activeHost = slot.host.trimmingCharacters(in: .whitespaces)

        Task {
            await slot.pipeline.reset()
        }

        slot.streamTask = Task { [weak self, weak slot] in
            guard let self, let slot else { return }
            do {
                let events = client.stream(
                    host: activeHost,
                    port: port,
                    network: net,
                    station: sta,
                    location: loc,
                    channel: chan,
                    backfillSeconds: 120
                )
                for try await event in events {
                    if Task.isCancelled || slot.streamGeneration != gen { break }
                    switch event {
                    case .connected:
                        slot.connectionState = .streaming
                    case .record(let seqHex, let record):
                        if slot.connectionState != .streaming {
                            slot.connectionState = .streaming
                        }
                        self.recordPacketMetadata(sequenceHex: seqHex, record: record, packetBytes: 520)
                        await slot.pipeline.enqueue(record)
                    case .infoXML, .statusMessage:
                        break
                    }
                }
                if !Task.isCancelled && slot.streamGeneration == gen && slot.connectionState.isActive {
                    slot.connectionState = .disconnected
                }
            } catch is CancellationError {
                if slot.streamGeneration == gen {
                    slot.connectionState = .disconnected
                }
            } catch {
                if slot.streamGeneration == gen {
                    slot.connectionState = .error(error.localizedDescription)
                    self.appendLog("Station #\(slot.index + 1) error: \(error.localizedDescription)")
                }
            }
        }
    }

    private func startPlayoutLoop() {
        playoutTask?.cancel()
        playoutTask = Task { [weak self] in
            let tickNs: UInt64 = 33_333_333
            while !Task.isCancelled {
                guard let self else { break }
                let win = self.timeWindow.rawValue
                let fMode = self.filterMode
                let wantSpec = self.showSpectrogram
                let fftSize = self.spectrogramFFTSize.rawValue
                let specAuto = self.spectrogramAutoScale
                let specSens = self.spectrogramSensitivity
                let activeSlots = self.activeExtraSlots
                let maxPts = activeSlots.count > 1 ? 1024 : 2048
                let primaryPipe = self.pipeline
                let slotEntries = activeSlots.map {
                    ($0, $0.pipeline, $0.filterMode, $0.spectrogramFFTSize.rawValue, $0.spectrogramAutoScale, $0.spectrogramSensitivity)
                }

                let (primarySnap, slotSnaps) = await withTaskGroup(
                    of: (Int, WaveformSnapshot?).self,
                    returning: (WaveformSnapshot?, [(TrackedStationSlot, WaveformSnapshot)]).self
                ) { group in
                    group.addTask {
                        let snap = await primaryPipe.tickPlayout(
                            speedMultiplier: 1.0,
                            windowSeconds: win,
                            filterMode: fMode,
                            includeSpectrogram: wantSpec,
                            spectrogramFFTSize: fftSize,
                            spectrogramAutoScale: specAuto,
                            spectrogramSensitivity: specSens,
                            maxDisplayPoints: maxPts
                        )
                        return (0, snap)
                    }
                    for (slot, pipe, slotFilter, slotFFT, slotAuto, slotSens) in slotEntries {
                        let idx = slot.index
                        group.addTask {
                            let snap = await pipe.tickPlayout(
                                speedMultiplier: 1.0,
                                windowSeconds: win,
                                filterMode: slotFilter,
                                includeSpectrogram: wantSpec,
                                spectrogramFFTSize: slotFFT,
                                spectrogramAutoScale: slotAuto,
                                spectrogramSensitivity: slotSens,
                                maxDisplayPoints: maxPts
                            )
                            return (idx, snap)
                        }
                    }

                    var pSnap: WaveformSnapshot?
                    var extras: [(TrackedStationSlot, WaveformSnapshot)] = []
                    for await (idx, snap) in group {
                        guard let snap else { continue }
                        if idx == 0 {
                            pSnap = snap
                        } else if let slot = slotEntries.first(where: { $0.0.index == idx })?.0 {
                            extras.append((slot, snap))
                        }
                    }
                    return (pSnap, extras)
                }

                if let primarySnap {
                    self.applySnapshot(primarySnap)
                }
                for (slot, snap) in slotSnaps {
                    self.applySlotSnapshot(snap, to: slot)
                }
                try? await Task.sleep(nanoseconds: tickNs)
            }
        }
    }

    public func setSlotFilter(_ slot: TrackedStationSlot, mode: SeismicFilterMode) {
        slot.filterMode = mode
        saveState()
        refreshSlotVisibleState(slot)
    }

    public func refreshSlotVisibleState(_ slot: TrackedStationSlot) {
        saveState()
        let win = timeWindow.rawValue
        let wantSpec = showSpectrogram
        let mode = slot.filterMode
        let fftSize = slot.spectrogramFFTSize.rawValue
        let specAuto = slot.spectrogramAutoScale
        let specSens = slot.spectrogramSensitivity
        Task {
            let snap = await slot.pipeline.snapshot(
                windowSeconds: win,
                filterMode: mode,
                includeSpectrogram: wantSpec,
                spectrogramFFTSize: fftSize,
                spectrogramAutoScale: specAuto,
                spectrogramSensitivity: specSens
            )
            self.applySlotSnapshot(snap, to: slot)
        }
    }

    public func refreshPrimaryVisibleState() {
        let win = timeWindow.rawValue
        let fMode = filterMode
        let wantSpec = showSpectrogram
        let fftSize = spectrogramFFTSize.rawValue
        let specAuto = spectrogramAutoScale
        let specSens = spectrogramSensitivity
        Task {
            let snap = await pipeline.snapshot(
                windowSeconds: win,
                filterMode: fMode,
                includeSpectrogram: wantSpec,
                spectrogramFFTSize: fftSize,
                spectrogramAutoScale: specAuto,
                spectrogramSensitivity: specSens
            )
            self.applySnapshot(snap)
        }
    }

    public func refreshVisibleState() {
        let win = timeWindow.rawValue
        let fMode = filterMode
        let wantSpec = showSpectrogram
        let fftSize = spectrogramFFTSize.rawValue
        let specAuto = spectrogramAutoScale
        let specSens = spectrogramSensitivity
        let activeSlots = activeExtraSlots
        Task {
            let snap = await pipeline.snapshot(windowSeconds: win, filterMode: fMode, includeSpectrogram: wantSpec, spectrogramFFTSize: fftSize, spectrogramAutoScale: specAuto, spectrogramSensitivity: specSens)
            self.applySnapshot(snap)
            for slot in activeSlots {
                let snap2 = await slot.pipeline.snapshot(
                    windowSeconds: win,
                    filterMode: slot.filterMode,
                    includeSpectrogram: wantSpec,
                    spectrogramFFTSize: slot.spectrogramFFTSize.rawValue,
                    spectrogramAutoScale: slot.spectrogramAutoScale,
                    spectrogramSensitivity: slot.spectrogramSensitivity
                )
                self.applySlotSnapshot(snap2, to: slot)
            }
        }
    }

    private func applySlotSnapshot(_ snap: WaveformSnapshot, to slot: TrackedStationSlot) {
        slot.packetCount = snap.packetCount
        slot.sampleRate = snap.sampleRate
        slot.encodingName = snap.encodingName
        slot.activeFilterLabel = snap.activeFilterLabel
        slot.latencySeconds = snap.latencySeconds
        slot.visibleSamples = snap.samples
        slot.spectrogram = snap.spectrogram
        slot.stats = snap.stats
        if slot.isTriggered != snap.stats.isTriggered {
            slot.isTriggered = snap.stats.isTriggered
        }
        slot.triggerEvents = snap.triggerEvents
    }

    private func applySnapshot(_ snap: WaveformSnapshot) {
        packetCount = snap.packetCount
        sampleRate = snap.sampleRate
        encodingName = snap.encodingName
        activeFilterLabel = snap.activeFilterLabel
        lastPacketTime = Date()
        latencySeconds = snap.latencySeconds
        bufferedSamples = snap.bufferedSamples
        bufferedSeconds = snap.bufferedSeconds
        bufferRetentionSeconds = snap.bufferRetentionSeconds
        visibleSamples = snap.samples
        spectrogram = snap.spectrogram
        stats = snap.stats
        if isPrimaryTriggered != snap.stats.isTriggered {
            isPrimaryTriggered = snap.stats.isTriggered
        }
        triggerEvents = snap.triggerEvents
    }

    public func clearLogs() {
        logs.removeAll()
        recentPackets.removeAll()
    }

    public func exportWaveformCSV() {
        let extras = activeExtraSlots
        var options: [(title: String, streamTitle: String, pipeline: SeismicPipelineActor, fallback: [WaveformSample])] = [
            (
                title: trackedStationCount > 1 ? "#1: \(activeStreamTitle)" : activeStreamTitle,
                streamTitle: activeStreamTitle,
                pipeline: pipeline,
                fallback: visibleSamples
            )
        ]
        for slot in extras {
            options.append((
                title: "#\(slot.index + 1): \(slot.activeStreamTitle)",
                streamTitle: slot.activeStreamTitle,
                pipeline: slot.pipeline,
                fallback: slot.visibleSamples
            ))
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(options[0].streamTitle.replacingOccurrences(of: ".", with: "_")).csv"
        panel.title = "Export Waveform CSV"

        let accessory = CSVExportStationAccessory(
            panel: panel,
            options: options.map { ($0.title, $0.streamTitle) }
        )
        panel.accessoryView = accessory.containerView

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let selectedIdx = max(0, min(options.count - 1, accessory.popup.indexOfSelectedItem))
        let chosen = options[selectedIdx]
        Task {
            let buffered = await chosen.pipeline.retainedSamples()
            let rows = buffered.isEmpty ? chosen.fallback : buffered
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var csv = "timestamp_utc,value_counts\n"
            csv.reserveCapacity(rows.count * 40)
            for sample in rows {
                csv += "\(formatter.string(from: sample.time)),\(sample.value)\n"
            }
            try? csv.write(to: url, atomically: true, encoding: .utf8)
            self.appendLog("Exported \(rows.count) samples (\(chosen.streamTitle)) to \(url.lastPathComponent).")
        }
    }

    public func exportWindowSnapshotPNG() {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow,
              let contentView = window.contentView else { return }
        let bounds = contentView.bounds
        guard let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        contentView.cacheDisplay(in: bounds, to: rep)
        guard let pngData = rep.representation(using: .png, properties: [:]) else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "SeismicMon_\(activeStreamTitle.replacingOccurrences(of: ".", with: "_")).png"
        panel.title = "Export Window Snapshot"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? pngData.write(to: url, options: .atomic)
        appendLog("Saved snapshot to \(url.lastPathComponent).")
    }

    private func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let ts = formatter.string(from: Date())
        logs.insert("[\(ts)] \(message)", at: 0)
        if logs.count > 200 {
            logs.removeLast()
        }
    }
}

@MainActor
private final class CSVExportStationAccessory: NSObject {
    weak var panel: NSSavePanel?
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    let containerView: NSView
    private let streamTitles: [String]

    init(panel: NSSavePanel, options: [(title: String, streamTitle: String)]) {
        self.panel = panel
        self.streamTitles = options.map(\.streamTitle)

        let label = NSTextField(labelWithString: "Station:")
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        label.alignment = .right

        for option in options {
            popup.addItem(withTitle: option.title)
        }
        popup.selectItem(at: 0)
        popup.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [label, popup])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
        stack.frame = NSRect(origin: .zero, size: NSSize(width: 360, height: 44))
        self.containerView = stack

        super.init()
        popup.target = self
        popup.action = #selector(selectionChanged(_:))
    }

    @objc private func selectionChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0, idx < streamTitles.count else { return }
        panel?.nameFieldStringValue = "\(streamTitles[idx].replacingOccurrences(of: ".", with: "_")).csv"
    }
}
