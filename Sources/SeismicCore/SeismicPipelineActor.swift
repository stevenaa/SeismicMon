import Accelerate
import Foundation

/// 2D time-frequency STFT spectrogram matrix computed off the main thread.
public struct SpectrogramData: Sendable {
    /// Column-major [timeCol][freqBin] normalized 0.0...1.0 (nil column = no data at that time)
    public let columns: [[Float]?]
    public let freqBins: Int
    public let nyquistHz: Double
    public let startTime: Date
    public let endTime: Date

    public static let empty = SpectrogramData(
        columns: [],
        freqBins: 0,
        nyquistHz: 10.0,
        startTime: Date(),
        endTime: Date()
    )
}

/// Lightweight UI-ready snapshot produced on a background thread.
public struct WaveformSnapshot: Sendable {
    public let samples: [WaveformSample]
    public let stats: WaveformStats
    public let triggerEvents: [SeismicTriggerEvent]
    public let spectrogram: SpectrogramData
    public let activeFilterLabel: String
    public let sampleRate: Double
    public let encodingName: String
    public let latencySeconds: Double
    public let packetCount: Int
    public let bufferedSamples: Int
    public let bufferedSeconds: TimeInterval
    public let bufferRetentionSeconds: TimeInterval

    public static let empty = WaveformSnapshot(
        samples: [],
        stats: .empty,
        triggerEvents: [],
        spectrogram: .empty,
        activeFilterLabel: "Off",
        sampleRate: 0,
        encodingName: "—",
        latencySeconds: 0,
        packetCount: 0,
        bufferedSamples: 0,
        bufferedSeconds: 0,
        bufferRetentionSeconds: 600
    )
}

/// Background actor that owns the WaveformBuffer, paces incoming packet samples
/// for smooth continuous scrolling, computes STA/LTA + RMS stats, and decimates
/// visible samples off the main thread.
public actor SeismicPipelineActor {
    private let buffer = WaveformBuffer(retentionSeconds: 600)
    private let filteredBuffer = WaveformBuffer(retentionSeconds: 600)
    private var streamingFilter = SeismicFilter.StreamingFilter(spec: .none, sampleRate: 20.0)
    private var hasInitializedFilter = false
    private var packetCount: Int = 0
    private var sampleRate: Double = 20.0
    private var channelCode: String = "BHZ"
    private var encodingName: String = "—"
    private var latencySeconds: Double = 0

    // Playout queue for smooth continuous sample-by-sample streaming at 1x drum-recorder speed
    private var pendingSamples: [WaveformSample] = []
    private var pendingHead: Int = 0
    private var fractionalSampleAccumulator: Double = 0
    private var lastPlayoutTick: ContinuousClock.Instant?
    private var lastSpectrogramCompute: ContinuousClock.Instant = .now - .seconds(1)
    private var cachedSpectrogram: SpectrogramData = .empty
    private var cachedSpectrogramWindow: TimeInterval = 0
    private var cachedSpectrogramFFT: Int = 0
    private var cachedSpectrogramAutoScale: Bool = true
    private var cachedSpectrogramSensitivity: Double = 0.0
    private var cachedSpectrogramFilterLabel: String = ""

    public init() {}

    public func retainedSamples() -> [WaveformSample] {
        buffer.activeSamples()
    }

    public func reset() {
        buffer.clear()
        filteredBuffer.clear()
        streamingFilter.reset()
        hasInitializedFilter = false
        pendingSamples.removeAll()
        pendingHead = 0
        fractionalSampleAccumulator = 0
        lastPlayoutTick = nil
        cachedSpectrogram = .empty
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
        if !record.streamID.channel.isEmpty {
            channelCode = record.streamID.channel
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

        // Cap pending playout queue at 60 seconds by fast-flushing older excess directly into the buffers.
        let maxPendingSamples = Int(max(1.0, sampleRate) * 60.0)
        let available = pendingSamples.count - pendingHead
        if available > maxPendingSamples {
            let excessCount = available - maxPendingSamples
            let endIdx = pendingHead + excessCount
            let excessSlice = pendingSamples[pendingHead..<endIdx]
            pendingHead = endIdx
            buffer.append(samples: Array(excessSlice), sampleRate: sampleRate)
            if hasInitializedFilter {
                if streamingFilter.spec.highPassHz != nil || streamingFilter.spec.lowPassHz != nil {
                    var filteredBatch: [WaveformSample] = []
                    filteredBatch.reserveCapacity(excessSlice.count)
                    for s in excessSlice {
                        filteredBatch.append(streamingFilter.process(s))
                    }
                    filteredBuffer.append(samples: filteredBatch, sampleRate: sampleRate)
                } else {
                    filteredBuffer.append(samples: Array(excessSlice), sampleRate: sampleRate)
                }
            }
            if pendingHead > 2048 {
                pendingSamples.removeFirst(pendingHead)
                pendingHead = 0
            }
        }
    }

    /// Drains samples from the playout queue at the requested speed multiplier (<= 0 drains immediately).
    public func tickPlayout(
        speedMultiplier userSpeed: Double = 1.0,
        windowSeconds: TimeInterval,
        filterMode: SeismicFilterMode = .auto,
        includeSpectrogram: Bool = false,
        spectrogramFFTSize: Int = 128,
        spectrogramAutoScale: Bool = true,
        spectrogramSensitivity: Double = 0.0,
        maxDisplayPoints: Int = 2048
    ) -> WaveformSnapshot? {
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
                if bufferedSeconds > 20.0 {
                    effectiveSpeed = min(1.5, 1.0 + (bufferedSeconds - 20.0) * 0.012)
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

        let resolvedSpec = SeismicFilter.resolveSpec(mode: filterMode, channel: channelCode, sampleRate: sampleRate)
        if !hasInitializedFilter || streamingFilter.spec != resolvedSpec || streamingFilter.sampleRate != sampleRate {
            rebuildFilteredBuffer(spec: resolvedSpec)
        } else if resolvedSpec.highPassHz != nil || resolvedSpec.lowPassHz != nil {
            var filteredBatch: [WaveformSample] = []
            filteredBatch.reserveCapacity(slice.count)
            for s in slice {
                filteredBatch.append(streamingFilter.process(s))
            }
            filteredBuffer.append(samples: filteredBatch, sampleRate: sampleRate)
        } else {
            filteredBuffer.append(samples: slice, sampleRate: sampleRate)
        }

        return snapshot(
            windowSeconds: windowSeconds,
            filterMode: filterMode,
            includeSpectrogram: includeSpectrogram,
            spectrogramFFTSize: spectrogramFFTSize,
            spectrogramAutoScale: spectrogramAutoScale,
            spectrogramSensitivity: spectrogramSensitivity,
            maxDisplayPoints: maxDisplayPoints
        )
    }

    private func rebuildFilteredBuffer(spec: SeismicFilter.Spec) {
        hasInitializedFilter = true
        streamingFilter.configure(spec: spec, sampleRate: sampleRate)
        filteredBuffer.clear()
        let allRaw = buffer.activeSamplesSlice
        guard !allRaw.isEmpty else { return }
        if spec.highPassHz != nil || spec.lowPassHz != nil {
            var out: [WaveformSample] = []
            out.reserveCapacity(allRaw.count)
            for s in allRaw {
                out.append(streamingFilter.process(s))
            }
            filteredBuffer.append(samples: out, sampleRate: sampleRate)
        } else {
            filteredBuffer.append(samples: Array(allRaw), sampleRate: sampleRate)
        }
    }

    public func snapshot(
        windowSeconds: TimeInterval,
        filterMode: SeismicFilterMode = .auto,
        includeSpectrogram: Bool = false,
        spectrogramFFTSize: Int = 128,
        spectrogramAutoScale: Bool = true,
        spectrogramSensitivity: Double = 0.0,
        maxDisplayPoints: Int = 2048
    ) -> WaveformSnapshot {
        let filterSpec = SeismicFilter.resolveSpec(mode: filterMode, channel: channelCode, sampleRate: sampleRate)
        if !hasInitializedFilter || streamingFilter.spec != filterSpec || streamingFilter.sampleRate != sampleRate {
            rebuildFilteredBuffer(spec: filterSpec)
        }

        let filteredSamples = filteredBuffer.samplesSlice(inWindow: windowSeconds)
        let trigStatus = buffer.triggerStatus
        let stats = computeStats(for: filteredSamples, staLtaRatio: trigStatus.staLtaRatio, isTriggered: trigStatus.isTriggered)
        let triggers = buffer.triggerEvents

        let displaySamples: [WaveformSample]
        if filteredSamples.count > maxDisplayPoints && maxDisplayPoints >= 4, windowSeconds > 0 {
            // Time-anchored min/max decimation: bucket by absolute UTC time so buckets never shift as samples scroll off the left edge.
            let bucketCount = maxDisplayPoints / 2
            let bucketDuration = windowSeconds / Double(bucketCount)
            var decimated: [WaveformSample] = []
            decimated.reserveCapacity(bucketCount * 2)

            var currentBucket: Int64?
            var minS = filteredSamples[filteredSamples.startIndex]
            var maxS = minS

            func flushBucket() {
                if minS.time <= maxS.time {
                    decimated.append(minS)
                    if maxS.time != minS.time { decimated.append(maxS) }
                } else {
                    decimated.append(maxS)
                    decimated.append(minS)
                }
            }

            for s in filteredSamples {
                let b = Int64(floor(s.time.timeIntervalSinceReferenceDate / bucketDuration))
                if let active = currentBucket {
                    if b == active {
                        if s.value < minS.value { minS = s }
                        if s.value > maxS.value { maxS = s }
                    } else {
                        flushBucket()
                        currentBucket = b
                        minS = s
                        maxS = s
                    }
                } else {
                    currentBucket = b
                    minS = s
                    maxS = s
                }
            }
            if currentBucket != nil {
                flushBucket()
            }
            if let newest = filteredSamples.last, decimated.last?.time != newest.time {
                decimated.append(newest)
            }
            displaySamples = decimated
        } else {
            displaySamples = Array(filteredSamples)
        }

        let spec: SpectrogramData
        if includeSpectrogram {
            let now = ContinuousClock.now
            let configChanged = (
                cachedSpectrogramWindow != windowSeconds ||
                cachedSpectrogramFFT != spectrogramFFTSize ||
                cachedSpectrogramAutoScale != spectrogramAutoScale ||
                cachedSpectrogramSensitivity != spectrogramSensitivity ||
                cachedSpectrogramFilterLabel != filterSpec.label
            )
            if configChanged || (now - lastSpectrogramCompute >= .milliseconds(250)) {
                spec = computeSpectrogram(
                    from: filteredSamples,
                    windowSeconds: windowSeconds,
                    sampleRate: sampleRate,
                    fftSize: spectrogramFFTSize,
                    autoScale: spectrogramAutoScale,
                    sensitivityDB: spectrogramSensitivity
                )
                cachedSpectrogram = spec
                cachedSpectrogramWindow = windowSeconds
                cachedSpectrogramFFT = spectrogramFFTSize
                cachedSpectrogramAutoScale = spectrogramAutoScale
                cachedSpectrogramSensitivity = spectrogramSensitivity
                cachedSpectrogramFilterLabel = filterSpec.label
                lastSpectrogramCompute = now
            } else {
                spec = cachedSpectrogram
            }
        } else {
            spec = .empty
        }

        return WaveformSnapshot(
            samples: displaySamples,
            stats: stats,
            triggerEvents: triggers,
            spectrogram: spec,
            activeFilterLabel: filterSpec.label,
            sampleRate: sampleRate,
            encodingName: encodingName,
            latencySeconds: latencySeconds,
            packetCount: packetCount,
            bufferedSamples: buffer.activeSampleCount,
            bufferedSeconds: buffer.bufferedSpanSeconds,
            bufferRetentionSeconds: buffer.retentionSeconds
        )
    }

    private func computeStats(for samples: ArraySlice<WaveformSample>, staLtaRatio: Double, isTriggered: Bool) -> WaveformStats {
        guard !samples.isEmpty else { return .empty }
        var minV = Double.infinity
        var maxV = -Double.infinity
        var sum = 0.0
        for s in samples {
            if s.value < minV { minV = s.value }
            if s.value > maxV { maxV = s.value }
            sum += s.value
        }
        let mean = sum / Double(samples.count)
        var sqSum = 0.0
        for s in samples {
            let d = s.value - mean
            sqSum += d * d
        }
        let rms = sqrt(sqSum / Double(samples.count))
        return WaveformStats(
            sampleCount: samples.count,
            latestValue: samples.last?.value ?? 0,
            minValue: minV,
            maxValue: maxV,
            meanValue: mean,
            rmsValue: rms,
            staLtaRatio: staLtaRatio,
            isTriggered: isTriggered
        )
    }

    private func computeSpectrogram(
        from raw: ArraySlice<WaveformSample>,
        windowSeconds: TimeInterval,
        sampleRate: Double,
        fftSize requestedFFT: Int,
        autoScale: Bool,
        sensitivityDB: Double
    ) -> SpectrogramData {
        let fftSize = [64, 128, 256, 512, 1024].contains(requestedFFT) ? requestedFFT : 128
        let halfSize = fftSize / 2
        guard raw.count >= fftSize, let endTime = raw.last?.time else { return .empty }

        let startTime = endTime.addingTimeInterval(-windowSeconds)
        let totalCols = 320

        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        let log2n = vDSP_Length(log2(Double(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return .empty
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var rawDBColumns: [[Float]?] = Array(repeating: nil, count: totalCols)
        var real = [Float](repeating: 0, count: halfSize)
        var imag = [Float](repeating: 0, count: halfSize)
        var windowed = [Float](repeating: 0, count: fftSize)
        var mags = [Float](repeating: 0, count: halfSize)
        var allDBValues: [Float] = []
        allDBValues.reserveCapacity(totalCols * halfSize)

        func lowerBound(for target: Date) -> Int {
            var lo = raw.startIndex
            var hi = raw.endIndex
            while lo < hi {
                let mid = (lo + hi) / 2
                if raw[mid].time < target {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            return lo
        }

        let halfWindowDuration = Double(fftSize) / (2.0 * max(1.0, sampleRate))

        for colIdx in 0..<totalCols {
            let frac = (Double(colIdx) + 0.5) / Double(totalCols)
            let colCenterTime = startTime.addingTimeInterval(frac * windowSeconds)
            let winStart = colCenterTime.addingTimeInterval(-halfWindowDuration)
            let idx = lowerBound(for: winStart)
            guard idx + fftSize <= raw.endIndex else { continue }

            let spanSec = raw[idx + fftSize - 1].time.timeIntervalSince(raw[idx].time)
            let expectedSec = Double(fftSize) / max(1.0, sampleRate)
            if spanSec > expectedSec * 2.5 { continue }

            // Local window demean
            var localSum = 0.0
            for k in 0..<fftSize {
                localSum += raw[idx + k].value
            }
            let localMean = localSum / Double(fftSize)

            for k in 0..<fftSize {
                windowed[k] = Float(raw[idx + k].value - localMean) * window[k]
            }

            windowed.withUnsafeBufferPointer { wPtr in
                wPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfSize) { complexPtr in
                    real.withUnsafeMutableBufferPointer { rBuf in
                        imag.withUnsafeMutableBufferPointer { iBuf in
                            var split = DSPSplitComplex(realp: rBuf.baseAddress!, imagp: iBuf.baseAddress!)
                            vDSP_ctoz(complexPtr, 2, &split, 1, vDSP_Length(halfSize))
                            vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                            vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(halfSize))
                        }
                    }
                }
            }

            // Normalize by FFT size so dB levels are consistent across 64..1024 pt
            let normFactor = Float(fftSize * fftSize)
            var col = [Float](repeating: 0, count: halfSize)
            for b in 0..<halfSize {
                let db = 10.0 * log10f(max(mags[b] / normFactor, 1e-8))
                col[b] = db
                allDBValues.append(db)
            }
            rawDBColumns[colIdx] = col
        }

        guard !allDBValues.isEmpty else { return .empty }

        let sens = Float(sensitivityDB)
        let floorDB: Float
        let ceilDB: Float
        if autoScale {
            allDBValues.sort()
            let loIdx = min(allDBValues.count - 1, max(0, Int(Double(allDBValues.count) * 0.15)))
            let hiIdx = min(allDBValues.count - 1, max(0, Int(Double(allDBValues.count) * 0.99)))
            // Positive sensitivity shifts floor/ceiling down so weaker signals become brighter
            floorDB = allDBValues[loIdx] - sens
            ceilDB = max(floorDB + 14.0, allDBValues[hiIdx] - sens * 0.6)
        } else {
            floorDB = 10.0 - sens
            ceilDB = 75.0 - sens
        }

        let span = max(12.0, ceilDB - floorDB)
        let normCols: [[Float]?] = rawDBColumns.map { maybeCol in
            guard let col = maybeCol else { return nil }
            return col.map { min(1.0, max(0.0, ($0 - floorDB) / span)) }
        }

        return SpectrogramData(
            columns: normCols,
            freqBins: halfSize,
            nyquistHz: max(1.0, sampleRate / 2.0),
            startTime: startTime,
            endTime: endTime
        )
    }
}
