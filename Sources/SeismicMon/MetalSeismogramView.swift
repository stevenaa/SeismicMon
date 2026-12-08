import AppKit
import Metal
import MetalKit
import SwiftUI
import SeismicCore

@MainActor
private final class SharedMetalWaveformContext {
    static let shared = SharedMetalWaveformContext()

    var device: MTLDevice?
    var commandQueue: MTLCommandQueue?
    var pipelineState: MTLRenderPipelineState?
    private var didStartSetup = false
    private var waiters: [(MTLDevice, MTLCommandQueue?, MTLRenderPipelineState?) -> Void] = []

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexIn {
        float2 position;
        float4 color;
    };

    struct VertexOut {
        float4 position [[position]];
        float4 color;
    };

    vertex VertexOut vertex_main(const device VertexIn* vertices [[buffer(0)]], uint vid [[vertex_id]]) {
        VertexOut out;
        out.position = float4(vertices[vid].position, 0.0, 1.0);
        out.color = vertices[vid].color;
        return out;
    }

    fragment float4 fragment_main(VertexOut in [[stage_in]]) {
        return in.color;
    }
    """

    func prepare(_ completion: @escaping (MTLDevice, MTLCommandQueue?, MTLRenderPipelineState?) -> Void) {
        if let device {
            completion(device, commandQueue, pipelineState)
            return
        }
        waiters.append(completion)
        guard !didStartSetup else { return }
        didStartSetup = true

        let source = Self.shaderSource
        Task.detached(priority: .userInitiated) {
            guard let dev = MTLCreateSystemDefaultDevice() else { return }
            let queue = dev.makeCommandQueue()
            let compiled: MTLRenderPipelineState? = {
                do {
                    let library = try dev.makeLibrary(source: source, options: nil)
                    let desc = MTLRenderPipelineDescriptor()
                    desc.vertexFunction = library.makeFunction(name: "vertex_main")
                    desc.fragmentFunction = library.makeFunction(name: "fragment_main")
                    desc.colorAttachments[0].pixelFormat = .bgra8Unorm
                    desc.colorAttachments[0].isBlendingEnabled = true
                    desc.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
                    desc.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
                    desc.colorAttachments[0].sourceAlphaBlendFactor = .one
                    desc.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
                    return try dev.makeRenderPipelineState(descriptor: desc)
                } catch {
                    return nil
                }
            }()
            await MainActor.run {
                let ctx = SharedMetalWaveformContext.shared
                ctx.device = dev
                ctx.commandQueue = queue
                ctx.pipelineState = compiled
                let pending = ctx.waiters
                ctx.waiters.removeAll()
                for cb in pending {
                    cb(dev, queue, compiled)
                }
            }
        }
    }
}

struct MetalVertex {
    var position: SIMD2<Float>
    var color: SIMD4<Float>
}

struct MetalSeismogramView: NSViewRepresentable {
    let samples: [WaveformSample]
    let stats: WaveformStats
    let triggerEvents: [SeismicTriggerEvent]
    let timeWindow: TimeInterval
    let demean: Bool
    let autoScale: Bool
    let manualHalfRange: Double
    let plotInsets: NSEdgeInsets
    let viewSize: CGSize

    static var gpuDeviceName: String {
        MTLCreateSystemDefaultDevice()?.name ?? "Software"
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MTKView {
        let mtkView = MTKView()
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.clearColor = MTLClearColor(red: 0.04, green: 0.055, blue: 0.08, alpha: 1.0)
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        mtkView.framebufferOnly = true
        mtkView.presentsWithTransaction = false
        mtkView.layer?.isOpaque = true
        mtkView.delegate = context.coordinator
        context.coordinator.attach(view: mtkView)
        return mtkView
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        let targetSize = (viewSize.width > 0 && viewSize.height > 0) ? viewSize : nsView.bounds.size
        context.coordinator.updateGeometry(
            samples: samples,
            stats: stats,
            triggerEvents: triggerEvents,
            timeWindow: timeWindow,
            demean: demean,
            autoScale: autoScale,
            manualHalfRange: manualHalfRange,
            insets: plotInsets,
            viewSize: targetSize
        )
        nsView.setNeedsDisplay(nsView.bounds)
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        private var device: MTLDevice?
        private var commandQueue: MTLCommandQueue?
        private var pipelineState: MTLRenderPipelineState?
        private weak var attachedView: MTKView?
        private var staticGridBuffer: MTLBuffer?
        private var staticGridVertexCount: Int = 0
        private var lastGridSize: CGSize = .zero
        private var lastGridInsets = NSEdgeInsets()
        private var triggerVertices: [MetalVertex] = []
        private var traceVertices: [MetalVertex] = []
        private var reusableTraceBuffer: MTLBuffer?
        private var reusableBufferCapacity: Int = 0

        override init() {
            super.init()
        }

        func attach(view: MTKView) {
            attachedView = view
            if let dev = device {
                view.device = dev
                return
            }
            SharedMetalWaveformContext.shared.prepare { [weak self] dev, queue, compiled in
                guard let self else { return }
                self.device = dev
                self.commandQueue = queue
                self.pipelineState = compiled
                if let view = self.attachedView {
                    view.device = dev
                    self.lastGridSize = .zero
                    view.setNeedsDisplay(view.bounds)
                }
            }
        }

        func updateGeometry(
            samples: [WaveformSample],
            stats: WaveformStats,
            triggerEvents: [SeismicTriggerEvent],
            timeWindow: TimeInterval,
            demean: Bool,
            autoScale: Bool,
            manualHalfRange: Double,
            insets: NSEdgeInsets,
            viewSize: CGSize
        ) {
            let w = max(1.0, Float(viewSize.width))
            let h = max(1.0, Float(viewSize.height))

            let left = Float(insets.left)
            let right = Float(insets.right)
            let top = Float(insets.top)
            let bottom = Float(insets.bottom)

            func toNDC(xPx: Float, yPx: Float) -> SIMD2<Float> {
                let nx = (xPx / w) * 2.0 - 1.0
                let ny = 1.0 - (yPx / h) * 2.0
                return SIMD2<Float>(nx, ny)
            }

            let plotLeft = left
            let plotRight = max(left + 10, w - right)
            let plotTop = top
            let plotBottom = max(top + 10, h - bottom)
            let plotW = plotRight - plotLeft
            let plotH = plotBottom - plotTop
            let plotMidY = (plotTop + plotBottom) * 0.5

            // Rebuild static gridlines only when view size or insets change
            if staticGridBuffer == nil
                || lastGridSize != viewSize
                || lastGridInsets.left != insets.left
                || lastGridInsets.right != insets.right
                || lastGridInsets.top != insets.top
                || lastGridInsets.bottom != insets.bottom {
                var gVerts: [MetalVertex] = []
                gVerts.reserveCapacity(24)

                let ySteps = 4
                for i in 0...ySteps {
                    let frac = Float(i) / Float(ySteps)
                    let y = plotTop + frac * plotH
                    let isCenter = (i == ySteps / 2)
                    let col = isCenter
                        ? SIMD4<Float>(1, 1, 1, 0.20)
                        : SIMD4<Float>(1, 1, 1, 0.07)
                    gVerts.append(MetalVertex(position: toNDC(xPx: plotLeft, yPx: y), color: col))
                    gVerts.append(MetalVertex(position: toNDC(xPx: plotRight, yPx: y), color: col))
                }

                let xSteps = 6
                let vCol = SIMD4<Float>(1, 1, 1, 0.07)
                for i in 0...xSteps {
                    let frac = Float(i) / Float(xSteps)
                    let x = plotLeft + frac * plotW
                    gVerts.append(MetalVertex(position: toNDC(xPx: x, yPx: plotTop), color: vCol))
                    gVerts.append(MetalVertex(position: toNDC(xPx: x, yPx: plotBottom), color: vCol))
                }

                staticGridVertexCount = gVerts.count
                if let device {
                    let byteLen = gVerts.count * MemoryLayout<MetalVertex>.stride
                    staticGridBuffer = device.makeBuffer(bytes: gVerts, length: byteLen, options: .storageModeShared)
                    lastGridSize = viewSize
                    lastGridInsets = insets
                }
            }

            let endTime = samples.last?.time ?? Date()
            let startTime = endTime.addingTimeInterval(-timeWindow)
            let startRef = startTime.timeIntervalSinceReferenceDate
            let invTimeWindow = 1.0 / max(0.001, timeWindow)

            triggerVertices.removeAll(keepingCapacity: true)
            if !triggerEvents.isEmpty {
                let trigCol = SIMD4<Float>(1.0, 0.55, 0.15, 0.80)
                for ev in triggerEvents where ev.startTime >= startTime && ev.startTime <= endTime {
                    let xFrac = Float((ev.startTime.timeIntervalSinceReferenceDate - startRef) * invTimeWindow)
                    let x = plotLeft + xFrac * plotW
                    triggerVertices.append(MetalVertex(position: toNDC(xPx: x, yPx: plotTop), color: trigCol))
                    triggerVertices.append(MetalVertex(position: toNDC(xPx: x, yPx: plotBottom), color: trigCol))
                }
            }

            // Build waveform trace (lineStrip) reusing capacity
            traceVertices.removeAll(keepingCapacity: true)
            guard samples.count >= 2 else { return }

            let center = demean ? stats.meanValue : 0.0
            let halfRange: Double
            if autoScale {
                let maxDev = max(abs(stats.maxValue - center), abs(stats.minValue - center))
                halfRange = max(maxDev * 1.18, 10.0)
            } else {
                halfRange = max(manualHalfRange, 10.0)
            }

            let traceColor = stats.isTriggered
                ? SIMD4<Float>(1.0, 0.55, 0.15, 1.0)
                : SIMD4<Float>(0.22, 0.78, 0.96, 1.0)

            if traceVertices.capacity < samples.count {
                traceVertices.reserveCapacity(samples.count)
            }
            let halfPlotH = plotH * 0.5
            let invHalfRange = 1.0 / halfRange
            let invW2: Float = 2.0 / w
            let invH2: Float = 2.0 / h

            for s in samples {
                let xFrac = Float((s.time.timeIntervalSinceReferenceDate - startRef) * invTimeWindow)
                if xFrac < 0 || xFrac > 1 { continue }
                let xPx = plotLeft + xFrac * plotW
                let normY = Float((s.value - center) * invHalfRange)
                let yPx = min(max(plotMidY - normY * halfPlotH, plotTop), plotBottom)
                traceVertices.append(MetalVertex(
                    position: SIMD2<Float>(xPx * invW2 - 1.0, 1.0 - yPx * invH2),
                    color: traceColor
                ))
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let device,
                  let commandQueue,
                  let pipelineState,
                  let passDescriptor = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let commandBuffer = commandQueue.makeCommandBuffer(),
                  let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: passDescriptor) else {
                return
            }

            encoder.setRenderPipelineState(pipelineState)

            if let staticGridBuffer, staticGridVertexCount > 0 {
                encoder.setVertexBuffer(staticGridBuffer, offset: 0, index: 0)
                encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: staticGridVertexCount)
            }

            if !triggerVertices.isEmpty {
                let byteLen = triggerVertices.count * MemoryLayout<MetalVertex>.stride
                encoder.setVertexBytes(triggerVertices, length: byteLen, index: 0)
                encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: triggerVertices.count)
            }

            if traceVertices.count >= 2 {
                // Reuse shared MTLBuffer to avoid per-frame GPU buffer allocation
                let byteLen = traceVertices.count * MemoryLayout<MetalVertex>.stride
                if byteLen <= 4096 {
                    encoder.setVertexBytes(traceVertices, length: byteLen, index: 0)
                    encoder.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: traceVertices.count)
                } else {
                    if reusableTraceBuffer == nil || reusableBufferCapacity < byteLen {
                        let allocSize = max(byteLen, reusableBufferCapacity * 2)
                        reusableTraceBuffer = device.makeBuffer(length: allocSize, options: .storageModeShared)
                        reusableBufferCapacity = allocSize
                    }
                    if let buffer = reusableTraceBuffer {
                        traceVertices.withUnsafeBytes { raw in
                            if let base = raw.baseAddress {
                                memcpy(buffer.contents(), base, byteLen)
                            }
                        }
                        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
                        encoder.drawPrimitives(type: .lineStrip, vertexStart: 0, vertexCount: traceVertices.count)
                    }
                }
            }

            encoder.endEncoding()
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}
