import Foundation
import Network
import os

public enum SeedLinkEvent: Sendable {
    case connected(serverBanner: String)
    case record(sequenceHex: String, record: MiniSEEDRecord)
    case infoXML(String)
    case statusMessage(String)
}

public enum SeedLinkError: Error, LocalizedError, Sendable {
    case invalidEndpoint(String, UInt16)
    case connectionFailed(String)
    case handshakeFailed(String)
    case connectionClosed
    case protocolError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint(let host, let port):
            return "Invalid SeedLink endpoint: \(host):\(port)"
        case .connectionFailed(let msg):
            return "Connection failed: \(msg)"
        case .handshakeFailed(let msg):
            return "SeedLink handshake failed: \(msg)"
        case .connectionClosed:
            return "SeedLink connection closed by remote host."
        case .protocolError(let msg):
            return "SeedLink protocol error: \(msg)"
        }
    }
}

public struct SeedLinkStreamInfo: Hashable, Sendable {
    public let network: String
    public let station: String
    public let location: String
    public let channel: String
}

/// Async SeedLink v3 TCP client built on Apple Network.framework.
public final class SeedLinkClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.seismicmon.seedlink", qos: .userInitiated)
    private var connection: NWConnection?
    private var receiveBuffer = Data()
    private var isCancelled = false

    public init() {}

    public func stream(
        host: String,
        port: UInt16,
        network: String,
        station: String,
        location: String,
        channel: String,
        backfillSeconds: TimeInterval = 0
    ) -> AsyncThrowingStream<SeedLinkEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.runStream(
                        host: host,
                        port: port,
                        network: network,
                        station: station,
                        location: location,
                        channel: channel,
                        backfillSeconds: backfillSeconds,
                        continuation: continuation
                    )
                    continuation.finish()
                } catch is CancellationError {
                    self.disconnect()
                    continuation.finish()
                } catch {
                    self.disconnect()
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
                self.disconnect()
            }
        }
    }

    public func disconnect() {
        isCancelled = true
        queue.async {
            self.connection?.cancel()
            self.connection = nil
        }
    }

    /// Queries SeedLink `INFO STREAMS` to discover which stations/channels are actively streaming right now.
    public static func fetchLiveStreams(host: String, port: UInt16 = 18000) async throws -> [SeedLinkStreamInfo] {
        guard let nwPort = NWEndpoint.Port(rawValue: port), !host.isEmpty else {
            throw SeedLinkError.invalidEndpoint(host, port)
        }
        let client = SeedLinkClient()
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: NWParameters(tls: nil, tcp: tcpOptions))
        defer { conn.cancel() }

        try await client.waitForReady(conn, timeoutSeconds: 10, onStatus: { _ in })
        try await client.sendCommand(conn, "HELLO")
        _ = try await client.readLine(conn, timeoutSeconds: 6)
        _ = try? await client.readLine(conn, timeoutSeconds: 1.5)

        try await client.sendCommand(conn, "INFO STREAMS")
        var xmlData = Data()
        while true {
            let packet = try await client.readExact(conn, count: 520)
            let header = packet.prefix(8)
            let payload = packet.dropFirst(8)
            if header.starts(with: Data("SLINFO".utf8)) {
                xmlData.append(payload)
                let contByte = header[header.startIndex + 7]
                if contByte != UInt8(ascii: "*") {
                    break
                }
            } else {
                break
            }
        }

        let trimmedXML = String(data: xmlData, encoding: .utf8)?
            .trimmingCharacters(in: .controlCharacters.union(.whitespacesAndNewlines)) ?? ""
        guard let cleanData = trimmedXML.data(using: .utf8) else { return [] }
        return SeedLinkInfoXMLParser.parseStreams(from: cleanData)
    }

    // MARK: - Private Connection & Protocol Loop

    private func runStream(
        host: String,
        port: UInt16,
        network: String,
        station: String,
        location: String,
        channel: String,
        backfillSeconds: TimeInterval,
        continuation: AsyncThrowingStream<SeedLinkEvent, Error>.Continuation
    ) async throws {
        isCancelled = false
        receiveBuffer.removeAll(keepingCapacity: false)

        guard let nwPort = NWEndpoint.Port(rawValue: port), !host.isEmpty else {
            throw SeedLinkError.invalidEndpoint(host, port)
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        self.connection = conn

        continuation.yield(.statusMessage("Connecting to \(host):\(port)..."))
        try await waitForReady(conn, host: host, port: port, timeoutSeconds: 20, onStatus: { msg in
            continuation.yield(.statusMessage(msg))
        })

        // 1. HELLO
        continuation.yield(.statusMessage("> HELLO"))
        try await sendCommand(conn, "HELLO")
        let bannerLine1 = try await readLine(conn, timeoutSeconds: 8)
        let bannerLine2 = (try? await readLine(conn, timeoutSeconds: 2)) ?? ""
        let banner = bannerLine2.isEmpty ? bannerLine1 : "\(bannerLine1) | \(bannerLine2)"
        continuation.yield(.statusMessage("< \(bannerLine1)"))
        if !bannerLine2.isEmpty {
            continuation.yield(.statusMessage("< \(bannerLine2)"))
        }
        continuation.yield(.connected(serverBanner: banner))

        // 2. STATION <STA> <NET>
        let netUpper = network.trimmingCharacters(in: .whitespaces).uppercased()
        let staUpper = station.trimmingCharacters(in: .whitespaces).uppercased()
        let stationCmd = "STATION \(staUpper) \(netUpper)"
        continuation.yield(.statusMessage("> \(stationCmd)"))
        try await sendCommand(conn, stationCmd)
        let stationResp = try await readLine(conn)
        continuation.yield(.statusMessage("< \(stationResp)"))
        if stationResp.hasPrefix("ERROR") {
            throw SeedLinkError.handshakeFailed("STATION rejected: \(stationResp)")
        }

        // 3. SELECT <LOC><CHAN>.D
        let locTrimmed = location.trimmingCharacters(in: .whitespaces)
        let chanUpper = channel.trimmingCharacters(in: .whitespaces).uppercased()
        let selector: String
        if locTrimmed.isEmpty || locTrimmed == "--" {
            selector = "\(chanUpper).D"
        } else {
            selector = "\(locTrimmed)\(chanUpper).D"
        }
        let selectCmd = "SELECT \(selector)"
        continuation.yield(.statusMessage("> \(selectCmd)"))
        try await sendCommand(conn, selectCmd)
        let selectResp = try await readLine(conn)
        continuation.yield(.statusMessage("< \(selectResp)"))
        if selectResp.hasPrefix("ERROR") {
            throw SeedLinkError.handshakeFailed("SELECT \(selector) rejected: \(selectResp)")
        }

        // 4. DATA (or optional TIME if explicitly requested)
        if backfillSeconds > 0 {
            let start = Date().addingTimeInterval(-backfillSeconds)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy,MM,dd,HH,mm,ss"
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            let timeCmd = "TIME \(formatter.string(from: start))"
            continuation.yield(.statusMessage("> \(timeCmd)"))
            try await sendCommand(conn, timeCmd)
            let timeResp = try await readLine(conn)
            continuation.yield(.statusMessage("< \(timeResp)"))
            if timeResp.hasPrefix("ERROR") {
                continuation.yield(.statusMessage("> DATA"))
                try await sendCommand(conn, "DATA")
                let dataResp = try await readLine(conn)
                continuation.yield(.statusMessage("< \(dataResp)"))
                if dataResp.hasPrefix("ERROR") {
                    throw SeedLinkError.handshakeFailed("DATA rejected: \(dataResp)")
                }
            }
        } else {
            continuation.yield(.statusMessage("> DATA"))
            try await sendCommand(conn, "DATA")
            let dataResp = try await readLine(conn)
            continuation.yield(.statusMessage("< \(dataResp)"))
            if dataResp.hasPrefix("ERROR") {
                throw SeedLinkError.handshakeFailed("DATA rejected: \(dataResp)")
            }
        }

        // 5. END -> starts 520-byte SeedLink packet stream
        continuation.yield(.statusMessage("> END"))
        try await sendCommand(conn, "END")
        continuation.yield(.statusMessage("Streaming \(netUpper).\(staUpper) (\(selector))..."))

        var infoAccumulator = Data()

        while !Task.isCancelled && !isCancelled {
            let packet = try await readExact(conn, count: 520)
            let header = packet.prefix(8)
            let payload = packet.dropFirst(8)

            if header.starts(with: Data("SLINFO".utf8)) {
                infoAccumulator.append(payload)
                let continuationByte = header[header.startIndex + 7]
                if continuationByte != UInt8(ascii: "*") {
                    if let xml = String(data: infoAccumulator, encoding: .utf8)?
                        .trimmingCharacters(in: .controlCharacters.union(.whitespacesAndNewlines)) {
                        continuation.yield(.infoXML(xml))
                    }
                    infoAccumulator.removeAll(keepingCapacity: true)
                }
            } else if header.starts(with: Data("SL".utf8)) {
                let seqHex = String(data: header.dropFirst(2), encoding: .ascii) ?? "000000"
                do {
                    let record = try MiniSEEDParser.parse(Data(payload))
                    continuation.yield(.record(sequenceHex: seqHex, record: record))
                } catch {
                    continuation.yield(.statusMessage("Skipped record \(seqHex): \(error.localizedDescription)"))
                }
            } else {
                let headerText = String(data: header, encoding: .ascii) ?? "<binary>"
                throw SeedLinkError.protocolError("Unexpected packet header: \(headerText)")
            }
        }
    }

    private func waitForReady(
        _ conn: NWConnection,
        host: String = "",
        port: UInt16 = 18000,
        timeoutSeconds: TimeInterval,
        onStatus: @escaping @Sendable (String) -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let lastWaiting = OSAllocatedUnfairLock<String?>(initialState: nil)

            let timeoutTask = Task {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                let didTimeout = resumed.withLock { already in
                    if already { return false }
                    already = true
                    return true
                }
                if didTimeout {
                    conn.cancel()
                    let reason = lastWaiting.withLock { $0 }
                    let target = host.isEmpty ? "server" : "\(host):\(port)"
                    let detail = reason.map { " (\($0))" } ?? ""
                    cont.resume(throwing: SeedLinkError.connectionFailed("Connection to \(target) timed out after \(Int(timeoutSeconds))s\(detail)"))
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .waiting(let err):
                    let desc = err.localizedDescription
                    lastWaiting.withLock { $0 = desc }
                    onStatus("Waiting on network: \(desc)")
                case .ready, .failed, .cancelled:
                    let shouldResume = resumed.withLock { alreadyResumed in
                        if alreadyResumed { return false }
                        alreadyResumed = true
                        return true
                    }
                    guard shouldResume else { return }
                    timeoutTask.cancel()
                    switch state {
                    case .ready:
                        cont.resume()
                    case .failed(let err):
                        cont.resume(throwing: SeedLinkError.connectionFailed(err.localizedDescription))
                    case .cancelled:
                        cont.resume(throwing: CancellationError())
                    default:
                        break
                    }
                default:
                    break
                }
            }
            conn.start(queue: self.queue)
        }
    }

    private func sendCommand(_ conn: NWConnection, _ command: String) async throws {
        let data = Data((command + "\r\n").utf8)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { error in
                if let error {
                    cont.resume(throwing: SeedLinkError.connectionFailed(error.localizedDescription))
                } else {
                    cont.resume()
                }
            })
        }
    }

    private func readLine(_ conn: NWConnection, timeoutSeconds: TimeInterval = 10) async throws -> String {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while true {
            if let newlineRange = receiveBuffer.range(of: Data([0x0A])) {
                let lineData = receiveBuffer.subdata(in: receiveBuffer.startIndex..<newlineRange.lowerBound)
                receiveBuffer.removeSubrange(receiveBuffer.startIndex..<newlineRange.upperBound)
                let line = String(data: lineData, encoding: .utf8) ?? ""
                return line.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
            }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw SeedLinkError.connectionFailed("Timed out waiting for SeedLink server response.")
            }
            let chunk = try await receiveChunk(conn, timeoutSeconds: remaining)
            receiveBuffer.append(chunk)
        }
    }

    private func readExact(_ conn: NWConnection, count: Int) async throws -> Data {
        while receiveBuffer.count < count {
            let chunk = try await receiveChunk(conn, timeoutSeconds: nil)
            receiveBuffer.append(chunk)
        }
        let result = receiveBuffer.subdata(in: receiveBuffer.startIndex..<(receiveBuffer.startIndex + count))
        receiveBuffer.removeSubrange(receiveBuffer.startIndex..<(receiveBuffer.startIndex + count))
        return result
    }

    private func receiveChunk(_ conn: NWConnection, timeoutSeconds: TimeInterval?) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            let timeoutTask: Task<Void, Never>?
            if let timeoutSeconds {
                timeoutTask = Task {
                    try? await Task.sleep(nanoseconds: UInt64(max(0.1, timeoutSeconds) * 1_000_000_000))
                    let shouldFail = resumed.withLock { already in
                        if already { return false }
                        already = true
                        return true
                    }
                    if shouldFail {
                        cont.resume(throwing: SeedLinkError.connectionFailed("Read timed out."))
                    }
                }
            } else {
                timeoutTask = nil
            }

            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                let shouldResume = resumed.withLock { already in
                    if already { return false }
                    already = true
                    return true
                }
                guard shouldResume else { return }
                timeoutTask?.cancel()

                if let error {
                    cont.resume(throwing: SeedLinkError.connectionFailed(error.localizedDescription))
                } else if let data, !data.isEmpty {
                    cont.resume(returning: data)
                } else if isComplete {
                    cont.resume(throwing: SeedLinkError.connectionClosed)
                } else {
                    cont.resume(throwing: SeedLinkError.connectionClosed)
                }
            }
        }
    }
}

private final class SeedLinkInfoXMLParser: NSObject, XMLParserDelegate {
    private var currentNetwork = ""
    private var currentStation = ""
    private var streams: [SeedLinkStreamInfo] = []

    static func parseStreams(from data: Data) -> [SeedLinkStreamInfo] {
        let delegate = SeedLinkInfoXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.streams
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "station" {
            currentNetwork = (attributeDict["network"] ?? "").trimmingCharacters(in: .whitespaces)
            currentStation = (attributeDict["name"] ?? "").trimmingCharacters(in: .whitespaces)
        } else if elementName == "stream" {
            let loc = (attributeDict["location"] ?? "").trimmingCharacters(in: .whitespaces)
            let chan = (attributeDict["seedname"] ?? "").trimmingCharacters(in: .whitespaces)
            let type = (attributeDict["type"] ?? "D").trimmingCharacters(in: .whitespaces)
            if type == "D" || type.isEmpty, !currentNetwork.isEmpty, !currentStation.isEmpty, !chan.isEmpty {
                streams.append(SeedLinkStreamInfo(
                    network: currentNetwork,
                    station: currentStation,
                    location: loc,
                    channel: chan
                ))
            }
        }
    }
}
