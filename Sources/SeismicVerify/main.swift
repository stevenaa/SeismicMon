import Foundation
import SeismicCore

func assertEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String) {
    if a != b {
        fputs("FAIL: \(msg) (expected \(b), got \(a))\n", stderr)
        exit(1)
    }
}

func assertTrue(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

func encodeSteim1TestRecord(
    sequence: Int,
    network: String,
    station: String,
    location: String,
    channel: String,
    startTime: Date,
    sampleRate: Double,
    samples: [Int32]
) -> Data {
    var buffer = Data(repeating: 0, count: 512)
    func writeASCII(_ str: String, at offset: Int, length: Int) {
        let padded = str.padding(toLength: length, withPad: " ", startingAt: 0)
        for (i, b) in padded.utf8.prefix(length).enumerated() { buffer[offset + i] = b }
    }
    func writeU16(_ val: UInt16, at offset: Int) {
        buffer[offset] = UInt8((val >> 8) & 0xFF)
        buffer[offset + 1] = UInt8(val & 0xFF)
    }
    func writeU32(_ val: UInt32, at offset: Int) {
        buffer[offset] = UInt8((val >> 24) & 0xFF)
        buffer[offset + 1] = UInt8((val >> 16) & 0xFF)
        buffer[offset + 2] = UInt8((val >> 8) & 0xFF)
        buffer[offset + 3] = UInt8(val & 0xFF)
    }
    writeASCII(String(format: "%06d", sequence % 1_000_000), at: 0, length: 6)
    buffer[6] = UInt8(ascii: "D")
    buffer[7] = UInt8(ascii: " ")
    writeASCII(station, at: 8, length: 5)
    writeASCII(location, at: 13, length: 2)
    writeASCII(channel, at: 15, length: 3)
    writeASCII(network, at: 18, length: 2)

    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let comps = cal.dateComponents([.year, .hour, .minute, .second, .nanosecond], from: startTime)
    let doy = cal.ordinality(of: .day, in: .year, for: startTime) ?? 1
    writeU16(UInt16(comps.year ?? 2026), at: 20)
    writeU16(UInt16(doy), at: 22)
    buffer[24] = UInt8(comps.hour ?? 0)
    buffer[25] = UInt8(comps.minute ?? 0)
    buffer[26] = UInt8(comps.second ?? 0)
    writeU16(UInt16(min(9999, max(0, (comps.nanosecond ?? 0) / 100_000))), at: 28)
    writeU16(UInt16(samples.count), at: 30)
    writeU16(UInt16(bitPattern: Int16(sampleRate.rounded())), at: 32)
    writeU16(1, at: 34)
    buffer[39] = 1
    writeU16(64, at: 44)
    writeU16(48, at: 46)
    writeU16(1000, at: 48)
    buffer[52] = MiniSEEDEncoding.steim1.rawValue
    buffer[53] = 1
    buffer[54] = 9

    var diffs: [Int32] = [0]
    for i in 1..<samples.count { diffs.append(samples[i] &- samples[i - 1]) }
    var diffIdx = 0
    for frame in 0..<7 {
        let base = 64 + frame * 64
        var ctrl: UInt32 = 0
        if frame == 0 {
            writeU32(UInt32(bitPattern: samples[0]), at: base + 4)
            writeU32(UInt32(bitPattern: samples[samples.count - 1]), at: base + 8)
        }
        for w in (frame == 0 ? 3 : 1)..<16 {
            guard diffIdx < diffs.count else { break }
            let nibble: UInt32
            let wordVal: UInt32
            if diffIdx + 3 < diffs.count, diffs[diffIdx..<(diffIdx + 4)].allSatisfy({ $0 >= -128 && $0 <= 127 }) {
                nibble = 1
                wordVal = (UInt32(UInt8(bitPattern: Int8(diffs[diffIdx]))) << 24) |
                          (UInt32(UInt8(bitPattern: Int8(diffs[diffIdx + 1]))) << 16) |
                          (UInt32(UInt8(bitPattern: Int8(diffs[diffIdx + 2]))) << 8) |
                          UInt32(UInt8(bitPattern: Int8(diffs[diffIdx + 3])))
                diffIdx += 4
            } else if diffIdx + 1 < diffs.count, diffs[diffIdx..<(diffIdx + 2)].allSatisfy({ $0 >= -32768 && $0 <= 32767 }) {
                nibble = 2
                wordVal = (UInt32(UInt16(bitPattern: Int16(diffs[diffIdx]))) << 16) |
                          UInt32(UInt16(bitPattern: Int16(diffs[diffIdx + 1])))
                diffIdx += 2
            } else {
                nibble = 3
                wordVal = UInt32(bitPattern: diffs[diffIdx])
                diffIdx += 1
            }
            ctrl |= (nibble << ((15 - w) * 2))
            writeU32(wordVal, at: base + w * 4)
        }
        writeU32(ctrl, at: base)
        if diffIdx >= diffs.count { break }
    }
    return buffer
}

func testSteim1RoundTrip() throws {
    let samples: [Int32] = [
        100, 105, 102, 98, 110,
        5000, -4500, 12000, -10000,
        150_000, -250_000, 1000, 1001
    ]
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    let data = encodeSteim1TestRecord(
        sequence: 42,
        network: "IU",
        station: "ANMO",
        location: "00",
        channel: "BHZ",
        startTime: start,
        sampleRate: 20.0,
        samples: samples
    )
    assertEqual(data.count, 512, "miniSEED record size")
    let record = try MiniSEEDParser.parse(data)
    assertEqual(record.sequenceNumber, "000042", "sequence number")
    assertEqual(record.streamID.network, "IU", "network")
    assertEqual(record.streamID.station, "ANMO", "station")
    assertEqual(record.streamID.location, "00", "location")
    assertEqual(record.streamID.channel, "BHZ", "channel")
    assertEqual(record.sampleRate, 20.0, "sampleRate")
    assertEqual(record.encoding, .steim1, "encoding")
    assertEqual(record.samples.map { Int32($0) }, samples, "Steim-1 decoded samples")
    print("PASS: testSteim1RoundTrip")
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
    writeU16BE(5, at: 30)
    writeU16BE(20, at: 32)
    writeU16BE(1, at: 34)
    data[39] = 1
    writeU16BE(64, at: 44)
    writeU16BE(48, at: 46)
    writeU16BE(1000, at: 48)
    writeU16BE(0, at: 50)
    data[52] = MiniSEEDEncoding.steim2.rawValue
    data[53] = 1
    data[54] = 9

    let ctrl: UInt32 = (2 << ((15 - 3) * 2)) | (3 << ((15 - 4) * 2))
    writeU32BE(ctrl, at: 64)
    writeU32BE(UInt32(bitPattern: 1000), at: 68)
    writeU32BE(UInt32(bitPattern: 1005), at: 72)

    let d1: UInt32 = 200 & 0x3FF
    let d2: UInt32 = UInt32(bitPattern: -150) & 0x3FF
    writeU32BE((3 << 30) | (0 << 20) | (d1 << 10) | d2, at: 76)

    let d3: UInt32 = UInt32(bitPattern: -20) & 0x3F
    let d4: UInt32 = UInt32(bitPattern: -25) & 0x3F
    writeU32BE((0 << 30) | (d3 << 24) | (d4 << 18), at: 80)

    let record = try MiniSEEDParser.parse(data)
    assertEqual(record.encoding, .steim2, "Steim-2 encoding")
    assertEqual(record.samples, [1000, 1200, 1050, 1030, 1005], "Steim-2 decoded samples")
    print("PASS: testSteim2Decoding")
}

func testWaveformBufferTrigger() {
    let buffer = WaveformBuffer(retentionSeconds: 600)
    let baseTime = Date(timeIntervalSince1970: 1_700_000_000)
    for pkt in 0..<15 {
        let quietSamples = (0..<20).map { i -> Double in Double(((i + pkt) % 3) - 1) * 5.0 }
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
    assertTrue(buffer.triggerEvents.isEmpty, "no trigger during quiet background")

    let quakeSamples = (0..<40).map { i -> Double in (i % 2 == 0 ? 1.0 : -1.0) * 2500.0 }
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
    assertTrue(stats.isTriggered, "STA/LTA trigger should activate")
    assertTrue(stats.staLtaRatio >= 3.5, "STA/LTA ratio >= 3.5")
    assertTrue(!buffer.triggerEvents.isEmpty, "trigger event recorded")
    print("PASS: testWaveformBufferTrigger")
}

func testPresetSelectorFormatting() {
    let preset = StationPreset.defaults[0]
    assertEqual(preset.selector, "00BHZ.D", "preset selector")
    assertEqual(preset.displayCode, "IU.ANMO.00.BHZ", "preset displayCode")
    print("PASS: testPresetSelectorFormatting")
}

func testStationDatabaseRoundTrip() throws {
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("seismicmon-db-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let db = StationDatabase(directory: tmpDir)
    let sample = [
        SeismicStation(
            network: "IU",
            station: "ANMO",
            location: "00",
            channel: "BHZ",
            name: "Albuquerque, New Mexico, USA",
            latitude: 34.9459,
            longitude: -106.4572
        )
    ]
    db.replaceStations(sample)
    let loaded = db.loadStations()
    assertEqual(loaded.count, 1, "loaded station count")
    assertEqual(loaded[0].name, "Albuquerque, New Mexico, USA", "loaded station name")
    assertEqual(loaded[0].station, "ANMO", "loaded station code")

    let now = Date(timeIntervalSince1970: 1_750_000_000)
    let oldQuake = USGSEarthquake(
        id: "old1",
        magnitude: 2.1,
        place: "Old Event",
        time: now.addingTimeInterval(-90_000), // 25 hours ago
        latitude: 35.0,
        longitude: -120.0,
        depthKm: 10.0,
        url: nil
    )
    let recentQuake = USGSEarthquake(
        id: "new1",
        magnitude: 4.5,
        place: "Recent Event",
        time: now,
        latitude: 36.0,
        longitude: -121.0,
        depthKm: 8.0,
        url: nil
    )
    _ = db.mergeEarthquakes([oldQuake])
    let afterMerge = db.mergeEarthquakes([recentQuake])
    assertEqual(afterMerge.count, 1, "expired >24h quake evicted")
    assertEqual(afterMerge[0].id, "new1", "recent quake retained")
    print("PASS: testStationDatabaseRoundTrip")
}

func testButterworthFilter() {
    let spec = SeismicFilter.recommendedSpec(channel: "BHZ", sampleRate: 20.0)
    var filter = SeismicFilter.StreamingFilter(spec: spec, sampleRate: 20.0)
    let now = Date()
    // Feed a constant DC offset + 2 Hz sine wave; DC should be rejected after settling
    var settledMaxAbs = 0.0
    for i in 0..<400 {
        let t = Double(i) / 20.0
        let val = 10_000.0 + 500.0 * sin(2.0 * .pi * 2.0 * t)
        let out = filter.process(WaveformSample(time: now.addingTimeInterval(t), value: val))
        if i >= 200 {
            settledMaxAbs = max(settledMaxAbs, abs(out.value))
        }
    }
    assertTrue(settledMaxAbs > 200.0 && settledMaxAbs < 700.0, "2 Hz passband preserved and DC rejected (got \(settledMaxAbs))")
    print("PASS: testButterworthFilter")
}

func testSpectrogramPipeline() async {
    let actor = SeismicPipelineActor()
    let now = Date()
    let rate = 20.0
    // 1600 samples at 20 Hz = 80s (>60s fast-flush threshold so buffer populates immediately)
    let samples = (0..<1600).map { i -> Double in
        let t = Double(i) / rate
        return 1000.0 * sin(2.0 * .pi * 2.5 * t)
    }
    let rec = MiniSEEDRecord(
        sequenceNumber: "000001",
        qualityIndicator: "D",
        streamID: StreamID(network: "IU", station: "ANMO", location: "00", channel: "BHZ"),
        startTime: now.addingTimeInterval(-80),
        sampleCount: samples.count,
        sampleRate: rate,
        encoding: .steim1,
        byteOrder: .bigEndian,
        recordLength: 512,
        samples: samples,
        timingQuality: 100
    )
    await actor.enqueue(rec)
    let snap = await actor.snapshot(
        windowSeconds: 60,
        filterMode: .off,
        includeSpectrogram: true,
        spectrogramFFTSize: 128
    )
    assertTrue(!snap.spectrogram.columns.isEmpty, "spectrogram columns populated")
    assertTrue(snap.spectrogram.freqBins > 0, "spectrogram freqBins > 0")
    assertTrue(abs(snap.spectrogram.nyquistHz - 10.0) < 0.01, "Nyquist is 10 Hz for 20 Hz stream")
    print("PASS: testSpectrogramPipeline")
}

func testTravelTimeEstimation() {
    let now = Date()
    let regional = SeismicTravelTime.estimate(
        stationLat: 34.946, stationLon: -106.457,
        quakeLat: 36.0, quakeLon: -120.0,
        originTime: now, depthKm: 10.0
    )
    assertTrue(regional.distanceKm > 1000 && regional.distanceKm < 1500, "regional distance reasonable")
    assertTrue(regional.pTravelSeconds > 0, "P travel time > 0")
    assertTrue((regional.sTravelSeconds ?? 0) > regional.pTravelSeconds, "S arrives after P")

    let antipodal = SeismicTravelTime.estimate(
        stationLat: 35.0, stationLon: -106.0,
        quakeLat: -35.0, quakeLon: 74.0,
        originTime: now, depthKm: 10.0
    )
    assertTrue(antipodal.distanceDegrees > 103.0, "antipodal distance > 103 deg")
    assertTrue(antipodal.sArrival == nil, "S arrival nil in core shadow")
    print("PASS: testTravelTimeEstimation")
}

do {
    try testSteim1RoundTrip()
    try testSteim2Decoding()
    testWaveformBufferTrigger()
    testPresetSelectorFormatting()
    try testStationDatabaseRoundTrip()
    testButterworthFilter()
    await testSpectrogramPipeline()
    testTravelTimeEstimation()
    print("ALL 8 VERIFICATION TESTS PASSED")
} catch {
    fputs("FAIL: \(error)\n", stderr)
    exit(1)
}
