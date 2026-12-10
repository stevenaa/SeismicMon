import Foundation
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

/// Async SeedLink v3 client over WebSocket (`wss://<host>/seedlink`, `SeedLink3.1`).
public final class SeedLinkClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.seismicmon.seedlink", qos: .userInitiated)
    private var webSocketTask: URLSessionWebSocketTask?
    private var isCancelled = false

    public init() {}

    private static func webSocketURL(host: String, port: UInt16) -> URL? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if port == 443 || port == 18000 {
            return URL(string: "wss://\(trimmed)/seedlink")
        }
        return URL(string: "wss://\(trimmed):\(port)/seedlink")
    }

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
            self.webSocketTask?.cancel(with: .normalClosure, reason: nil)
            self.webSocketTask = nil
        }
    }

    /// Queries SeedLink `INFO STREAMS` over WebSocket (`wss://<host>/seedlink`) to discover live streams.
    public static func fetchLiveStreams(host: String, port: UInt16 = 443) async throws -> [SeedLinkStreamInfo] {
        guard let url = webSocketURL(host: host, port: port) else {
            throw SeedLinkError.invalidEndpoint(host, port)
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("SeedLink3.1", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        let ws = URLSession.shared.webSocketTask(with: req)
        ws.resume()
        defer { ws.cancel(with: .normalClosure, reason: nil) }

        try await ws.send(.string("HELLO\r\n"))
        _ = try await ws.receive()

        try await ws.send(.string("INFO STREAMS\r\n"))
        var xmlData = Data()
        var buffer = Data()
        while true {
            let msg = try await ws.receive()
            switch msg {
            case .data(let chunk):
                buffer.append(chunk)
            case .string(let str):
                buffer.append(Data(str.utf8))
            @unknown default:
                break
            }
            var shouldStop = false
            while buffer.count >= 520 {
                let packet = buffer.prefix(520)
                buffer.removeFirst(520)
                let header = packet.prefix(8)
                let payload = packet.dropFirst(8)
                if header.starts(with: Data("SLINFO".utf8)) {
                    xmlData.append(extractInfoPayload(from: Data(payload)))
                    let contByte = header[header.startIndex + 7]
                    if contByte != UInt8(ascii: "*") {
                        shouldStop = true
                        break
                    }
                } else {
                    shouldStop = true
                    break
                }
            }
            if shouldStop { break }
        }
        return SeedLinkInfoXMLParser.parseStreams(from: xmlData)
    }

    private static func extractInfoPayload(from mseed: Data) -> Data {
        guard mseed.count >= 48 else { return Data() }
        let offset = (Int(mseed[mseed.startIndex + 44]) << 8) | Int(mseed[mseed.startIndex + 45])
        let start = (offset >= 48 && offset < mseed.count) ? offset : 56
        return Data(mseed.dropFirst(start).filter { $0 != 0 })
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
        guard let url = Self.webSocketURL(host: host, port: port) else {
            throw SeedLinkError.invalidEndpoint(host, port)
        }

        continuation.yield(.statusMessage("Connecting via WebSocket (\(url.absoluteString))..."))
        try await runWebSocketStream(
            url: url,
            network: network,
            station: station,
            location: location,
            channel: channel,
            backfillSeconds: backfillSeconds,
            continuation: continuation
        )
    }

    private func handleSeedLinkPacket(
        _ packet: Data,
        infoAccumulator: inout Data,
        continuation: AsyncThrowingStream<SeedLinkEvent, Error>.Continuation
    ) throws {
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

    private func runWebSocketStream(
        url: URL,
        network: String,
        station: String,
        location: String,
        channel: String,
        backfillSeconds: TimeInterval,
        continuation: AsyncThrowingStream<SeedLinkEvent, Error>.Continuation
    ) async throws {
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("SeedLink3.1", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        let ws = URLSession.shared.webSocketTask(with: req)
        queue.sync { self.webSocketTask = ws }
        ws.resume()

        func wsSend(_ cmd: String) async throws {
            try await ws.send(.string(cmd + "\r\n"))
        }

        func wsReadText() async throws -> String {
            let msg = try await ws.receive()
            switch msg {
            case .data(let d):
                return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            case .string(let s):
                return s.trimmingCharacters(in: .whitespacesAndNewlines)
            @unknown default:
                return ""
            }
        }

        let helloResp: String
        do {
            continuation.yield(.statusMessage("> HELLO"))
            try await wsSend("HELLO")
            helloResp = try await wsReadText()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SeedLinkError.connectionFailed(error.localizedDescription)
        }
        let helloLines = helloResp.split(whereSeparator: \.isNewline).map(String.init)
        let banner = helloLines.joined(separator: " | ")
        for line in helloLines {
            continuation.yield(.statusMessage("< \(line)"))
        }
        continuation.yield(.connected(serverBanner: banner))

        let netUpper = network.trimmingCharacters(in: .whitespaces).uppercased()
        let staUpper = station.trimmingCharacters(in: .whitespaces).uppercased()
        let stationCmd = "STATION \(staUpper) \(netUpper)"
        continuation.yield(.statusMessage("> \(stationCmd)"))
        try await wsSend(stationCmd)
        let stationResp = try await wsReadText()
        continuation.yield(.statusMessage("< \(stationResp)"))
        if stationResp.hasPrefix("ERROR") {
            throw SeedLinkError.handshakeFailed("STATION rejected: \(stationResp)")
        }

        let locTrimmed = location.trimmingCharacters(in: .whitespaces)
        let chanUpper = channel.trimmingCharacters(in: .whitespaces).uppercased()
        let selector = (locTrimmed.isEmpty || locTrimmed == "--") ? "\(chanUpper).D" : "\(locTrimmed)\(chanUpper).D"
        let selectCmd = "SELECT \(selector)"
        continuation.yield(.statusMessage("> \(selectCmd)"))
        try await wsSend(selectCmd)
        let selectResp = try await wsReadText()
        continuation.yield(.statusMessage("< \(selectResp)"))
        if selectResp.hasPrefix("ERROR") {
            throw SeedLinkError.handshakeFailed("SELECT \(selector) rejected: \(selectResp)")
        }

        if backfillSeconds > 0 {
            let start = Date().addingTimeInterval(-backfillSeconds)
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy,MM,dd,HH,mm,ss"
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            let timeCmd = "TIME \(formatter.string(from: start))"
            continuation.yield(.statusMessage("> \(timeCmd)"))
            try await wsSend(timeCmd)
            let timeResp = try await wsReadText()
            continuation.yield(.statusMessage("< \(timeResp)"))
            if timeResp.hasPrefix("ERROR") {
                continuation.yield(.statusMessage("> DATA"))
                try await wsSend("DATA")
                let dataResp = try await wsReadText()
                continuation.yield(.statusMessage("< \(dataResp)"))
                if dataResp.hasPrefix("ERROR") {
                    throw SeedLinkError.handshakeFailed("DATA rejected: \(dataResp)")
                }
            }
        } else {
            continuation.yield(.statusMessage("> DATA"))
            try await wsSend("DATA")
            let dataResp = try await wsReadText()
            continuation.yield(.statusMessage("< \(dataResp)"))
            if dataResp.hasPrefix("ERROR") {
                throw SeedLinkError.handshakeFailed("DATA rejected: \(dataResp)")
            }
        }

        continuation.yield(.statusMessage("> END"))
        try await wsSend("END")
        continuation.yield(.statusMessage("Streaming \(netUpper).\(staUpper) (\(selector)) over WebSocket..."))

        var infoAccumulator = Data()
        var buffer = Data()
        while !Task.isCancelled && !isCancelled {
            let msg = try await ws.receive()
            switch msg {
            case .data(let chunk):
                buffer.append(chunk)
            case .string(let s):
                buffer.append(Data(s.utf8))
            @unknown default:
                break
            }
            while buffer.count >= 520 {
                let packet = Data(buffer.prefix(520))
                buffer.removeFirst(520)
                try handleSeedLinkPacket(packet, infoAccumulator: &infoAccumulator, continuation: continuation)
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
            if !currentNetwork.isEmpty, !currentStation.isEmpty, !chan.isEmpty {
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
