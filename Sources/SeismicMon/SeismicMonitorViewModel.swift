import Foundation
import Metal
import Observation
import SeismicCore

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
    public var host: String = SeedLinkEndpoint.earthScope.host
    public var portString: String = "18000"
    public var network: String = "IU"
    public var station: String = "ANMO"
    public var location: String = "00"
    public var channel: String = "BHZ"
    public var selectedStationName: String = "Albuquerque, New Mexico, USA"

    // Map & station catalog
    public var stations: [SeismicStation] = SeismicStationCatalog.builtInStations
    public var selectedStationID: String? = "IU.ANMO.00.BHZ"
    public var stationSearchText: String = ""
    public var stationSortOption: StationSortOption = .network
    public var stationSortAscending: Bool = true
    public var showStationList: Bool = false
    public var isLoadingStations: Bool = false
    public var showStationMap: Bool = true
    public var mapHeight: CGFloat = 240

    // Display configuration
    public var timeWindow: TimeWindowOption = .fiveMinutes
    public var demean: Bool = true
    public var autoScale: Bool = true
    public var manualHalfRange: Double = 2000

    // Live state
    public private(set) var connectionState: ConnectionState = .disconnected
    public private(set) var serverBanner: String = ""
    public private(set) var packetCount: Int = 0
    public private(set) var sampleRate: Double = 0
    public private(set) var encodingName: String = "—"
    public private(set) var lastPacketTime: Date?
    public private(set) var latencySeconds: Double?
    public private(set) var visibleSamples: [WaveformSample] = []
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
    private var playoutTask: Task<Void, Never>?

    public private(set) var gpuDeviceName: String = "Metal GPU"

    public init() {
        Task.detached(priority: .utility) { [weak self] in
            let name = MTLCreateSystemDefaultDevice()?.name ?? "Software"
            await MainActor.run {
                self?.gpuDeviceName = name
            }
        }
    }

    public var activeStreamTitle: String {
        let loc = location.trimmingCharacters(in: .whitespaces)
        let locDisplay = loc.isEmpty ? "--" : loc
        return "\(network.uppercased()).\(station.uppercased()).\(locDisplay).\(channel.uppercased())"
    }

    public func selectStation(_ st: SeismicStation) {
        selectedStationID = st.id
        host = st.endpoint.host
        portString = String(st.endpoint.port)
        network = st.network
        station = st.station
        location = st.location
        channel = st.channel
        selectedStationName = st.name
        connect()
    }

    public func selectStationByID(_ id: String?) {
        guard let id, let match = stations.first(where: { $0.id == id }) else { return }
        selectStation(match)
    }

    public func refreshStationCatalog() {
        guard !isLoadingStations else { return }
        isLoadingStations = true
        appendLog("Fetching active stations from EarthScope FDSNWS...")
        Task {
            do {
                let fetched = try await SeismicStationCatalog.fetchEarthScopeStations()
                self.stations = fetched
                self.appendLog("Loaded \(fetched.count) stations onto map.")
            } catch {
                self.appendLog("Station catalog fetch failed: \(error.localizedDescription)")
            }
            self.isLoadingStations = false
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
        }

        startLiveSeedLink()
        startPlayoutLoop()
    }

    public func disconnect() {
        playoutTask?.cancel()
        playoutTask = nil
        streamTask?.cancel()
        streamTask = nil
        seedLinkClient?.disconnect()
        seedLinkClient = nil
        if case .error = connectionState {
            // keep error visible until next connect
        } else {
            connectionState = .disconnected
        }
    }

    public func clearBuffer() {
        visibleSamples = []
        stats = .empty
        triggerEvents = []
        Task {
            await pipeline.reset()
        }
    }

    // MARK: - Private Streaming

    private func startLiveSeedLink() {
        guard let port = UInt16(portString.trimmingCharacters(in: .whitespaces)), !host.isEmpty else {
            connectionState = .error("Invalid host or port")
            appendLog("Error: Invalid host or port.")
            return
        }

        connectionState = .connecting
        let client = SeedLinkClient()
        self.seedLinkClient = client

        let net = network
        let sta = station
        let loc = location
        let chan = channel

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                let events = client.stream(
                    host: self.host.trimmingCharacters(in: .whitespaces),
                    port: port,
                    network: net,
                    station: sta,
                    location: loc,
                    channel: chan
                )
                for try await event in events {
                    if Task.isCancelled { break }
                    await self.handleSeedLinkEvent(event)
                }
                if !Task.isCancelled && self.connectionState.isActive {
                    self.connectionState = .disconnected
                    self.appendLog("Stream ended.")
                }
            } catch is CancellationError {
                self.connectionState = .disconnected
            } catch {
                self.connectionState = .error(error.localizedDescription)
                self.appendLog("Error: \(error.localizedDescription)")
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

    private func startPlayoutLoop() {
        playoutTask?.cancel()
        playoutTask = Task { [weak self] in
            let tickNs: UInt64 = 33_333_333
            while !Task.isCancelled {
                guard let self else { break }
                let win = self.timeWindow.rawValue
                if let snap = await self.pipeline.tickPlayout(windowSeconds: win) {
                    self.applySnapshot(snap)
                }
                try? await Task.sleep(nanoseconds: tickNs)
            }
        }
    }

    public func refreshVisibleState() {
        let win = timeWindow.rawValue
        Task {
            let snap = await pipeline.snapshot(windowSeconds: win)
            self.applySnapshot(snap)
        }
    }

    private func applySnapshot(_ snap: WaveformSnapshot) {
        packetCount = snap.packetCount
        sampleRate = snap.sampleRate
        encodingName = snap.encodingName
        lastPacketTime = Date()
        latencySeconds = snap.latencySeconds
        visibleSamples = snap.samples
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
