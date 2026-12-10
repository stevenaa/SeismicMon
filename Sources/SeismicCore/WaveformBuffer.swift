import Foundation

public struct WaveformSample: Sendable {
    public let time: Date
    public let value: Double

    public init(time: Date, value: Double) {
        self.time = time
        self.value = value
    }
}

public struct SeismicTriggerEvent: Identifiable, Sendable {
    public let id = UUID()
    public let startTime: Date
    public var peakRatio: Double
    public var peakAmplitude: Double

    public init(startTime: Date, peakRatio: Double, peakAmplitude: Double) {
        self.startTime = startTime
        self.peakRatio = peakRatio
        self.peakAmplitude = peakAmplitude
    }
}

public struct WaveformStats: Sendable {
    public let sampleCount: Int
    public let latestValue: Double
    public let minValue: Double
    public let maxValue: Double
    public let meanValue: Double
    public let rmsValue: Double
    public let staLtaRatio: Double
    public let isTriggered: Bool

    public var peakToPeak: Double { maxValue - minValue }

    public static let empty = WaveformStats(
        sampleCount: 0,
        latestValue: 0,
        minValue: 0,
        maxValue: 0,
        meanValue: 0,
        rmsValue: 0,
        staLtaRatio: 1.0,
        isTriggered: false
    )
}

/// Time-windowed sample buffer with real-time statistics and STA/LTA event trigger detection.
public final class WaveformBuffer: @unchecked Sendable {
    public private(set) var samples: [WaveformSample] = []
    private var headIndex: Int = 0
    public private(set) var triggerEvents: [SeismicTriggerEvent] = []
    public var retentionSeconds: TimeInterval

    // Recursive STA/LTA state
    private var runningMean: Double = 0
    private var sta: Double = 0
    private var lta: Double = 0
    private var isTriggered: Bool = false
    private var activeTriggerIndex: Int?

    public let staTriggerThreshold: Double = 3.5
    public let staDetriggerThreshold: Double = 1.8

    public var activeSampleCount: Int {
        max(0, samples.count - headIndex)
    }

    public func activeSamples() -> [WaveformSample] {
        guard headIndex < samples.count else { return [] }
        return Array(samples[headIndex...])
    }

    public var bufferedSpanSeconds: TimeInterval {
        let count = samples.count - headIndex
        guard count >= 2, let newest = samples.last?.time else { return 0 }
        let oldest = samples[headIndex].time
        return min(retentionSeconds, max(0, newest.timeIntervalSince(oldest)))
    }

    public init(retentionSeconds: TimeInterval = 600) {
        self.retentionSeconds = retentionSeconds
    }

    public func clear() {
        samples.removeAll()
        headIndex = 0
        triggerEvents.removeAll()
        runningMean = 0
        sta = 0
        lta = 0
        isTriggered = false
        activeTriggerIndex = nil
    }

    public func append(record: MiniSEEDRecord) {
        guard !record.samples.isEmpty else { return }
        let dt = record.sampleRate > 0 ? (1.0 / record.sampleRate) : 0.05
        let rate = record.sampleRate > 0 ? record.sampleRate : 20.0
        var batch: [WaveformSample] = []
        batch.reserveCapacity(record.samples.count)
        for (idx, val) in record.samples.enumerated() {
            batch.append(WaveformSample(time: record.startTime.addingTimeInterval(Double(idx) * dt), value: val))
        }
        append(samples: batch, sampleRate: rate)
    }

    public func append(samples newSamples: [WaveformSample], sampleRate: Double) {
        guard !newSamples.isEmpty else { return }
        let rate = sampleRate > 0 ? sampleRate : 20.0

        // Exponential decay constants for ~1s STA and ~30s LTA
        let alphaSTA = min(1.0, 1.0 / max(1.0, rate * 1.0))
        let alphaLTA = min(1.0, 1.0 / max(1.0, rate * 30.0))
        let alphaMean = min(1.0, 1.0 / max(1.0, rate * 60.0))

        for sample in newSamples {
            let t = sample.time
            let val = sample.value
            samples.append(sample)

            // Update DC estimate & STA/LTA
            if samples.count - headIndex == 1 {
                runningMean = val
                sta = 1.0
                lta = 1.0
            } else {
                runningMean += alphaMean * (val - runningMean)
                let absDemeaned = abs(val - runningMean)
                sta += alphaSTA * (absDemeaned - sta)
                lta += alphaLTA * (absDemeaned - lta)

                let ratio = lta > 1e-6 ? (sta / lta) : 1.0
                if !isTriggered && ratio >= staTriggerThreshold && (samples.count - headIndex) > Int(rate * 5) {
                    isTriggered = true
                    let event = SeismicTriggerEvent(startTime: t, peakRatio: ratio, peakAmplitude: absDemeaned)
                    triggerEvents.insert(event, at: 0)
                    if triggerEvents.count > 50 {
                        triggerEvents.removeLast()
                    }
                    activeTriggerIndex = 0
                } else if isTriggered {
                    if let activeIdx = activeTriggerIndex, activeIdx < triggerEvents.count {
                        triggerEvents[activeIdx].peakRatio = max(triggerEvents[activeIdx].peakRatio, ratio)
                        triggerEvents[activeIdx].peakAmplitude = max(triggerEvents[activeIdx].peakAmplitude, absDemeaned)
                    }
                    if ratio <= staDetriggerThreshold {
                        isTriggered = false
                        activeTriggerIndex = nil
                    }
                }
            }
        }

        // Evict samples older than retention window using O(log N) binary search + amortized compaction
        if let newest = samples.last?.time {
            let cutoff = newest.addingTimeInterval(-retentionSeconds)
            let firstValid = lowerBoundIndex(for: cutoff)
            if firstValid > headIndex {
                headIndex = firstValid
            }
            if headIndex >= 8192 {
                samples.removeFirst(headIndex)
                headIndex = 0
            }
        }
    }

    public var activeSamplesSlice: ArraySlice<WaveformSample> {
        samples[headIndex...]
    }

    private func lowerBoundIndex(for cutoff: Date) -> Int {
        var lo = headIndex
        var hi = samples.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if samples[mid].time < cutoff {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    public func samplesSlice(inWindow seconds: TimeInterval) -> ArraySlice<WaveformSample> {
        guard headIndex < samples.count, let newest = samples.last?.time else {
            return samples[0..<0]
        }
        let cutoff = newest.addingTimeInterval(-seconds)
        let idx = lowerBoundIndex(for: cutoff)
        return idx < samples.count ? samples[idx...] : samples[0..<0]
    }

    public func samples(inWindow seconds: TimeInterval) -> [WaveformSample] {
        Array(samplesSlice(inWindow: seconds))
    }

    public var triggerStatus: (staLtaRatio: Double, isTriggered: Bool) {
        let ratio = lta > 1e-6 ? (sta / lta) : 1.0
        return (ratio, isTriggered)
    }

    public func stats(inWindow seconds: TimeInterval) -> WaveformStats {
        let windowSamples = samplesSlice(inWindow: seconds)
        guard !windowSamples.isEmpty else { return .empty }

        var minV = Double.infinity
        var maxV = -Double.infinity
        var sum = 0.0
        for s in windowSamples {
            if s.value < minV { minV = s.value }
            if s.value > maxV { maxV = s.value }
            sum += s.value
        }
        let mean = sum / Double(windowSamples.count)

        var sqSum = 0.0
        for s in windowSamples {
            let d = s.value - mean
            sqSum += d * d
        }
        let rms = sqrt(sqSum / Double(windowSamples.count))
        let ratio = lta > 1e-6 ? (sta / lta) : 1.0

        return WaveformStats(
            sampleCount: windowSamples.count,
            latestValue: windowSamples.last?.value ?? 0,
            minValue: minV,
            maxValue: maxV,
            meanValue: mean,
            rmsValue: rms,
            staLtaRatio: ratio,
            isTriggered: isTriggered
        )
    }
}
