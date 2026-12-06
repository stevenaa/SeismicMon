import AppKit
import CoreGraphics
import SwiftUI
import SeismicCore

struct SpectrogramView: View {
    let spectrogram: SpectrogramData
    let timeWindow: TimeInterval
    @Binding var fftSize: SpectrogramFFTSizeOption
    @Binding var autoScale: Bool
    @Binding var sensitivity: Double

    private let leftPad: CGFloat = 68
    private let rightPad: CGFloat = 16
    private let topPad: CGFloat = 10
    private let bottomPad: CGFloat = 22
    private let displayMaxHz: Double = 50.0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.04, green: 0.055, blue: 0.08)

                let plotW = max(10, geo.size.width - leftPad - rightPad)
                let plotH = max(10, geo.size.height - topPad - bottomPad)
                let nyquist = spectrogram.nyquistHz

                if let cgImage = makeSpectrogramImage() {
                    let visibleRatio = min(1.0, max(0.05, nyquist / displayMaxHz))
                    let imageH = plotH * CGFloat(visibleRatio)
                    let bottomY = topPad + plotH

                    Image(decorative: cgImage, scale: 1.0)
                        .resizable()
                        .interpolation(.none)
                        .frame(width: plotW, height: imageH)
                        .position(x: leftPad + plotW / 2, y: bottomY - imageH / 2)
                } else {
                    Text("Collecting samples for spectrogram...")
                        .font(.caption)
                        .foregroundStyle(Color.white.opacity(0.6))
                }

                // Frequency Y-axis labels (0 to 50 Hz)
                ForEach([1.0, 0.5, 0.0], id: \.self) { frac in
                    let y = topPad + CGFloat(1.0 - frac) * plotH
                    Text(String(format: "%.0f Hz", displayMaxHz * frac))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .frame(width: leftPad - 8, alignment: .trailing)
                        .position(x: (leftPad - 8) / 2, y: y)
                }

                // Title, Auto Scale & FFT Window Size selector
                VStack {
                    HStack(spacing: 8) {
                        Spacer()
                        Text("SPECTROGRAM (0–\(Int(displayMaxHz)) Hz)")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.75))

                        Toggle("Auto", isOn: $autoScale)
                            .toggleStyle(.checkbox)
                            .controlSize(.mini)
                            .foregroundStyle(Color.white.opacity(0.85))
                            .help("Auto-scale spectrogram dB contrast (15th–99th percentile)")

                        HStack(spacing: 4) {
                            Text("Sens")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.75))
                            Slider(value: $sensitivity, in: -25...25, step: 1)
                                .controlSize(.mini)
                                .frame(width: 74)
                        }
                        .help("Spectrogram sensitivity (\(Int(sensitivity)) dB)")

                        Picker("FFT", selection: $fftSize) {
                            ForEach(SpectrogramFFTSizeOption.allCases) { opt in
                                Text(opt.label).tag(opt)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.mini)
                        .frame(width: 72)
                        .help("Spectrogram FFT window size")
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.50), in: RoundedRectangle(cornerRadius: 5))
                    .padding(.trailing, rightPad + 6)
                    .padding(.top, topPad + 4)
                    Spacer()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 1)
            )
        }
    }

    private func makeSpectrogramImage() -> CGImage? {
        let cols = spectrogram.columns.count
        let rows = spectrogram.freqBins
        guard cols > 0, rows > 0 else { return nil }

        var pixels = [UInt8](repeating: 0, count: cols * rows * 4)
        for x in 0..<cols {
            guard let col = spectrogram.columns[x] else {
                // Empty time column: render dark background
                for y in 0..<rows {
                    let offset = (y * cols + x) * 4
                    pixels[offset] = 10
                    pixels[offset + 1] = 14
                    pixels[offset + 2] = 20
                    pixels[offset + 3] = 255
                }
                continue
            }
            for y in 0..<rows {
                // Flip vertically so 0 Hz is at the bottom
                let bin = rows - 1 - y
                let val = bin < col.count ? col[bin] : 0
                let (r, g, b) = colormap(val)
                let offset = (y * cols + x) * 4
                pixels[offset] = r
                pixels[offset + 1] = g
                pixels[offset + 2] = b
                pixels[offset + 3] = 255
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: cols,
            height: rows,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: cols * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    /// Crisp seismic spectrogram colormap: black -> deep indigo -> purple/magenta -> fiery orange -> bright yellow
    @inline(__always)
    private func colormap(_ t: Float) -> (UInt8, UInt8, UInt8) {
        let v = min(1.0, max(0.0, t))
        let r: Float
        let g: Float
        let b: Float

        if v < 0.15 {
            let u = v / 0.15
            r = 0.02 + u * 0.08
            g = 0.02 + u * 0.01
            b = 0.04 + u * 0.18
        } else if v < 0.45 {
            let u = (v - 0.15) / 0.30
            r = 0.10 + u * 0.38
            g = 0.03 + u * 0.04
            b = 0.22 + u * 0.28
        } else if v < 0.72 {
            let u = (v - 0.45) / 0.27
            r = 0.48 + u * 0.42
            g = 0.07 + u * 0.25
            b = 0.50 - u * 0.25
        } else {
            let u = (v - 0.72) / 0.28
            r = 0.90 + u * 0.10
            g = 0.32 + u * 0.65
            b = 0.25 - u * 0.10
        }

        return (UInt8(r * 255), UInt8(g * 255), UInt8(b * 255))
    }
}
