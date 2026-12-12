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
    var pArrival: Date? = nil
    var sArrival: Date? = nil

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

                VStack {
                    HStack {
                        Spacer()
                        HStack(spacing: 4) {
                            Text("STA/LTA")
                                .foregroundStyle(Color.white.opacity(0.65))
                            Text(String(format: "%.2f", stats.staLtaRatio))
                                .foregroundStyle(stats.isTriggered ? Color.orange : Color.cyan)
                                .bold()
                            if stats.isTriggered {
                                Text("TRIGGER")
                                    .foregroundStyle(Color.orange)
                                    .bold()
                            }
                        }
                        .font(.system(size: 9.5, design: .monospaced))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (stats.isTriggered ? Color.orange.opacity(0.20) : Color.black.opacity(0.45)),
                            in: RoundedRectangle(cornerRadius: 4)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(stats.isTriggered ? Color.orange.opacity(0.60) : Color.white.opacity(0.14), lineWidth: 0.75)
                        )
                    }
                    .padding(.top, 5)
                    .padding(.trailing, insets.right + 4)
                    Spacer()
                }
                .allowsHitTesting(false)

                if let hover = hoverState.location {
                    hoverOverlay(at: hover, in: geo.size)
                }

                if samples.isEmpty {
                    VStack(spacing: geo.size.height < 130 ? 4 : 8) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: geo.size.height < 130 ? 22 : 36, weight: .light))
                            .foregroundStyle(Color.white.opacity(0.55))
                        Text("Waiting for seismic waveform data...")
                            .font(geo.size.height < 130 ? .caption : .callout)
                            .foregroundStyle(Color.white.opacity(0.65))
                    }
                    .padding(.bottom, 12)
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

    private static let hoverTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SS"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    private static func formatUTCHMS(_ date: Date) -> String {
        let totalSeconds = Int(floor(date.timeIntervalSince1970))
        let daySeconds = ((totalSeconds % 86400) + 86400) % 86400
        let hh = daySeconds / 3600
        let mm = (daySeconds % 3600) / 60
        let ss = daySeconds % 60
        return String(format: "%02d:%02d:%02dZ", hh, mm, ss)
    }

    private func axisLabelsOverlay(in size: CGSize) -> some View {
        let plotW = max(10, size.width - insets.left - insets.right)
        let plotH = max(10, size.height - insets.top - insets.bottom)
        let (startTime, _) = computeTimeRange()
        let (centerVal, halfRange) = computeValueRange()
        let startSec = startTime.timeIntervalSince1970

        return Canvas { context, _ in
            let labelColor = Color.white.opacity(0.65)
            let labelFont = Font.system(size: 10, design: .monospaced)

            // Y-axis count labels
            let labelRightX = insets.left - 8
            for i in 0...4 {
                let frac = CGFloat(i) / 4.0
                let y = insets.top + frac * plotH
                let val = (1.0 - 2.0 * Double(frac)) * halfRange + (demean ? 0 : centerVal)
                let text = Text(formatCount(val)).font(labelFont).foregroundStyle(labelColor)
                context.draw(text, at: CGPoint(x: labelRightX, y: y), anchor: .trailing)
            }

            // X-axis UTC time labels
            let labelY = size.height - 14
            for i in 0...6 {
                let frac = CGFloat(i) / 6.0
                let x = insets.left + frac * plotW
                let t = Date(timeIntervalSince1970: startSec + Double(frac) * timeWindow)
                let text = Text(Self.formatUTCHMS(t)).font(labelFont).foregroundStyle(labelColor)
                context.draw(text, at: CGPoint(x: x, y: labelY), anchor: .center)
            }

            // Estimated P / S phase arrival markers from selected earthquake
            let endSec = startSec + timeWindow
            let phases: [(label: String, date: Date?, color: Color)] = [
                ("P", pArrival, .cyan),
                ("S", sArrival, .orange)
            ]
            for phase in phases {
                guard let dt = phase.date else { continue }
                let tSec = dt.timeIntervalSince1970
                guard tSec >= startSec && tSec <= endSec else { continue }
                let x = insets.left + CGFloat((tSec - startSec) / timeWindow) * plotW
                var line = Path()
                line.move(to: CGPoint(x: x, y: insets.top))
                line.addLine(to: CGPoint(x: x, y: insets.top + plotH))
                context.stroke(line, with: .color(phase.color.opacity(0.85)), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                let badge = Text(phase.label).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(phase.color)
                context.draw(badge, at: CGPoint(x: x + 6, y: insets.top + 7), anchor: .leading)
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
