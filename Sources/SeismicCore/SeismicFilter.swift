import Foundation

public enum SeismicFilterMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "Auto"
    case off = "Off"
    case highPass05 = "HP 0.5 Hz"
    case bandpassBroadband = "BP 0.5–5 Hz"
    case bandpassShortPeriod = "BP 0.7–12 Hz"
    case lowPass5 = "LP 5 Hz"

    public var id: String { rawValue }
}

/// 2nd-order Butterworth biquad IIR filter for seismic waveforms.
public enum SeismicFilter {

    public struct Spec: Sendable, Equatable {
        public let highPassHz: Double?
        public let lowPassHz: Double?
        public let label: String

        public static let none = Spec(highPassHz: nil, lowPassHz: nil, label: "Off")
    }

    /// Selects the recommended seismic filter based on SEED channel code and sample rate.
    public static func recommendedSpec(channel: String, sampleRate: Double) -> Spec {
        let ch = channel.uppercased()
        let rate = sampleRate > 0 ? sampleRate : 20.0

        if ch.hasPrefix("L") || ch.hasPrefix("V") || ch.hasPrefix("U") || rate < 10.0 {
            // Long-period / VLP: preserve teleseismic surface waves (0.03-0.1 Hz), remove drift
            return Spec(highPassHz: 0.02, lowPassHz: nil, label: "HP 0.02 Hz")
        } else if ch.hasPrefix("H") || ch.hasPrefix("E") || ch.hasPrefix("S") || rate >= 80.0 {
            // High-broadband / Short-period: isolate local/regional P & S waves
            let lp = min(12.0, rate * 0.42)
            return Spec(highPassHz: 0.7, lowPassHz: lp, label: "BP 0.7–\(Int(lp)) Hz")
        } else {
            // Broadband (BHZ, etc.): remove 0.1-0.3 Hz microseism sway
            let lp = min(5.0, rate * 0.42)
            return Spec(highPassHz: 0.5, lowPassHz: lp, label: "BP 0.5–\(Int(lp)) Hz")
        }
    }

    public static func resolveSpec(mode: SeismicFilterMode, channel: String, sampleRate: Double) -> Spec {
        let rate = sampleRate > 0 ? sampleRate : 20.0
        switch mode {
        case .auto:
            return recommendedSpec(channel: channel, sampleRate: rate)
        case .off:
            return .none
        case .highPass05:
            return Spec(highPassHz: min(0.5, rate * 0.4), lowPassHz: nil, label: "HP 0.5 Hz")
        case .bandpassBroadband:
            let lp = min(5.0, rate * 0.42)
            return Spec(highPassHz: min(0.5, lp * 0.5), lowPassHz: lp, label: "BP 0.5–\(Int(lp)) Hz")
        case .bandpassShortPeriod:
            let lp = min(12.0, rate * 0.42)
            return Spec(highPassHz: min(0.7, lp * 0.5), lowPassHz: lp, label: "BP 0.7–\(Int(lp)) Hz")
        case .lowPass5:
            let lp = min(5.0, rate * 0.42)
            return Spec(highPassHz: nil, lowPassHz: lp, label: "LP \(Int(lp)) Hz")
        }
    }

    /// Applies the resolved Butterworth high-pass / low-pass filter to a sample slice.
    public static func apply(
        _ samples: ArraySlice<WaveformSample>,
        spec: Spec,
        sampleRate: Double
    ) -> [WaveformSample] {
        guard !samples.isEmpty, (spec.highPassHz != nil || spec.lowPassHz != nil), sampleRate > 0 else {
            return Array(samples)
        }

        var values = samples.map(\.value)
        // Remove initial DC baseline before IIR to prevent edge transient
        let firstVal = values[0]
        for i in 0..<values.count {
            values[i] -= firstVal
        }

        if let hp = spec.highPassHz, hp > 0, hp < sampleRate * 0.48 {
            values = butterworthBiquad(values, cutoffHz: hp, sampleRate: sampleRate, highPass: true)
        }
        if let lp = spec.lowPassHz, lp > 0, lp < sampleRate * 0.48 {
            values = butterworthBiquad(values, cutoffHz: lp, sampleRate: sampleRate, highPass: false)
        }

        var out: [WaveformSample] = []
        out.reserveCapacity(values.count)
        for (idx, s) in samples.enumerated() {
            out.append(WaveformSample(time: s.time, value: values[idx]))
        }
        return out
    }

    private static func butterworthBiquad(
        _ input: [Double],
        cutoffHz: Double,
        sampleRate: Double,
        highPass: Bool
    ) -> [Double] {
        let omega = 2.0 * Double.pi * cutoffHz / sampleRate
        let sinW = sin(omega)
        let cosW = cos(omega)
        let alpha = sinW / sqrt(2.0) // Q = 1/sqrt(2) for 2nd-order Butterworth

        let b0: Double
        let b1: Double
        let b2: Double
        if highPass {
            b0 = (1.0 + cosW) / 2.0
            b1 = -(1.0 + cosW)
            b2 = (1.0 + cosW) / 2.0
        } else {
            b0 = (1.0 - cosW) / 2.0
            b1 = 1.0 - cosW
            b2 = (1.0 - cosW) / 2.0
        }
        let a0 = 1.0 + alpha
        let a1 = -2.0 * cosW
        let a2 = 1.0 - alpha

        let nb0 = b0 / a0
        let nb1 = b1 / a0
        let nb2 = b2 / a0
        let na1 = a1 / a0
        let na2 = a2 / a0

        var output = [Double](repeating: 0, count: input.count)
        var x1 = 0.0, x2 = 0.0
        var y1 = 0.0, y2 = 0.0

        for i in 0..<input.count {
            let x0 = input[i]
            let y0 = nb0 * x0 + nb1 * x1 + nb2 * x2 - na1 * y1 - na2 * y2
            output[i] = y0
            x2 = x1
            x1 = x0
            y2 = y1
            y1 = y0
        }
        return output
    }

    /// Persistent 2nd-order Butterworth biquad stage for O(1) per-sample streaming filtering.
    public struct StreamingBiquadStage: Sendable {
        private let nb0: Double
        private let nb1: Double
        private let nb2: Double
        private let na1: Double
        private let na2: Double
        private var x1: Double = 0
        private var x2: Double = 0
        private var y1: Double = 0
        private var y2: Double = 0

        public init(cutoffHz: Double, sampleRate: Double, highPass: Bool) {
            let omega = 2.0 * Double.pi * cutoffHz / sampleRate
            let sinW = sin(omega)
            let cosW = cos(omega)
            let alpha = sinW / sqrt(2.0)

            let b0: Double
            let b1: Double
            let b2: Double
            if highPass {
                b0 = (1.0 + cosW) / 2.0
                b1 = -(1.0 + cosW)
                b2 = (1.0 + cosW) / 2.0
            } else {
                b0 = (1.0 - cosW) / 2.0
                b1 = 1.0 - cosW
                b2 = (1.0 - cosW) / 2.0
            }
            let a0 = 1.0 + alpha
            let a1 = -2.0 * cosW
            let a2 = 1.0 - alpha

            self.nb0 = b0 / a0
            self.nb1 = b1 / a0
            self.nb2 = b2 / a0
            self.na1 = a1 / a0
            self.na2 = a2 / a0
        }

        @inline(__always)
        public mutating func process(_ x0: Double) -> Double {
            let y0 = nb0 * x0 + nb1 * x1 + nb2 * x2 - na1 * y1 - na2 * y2
            x2 = x1
            x1 = x0
            y2 = y1
            y1 = y0
            return y0
        }
    }

    /// Stateful incremental Butterworth filter for real-time sample-by-sample streaming.
    public struct StreamingFilter: Sendable {
        public private(set) var spec: Spec
        public private(set) var sampleRate: Double
        private var dcBaseline: Double?
        private var hpStage: StreamingBiquadStage?
        private var lpStage: StreamingBiquadStage?

        public init(spec: Spec = .none, sampleRate: Double = 20.0) {
            self.spec = spec
            self.sampleRate = sampleRate
            configureStages()
        }

        public mutating func configure(spec: Spec, sampleRate: Double) {
            self.spec = spec
            self.sampleRate = sampleRate
            self.dcBaseline = nil
            configureStages()
        }

        public mutating func reset() {
            self.dcBaseline = nil
            configureStages()
        }

        private mutating func configureStages() {
            let rate = sampleRate > 0 ? sampleRate : 20.0
            if let hp = spec.highPassHz, hp > 0, hp < rate * 0.48 {
                hpStage = StreamingBiquadStage(cutoffHz: hp, sampleRate: rate, highPass: true)
            } else {
                hpStage = nil
            }
            if let lp = spec.lowPassHz, lp > 0, lp < rate * 0.48 {
                lpStage = StreamingBiquadStage(cutoffHz: lp, sampleRate: rate, highPass: false)
            } else {
                lpStage = nil
            }
        }

        @inline(__always)
        public mutating func process(_ sample: WaveformSample) -> WaveformSample {
            guard hpStage != nil || lpStage != nil else { return sample }
            if dcBaseline == nil {
                dcBaseline = sample.value
            }
            var v = sample.value - (dcBaseline ?? 0.0)
            if hpStage != nil {
                v = hpStage!.process(v)
            }
            if lpStage != nil {
                v = lpStage!.process(v)
            }
            return WaveformSample(time: sample.time, value: v)
        }
    }
}
