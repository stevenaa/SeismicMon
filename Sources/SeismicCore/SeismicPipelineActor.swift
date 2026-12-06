import Foundation

/// Lightweight UI-ready snapshot produced on a background thread.
public struct WaveformSnapshot: Sendable {
    public let samples: [WaveformSample]
    public let stats: WaveformStats
    public let triggerEvents: [SeismicTriggerEvent]
    public let sampleRate: Double
    public let encodingName: String
    public let latencySeconds: Double
    public let packetCount: Int

    public static let empty = WaveformSnapshot(
        samples: [],
        stats: .empty,
        triggerEvents: [],
        sampleRate: 0,
        encodingName: "—",
        latencySeconds: 0,
        packetCount: 0
    )
}

/// Background actor that owns the WaveformBuffer, paces incoming packet samples
/// for smooth continuous scrolling, computes STA/LTA + RMS stats, and decimates
/// visible samples off the main thread.
public actor SeismicPipelineActor {
    private let buffer = WaveformBuffer(retentionSeconds: 900)
    private var packetCount: Int = 0
    private var sampleRate: Double = 20.0
    private var encodingName: String = "—"
    private var latencySeconds: Double = 0

    // Playout queue for smooth continuous sample-by-sample streaming at 1x drum-recorder speed
    private var pendingSamples: [WaveformSample] = []
    private var pendingHead: Int = 0
    private var fractionalSampleAccumulator: Double = 0
    private var lastPlayoutTick: ContinuousClock.Instant?

    public init() {}

    public func reset() {
        buffer.clear()
        pendingSamples.removeAll()
        pendingHead = 0
        fractionalSampleAccumulator = 0
        lastPlayoutTick = nil
        packetCount = 0
        sampleRate = 20.0
        encodingName = "—"
        latencySeconds = 0
    }

    public func enqueue(_ record: MiniSEEDRecord) {
        packetCount += 1
        if record.sampleRate > 0 {
            sampleRate = record.sampleRate
        }
        encodingName = record.encoding.description
        latencySeconds = max(0, Date().timeIntervalSince(record.endTime))

        guard !record.samples.isEmpty else { return }
        let dt = sampleRate > 0 ? (1.0 / sampleRate) : 0.05
        pendingSamples.reserveCapacity(pendingSamples.count + record.samples.count)
        for (idx, val) in record.samples.enumerated() {
            let t = record.startTime.addingTimeInterval(Double(idx) * dt)
            pendingSamples.append(WaveformSample(time: t, value: val))
        }
    }

    /// Drains samples from the playout queue at the requested speed multiplier (<= 0 drains immediately).
    public func tickPlayout(speedMultiplier userSpeed: Double = 1.0, windowSeconds: TimeInterval, maxDisplayPoints: Int = 2048) -> WaveformSnapshot? {
        let now = ContinuousClock.now
        let elapsed: TimeInterval
        if let prev = lastPlayoutTick {
            let dur = now - prev
            elapsed = min(0.25, Double(dur.components.seconds) + Double(dur.components.attoseconds) * 1e-18)
        } else {
            elapsed = 1.0 / 30.0
        }
        lastPlayoutTick = now

        let available = pendingSamples.count - pendingHead
        guard available > 0 else { return nil }

        let releaseCount: Int
        if userSpeed <= 0 {
            releaseCount = available
            fractionalSampleAccumulator = 0
        } else {
            let bufferedSeconds = Double(available) / max(1.0, sampleRate)
            var effectiveSpeed = userSpeed
            if userSpeed == 1.0 {
                if bufferedSeconds > 60.0 {
                    effectiveSpeed = 1.5
                } else if bufferedSeconds > 25.0 {
                    effectiveSpeed = 1.1
                }
            } else if userSpeed > 1.0 {
                // Smoothly taper down to 1.0x near the end of the buffer so playback never runs dry and stop-starts.
                if bufferedSeconds <= 1.0 {
                    effectiveSpeed = 1.0
                } else if bufferedSeconds < 3.0 {
                    let t = (bufferedSeconds - 1.0) / 2.0
                    effectiveSpeed = 1.0 + t * (userSpeed - 1.0)
                }
            }

            fractionalSampleAccumulator += sampleRate * elapsed * effectiveSpeed
            let wholeSamples = Int(fractionalSampleAccumulator)
            guard wholeSamples >= 1 else { return nil }
            fractionalSampleAccumulator -= Double(wholeSamples)
            releaseCount = min(available, wholeSamples)
        }
        let endIdx = pendingHead + releaseCount
        let slice = Array(pendingSamples[pendingHead..<endIdx])
        pendingHead = endIdx

        if pendingHead >= pendingSamples.count {
            pendingSamples.removeAll(keepingCapacity: true)
            pendingHead = 0
        } else if pendingHead > 2048 {
            pendingSamples.removeFirst(pendingHead)
            pendingHead = 0
        }

        buffer.append(samples: slice, sampleRate: sampleRate)
        return snapshot(windowSeconds: windowSeconds, maxDisplayPoints: maxDisplayPoints)
    }

    public func snapshot(windowSeconds: TimeInterval, maxDisplayPoints: Int = 2048) -> WaveformSnapshot {
        let raw = buffer.samplesSlice(inWindow: windowSeconds)
        let stats = buffer.stats(inWindow: windowSeconds)
        let triggers = buffer.triggerEvents

        let displaySamples: [WaveformSample]
        if raw.count > maxDisplayPoints && maxDisplayPoints >= 4 {
            // Min/max envelope decimation off the main thread
            let bucketCount = maxDisplayPoints / 2
            let strideSize = Double(raw.count) / Double(bucketCount)
            var decimated: [WaveformSample] = []
            decimated.reserveCapacity(bucketCount * 2)
            let base = raw.startIndex

            for b in 0..<bucketCount {
                let start = base + Int(Double(b) * strideSize)
                let end = min(raw.endIndex, base + Int(Double(b + 1) * strideSize))
                guard start < end else { continue }
                var minS = raw[start]
                var maxS = raw[start]
                var i = start + 1
                while i < end {
                    let s = raw[i]
                    if s.value < minS.value { minS = s }
                    if s.value > maxS.value { maxS = s }
                    i += 1
                }
                if minS.time <= maxS.time {
                    decimated.append(minS)
                    if maxS.time != minS.time { decimated.append(maxS) }
                } else {
                    decimated.append(maxS)
                    decimated.append(minS)
                }
            }
            displaySamples = decimated
        } else {
            displaySamples = Array(raw)
        }

        return WaveformSnapshot(
            samples: displaySamples,
            stats: stats,
            triggerEvents: triggers,
            sampleRate: sampleRate,
            encodingName: encodingName,
            latencySeconds: latencySeconds,
            packetCount: packetCount
        )
    }
}
