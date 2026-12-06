import Foundation

/// Encoding formats defined by the SEED / miniSEED 2.4 specification.
public enum MiniSEEDEncoding: UInt8, Sendable, CustomStringConvertible {
    case ascii = 0
    case int16 = 1
    case int24 = 2
    case int32 = 3
    case float32 = 4
    case float64 = 5
    case steim1 = 10
    case steim2 = 11

    public var description: String {
        switch self {
        case .ascii: return "ASCII"
        case .int16: return "Int16"
        case .int24: return "Int24"
        case .int32: return "Int32"
        case .float32: return "Float32"
        case .float64: return "Float64"
        case .steim1: return "Steim-1"
        case .steim2: return "Steim-2"
        }
    }
}

/// Byte order of miniSEED header and data payload.
public enum MiniSEEDByteOrder: UInt8, Sendable {
    case littleEndian = 0
    case bigEndian = 1
}

/// Unique NSLC (Network.Station.Location.Channel) stream identifier.
public struct StreamID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let network: String
    public let station: String
    public let location: String
    public let channel: String

    public init(network: String, station: String, location: String, channel: String) {
        self.network = network.trimmingCharacters(in: .whitespaces)
        self.station = station.trimmingCharacters(in: .whitespaces)
        self.location = location.trimmingCharacters(in: .whitespaces)
        self.channel = channel.trimmingCharacters(in: .whitespaces)
    }

    public var description: String {
        let loc = location.isEmpty ? "--" : location
        return "\(network).\(station).\(loc).\(channel)"
    }
}

/// Decoded miniSEED 2.4 data record.
public struct MiniSEEDRecord: Sendable {
    public let sequenceNumber: String
    public let qualityIndicator: Character
    public let streamID: StreamID
    public let startTime: Date
    public let sampleCount: Int
    public let sampleRate: Double
    public let encoding: MiniSEEDEncoding
    public let byteOrder: MiniSEEDByteOrder
    public let recordLength: Int
    public let samples: [Double]
    public let timingQuality: UInt8?

    public init(
        sequenceNumber: String,
        qualityIndicator: Character,
        streamID: StreamID,
        startTime: Date,
        sampleCount: Int,
        sampleRate: Double,
        encoding: MiniSEEDEncoding,
        byteOrder: MiniSEEDByteOrder,
        recordLength: Int,
        samples: [Double],
        timingQuality: UInt8?
    ) {
        self.sequenceNumber = sequenceNumber
        self.qualityIndicator = qualityIndicator
        self.streamID = streamID
        self.startTime = startTime
        self.sampleCount = sampleCount
        self.sampleRate = sampleRate
        self.encoding = encoding
        self.byteOrder = byteOrder
        self.recordLength = recordLength
        self.samples = samples
        self.timingQuality = timingQuality
    }

    public var endTime: Date {
        guard sampleRate > 0, sampleCount > 0 else { return startTime }
        return startTime.addingTimeInterval(Double(sampleCount - 1) / sampleRate)
    }
}

/// Errors thrown while parsing a miniSEED record.
public enum MiniSEEDError: Error, LocalizedError, Sendable {
    case recordTooShort(Int)
    case invalidHeader(String)
    case missingBlockette1000
    case unsupportedEncoding(UInt8)
    case invalidDataOffset(Int)
    case decompressionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .recordTooShort(let len):
            return "miniSEED record too short (\(len) bytes, expected at least 48)."
        case .invalidHeader(let reason):
            return "Invalid miniSEED header: \(reason)"
        case .missingBlockette1000:
            return "Missing required Blockette 1000 in miniSEED record."
        case .unsupportedEncoding(let code):
            return "Unsupported miniSEED encoding format: \(code)."
        case .invalidDataOffset(let offset):
            return "Invalid data offset in miniSEED header: \(offset)."
        case .decompressionFailed(let reason):
            return "miniSEED decompression failed: \(reason)"
        }
    }
}
