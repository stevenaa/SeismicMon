import Foundation

/// Pure-Swift miniSEED 2.4 parser supporting Steim-1, Steim-2, Int16, Int32, Float32, and Float64.
public enum MiniSEEDParser {

    public static func parse(_ data: Data) throws -> MiniSEEDRecord {
        guard data.count >= 48 else {
            throw MiniSEEDError.recordTooShort(data.count)
        }

        let seqStr = readASCII(data, offset: 0, length: 6)
        let qualityByte = data[data.startIndex + 6]
        let qualityChar = Character(UnicodeScalar(qualityByte))

        let station = readASCII(data, offset: 8, length: 5)
        let location = readASCII(data, offset: 13, length: 2)
        let channel = readASCII(data, offset: 15, length: 3)
        let network = readASCII(data, offset: 18, length: 2)
        let streamID = StreamID(network: network, station: station, location: location, channel: channel)

        // Detect header endianness using BTIME year (bytes 20..21).
        let yearBE = readUInt16(data, offset: 20, bigEndian: true)
        let yearLE = readUInt16(data, offset: 20, bigEndian: false)
        let headerBigEndian: Bool
        if (1900...2150).contains(yearBE) {
            headerBigEndian = true
        } else if (1900...2150).contains(yearLE) {
            headerBigEndian = false
        } else {
            throw MiniSEEDError.invalidHeader("Unrecognized BTIME year (BE=\(yearBE), LE=\(yearLE))")
        }

        let year = Int(readUInt16(data, offset: 20, bigEndian: headerBigEndian))
        let dayOfYear = Int(readUInt16(data, offset: 22, bigEndian: headerBigEndian))
        let hour = Int(data[data.startIndex + 24])
        let minute = Int(data[data.startIndex + 25])
        let second = Int(data[data.startIndex + 26])
        let tenthsOfMs = Int(readUInt16(data, offset: 28, bigEndian: headerBigEndian))

        let numSamples = Int(readUInt16(data, offset: 30, bigEndian: headerBigEndian))
        let rateFactor = readInt16(data, offset: 32, bigEndian: headerBigEndian)
        let rateMultiplier = readInt16(data, offset: 34, bigEndian: headerBigEndian)
        let sampleRate = computeSampleRate(factor: rateFactor, multiplier: rateMultiplier)

        let numBlockettes = Int(data[data.startIndex + 39])
        let dataOffset = Int(readUInt16(data, offset: 44, bigEndian: headerBigEndian))
        let firstBlocketteOffset = Int(readUInt16(data, offset: 46, bigEndian: headerBigEndian))

        // Parse blockettes (Blockette 1000 for encoding/record length, 1001 for microseconds/timing quality).
        var encodingRaw: UInt8?
        var dataByteOrder: MiniSEEDByteOrder = headerBigEndian ? .bigEndian : .littleEndian
        var recordLength = data.count
        var microsecondsOffset = 0
        var timingQuality: UInt8?

        var nextOffset = firstBlocketteOffset
        var visited = 0
        while nextOffset >= 48 && nextOffset + 4 <= data.count && visited < max(numBlockettes, 16) {
            visited += 1
            let blocketteType = readUInt16(data, offset: nextOffset, bigEndian: headerBigEndian)
            let followingOffset = Int(readUInt16(data, offset: nextOffset + 2, bigEndian: headerBigEndian))

            if blocketteType == 1000, nextOffset + 8 <= data.count {
                encodingRaw = data[data.startIndex + nextOffset + 4]
                let wordOrderByte = data[data.startIndex + nextOffset + 5]
                dataByteOrder = (wordOrderByte == 0) ? .littleEndian : .bigEndian
                let recLenExp = Int(data[data.startIndex + nextOffset + 6])
                if recLenExp >= 7 && recLenExp <= 20 {
                    recordLength = 1 << recLenExp
                }
            } else if blocketteType == 1001, nextOffset + 8 <= data.count {
                timingQuality = data[data.startIndex + nextOffset + 4]
                let usecSigned = Int8(bitPattern: data[data.startIndex + nextOffset + 5])
                microsecondsOffset = Int(usecSigned)
            }

            if followingOffset == 0 || followingOffset <= nextOffset {
                break
            }
            nextOffset = followingOffset
        }

        let startTime = buildDate(
            year: year,
            dayOfYear: dayOfYear,
            hour: hour,
            minute: minute,
            second: second,
            tenthsOfMs: tenthsOfMs,
            microsecondsOffset: microsecondsOffset
        )

        // If no samples or ASCII log record without Blockette 1000, return metadata-only record.
        guard let encByte = encodingRaw else {
            if numSamples == 0 {
                return MiniSEEDRecord(
                    sequenceNumber: seqStr,
                    qualityIndicator: qualityChar,
                    streamID: streamID,
                    startTime: startTime,
                    sampleCount: 0,
                    sampleRate: sampleRate,
                    encoding: .ascii,
                    byteOrder: dataByteOrder,
                    recordLength: recordLength,
                    samples: [],
                    timingQuality: timingQuality
                )
            }
            throw MiniSEEDError.missingBlockette1000
        }

        guard let encoding = MiniSEEDEncoding(rawValue: encByte) else {
            throw MiniSEEDError.unsupportedEncoding(encByte)
        }

        if numSamples == 0 || encoding == .ascii {
            return MiniSEEDRecord(
                sequenceNumber: seqStr,
                qualityIndicator: qualityChar,
                streamID: streamID,
                startTime: startTime,
                sampleCount: numSamples,
                sampleRate: sampleRate,
                encoding: encoding,
                byteOrder: dataByteOrder,
                recordLength: recordLength,
                samples: [],
                timingQuality: timingQuality
            )
        }

        guard dataOffset >= 48 && dataOffset < data.count else {
            throw MiniSEEDError.invalidDataOffset(dataOffset)
        }

        let payloadEnd = min(data.count, recordLength)
        let payload = data.subdata(in: (data.startIndex + dataOffset)..<(data.startIndex + payloadEnd))
        let isBigEndianData = (dataByteOrder == .bigEndian)

        let samples: [Double]
        switch encoding {
        case .int16:
            samples = decodeInt16(payload, count: numSamples, bigEndian: isBigEndianData)
        case .int32:
            samples = decodeInt32(payload, count: numSamples, bigEndian: isBigEndianData)
        case .float32:
            samples = decodeFloat32(payload, count: numSamples, bigEndian: isBigEndianData)
        case .float64:
            samples = decodeFloat64(payload, count: numSamples, bigEndian: isBigEndianData)
        case .steim1:
            samples = try decodeSteim1(payload, sampleCount: numSamples, bigEndian: isBigEndianData)
        case .steim2:
            samples = try decodeSteim2(payload, sampleCount: numSamples, bigEndian: isBigEndianData)
        case .int24:
            throw MiniSEEDError.unsupportedEncoding(encByte)
        case .ascii:
            samples = []
        }

        return MiniSEEDRecord(
            sequenceNumber: seqStr,
            qualityIndicator: qualityChar,
            streamID: streamID,
            startTime: startTime,
            sampleCount: numSamples,
            sampleRate: sampleRate,
            encoding: encoding,
            byteOrder: dataByteOrder,
            recordLength: recordLength,
            samples: samples,
            timingQuality: timingQuality
        )
    }

    // MARK: - Steim-1 & Steim-2 Decoding

    private static func decodeSteim1(_ payload: Data, sampleCount: Int, bigEndian: Bool) throws -> [Double] {
        guard sampleCount > 0 else { return [] }
        let frameSize = 64
        let frameCount = payload.count / frameSize
        guard frameCount >= 1 else {
            throw MiniSEEDError.decompressionFailed("Steim-1 payload smaller than 1 frame (64 bytes).")
        }

        var output: [Double] = []
        output.reserveCapacity(sampleCount)

        // Frame 0 word 1 is X0 (first sample), word 2 is Xn (last sample).
        let x0 = Int32(bitPattern: readUInt32(payload, offset: 4, bigEndian: bigEndian))
        var currentSample: Int64 = Int64(x0)
        var isFirstDiff = true

        for frameIndex in 0..<frameCount {
            let frameOffset = frameIndex * frameSize
            let controlWord = readUInt32(payload, offset: frameOffset, bigEndian: bigEndian)

            for wordIndex in 0..<16 {
                // Word 0 is control word; in Frame 0, words 1 & 2 are X0 & Xn.
                if wordIndex == 0 { continue }
                if frameIndex == 0 && (wordIndex == 1 || wordIndex == 2) { continue }

                let shift = (15 - wordIndex) * 2
                let nibble = (controlWord >> shift) & 0x3
                if nibble == 0 { continue }

                let wordOffset = frameOffset + wordIndex * 4
                let word = readUInt32(payload, offset: wordOffset, bigEndian: bigEndian)

                var diffs: [Int32] = []
                switch nibble {
                case 1:
                    // Four 8-bit signed differences
                    diffs = [
                        Int32(Int8(truncatingIfNeeded: (word >> 24) & 0xFF)),
                        Int32(Int8(truncatingIfNeeded: (word >> 16) & 0xFF)),
                        Int32(Int8(truncatingIfNeeded: (word >> 8) & 0xFF)),
                        Int32(Int8(truncatingIfNeeded: word & 0xFF))
                    ]
                case 2:
                    // Two 16-bit signed differences
                    diffs = [
                        Int32(Int16(truncatingIfNeeded: (word >> 16) & 0xFFFF)),
                        Int32(Int16(truncatingIfNeeded: word & 0xFFFF))
                    ]
                case 3:
                    // One 32-bit signed difference
                    diffs = [Int32(bitPattern: word)]
                default:
                    break
                }

                for diff in diffs {
                    if isFirstDiff {
                        // First sample is X0; d0 is the transition from X_{-1} to X0.
                        output.append(Double(currentSample))
                        isFirstDiff = false
                    } else {
                        currentSample &+= Int64(diff)
                        output.append(Double(currentSample))
                    }
                    if output.count >= sampleCount {
                        return output
                    }
                }
            }
        }

        // Handle 1-sample edge case if no diffs were emitted
        if output.isEmpty && sampleCount == 1 {
            output.append(Double(x0))
        }
        return output
    }

    private static func decodeSteim2(_ payload: Data, sampleCount: Int, bigEndian: Bool) throws -> [Double] {
        guard sampleCount > 0 else { return [] }
        let frameSize = 64
        let frameCount = payload.count / frameSize
        guard frameCount >= 1 else {
            throw MiniSEEDError.decompressionFailed("Steim-2 payload smaller than 1 frame (64 bytes).")
        }

        var output: [Double] = []
        output.reserveCapacity(sampleCount)

        let x0 = Int32(bitPattern: readUInt32(payload, offset: 4, bigEndian: bigEndian))
        var currentSample: Int64 = Int64(x0)
        var isFirstDiff = true

        for frameIndex in 0..<frameCount {
            let frameOffset = frameIndex * frameSize
            let controlWord = readUInt32(payload, offset: frameOffset, bigEndian: bigEndian)

            for wordIndex in 0..<16 {
                if wordIndex == 0 { continue }
                if frameIndex == 0 && (wordIndex == 1 || wordIndex == 2) { continue }

                let shift = (15 - wordIndex) * 2
                let nibble = (controlWord >> shift) & 0x3
                if nibble == 0 { continue }

                let wordOffset = frameOffset + wordIndex * 4
                let word = readUInt32(payload, offset: wordOffset, bigEndian: bigEndian)
                let dnib = (word >> 30) & 0x3

                var diffs: [Int32] = []
                switch nibble {
                case 1:
                    // Four 8-bit signed differences
                    diffs = [
                        Int32(Int8(truncatingIfNeeded: (word >> 24) & 0xFF)),
                        Int32(Int8(truncatingIfNeeded: (word >> 16) & 0xFF)),
                        Int32(Int8(truncatingIfNeeded: (word >> 8) & 0xFF)),
                        Int32(Int8(truncatingIfNeeded: word & 0xFF))
                    ]
                case 2:
                    switch dnib {
                    case 1:
                        // 1 x 30-bit difference
                        diffs = [signExtend(word & 0x3FFF_FFFF, bits: 30)]
                    case 2:
                        // 2 x 15-bit differences
                        diffs = [
                            signExtend((word >> 15) & 0x7FFF, bits: 15),
                            signExtend(word & 0x7FFF, bits: 15)
                        ]
                    case 3:
                        // 3 x 10-bit differences
                        diffs = [
                            signExtend((word >> 20) & 0x3FF, bits: 10),
                            signExtend((word >> 10) & 0x3FF, bits: 10),
                            signExtend(word & 0x3FF, bits: 10)
                        ]
                    default:
                        break
                    }
                case 3:
                    switch dnib {
                    case 0:
                        // 5 x 6-bit differences
                        diffs = [
                            signExtend((word >> 24) & 0x3F, bits: 6),
                            signExtend((word >> 18) & 0x3F, bits: 6),
                            signExtend((word >> 12) & 0x3F, bits: 6),
                            signExtend((word >> 6) & 0x3F, bits: 6),
                            signExtend(word & 0x3F, bits: 6)
                        ]
                    case 1:
                        // 6 x 5-bit differences
                        diffs = [
                            signExtend((word >> 25) & 0x1F, bits: 5),
                            signExtend((word >> 20) & 0x1F, bits: 5),
                            signExtend((word >> 15) & 0x1F, bits: 5),
                            signExtend((word >> 10) & 0x1F, bits: 5),
                            signExtend((word >> 5) & 0x1F, bits: 5),
                            signExtend(word & 0x1F, bits: 5)
                        ]
                    case 2:
                        // 7 x 4-bit differences (bits 27..0)
                        diffs = [
                            signExtend((word >> 24) & 0xF, bits: 4),
                            signExtend((word >> 20) & 0xF, bits: 4),
                            signExtend((word >> 16) & 0xF, bits: 4),
                            signExtend((word >> 12) & 0xF, bits: 4),
                            signExtend((word >> 8) & 0xF, bits: 4),
                            signExtend((word >> 4) & 0xF, bits: 4),
                            signExtend(word & 0xF, bits: 4)
                        ]
                    default:
                        break
                    }
                default:
                    break
                }

                for diff in diffs {
                    if isFirstDiff {
                        output.append(Double(currentSample))
                        isFirstDiff = false
                    } else {
                        currentSample &+= Int64(diff)
                        output.append(Double(currentSample))
                    }
                    if output.count >= sampleCount {
                        return output
                    }
                }
            }
        }

        if output.isEmpty && sampleCount == 1 {
            output.append(Double(x0))
        }
        return output
    }

    @inline(__always)
    private static func signExtend(_ value: UInt32, bits: Int) -> Int32 {
        let shift = 32 - bits
        return Int32(bitPattern: value << shift) >> shift
    }

    // MARK: - Uncompressed Decoders

    private static func decodeInt16(_ payload: Data, count: Int, bigEndian: Bool) -> [Double] {
        let available = min(count, payload.count / 2)
        var result: [Double] = []
        result.reserveCapacity(available)
        for i in 0..<available {
            result.append(Double(readInt16(payload, offset: i * 2, bigEndian: bigEndian)))
        }
        return result
    }

    private static func decodeInt32(_ payload: Data, count: Int, bigEndian: Bool) -> [Double] {
        let available = min(count, payload.count / 4)
        var result: [Double] = []
        result.reserveCapacity(available)
        for i in 0..<available {
            let val = Int32(bitPattern: readUInt32(payload, offset: i * 4, bigEndian: bigEndian))
            result.append(Double(val))
        }
        return result
    }

    private static func decodeFloat32(_ payload: Data, count: Int, bigEndian: Bool) -> [Double] {
        let available = min(count, payload.count / 4)
        var result: [Double] = []
        result.reserveCapacity(available)
        for i in 0..<available {
            let bits = readUInt32(payload, offset: i * 4, bigEndian: bigEndian)
            result.append(Double(Float(bitPattern: bits)))
        }
        return result
    }

    private static func decodeFloat64(_ payload: Data, count: Int, bigEndian: Bool) -> [Double] {
        let available = min(count, payload.count / 8)
        var result: [Double] = []
        result.reserveCapacity(available)
        for i in 0..<available {
            let bits = readUInt64(payload, offset: i * 8, bigEndian: bigEndian)
            result.append(Double(bitPattern: bits))
        }
        return result
    }

    // MARK: - Helpers

    private static func computeSampleRate(factor: Int16, multiplier: Int16) -> Double {
        let f = Double(factor)
        let m = Double(multiplier)
        if f > 0 && m > 0 {
            return f * m
        } else if f > 0 && m < 0 {
            return -f / m
        } else if f < 0 && m > 0 {
            return -m / f
        } else if f < 0 && m < 0 {
            return 1.0 / (f * m)
        }
        return 0.0
    }

    private static func buildDate(
        year: Int,
        dayOfYear: Int,
        hour: Int,
        minute: Int,
        second: Int,
        tenthsOfMs: Int,
        microsecondsOffset: Int
    ) -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        comps.year = year
        comps.month = 1
        comps.day = 1
        comps.hour = hour
        comps.minute = minute
        comps.second = min(second, 59)

        let base = comps.date ?? Date(timeIntervalSince1970: 0)
        let daySeconds = Double(max(0, dayOfYear - 1)) * 86400.0
        let leapSecondExtra = second >= 60 ? Double(second - 59) : 0.0
        let subSeconds = Double(tenthsOfMs) * 0.0001 + Double(microsecondsOffset) * 1e-6
        return base.addingTimeInterval(daySeconds + leapSecondExtra + subSeconds)
    }

    private static func readASCII(_ data: Data, offset: Int, length: Int) -> String {
        let start = data.startIndex + offset
        let end = min(data.endIndex, start + length)
        guard start < end else { return "" }
        return String(data: data.subdata(in: start..<end), encoding: .ascii) ?? ""
    }

    private static func readUInt16(_ data: Data, offset: Int, bigEndian: Bool) -> UInt16 {
        let i = data.startIndex + offset
        let b0 = UInt16(data[i])
        let b1 = UInt16(data[i + 1])
        return bigEndian ? ((b0 << 8) | b1) : ((b1 << 8) | b0)
    }

    private static func readInt16(_ data: Data, offset: Int, bigEndian: Bool) -> Int16 {
        Int16(bitPattern: readUInt16(data, offset: offset, bigEndian: bigEndian))
    }

    private static func readUInt32(_ data: Data, offset: Int, bigEndian: Bool) -> UInt32 {
        let i = data.startIndex + offset
        let b0 = UInt32(data[i])
        let b1 = UInt32(data[i + 1])
        let b2 = UInt32(data[i + 2])
        let b3 = UInt32(data[i + 3])
        return bigEndian
            ? ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
            : ((b3 << 24) | (b2 << 16) | (b1 << 8) | b0)
    }

    private static func readUInt64(_ data: Data, offset: Int, bigEndian: Bool) -> UInt64 {
        let i = data.startIndex + offset
        var value: UInt64 = 0
        if bigEndian {
            for k in 0..<8 {
                value = (value << 8) | UInt64(data[i + k])
            }
        } else {
            for k in (0..<8).reversed() {
                value = (value << 8) | UInt64(data[i + k])
            }
        }
        return value
    }
}
