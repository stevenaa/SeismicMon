import AppKit
import Foundation
import Metal
import Observation
import SeismicCore
import SwiftUI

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
    case fifteenMinutes = 900

    public var id: TimeInterval { rawValue }

    public var label: String {
        switch self {
        case .thirtySeconds: return "30s"
        case .oneMinute: return "1m"
        case .fiveMinutes: return "5m"
        case .fifteenMinutes: return "15m"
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
    public var portString: String = "18000" { didSet { saveState() } }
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
    public var showStationMap: Bool = true { didSet { saveState() } }
    public var showStationsOnMap: Bool = true { didSet { saveState() } }
    public var showSpectrogram: Bool = true { didSet { saveState(); refreshVisibleState() } }
    public var spectrogramFFTSize: SpectrogramFFTSizeOption = .fft128 { didSet { saveState(); refreshVisibleState() } }
    public var spectrogramAutoScale: Bool = true { didSet { saveState(); refreshVisibleState() } }
    public var spectrogramSensitivity: Double = 0.0 { didSet { saveState(); refreshVisibleState() } }
    public var spectrogramHeight: CGFloat = 140 { didSet { saveState() } }
    public var showFaultLines: Bool = true { didSet { saveState() } }
    public var showPlateBoundaries: Bool = true { didSet { saveState() } }
    public var showEarthquakes: Bool = true { didSet { saveState() } }
    public var mapStyle: MapStyleOption = .mutedStandard { didSet { saveState() } }
    public var mapCacheVersion: Int = 0
    public var mapHeight: CGFloat = 240

    // Display configuration
    public var appTheme: AppThemeOption = .dark { didSet { saveState(); applyAppAppearance() } }
    public var timeWindow: TimeWindowOption = .fiveMinutes { didSet { saveState() } }
    public var filterMode: SeismicFilterMode = .auto { didSet { saveState(); refreshVisibleState() } }
    public var demean: Bool = true { didSet { saveState() } }
    public var autoScale: Bool = true { didSet { saveState() } }
    public var manualHalfRange: Double = 2000 { didSet { saveState() } }

    // Second station tracking
    public var secondStationEnabled: Bool = false {
        didSet {
            saveState()
            if !secondStationEnabled {
                assigningSecondStation = false
                stopSecondLiveSeedLink()
            } else if connectionState.isActive && !secondConnectionState.isActive {
                startSecondLiveSeedLink()
            }
        }
    }
    public var assigningSecondStation: Bool = false
    public var secondHost: String = SeedLinkEndpoint.earthScope.host { didSet { saveState() } }
    public var secondPortString: String = "18000" { didSet { saveState() } }
    public var secondNetwork: String = "IU" { didSet { saveState() } }
    public var secondStation: String = "COLA" { didSet { saveState() } }
    public var secondLocation: String = "00" { didSet { saveState() } }
    public var secondChannel: String = "BHZ" { didSet { saveState() } }
    public var secondStationName: String = "College Outpost, Alaska, USA" { didSet { saveState() } }
    public var secondStationID: String? = "IU.COLA.00.BHZ" { didSet { saveState() } }

    public private(set) var secondConnectionState: ConnectionState = .disconnected
    public private(set) var secondPacketCount: Int = 0
    public private(set) var secondSampleRate: Double = 0
    public private(set) var secondEncodingName: String = "—"
    public private(set) var secondActiveFilterLabel: String = "Auto"
    public private(set) var secondLatencySeconds: Double?
    public private(set) var secondVisibleSamples: [WaveformSample] = []
    public private(set) var secondStats: WaveformStats = .empty
    public private(set) var secondTriggerEvents: [SeismicTriggerEvent] = []

    private let secondPipeline = SeismicPipelineActor()
    private var secondSeedLinkClient: SeedLinkClient?
    private var secondStreamTask: Task<Void, Never>?
    private var secondStreamGeneration: Int = 0

    // Live state
    public private(set) var connectionState: ConnectionState = .disconnected
    public private(set) var serverBanner: String = ""
    public private(set) var packetCount: Int = 0
    public private(set) var sampleRate: Double = 0
    public private(set) var encodingName: String = "—"
    public private(set) var activeFilterLabel: String = "Auto"
    public private(set) var lastPacketTime: Date?
    public private(set) var latencySeconds: Double?
    public private(set) var visibleSamples: [WaveformSample] = []
    public private(set) var spectrogram: SpectrogramData = .empty
    public private(set) var stats: WaveformStats = .empty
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
        static let showStationMap = "seismicmon.showStationMap"
        static let showStationsOnMap = "seismicmon.showStationsOnMap"
        static let showSpectrogram = "seismicmon.showSpectrogram"
        static let spectrogramFFTSize = "seismicmon.spectrogramFFTSize"
        static let spectrogramAutoScale = "seismicmon.spectrogramAutoScale"
        static let spectrogramSensitivity = "seismicmon.spectrogramSensitivity"
        static let spectrogramHeight = "seismicmon.spectrogramHeight"
        static let showFaultLines = "seismicmon.showFaultLines"
        static let showPlateBoundaries = "seismicmon.showPlateBoundaries"
        static let showEarthquakes = "seismicmon.showEarthquakes"
        static let earthquakeMinMagnitude = "seismicmon.earthquakeMinMagnitude"
        static let useSatelliteMap = "seismicmon.useSatelliteMap"
        static let mapStyle = "seismicmon.mapStyle"
        static let mapHeight = "seismicmon.mapHeight"
        static let appTheme = "seismicmon.appTheme"
        static let timeWindow = "seismicmon.timeWindow"
        static let filterMode = "seismicmon.filterMode"
        static let demean = "seismicmon.demean"
        static let autoScale = "seismicmon.autoScale"
        static let manualHalfRange = "seismicmon.manualHalfRange"
        static let wasStreaming = "seismicmon.wasStreaming"
        static let secondStationEnabled = "seismicmon.secondStationEnabled"
        static let secondHost = "seismicmon.secondHost"
        static let secondPort = "seismicmon.secondPort"
        static let secondNetwork = "seismicmon.secondNetwork"
        static let secondStation = "seismicmon.secondStation"
        static let secondLocation = "seismicmon.secondLocation"
        static let secondChannel = "seismicmon.secondChannel"
        static let secondStationName = "seismicmon.secondStationName"
        static let secondStationID = "seismicmon.secondStationID"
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
        defaults.set(showStationMap, forKey: StateKeys.showStationMap)
        defaults.set(showStationsOnMap, forKey: StateKeys.showStationsOnMap)
        defaults.set(showSpectrogram, forKey: StateKeys.showSpectrogram)
        defaults.set(spectrogramFFTSize.rawValue, forKey: StateKeys.spectrogramFFTSize)
        defaults.set(spectrogramAutoScale, forKey: StateKeys.spectrogramAutoScale)
        defaults.set(spectrogramSensitivity, forKey: StateKeys.spectrogramSensitivity)
        defaults.set(Double(spectrogramHeight), forKey: StateKeys.spectrogramHeight)
        defaults.set(showFaultLines, forKey: StateKeys.showFaultLines)
        defaults.set(showPlateBoundaries, forKey: StateKeys.showPlateBoundaries)
        defaults.set(showEarthquakes, forKey: StateKeys.showEarthquakes)
        defaults.set(earthquakeMinMagnitude.rawValue, forKey: StateKeys.earthquakeMinMagnitude)
        defaults.set(mapStyle.rawValue, forKey: StateKeys.mapStyle)
        defaults.set(Double(mapHeight), forKey: StateKeys.mapHeight)
        defaults.set(appTheme.rawValue, forKey: StateKeys.appTheme)
        defaults.set(timeWindow.rawValue, forKey: StateKeys.timeWindow)
        defaults.set(filterMode.rawValue, forKey: StateKeys.filterMode)
        defaults.set(demean, forKey: StateKeys.demean)
        defaults.set(autoScale, forKey: StateKeys.autoScale)
        defaults.set(manualHalfRange, forKey: StateKeys.manualHalfRange)
        defaults.set(secondStationEnabled, forKey: StateKeys.secondStationEnabled)
        defaults.set(secondHost, forKey: StateKeys.secondHost)
        defaults.set(secondPortString, forKey: StateKeys.secondPort)
        defaults.set(secondNetwork, forKey: StateKeys.secondNetwork)
        defaults.set(secondStation, forKey: StateKeys.secondStation)
        defaults.set(secondLocation, forKey: StateKeys.secondLocation)
        defaults.set(secondChannel, forKey: StateKeys.secondChannel)
        defaults.set(secondStationName, forKey: StateKeys.secondStationName)
        defaults.set(secondStationID, forKey: StateKeys.secondStationID)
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
        if let v = defaults.string(forKey: StateKeys.port), !v.isEmpty { portString = v }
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
        let savedSpecH = defaults.double(forKey: StateKeys.spectrogramHeight)
        if savedSpecH >= 80 {
            spectrogramHeight = CGFloat(savedSpecH)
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
        if let rawStyle = defaults.string(forKey: StateKeys.mapStyle) {
            if let styleOpt = MapStyleOption(rawValue: rawStyle) {
                mapStyle = styleOpt
            } else if rawStyle == "Hybrid" || rawStyle == "Hybrid 3D" {
                mapStyle = .satellite
            }
        } else if defaults.object(forKey: StateKeys.useSatelliteMap) != nil {
            mapStyle = defaults.bool(forKey: StateKeys.useSatelliteMap) ? .satellite : .mutedStandard
        }
        let savedMapH = defaults.double(forKey: StateKeys.mapHeight)
        if savedMapH >= 100 {
            mapHeight = CGFloat(savedMapH)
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
        if defaults.object(forKey: StateKeys.secondStationEnabled) != nil {
            secondStationEnabled = defaults.bool(forKey: StateKeys.secondStationEnabled)
        }
        if let v = defaults.string(forKey: StateKeys.secondHost), !v.isEmpty { secondHost = v }
        if let v = defaults.string(forKey: StateKeys.secondPort), !v.isEmpty { secondPortString = v }
        if let v = defaults.string(forKey: StateKeys.secondNetwork), !v.isEmpty { secondNetwork = v }
        if let v = defaults.string(forKey: StateKeys.secondStation), !v.isEmpty { secondStation = v }
        if defaults.object(forKey: StateKeys.secondLocation) != nil {
            secondLocation = defaults.string(forKey: StateKeys.secondLocation) ?? ""
        }
        if let v = defaults.string(forKey: StateKeys.secondChannel), !v.isEmpty { secondChannel = v }
        if let v = defaults.string(forKey: StateKeys.secondStationName), !v.isEmpty { secondStationName = v }
        if defaults.object(forKey: StateKeys.secondStationID) != nil {
            secondStationID = defaults.string(forKey: StateKeys.secondStationID)
        }
    }

    public var secondActiveStreamTitle: String {
        let loc = secondLocation.trimmingCharacters(in: .whitespaces)
        let locDisplay = loc.isEmpty ? "--" : loc
        return "\(secondNetwork.uppercased()).\(secondStation.uppercased()).\(locDisplay).\(secondChannel.uppercased())"
    }

    public var activeStreamTitle: String {
        let loc = location.trimmingCharacters(in: .whitespaces)
        let locDisplay = loc.isEmpty ? "--" : loc
        return "\(network.uppercased()).\(station.uppercased()).\(locDisplay).\(channel.uppercased())"
    }

    public func selectStation(_ st: SeismicStation) {
        if secondStationEnabled && assigningSecondStation {
            selectSecondStation(st)
            return
        }
        selectedStationID = st.id
        host = st.endpoint.host
        portString = String(st.endpoint.port)
        network = st.network
        station = st.station
        location = st.location
        channel = st.channel
        selectedStationName = st.name
    }

    public func selectSecondStation(_ st: SeismicStation) {
        secondStationID = st.id
        secondHost = st.endpoint.host
        secondPortString = String(st.endpoint.port)
        secondNetwork = st.network
        secondStation = st.station
        secondLocation = st.location
        secondChannel = st.channel
        secondStationName = st.name
        if secondStationEnabled && connectionState.isActive {
            startSecondLiveSeedLink()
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
        let targetPort = explicitEndpoint?.port ?? (UInt16(portString.trimmingCharacters(in: .whitespaces)) ?? 18000)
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

    private func checkForMajorEarthquakeAlert(in quakes: [USGSEarthquake]) {
        let newMajor = quakes.filter { $0.magnitude > 5.0 && !alertedEarthquakeIDs.contains($0.id) }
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
        serverBanner = ""
        recentPackets = []
        totalBytesReceived = 0
        totalSamplesReceived = 0
        latestInfoXML = ""

        Task {
            await pipeline.reset()
            await secondPipeline.reset()
        }

        startLiveSeedLink()
        if secondStationEnabled {
            startSecondLiveSeedLink()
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
        stopSecondLiveSeedLink()
        saveState(wasStreamingOverride: false)
        if case .error = connectionState {
            // keep error visible until next connect
        } else {
            connectionState = .disconnected
        }
    }

    public func clearBuffer() {
        visibleSamples = []
        spectrogram = .empty
        stats = .empty
        triggerEvents = []
        secondVisibleSamples = []
        secondStats = .empty
        secondTriggerEvents = []
        Task {
            await pipeline.reset()
            await secondPipeline.reset()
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

    private func stopSecondLiveSeedLink() {
        secondStreamGeneration &+= 1
        secondStreamTask?.cancel()
        secondStreamTask = nil
        secondSeedLinkClient?.disconnect()
        secondSeedLinkClient = nil
        secondConnectionState = .disconnected
    }

    private func startSecondLiveSeedLink() {
        stopSecondLiveSeedLink()
        guard let port = UInt16(secondPortString.trimmingCharacters(in: .whitespaces)),
              !secondHost.trimmingCharacters(in: .whitespaces).isEmpty else {
            secondConnectionState = .error("Invalid 2nd station host or port")
            return
        }

        secondVisibleSamples = []
        secondStats = .empty
        secondTriggerEvents = []
        secondPacketCount = 0
        secondSampleRate = 0
        secondEncodingName = "—"
        secondLatencySeconds = nil

        secondStreamGeneration &+= 1
        let gen = secondStreamGeneration
        secondConnectionState = .connecting

        let client = SeedLinkClient()
        self.secondSeedLinkClient = client
        let net = secondNetwork
        let sta = secondStation
        let loc = secondLocation
        let chan = secondChannel
        let activeHost = secondHost.trimmingCharacters(in: .whitespaces)

        Task {
            await secondPipeline.reset()
        }

        secondStreamTask = Task { [weak self] in
            guard let self else { return }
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
                    if Task.isCancelled || self.secondStreamGeneration != gen { break }
                    switch event {
                    case .connected:
                        self.secondConnectionState = .streaming
                    case .record(let seqHex, let record):
                        if self.secondConnectionState != .streaming {
                            self.secondConnectionState = .streaming
                        }
                        self.recordPacketMetadata(sequenceHex: seqHex, record: record, packetBytes: 520)
                        await self.secondPipeline.enqueue(record)
                    case .infoXML, .statusMessage:
                        break
                    }
                }
                if !Task.isCancelled && self.secondStreamGeneration == gen && self.secondConnectionState.isActive {
                    self.secondConnectionState = .disconnected
                }
            } catch is CancellationError {
                if self.secondStreamGeneration == gen {
                    self.secondConnectionState = .disconnected
                }
            } catch {
                if self.secondStreamGeneration == gen {
                    self.secondConnectionState = .error(error.localizedDescription)
                    self.appendLog("2nd station error: \(error.localizedDescription)")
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
                let wantSpec = false
                let fftSize = self.spectrogramFFTSize.rawValue
                let specAuto = self.spectrogramAutoScale
                let specSens = self.spectrogramSensitivity
                if let snap = await self.pipeline.tickPlayout(speedMultiplier: 1.0, windowSeconds: win, filterMode: fMode, includeSpectrogram: wantSpec, spectrogramFFTSize: fftSize, spectrogramAutoScale: specAuto, spectrogramSensitivity: specSens) {
                    self.applySnapshot(snap)
                }
                if self.secondStationEnabled,
                   let snap2 = await self.secondPipeline.tickPlayout(speedMultiplier: 1.0, windowSeconds: win, filterMode: fMode, includeSpectrogram: false) {
                    self.applySecondSnapshot(snap2)
                }
                try? await Task.sleep(nanoseconds: tickNs)
            }
        }
    }

    public func refreshVisibleState() {
        let win = timeWindow.rawValue
        let fMode = filterMode
        let wantSpec = false
        let fftSize = spectrogramFFTSize.rawValue
        let specAuto = spectrogramAutoScale
        let specSens = spectrogramSensitivity
        let includeSecond = secondStationEnabled
        Task {
            let snap = await pipeline.snapshot(windowSeconds: win, filterMode: fMode, includeSpectrogram: wantSpec, spectrogramFFTSize: fftSize, spectrogramAutoScale: specAuto, spectrogramSensitivity: specSens)
            self.applySnapshot(snap)
            if includeSecond {
                let snap2 = await secondPipeline.snapshot(windowSeconds: win, filterMode: fMode, includeSpectrogram: false)
                self.applySecondSnapshot(snap2)
            }
        }
    }

    private func applySecondSnapshot(_ snap: WaveformSnapshot) {
        secondPacketCount = snap.packetCount
        secondSampleRate = snap.sampleRate
        secondEncodingName = snap.encodingName
        secondActiveFilterLabel = snap.activeFilterLabel
        secondLatencySeconds = snap.latencySeconds
        secondVisibleSamples = snap.samples
        secondStats = snap.stats
        secondTriggerEvents = snap.triggerEvents
    }

    private func applySnapshot(_ snap: WaveformSnapshot) {
        packetCount = snap.packetCount
        sampleRate = snap.sampleRate
        encodingName = snap.encodingName
        activeFilterLabel = snap.activeFilterLabel
        lastPacketTime = Date()
        latencySeconds = snap.latencySeconds
        visibleSamples = snap.samples
        spectrogram = snap.spectrogram
        stats = snap.stats
        triggerEvents = snap.triggerEvents
    }

    public func clearLogs() {
        logs.removeAll()
        recentPackets.removeAll()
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
