import XCTest
@testable import SeismicCore

final class SeismicCoreTests: XCTestCase {

    func testSteim1RoundTrip() throws {
        let samples: [Int32] = [
            100, 105, 102, 98, 110,        // small 8-bit diffs
            5000, -4500, 12000, -10000,    // 16-bit diffs
            150_000, -250_000, 1000, 1001  // 32-bit diffs + small diffs
        ]
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        // Encode a 512-byte Steim-1 miniSEED record for round-trip verification
        var data = Data(repeating: 0, count: 512)
        func wASCII(_ s: String, at off: Int, len: Int) {
            for (i, b) in s.padding(toLength: len, withPad: " ", startingAt: 0).utf8.prefix(len).enumerated() { data[off + i] = b }
        }
        func w16(_ v: UInt16, at off: Int) { data[off] = UInt8((v >> 8) & 0xFF); data[off + 1] = UInt8(v & 0xFF) }
        func w32(_ v: UInt32, at off: Int) {
            data[off] = UInt8((v >> 24) & 0xFF); data[off + 1] = UInt8((v >> 16) & 0xFF)
            data[off + 2] = UInt8((v >> 8) & 0xFF); data[off + 3] = UInt8(v & 0xFF)
        }
        wASCII("000042", at: 0, len: 6); data[6] = UInt8(ascii: "D"); data[7] = UInt8(ascii: " ")
        wASCII("ANMO", at: 8, len: 5); wASCII("00", at: 13, len: 2); wASCII("BHZ", at: 15, len: 3); wASCII("IU", at: 18, len: 2)
        w16(2023, at: 20); w16(318, at: 22); data[24] = 22; data[25] = 13; data[26] = 20
        w16(UInt16(samples.count), at: 30); w16(20, at: 32); w16(1, at: 34)
        data[39] = 1; w16(64, at: 44); w16(48, at: 46)
        w16(1000, at: 48); data[52] = MiniSEEDEncoding.steim1.rawValue; data[53] = 1; data[54] = 9
        var diffs: [Int32] = [0]
        for i in 1..<samples.count { diffs.append(samples[i] &- samples[i - 1]) }
        var di = 0
        w32(UInt32(bitPattern: samples[0]), at: 68); w32(UInt32(bitPattern: samples[samples.count - 1]), at: 72)
        var ctrl: UInt32 = 0
        for w in 3..<16 {
            guard di < diffs.count else { break }
            let nib: UInt32; let wv: UInt32
            if di + 3 < diffs.count, diffs[di..<(di + 4)].allSatisfy({ $0 >= -128 && $0 <= 127 }) {
                nib = 1
                wv = (UInt32(UInt8(bitPattern: Int8(diffs[di]))) << 24) | (UInt32(UInt8(bitPattern: Int8(diffs[di + 1]))) << 16) |
                     (UInt32(UInt8(bitPattern: Int8(diffs[di + 2]))) << 8) | UInt32(UInt8(bitPattern: Int8(diffs[di + 3])))
                di += 4
            } else if di + 1 < diffs.count, diffs[di..<(di + 2)].allSatisfy({ $0 >= -32768 && $0 <= 32767 }) {
                nib = 2
                wv = (UInt32(UInt16(bitPattern: Int16(diffs[di]))) << 16) | UInt32(UInt16(bitPattern: Int16(diffs[di + 1])))
                di += 2
            } else {
                nib = 3; wv = UInt32(bitPattern: diffs[di]); di += 1
            }
            ctrl |= (nib << ((15 - w) * 2)); w32(wv, at: 64 + w * 4)
        }
        w32(ctrl, at: 64)
        _ = start

        XCTAssertEqual(data.count, 512)

        let record = try MiniSEEDParser.parse(data)
        XCTAssertEqual(record.sequenceNumber, "000042")
        XCTAssertEqual(record.streamID.network, "IU")
        XCTAssertEqual(record.streamID.station, "ANMO")
        XCTAssertEqual(record.streamID.location, "00")
        XCTAssertEqual(record.streamID.channel, "BHZ")
        XCTAssertEqual(record.sampleRate, 20.0)
        XCTAssertEqual(record.encoding, .steim1)
        XCTAssertEqual(record.samples.count, samples.count)

        let decodedInts = record.samples.map { Int32($0) }
        XCTAssertEqual(decodedInts, samples)
    }

    func testSteim2Decoding() throws {
        var data = Data(repeating: 0, count: 512)

        func writeU16BE(_ v: UInt16, at off: Int) {
            data[off] = UInt8((v >> 8) & 0xFF)
            data[off + 1] = UInt8(v & 0xFF)
        }
        func writeU32BE(_ v: UInt32, at off: Int) {
            data[off] = UInt8((v >> 24) & 0xFF)
            data[off + 1] = UInt8((v >> 16) & 0xFF)
            data[off + 2] = UInt8((v >> 8) & 0xFF)
            data[off + 3] = UInt8(v & 0xFF)
        }

        for (i, b) in "000001D ".utf8.enumerated() { data[i] = b }
        for (i, b) in "COLA ".utf8.enumerated() { data[8 + i] = b }
        for (i, b) in "00".utf8.enumerated() { data[13 + i] = b }
        for (i, b) in "BHZ".utf8.enumerated() { data[15 + i] = b }
        for (i, b) in "IU".utf8.enumerated() { data[18 + i] = b }

        writeU16BE(2026, at: 20)
        writeU16BE(100, at: 22)
        data[24] = 12; data[25] = 0; data[26] = 0
        writeU16BE(5, at: 30)   // 5 samples
        writeU16BE(20, at: 32)  // 20 Hz
        writeU16BE(1, at: 34)
        data[39] = 1
        writeU16BE(64, at: 44)
        writeU16BE(48, at: 46)

        // Blockette 1000
        writeU16BE(1000, at: 48)
        writeU16BE(0, at: 50)
        data[52] = MiniSEEDEncoding.steim2.rawValue
        data[53] = 1
        data[54] = 9

        // Frame 0 at offset 64:
        // Word 1: X0 = 1000
        // Word 2: Xn = 1005
        // Word 3: nibble=2, dnib=3 (3x10-bit): d0=0 (skipped), d1=+200, d2=-150
        // Word 4: nibble=3, dnib=0 (5x6-bit): d3=-20, d4=-25
        let ctrl: UInt32 = (2 << ((15 - 3) * 2)) | (3 << ((15 - 4) * 2))
        writeU32BE(ctrl, at: 64)
        writeU32BE(UInt32(bitPattern: 1000), at: 68)
        writeU32BE(UInt32(bitPattern: 1005), at: 72)

        let d1: UInt32 = 200 & 0x3FF
        let d2: UInt32 = UInt32(bitPattern: -150) & 0x3FF
        let word3: UInt32 = (3 << 30) | (0 << 20) | (d1 << 10) | d2
        writeU32BE(word3, at: 76)

        let d3: UInt32 = UInt32(bitPattern: -20) & 0x3F
        let d4: UInt32 = UInt32(bitPattern: -25) & 0x3F
        let word4: UInt32 = (0 << 30) | (d3 << 24) | (d4 << 18)
        writeU32BE(word4, at: 80)

        let record = try MiniSEEDParser.parse(data)
        XCTAssertEqual(record.encoding, .steim2)
        XCTAssertEqual(record.samples, [1000, 1200, 1050, 1030, 1005])
    }

    func testWaveformBufferTrigger() {
        let buffer = WaveformBuffer(retentionSeconds: 600)
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)

        // Feed 15 seconds of quiet background at 20 Hz
        for pkt in 0..<15 {
            let quietSamples = (0..<20).map { i -> Double in
                Double(((i + pkt) % 3) - 1) * 5.0
            }
            let rec = MiniSEEDRecord(
                sequenceNumber: String(format: "%06d", pkt),
                qualityIndicator: "D",
                streamID: StreamID(network: "IU", station: "ANMO", location: "00", channel: "BHZ"),
                startTime: baseTime.addingTimeInterval(Double(pkt)),
                sampleCount: quietSamples.count,
                sampleRate: 20.0,
                encoding: .steim1,
                byteOrder: .bigEndian,
                recordLength: 512,
                samples: quietSamples,
                timingQuality: nil
            )
            buffer.append(record: rec)
        }

        XCTAssertTrue(buffer.triggerEvents.isEmpty)

        // Feed a strong earthquake arrival
        let quakeSamples = (0..<40).map { i -> Double in
            (i % 2 == 0 ? 1.0 : -1.0) * 2500.0
        }
        let quakeRec = MiniSEEDRecord(
            sequenceNumber: "000016",
            qualityIndicator: "D",
            streamID: StreamID(network: "IU", station: "ANMO", location: "00", channel: "BHZ"),
            startTime: baseTime.addingTimeInterval(15.0),
            sampleCount: quakeSamples.count,
            sampleRate: 20.0,
            encoding: .steim1,
            byteOrder: .bigEndian,
            recordLength: 512,
            samples: quakeSamples,
            timingQuality: nil
        )
        buffer.append(record: quakeRec)

        let stats = buffer.stats(inWindow: 60)
        XCTAssertTrue(stats.isTriggered)
        XCTAssertGreaterThanOrEqual(stats.staLtaRatio, 3.5)
        XCTAssertFalse(buffer.triggerEvents.isEmpty)
    }

    func testPresetSelectorFormatting() {
        let preset = StationPreset.defaults[0]
        XCTAssertEqual(preset.selector, "00BHZ.D")
        XCTAssertEqual(preset.displayCode, "IU.ANMO.00.BHZ")

        let emptyLoc = StationPreset(
            network: "US", station: "TEST", location: "", channel: "HHZ",
            title: "Test", region: "USA", endpoint: .earthScope
        )
        XCTAssertEqual(emptyLoc.selector, "HHZ.D")
    }
}
