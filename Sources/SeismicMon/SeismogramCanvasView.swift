import SwiftUI
import Observation
import SeismicCore

@Observable
private final class SeismogramHoverState {
    var location: CGPoint?
}

struct SeismogramCanvasView: View {
    let samples: [WaveformSample]
    let stats: WaveformStats
    let triggerEvents: [SeismicTriggerEvent]
    let timeWindow: TimeInterval
    let demean: Bool
    let autoScale: Bool
    let manualHalfRange: Double

    private let hoverState = SeismogramHoverState()
    private let insets = NSEdgeInsets(top: 18, left: 68, bottom: 28, right: 16)

    var body: some View {
        GeometryReader { geo in
            ZStack {
                MetalSeismogramView(
                    samples: samples,
                    stats: stats,
                    triggerEvents: triggerEvents,
                    timeWindow: timeWindow,
                    demean: demean,
                    autoScale: autoScale,
                    manualHalfRange: manualHalfRange,
                    plotInsets: insets,
                    viewSize: geo.size
                )

                axisLabelsOverlay(in: geo.size)

                if let hover = hoverState.location {
                    hoverOverlay(at: hover, in: geo.size)
                }

                if samples.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 36, weight: .light))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Text("Waiting for seismic waveform data...")
                            .font(.callout)
                            .foregroundStyle(Color.white.opacity(0.65))
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let pt):
                    hoverState.location = pt
                case .ended:
                    hoverState.location = nil
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(stats.isTriggered ? Color.orange.opacity(0.8) : Color.primary.opacity(0.14), lineWidth: stats.isTriggered ? 2 : 1)
            )
        }
    }

    private func computeTimeRange() -> (start: Date, end: Date) {
        let end = samples.last?.time ?? Date()
        let start = end.addingTimeInterval(-timeWindow)
        return (start, end)
    }

    private func computeValueRange() -> (center: Double, halfRange: Double) {
        let center = demean ? stats.meanValue : 0.0
        if autoScale {
            let maxDev = max(abs(stats.maxValue - center), abs(stats.minValue - center))
            return (center, max(maxDev * 1.18, 10.0))
        } else {
            return (center, max(manualHalfRange, 10.0))
        }
    }

    private static let axisTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    private static let hoverTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SS"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    @ViewBuilder
    private func axisLabelsOverlay(in size: CGSize) -> some View {
        let plotW = max(10, size.width - insets.left - insets.right)
        let plotH = max(10, size.height - insets.top - insets.bottom)
        let (startTime, _) = computeTimeRange()
        let (centerVal, halfRange) = computeValueRange()

        ZStack {
            // Y-axis count labels
            ForEach(0...4, id: \.self) { i in
                let frac = CGFloat(i) / 4.0
                let y = insets.top + frac * plotH
                let val = (1.0 - 2.0 * Double(frac)) * halfRange + (demean ? 0 : centerVal)
                Text(formatCount(val))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .frame(width: insets.left - 8, alignment: .trailing)
                    .position(x: (insets.left - 8) / 2, y: y)
            }

            // X-axis UTC time labels
            ForEach(0...6, id: \.self) { i in
                let frac = CGFloat(i) / 6.0
                let x = insets.left + frac * plotW
                let t = startTime.addingTimeInterval(Double(frac) * timeWindow)
                Text(Self.axisTimeFormatter.string(from: t) + "Z")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .position(x: x, y: size.height - 14)
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func hoverOverlay(at point: CGPoint, in size: CGSize) -> some View {
        let plotWidth = max(10, size.width - insets.left - insets.right)
        let plotHeight = max(10, size.height - insets.top - insets.bottom)

        if point.x >= insets.left && point.x <= size.width - insets.right && !samples.isEmpty {
            let frac = Double((point.x - insets.left) / plotWidth)
            let (startTime, _) = computeTimeRange()
            let targetTime = startTime.addingTimeInterval(frac * timeWindow)

            if let nearest = nearestSample(to: targetTime) {
                let sampleFrac = nearest.time.timeIntervalSince(startTime) / timeWindow
                let sampleX = insets.left + CGFloat(sampleFrac) * plotWidth
                let (centerVal, halfRange) = computeValueRange()
                let normY = (nearest.value - centerVal) / halfRange
                let plotMidY = insets.top + plotHeight * 0.5
                let sampleY = min(max(plotMidY - CGFloat(normY) * (plotHeight * 0.5), insets.top), size.height - insets.bottom)

                ZStack(alignment: .topLeading) {
                    Path { p in
                        p.move(to: CGPoint(x: sampleX, y: insets.top))
                        p.addLine(to: CGPoint(x: sampleX, y: size.height - insets.bottom))
                    }
                    .stroke(Color.white.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                    Circle()
                        .fill(stats.isTriggered ? Color.orange : Color.cyan)
                        .frame(width: 7, height: 7)
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .position(x: sampleX, y: sampleY)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Self.hoverTimeFormatter.string(from: nearest.time))Z")
                        Text("Value: \(Int(nearest.value.rounded())) cts")
                    }
                    .font(.system(size: 10, design: .monospaced))
                    .padding(6)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .position(
                        x: min(max(sampleX + 64, 90), size.width - 80),
                        y: 38
                    )
                }
                .allowsHitTesting(false)
            }
        }
    }

    private func nearestSample(to time: Date) -> WaveformSample? {
        guard !samples.isEmpty else { return nil }
        var lo = 0
        var hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].time < time {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        if lo > 0 {
            let dLo = abs(samples[lo].time.timeIntervalSince(time))
            let dPrev = abs(samples[lo - 1].time.timeIntervalSince(time))
            if dPrev < dLo {
                return samples[lo - 1]
            }
        }
        return samples[lo]
    }

    private func formatCount(_ v: Double) -> String {
        let absV = abs(v)
        if absV >= 1_000_000 {
            return String(format: "%.1fM", v / 1_000_000)
        } else if absV >= 1_000 {
            return String(format: "%.1fk", v / 1_000)
        } else {
            return String(format: "%.0f", v)
        }
    }
}
