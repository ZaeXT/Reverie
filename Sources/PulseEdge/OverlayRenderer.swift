import Foundation
import CoreVideo
import Metal
import QuartzCore
import PulseEdgeCore

struct TestPatternUniforms {
    var time: Float
    var pulse: Float
    var resolution: SIMD2<Float>
}

struct RenderStatistics {
    var displayLinkTicks: Int = 0
    var framesPresented: Int = 0
    var drawablesUnavailable: Int = 0
    var lastPulse: Double = 0
    var lastDrawableSize = CGSize.zero
    var firstFrameTime: CFTimeInterval?
    var lastFrameTime: CFTimeInterval = 0
    var captureFramesConsumed: Int = 0
    var lastSourceSequence: UInt64 = 0
}

enum OverlayRenderMode {
    case testPattern
    case exclusionProbeMagenta
}

enum RendererError: LocalizedError {
    case missingShaderLibrary(String)
    case missingFunction(String)
    case missingDevice
    case missingCommandQueue
    case missingTextureBridge(String)

    var errorDescription: String? {
        switch self {
        case .missingShaderLibrary(let detail): return "Unable to load the Metal shader library: \(detail)"
        case .missingFunction(let name): return "Missing Metal shader function: \(name)"
        case .missingDevice: return "No Metal device is available"
        case .missingCommandQueue: return "Unable to create a Metal command queue"
        case .missingTextureBridge(let detail): return "Unable to create CVMetalTextureCache: \(detail)"
        }
    }
}

final class OverlayRenderer {
    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let layer: CAMetalLayer
    private let testPatternPipeline: MTLRenderPipelineState
    private let exclusionProbePipeline: MTLRenderPipelineState
    private let textureBridge: CaptureTextureBridge
    private let startedAt = CACurrentMediaTime()

    var frameHandoff: CaptureFrameHandoff?
    var renderMode: OverlayRenderMode = .testPattern

    private(set) var statistics = RenderStatistics()
    private var currentSourceCVTexture: CVMetalTexture?
    private var currentSourceTexture: MTLTexture?

    init(device: MTLDevice, layer: CAMetalLayer) throws {
        self.device = device
        self.layer = layer

        guard let queue = device.makeCommandQueue() else {
            throw RendererError.missingCommandQueue
        }
        queue.label = "PulseEdge.RenderQueue"
        self.commandQueue = queue

        let library: MTLLibrary
        do {
            guard let shaderURL = Bundle.main.url(forResource: "Shaders", withExtension: "metal") else {
                throw RendererError.missingShaderLibrary("Shaders.metal is missing from the app bundle")
            }
            let source = try String(contentsOf: shaderURL, encoding: .utf8)
            library = try device.makeLibrary(source: source, options: nil)
        } catch {
            throw RendererError.missingShaderLibrary(error.localizedDescription)
        }
        guard let vertexFunction = library.makeFunction(name: "pulseEdgeFullscreenVertex") else {
            throw RendererError.missingFunction("pulseEdgeFullscreenVertex")
        }
        guard let testFragment = library.makeFunction(name: "pulseEdgeTestPatternFragment") else {
            throw RendererError.missingFunction("pulseEdgeTestPatternFragment")
        }
        guard let magentaFragment = library.makeFunction(name: "pulseEdgeSolidMagentaFragment") else {
            throw RendererError.missingFunction("pulseEdgeSolidMagentaFragment")
        }

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "POC-01 Test Pattern"
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = testFragment
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[0].isBlendingEnabled = false
        self.testPatternPipeline = try device.makeRenderPipelineState(descriptor: descriptor)

        let probeDescriptor = MTLRenderPipelineDescriptor()
        probeDescriptor.label = "POC-02 Exclusion Probe"
        probeDescriptor.vertexFunction = vertexFunction
        probeDescriptor.fragmentFunction = magentaFragment
        probeDescriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        probeDescriptor.colorAttachments[0].isBlendingEnabled = false
        self.exclusionProbePipeline = try device.makeRenderPipelineState(descriptor: probeDescriptor)

        do {
            self.textureBridge = try CaptureTextureBridge(device: device)
        } catch {
            throw RendererError.missingTextureBridge(error.localizedDescription)
        }

        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.presentsWithTransaction = false
    }

    func render(pulse: Double, at timestamp: CFTimeInterval) {
        statistics.displayLinkTicks += 1
        consumeLatestCaptureFrame()

        let size = layer.drawableSize
        guard size.width > 0, size.height > 0, let drawable = layer.nextDrawable() else {
            statistics.drawablesUnavailable += 1
            return
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        guard let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            statistics.drawablesUnavailable += 1
            return
        }

        switch renderMode {
        case .testPattern:
            var uniforms = TestPatternUniforms(
                time: Float(timestamp - startedAt),
                pulse: Float(min(max(pulse, 0), 1)),
                resolution: SIMD2<Float>(Float(size.width), Float(size.height))
            )
            encoder.setRenderPipelineState(testPatternPipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<TestPatternUniforms>.stride, index: 0)
        case .exclusionProbeMagenta:
            encoder.setRenderPipelineState(exclusionProbePipeline)
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        commandBuffer.label = "POC-01 Overlay Frame"
        commandBuffer.present(drawable)
        commandBuffer.commit()

        statistics.framesPresented += 1
        statistics.lastPulse = pulse
        statistics.lastDrawableSize = size
        if statistics.firstFrameTime == nil {
            statistics.firstFrameTime = timestamp
        }
        statistics.lastFrameTime = timestamp
    }

    private func consumeLatestCaptureFrame() {
        guard let frame = frameHandoff?.takeLatestIfNew() else { return }
        statistics.captureFramesConsumed += 1
        statistics.lastSourceSequence = frame.sequence
        guard let baked = textureBridge.makeTexture(from: frame.pixelBuffer) else { return }
        // Keep the CVMetalTexture wrapper alive with its MTLTexture. Resource
        // lifetime ends when the next frame replaces both references.
        currentSourceCVTexture = baked.cvTexture
        currentSourceTexture = baked.texture
    }

    func textureBridgeInspection() -> CaptureTextureBridgeInspection {
        CaptureTextureBridgeInspection(
            textureCreations: textureBridge.textureCreations,
            textureFailures: textureBridge.textureFailures,
            lastError: textureBridge.lastError,
            lastTextureWidth: textureBridge.lastWidth > 0 ? textureBridge.lastWidth : nil,
            lastTextureHeight: textureBridge.lastHeight > 0 ? textureBridge.lastHeight : nil,
            lastSourcePixelFormatFourCC: textureBridge.lastSourcePixelFormat == 0 ? nil : textureBridge.lastSourcePixelFormat
        )
    }

    func waitUntilIdle() {
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
    }
}

struct CaptureTextureBridgeInspection: Codable {
    let textureCreations: Int
    let textureFailures: Int
    let lastError: String?
    let lastTextureWidth: Int?
    let lastTextureHeight: Int?
    let lastSourcePixelFormatFourCC: UInt32?
}
