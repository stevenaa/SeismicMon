import AppKit
import Metal
import MetalKit
import SwiftUI
import SeismicCore

struct SpectrogramView: View {
    let spectrogram: SpectrogramData
    let timeWindow: TimeInterval
    @Binding var fftSize: SpectrogramFFTSizeOption
    @Binding var autoScale: Bool
    @Binding var sensitivity: Double

    private let leftPad: CGFloat = 68
    private let rightPad: CGFloat = 42
    private let topPad: CGFloat = 8
    private let bottomPad: CGFloat = 12

    var body: some View {
        let maxHz = max(1.0, spectrogram.nyquistHz > 0 ? spectrogram.nyquistHz : 10.0)

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("SPECTROGRAM (0–\(Int(maxHz.rounded())) Hz)")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.75))

                Spacer()

                Toggle("Auto", isOn: $autoScale)
                    .toggleStyle(.checkbox)
                    .controlSize(.mini)
                    .foregroundStyle(Color.white.opacity(0.85))
                    .help("Auto-scale spectrogram dB contrast (15th–99th percentile)")

                HStack(spacing: 5) {
                    Text("Gain")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.75))
                    Slider(value: $sensitivity, in: -25...25)
                        .controlSize(.small)
                        .frame(width: 82)
                    Text(String(format: "%+d dB", Int(sensitivity.rounded())))
                        .font(.system(size: 9.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.75))
                        .frame(width: 38, alignment: .trailing)
                }
                .help("Spectrogram gain (\(Int(sensitivity.rounded())) dB)")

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
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Color(red: 0.055, green: 0.075, blue: 0.105))

            GeometryReader { geo in
                ZStack {
                    Color(red: 0.04, green: 0.055, blue: 0.08)

                    let plotW = max(10, geo.size.width - leftPad - rightPad)
                    let plotH = max(10, geo.size.height - topPad - bottomPad)

                    if !spectrogram.columns.isEmpty && spectrogram.freqBins > 0 {
                        MetalSpectrogramCanvas(spectrogram: spectrogram)
                            .frame(width: plotW, height: plotH)
                            .position(x: leftPad + plotW / 2, y: topPad + plotH / 2)
                    } else {
                        Text("Collecting samples for spectrogram...")
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.6))
                    }

                    // Frequency Y-axis labels (0 to Nyquist Hz)
                    ForEach([1.0, 0.5, 0.0], id: \.self) { frac in
                        let y = topPad + CGFloat(1.0 - frac) * plotH
                        Text(String(format: "%.0f Hz", maxHz * frac))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.65))
                            .frame(width: leftPad - 8, alignment: .trailing)
                            .position(x: (leftPad - 8) / 2, y: y)
                    }

                    // Colorbar / relative dB legend
                    let barX = leftPad + plotW + 10
                    VStack(spacing: 2) {
                        Text("Hi")
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.65))
                        LinearGradient(
                            stops: [
                                .init(color: Color(red: 1.00, green: 0.97, blue: 0.15), location: 0.00),
                                .init(color: Color(red: 0.90, green: 0.32, blue: 0.25), location: 0.28),
                                .init(color: Color(red: 0.48, green: 0.07, blue: 0.50), location: 0.55),
                                .init(color: Color(red: 0.10, green: 0.03, blue: 0.22), location: 0.85),
                                .init(color: Color(red: 0.02, green: 0.02, blue: 0.04), location: 1.00)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(width: 8, height: max(12, plotH - 20))
                        .clipShape(RoundedRectangle(cornerRadius: 2))
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                        Text("Lo")
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.65))
                    }
                    .frame(width: 24, height: plotH)
                    .position(x: barX + 10, y: topPad + plotH / 2)
                }
            }
        }
        .background(Color(red: 0.04, green: 0.055, blue: 0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.14), lineWidth: 1)
        )
    }
}

private struct MetalSpectrogramCanvas: NSViewRepresentable {
    let spectrogram: SpectrogramData

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.04, green: 0.055, blue: 0.08, alpha: 1.0)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.framebufferOnly = true
        view.presentsWithTransaction = false
        view.layer?.isOpaque = true
        view.delegate = context.coordinator
        context.coordinator.attach(view: view)
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        context.coordinator.updateTexture(with: spectrogram)
        nsView.setNeedsDisplay(nsView.bounds)
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        private var device: MTLDevice?
        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?
        private weak var attachedView: MTKView?
        private var texture: MTLTexture?
        private var texWidth: Int = 0
        private var texHeight: Int = 0
        private var stagingBytes: [UInt8] = []
        private var pendingSpectrogram: SpectrogramData?
        private var didStartSetup = false

        private static let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;

        struct VertexOut {
            float4 position [[position]];
            float2 uv;
        };

        vertex VertexOut spec_vertex(uint vid [[vertex_id]]) {
            // Fullscreen quad as triangle strip: (-1,-1), (1,-1), (-1,1), (1,1)
            const float2 positions[4] = {
                float2(-1.0, -1.0),
                float2( 1.0, -1.0),
                float2(-1.0,  1.0),
                float2( 1.0,  1.0)
            };
            const float2 uvs[4] = {
                float2(0.0, 0.0),
                float2(1.0, 0.0),
                float2(0.0, 1.0),
                float2(1.0, 1.0)
            };
            VertexOut out;
            out.position = float4(positions[vid], 0.0, 1.0);
            out.uv = uvs[vid];
            return out;
        }

        fragment float4 spec_fragment(VertexOut in [[stage_in]], texture2d<float> tex [[texture(0)]]) {
            constexpr sampler s(mag_filter::nearest, min_filter::linear, address::clamp_to_edge);
            float raw = tex.sample(s, in.uv).r;
            if (raw <= (0.5 / 255.0)) {
                return float4(0.04, 0.055, 0.08, 1.0);
            }
            float v = clamp((raw * 255.0 - 1.0) / 254.0, 0.0, 1.0);
            float r, g, b;
            if (v < 0.15) {
                float u = v / 0.15;
                r = 0.02 + u * 0.08;
                g = 0.02 + u * 0.01;
                b = 0.04 + u * 0.18;
            } else if (v < 0.45) {
                float u = (v - 0.15) / 0.30;
                r = 0.10 + u * 0.38;
                g = 0.03 + u * 0.04;
                b = 0.22 + u * 0.28;
            } else if (v < 0.72) {
                float u = (v - 0.45) / 0.27;
                r = 0.48 + u * 0.42;
                g = 0.07 + u * 0.25;
                b = 0.50 - u * 0.25;
            } else {
                float u = (v - 0.72) / 0.28;
                r = 0.90 + u * 0.10;
                g = 0.32 + u * 0.65;
                b = 0.25 - u * 0.10;
            }
            return float4(r, g, b, 1.0);
        }
        """

        func attach(view: MTKView) {
            attachedView = view
            if let dev = device {
                view.device = dev
                return
            }
            guard !didStartSetup else { return }
            didStartSetup = true

            let source = Self.shaderSource
            Task.detached(priority: .userInitiated) { [weak self] in
                guard let dev = MTLCreateSystemDefaultDevice() else { return }
                let queue = dev.makeCommandQueue()
                let compiled: MTLRenderPipelineState? = {
                    do {
                        let lib = try dev.makeLibrary(source: source, options: nil)
                        let desc = MTLRenderPipelineDescriptor()
                        desc.vertexFunction = lib.makeFunction(name: "spec_vertex")
                        desc.fragmentFunction = lib.makeFunction(name: "spec_fragment")
                        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
                        return try dev.makeRenderPipelineState(descriptor: desc)
                    } catch {
                        return nil
                    }
                }()
                await MainActor.run {
                    guard let self else { return }
                    self.device = dev
                    self.commandQueue = queue
                    self.pipelineState = compiled
                    if let pending = self.pendingSpectrogram {
                        self.updateTexture(with: pending)
                    }
                    if let view = self.attachedView {
                        view.device = dev
                        view.setNeedsDisplay(view.bounds)
                    }
                }
            }
        }

        func updateTexture(with spectrogram: SpectrogramData) {
            pendingSpectrogram = spectrogram
            guard let device else { return }
            let cols = spectrogram.columns.count
            let rows = spectrogram.freqBins
            guard cols > 0, rows > 0 else { return }

            if texture == nil || texWidth != cols || texHeight != rows {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .r8Unorm,
                    width: cols,
                    height: rows,
                    mipmapped: false
                )
                desc.usage = .shaderRead
                desc.storageMode = .shared
                texture = device.makeTexture(descriptor: desc)
                texWidth = cols
                texHeight = rows
            }

            guard let texture else { return }
            let total = cols * rows
            if stagingBytes.count != total {
                stagingBytes = [UInt8](repeating: 0, count: total)
            }

            // Fill row-major: y=0 is bottom (0 Hz) matching Metal UV (0,0) at bottom-left
            for x in 0..<cols {
                guard let col = spectrogram.columns[x] else {
                    for y in 0..<rows {
                        stagingBytes[y * cols + x] = 0
                    }
                    continue
                }
                let limit = min(rows, col.count)
                for y in 0..<limit {
                    let v = min(1.0, max(0.0, col[y]))
                    stagingBytes[y * cols + x] = UInt8(1.0 + v * 254.0)
                }
                if limit < rows {
                    for y in limit..<rows {
                        stagingBytes[y * cols + x] = 1
                    }
                }
            }

            let region = MTLRegionMake2D(0, 0, cols, rows)
            stagingBytes.withUnsafeBytes { raw in
                if let ptr = raw.baseAddress {
                    texture.replace(region: region, mipmapLevel: 0, withBytes: ptr, bytesPerRow: cols)
                }
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let commandQueue,
                  let pipelineState,
                  let texture,
                  let passDescriptor = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue.makeCommandBuffer(),
                  let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else {
                return
            }
            encoder.setRenderPipelineState(pipelineState)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}
