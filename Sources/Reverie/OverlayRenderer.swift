import Foundation
import CoreVideo
import Metal
import QuartzCore
import ReverieCore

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
    var fxSourceUpdates: Int = 0
    var fxCompositeFrames: Int = 0
    var fxCachedReuseFrames: Int = 0
    var debugViewFrames: Int = 0
    var captureToSubmitSamples: Int = 0
    var captureToSubmitTotalMs: Double = 0
    var captureToSubmitMaxMs: Double = 0
    var captureToSubmitLastMs: Double = 0
    var sourceDisplayToSubmitSamples: Int = 0
    var sourceDisplayToSubmitTotalMs: Double = 0
    var sourceDisplayToSubmitMaxMs: Double = 0
    var sourceDisplayToSubmitLastMs: Double = 0
    var motionFrameCount: Int = 0
    var dirtyRectFrameCount: Int = 0
    var dirtyRectCountTotal: Int = 0
    var dirtyAreaFractionTotal: Double = 0
    var lastDirtyRectCount: Int = 0
    var lastDirtyAreaFraction: Double = 0
    var activeDisplayLinkTicks: Int = 0
    var idleRenderSkips: Int = 0
    var idleClearFrames: Int = 0
    var fxStaticSourceReuseFrames: Int = 0
    var compositeRenderSkips: Int = 0
}

enum OverlayRenderMode {
    case testPattern
    case exclusionProbeMagenta
    case edgeDetection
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

struct CaptureLatencyInspection: Codable {
    let samples: Int
    let lastMs: Double
    let averageMs: Double
    let maxMs: Double
    let includesDisplayScanout: Bool
}

struct FXRenderInspection: Codable {
    let postProcessMode: Bool
    let featureWidth: Int
    let featureHeight: Int
    let bloomLevelSizes: [[Int]]
    let sourceUpdates: Int
    let compositeFrames: Int
    let cachedFXReuseFrames: Int
    let gpuCommandErrors: Int
    let lastGPUError: String?
    let configuration: PulseFXConfiguration
    let captureToSubmitLatency: CaptureLatencyInspection
    let sourceDisplayToSubmitLatency: CaptureLatencyInspection?
    let metalGPUTime: GPUCommandTimeInspection?
    let motionSuppression: MotionSuppressionInspection
    let debugView: String?
    let modulePulseState: ModulePulseState
    let idleRenderSkips: Int
    let idleClearFrames: Int
    let staticSourceReuseFrames: Int
    let compositeRenderSkips: Int
    let adaptiveQuality: AdaptiveQualityInspection
    let hdrEnabled: Bool
    let hdrPeakGain: Float
}

struct AdaptiveQualityInspection: Codable {
    let mode: String
    let adaptiveQualityEnabled: Bool
    let workloadLevel: Int
    let transitions: Int
    let luminanceStatsStride: Int
    let bloomUpdateStride: Int
}

struct MotionSuppressionInspection: Codable {
    let enabled: Bool
    let strength: Float
    let differenceLow: Float
    let differenceHigh: Float
    let dilationTexels: Float
    let framesObserved: Int
    let lastSckDirtyRectCount: Int
    let lastSckDirtyAreaFraction: Double
    let averageSckDirtyAreaFraction: Double
}

struct GPUCommandTimeInspection: Codable {
    let samples: Int
    let averageMs: Double
    let maxMs: Double
    let estimatedAppGPUFractionPercent: Double
}

final class OverlayRenderer {
    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let layer: CAMetalLayer
    private let testPatternPipeline: MTLRenderPipelineState
    private let exclusionProbePipeline: MTLRenderPipelineState
    private let fxProcessor: PostFXProcessor
    private let textureBridge: CaptureTextureBridge
    private let startedAt = CACurrentMediaTime()
    private let hdrActive: Bool

    var frameHandoff: CaptureFrameHandoff?
    var renderMode: OverlayRenderMode = .testPattern
    var fxConfiguration: PulseFXConfiguration = .default {
        didSet {
            // Only a pulse-curve change needs to re-seed the visual envelopes.
            // Slider edits to modules/luminance/edge colour keep pulse state
            // continuous and must not create a visible re-attack pop.
            if oldValue.modulePulseResponse != fxConfiguration.modulePulseResponse {
                pulseMapper = ModulePulseMapper(configuration: fxConfiguration.modulePulseResponse)
                lastRenderTimestamp = nil
            }
            if oldValue != fxConfiguration {
                needsFXUpdate = true
                fxProcessor.resetStaticSourceReuse()
                renderConfigRevision += 1
                if oldValue.performance != fxConfiguration.performance {
                    qualityController = AdaptiveQualityController(mode: fxConfiguration.performance.mode)
                    resetQualityWindow()
                }
            }
        }
    }
    var postProcessMode = false {
        didSet {
            if oldValue != postProcessMode {
                needsFXUpdate = true
                renderConfigRevision += 1
            }
        }
    }
    var debugView: FXDebugView = .off {
        didSet {
            if oldValue != debugView {
                needsFXUpdate = true
                renderConfigRevision += 1
            }
        }
    }

    private(set) var statistics = RenderStatistics()
    private var currentSourceCVTexture: CVMetalTexture?
    private var currentSourceTexture: MTLTexture?
    private var needsFXUpdate = false
    private var fxStateValid = false
    private var pendingFrameReceivedAt: CFTimeInterval?
    private var pendingFrameSourceDisplayTime: CFTimeInterval?
    private var pendingDirtyRectsNormalized: [CGRect] = []
    private var pulseMapper = ModulePulseMapper(configuration: ModulePulseResponse())
    private var lastRenderTimestamp: CFTimeInterval?
    private var lastModulePulses: ModulePulseState = .zero
    private var idleScreenTransparent = false
    private var idleTransparentSize = CGSize.zero
    private var wasIdle = false
    private var renderConfigRevision = 0
    private var lastCompositedPulse: Float?
    private var lastCompositedModules: ModulePulseState?
    private var lastCompositedConfigRevision: Int?
    private var qualityController = AdaptiveQualityController(mode: .balanced)
    private var qualityWindowBaselineSamples = 0
    private var qualityWindowBaselineMs: Double = 0
    private var lastQualityWindowTime: CFTimeInterval = 0
    private var lastQualityWindowGPUMs: Double?
    private let log = PulseLog.shared

    private let gpuErrorLock = NSLock()
    private var gpuCommandErrors = 0
    private var lastGPUError: String?
    private var gpuTimeSamples = 0
    private var gpuTimeTotalMs: Double = 0
    private var gpuTimeMaxMs: Double = 0

    init(device: MTLDevice, layer: CAMetalLayer, edgeSize: PixelSize, hdrEnabled: Bool = false) throws {
        self.device = device
        self.layer = layer
        self.hdrActive = hdrEnabled
        let outputPixelFormat: MTLPixelFormat = hdrEnabled ? .rgba16Float : .bgra8Unorm

        guard let queue = device.makeCommandQueue() else {
            throw RendererError.missingCommandQueue
        }
        queue.label = "Reverie.RenderQueue"
        self.commandQueue = queue

        let fxProcessor = try PostFXProcessor(device: device, featureSize: edgeSize, hdrEnabled: hdrEnabled)
        self.fxProcessor = fxProcessor
        let library = try MetalEdgeFactory.loadLibrary(device: device)
        let vertexFunction = fxProcessor.pipelines.vertexFunction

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
        descriptor.colorAttachments[0].pixelFormat = outputPixelFormat
        descriptor.colorAttachments[0].isBlendingEnabled = false
        self.testPatternPipeline = try device.makeRenderPipelineState(descriptor: descriptor)

        let probeDescriptor = MTLRenderPipelineDescriptor()
        probeDescriptor.label = "POC-02 Exclusion Probe"
        probeDescriptor.vertexFunction = vertexFunction
        probeDescriptor.fragmentFunction = magentaFragment
        probeDescriptor.colorAttachments[0].pixelFormat = outputPixelFormat
        probeDescriptor.colorAttachments[0].isBlendingEnabled = false
        self.exclusionProbePipeline = try device.makeRenderPipelineState(descriptor: probeDescriptor)

        do {
            self.textureBridge = try CaptureTextureBridge(device: device)
        } catch {
            throw RendererError.missingTextureBridge(error.localizedDescription)
        }

        layer.device = device
        layer.pixelFormat = outputPixelFormat
        layer.framebufferOnly = true
        layer.isOpaque = false
        // Keep double-buffering (instead of the default three drawables): one
        // fewer 6016×3384 BGRA drawable saves ~81 MB of physical footprint at
        // 6K while still covering the ~8–10 ms GPU frame time.
        layer.maximumDrawableCount = 2
        layer.colorspace = CGColorSpace(name: hdrEnabled ? CGColorSpace.extendedLinearSRGB : CGColorSpace.sRGB)
        layer.wantsExtendedDynamicRangeContent = hdrEnabled
        layer.presentsWithTransaction = false
    }

    func render(pulse: Double, at timestamp: CFTimeInterval) {
        statistics.displayLinkTicks += 1
        consumeLatestCaptureFrame()

        let clampedPulse = Float(min(max(pulse, 0), 1))
        let deltaTime: Float
        if let lastTimestamp = lastRenderTimestamp {
            deltaTime = Float(min(max(timestamp - lastTimestamp, 0), 0.25))
        } else {
            deltaTime = 0
        }
        lastRenderTimestamp = timestamp
        let modulePulses = pulseMapper.update(rawPulse: clampedPulse, deltaTime: deltaTime)
        lastModulePulses = modulePulses

        // Idle: with Ambient off and no visual module activity the overlay is
        // byte-exact transparent. Present one transparent clear frame (only
        // when the previous presentation was not already transparent), then
        // skip drawable acquisition, feature processing and the full-screen
        // composite until a pulse/ambient change makes output visible again.
        // Source capture and audio analysis continue unchanged.
        if renderMode == .edgeDetection, !postProcessMode, debugView == .off,
           isVisuallyIdle(modulePulses: modulePulses) {
            wasIdle = true
            renderIdleClearIfNeeded(at: timestamp)
            return
        }
        let returningFromIdle = wasIdle
        wasIdle = false
        if returningFromIdle {
            needsFXUpdate = true
            fxProcessor.resetStaticSourceReuse()
            resetQualityWindow()
        }
        statistics.activeDisplayLinkTicks += 1
        idleScreenTransparent = false

        let size = layer.drawableSize
        guard size.width > 0, size.height > 0, let drawable = layer.nextDrawable() else {
            statistics.drawablesUnavailable += 1
            return
        }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            statistics.drawablesUnavailable += 1
            return
        }
        updateAdaptiveQuality(at: timestamp)
        var shouldPresentDrawable = true

        switch renderMode {
        case .testPattern:
            encodeDrawablePass(
                commandBuffer: commandBuffer,
                target: drawable.texture,
                mode: .testPattern,
                pulse: clampedPulse,
                timestamp: timestamp,
                size: size
            )

        case .exclusionProbeMagenta:
            encodeDrawablePass(
                commandBuffer: commandBuffer,
                target: drawable.texture,
                mode: .exclusionProbeMagenta,
                pulse: clampedPulse,
                timestamp: timestamp,
                size: size
            )

        case .edgeDetection:
            var updatedFXThisTick = false
            if needsFXUpdate, let sourceTexture = currentSourceTexture {
                let outcome = fxProcessor.encodeSourceUpdateWithStaticReuse(
                    sourceTexture: sourceTexture,
                    commandBuffer: commandBuffer,
                    configuration: fxConfiguration,
                    allowStaticReuse: !postProcessMode && debugView == .off,
                    workloadLevel: qualityController.level
                )
                switch outcome {
                case .fullUpdate:
                    needsFXUpdate = false
                    fxStateValid = true
                    updatedFXThisTick = true
                    statistics.fxSourceUpdates += 1
                case .reusedStaticSource:
                    needsFXUpdate = false
                    statistics.fxStaticSourceReuseFrames += 1
                case .failed:
                    break
                }
            }

            var composited = false
            var debugRendered = false
            if fxStateValid {
                if debugView != .off {
                    debugRendered = fxProcessor.encodeDebugView(
                        commandBuffer: commandBuffer,
                        target: drawable.texture,
                        targetSize: size,
                        mode: debugView,
                        configuration: fxConfiguration
                    )
                    composited = debugRendered
                } else if lastCompositedConfigRevision == renderConfigRevision,
                          lastCompositedPulse == clampedPulse,
                          lastCompositedModules == modulePulses,
                          !fxConfiguration.edgeColorStyle.hueCycleEnabled,
                          !updatedFXThisTick {
                    // No new source features, no pulse/ambient change and no
                    // configuration change: the previous drawable is still the
                    // correct image (steady Ambient / held pulse state). Reuse
                    // it instead of running another full-screen composite.
                    shouldPresentDrawable = false
                    statistics.compositeRenderSkips += 1
                } else {
                    composited = fxProcessor.encodeComposite(
                        commandBuffer: commandBuffer,
                        target: drawable.texture,
                        targetSize: size,
                        pulse: pulse,
                        modulePulses: modulePulses,
                        configuration: fxConfiguration,
                        postProcessMode: postProcessMode,
                        sourceTexture: postProcessMode ? currentSourceTexture : nil,
                        hueCycleRadians: hueCycleRadians(at: timestamp),
                        hdrPeakGain: hdrActive ? fxConfiguration.hdr.clampedPeakGain() : 0
                    )
                }
            }

            if !composited {
                if shouldPresentDrawable {
                    encodeClearPass(commandBuffer: commandBuffer, target: drawable.texture)
                }
            } else if debugRendered {
                statistics.debugViewFrames += 1
            } else {
                statistics.fxCompositeFrames += 1
                lastCompositedPulse = clampedPulse
                lastCompositedModules = modulePulses
                lastCompositedConfigRevision = renderConfigRevision
                if !updatedFXThisTick {
                    statistics.fxCachedReuseFrames += 1
                }
                if updatedFXThisTick, let receivedAt = pendingFrameReceivedAt {
                    let latencyMs = max(0, (timestamp - receivedAt) * 1000.0)
                    statistics.captureToSubmitSamples += 1
                    statistics.captureToSubmitTotalMs += latencyMs
                    statistics.captureToSubmitMaxMs = max(statistics.captureToSubmitMaxMs, latencyMs)
                    statistics.captureToSubmitLastMs = latencyMs
                    if let sourceDisplayTime = pendingFrameSourceDisplayTime {
                        let displayLatencyMs = (timestamp - sourceDisplayTime) * 1000.0
                        // Ignore nonsensical values if a host reports attachment
                        // timestamps in a different clock domain.
                        if displayLatencyMs >= 0 && displayLatencyMs < 1000 {
                            statistics.sourceDisplayToSubmitSamples += 1
                            statistics.sourceDisplayToSubmitTotalMs += displayLatencyMs
                            statistics.sourceDisplayToSubmitMaxMs = max(statistics.sourceDisplayToSubmitMaxMs, displayLatencyMs)
                            statistics.sourceDisplayToSubmitLastMs = displayLatencyMs
                        }
                    }
                }
            }
        }

        commandBuffer.label = "Reverie Overlay Frame"
        commandBuffer.addCompletedHandler { [weak self] buffer in
            if let error = buffer.error {
                self?.recordGPUError(error.localizedDescription)
            }
            let gpuMs = max(0, (buffer.gpuEndTime - buffer.gpuStartTime) * 1000.0)
            if gpuMs.isFinite, gpuMs > 0.0001 {
                self?.recordGPUTime(gpuMs)
            }
        }
        if shouldPresentDrawable {
            commandBuffer.present(drawable)
        }
        commandBuffer.commit()
        guard shouldPresentDrawable else { return }

        statistics.framesPresented += 1
        statistics.lastPulse = Double(clampedPulse)
        statistics.lastDrawableSize = size
        if statistics.firstFrameTime == nil {
            statistics.firstFrameTime = timestamp
        }
        statistics.lastFrameTime = timestamp
    }

    private func isVisuallyIdle(modulePulses: ModulePulseState) -> Bool {
        let ambientLevel = fxConfiguration.ambient.enabled
            ? min(max(fxConfiguration.ambient.level, 0), 0.8)
            : 0
        func activity(_ pulse: Float) -> Float {
            ambientLevel + (1 - ambientLevel) * pulse
        }
        let maxActivity = max(activity(modulePulses.edge),
                              max(activity(modulePulses.bloom), activity(modulePulses.exposure)))
        return maxActivity <= 0.00001
    }

    private func hueCycleRadians(at timestamp: CFTimeInterval) -> Float {
        let style = fxConfiguration.edgeColorStyle
        guard style.hueCycleEnabled else { return 0 }
        return style.hueCycleRadians(elapsedSeconds: max(0, timestamp - startedAt))
    }

    private func renderIdleClearIfNeeded(at timestamp: CFTimeInterval) {
        let size = layer.drawableSize
        if idleScreenTransparent, idleTransparentSize == size {
            statistics.idleRenderSkips += 1
            return
        }
        guard size.width > 0, size.height > 0, let drawable = layer.nextDrawable() else {
            statistics.drawablesUnavailable += 1
            return
        }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else {
            statistics.drawablesUnavailable += 1
            return
        }
        encodeClearPass(commandBuffer: commandBuffer, target: drawable.texture)
        commandBuffer.label = "Reverie Idle Clear"
        commandBuffer.addCompletedHandler { [weak self] buffer in
            if let error = buffer.error { self?.recordGPUError(error.localizedDescription) }
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
        idleScreenTransparent = true
        idleTransparentSize = size
        statistics.idleClearFrames += 1
        statistics.framesPresented += 1
        statistics.lastPulse = 0
        statistics.lastDrawableSize = size
        if statistics.firstFrameTime == nil {
            statistics.firstFrameTime = timestamp
        }
        statistics.lastFrameTime = timestamp
    }

    private func encodeDrawablePass(
        commandBuffer: MTLCommandBuffer,
        target: MTLTexture,
        mode: OverlayRenderMode,
        pulse: Float,
        timestamp: CFTimeInterval,
        size: CGSize
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        switch mode {
        case .testPattern:
            var uniforms = TestPatternUniforms(
                time: Float(timestamp - startedAt),
                pulse: pulse,
                resolution: SIMD2<Float>(Float(size.width), Float(size.height))
            )
            encoder.setRenderPipelineState(testPatternPipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<TestPatternUniforms>.stride, index: 0)
        case .exclusionProbeMagenta:
            encoder.setRenderPipelineState(exclusionProbePipeline)
        case .edgeDetection:
            break
        }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func encodeClearPass(commandBuffer: MTLCommandBuffer, target: MTLTexture) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.endEncoding()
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
        needsFXUpdate = true
        pendingFrameReceivedAt = frame.receivedAt
        pendingFrameSourceDisplayTime = frame.sourceDisplayTime
        let width = CGFloat(max(featureWidthForNormalization, 1))
        let height = CGFloat(max(featureHeightForNormalization, 1))
        let normalized = frame.dirtyRects.map { rect in
            CGRect(
                x: min(max(rect.minX / width, 0), 1),
                y: min(max(rect.minY / height, 0), 1),
                width: min(max(rect.width / width, 0), 1),
                height: min(max(rect.height / height, 0), 1)
            )
        }.filter { $0.width > 0.0001 && $0.height > 0.0001 }
        pendingDirtyRectsNormalized = normalized.count > 64
            ? [CGRect(x: 0, y: 0, width: 1, height: 1)]
            : normalized
        let area = min(1.0, normalized.reduce(0.0) { $0 + Double($1.width * $1.height) })
        statistics.motionFrameCount += 1
        if !normalized.isEmpty {
            statistics.dirtyRectFrameCount += 1
            statistics.dirtyRectCountTotal += normalized.count
            statistics.dirtyAreaFractionTotal += area
        }
        statistics.lastDirtyRectCount = normalized.count
        statistics.lastDirtyAreaFraction = area
    }

    private var featureWidthForNormalization: Int { fxProcessor.featureWidth }
    private var featureHeightForNormalization: Int { fxProcessor.featureHeight }

    private func recordGPUError(_ message: String) {
        gpuErrorLock.lock()
        gpuCommandErrors += 1
        lastGPUError = message
        gpuErrorLock.unlock()
    }

    private func recordGPUTime(_ milliseconds: Double) {
        gpuErrorLock.lock()
        gpuTimeSamples += 1
        gpuTimeTotalMs += milliseconds
        gpuTimeMaxMs = max(gpuTimeMaxMs, milliseconds)
        gpuErrorLock.unlock()
    }

    func gpuErrorSnapshot() -> (count: Int, last: String?) {
        gpuErrorLock.lock()
        defer { gpuErrorLock.unlock() }
        return (gpuCommandErrors, lastGPUError)
    }

    func gpuTimingSnapshot() -> (samples: Int, totalMs: Double) {
        gpuErrorLock.lock()
        defer { gpuErrorLock.unlock() }
        return (gpuTimeSamples, gpuTimeTotalMs)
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

    func fxInspection() -> FXRenderInspection {
        let gpuErrors = gpuErrorSnapshot()
        let averageLatency = statistics.captureToSubmitSamples > 0
            ? statistics.captureToSubmitTotalMs / Double(statistics.captureToSubmitSamples)
            : 0
        let sourceDisplayLatency: CaptureLatencyInspection?
        if statistics.sourceDisplayToSubmitSamples > 0 {
            sourceDisplayLatency = CaptureLatencyInspection(
                samples: statistics.sourceDisplayToSubmitSamples,
                lastMs: statistics.sourceDisplayToSubmitLastMs,
                averageMs: statistics.sourceDisplayToSubmitTotalMs / Double(statistics.sourceDisplayToSubmitSamples),
                maxMs: statistics.sourceDisplayToSubmitMaxMs,
                includesDisplayScanout: false
            )
        } else {
            sourceDisplayLatency = nil
        }
        let gpuTimeInspection: GPUCommandTimeInspection?
        gpuErrorLock.lock()
        let samples = gpuTimeSamples
        let totalMs = gpuTimeTotalMs
        let maxMs = gpuTimeMaxMs
        gpuErrorLock.unlock()
        if samples > 0 {
            let averageMs = totalMs / Double(samples)
            let seconds = statistics.lastFrameTime - (statistics.firstFrameTime ?? statistics.lastFrameTime)
            let fps = seconds > 0 ? Double(statistics.framesPresented) / seconds : Double(ReverieConstants.renderFramesPerSecond)
            gpuTimeInspection = GPUCommandTimeInspection(
                samples: samples,
                averageMs: averageMs,
                maxMs: maxMs,
                estimatedAppGPUFractionPercent: averageMs * fps / 10.0
            )
        } else {
            gpuTimeInspection = nil
        }
        return FXRenderInspection(
            postProcessMode: postProcessMode,
            featureWidth: fxProcessor.featureWidth,
            featureHeight: fxProcessor.featureHeight,
            bloomLevelSizes: fxProcessor.bloomLevels.map { [$0.width, $0.height] },
            sourceUpdates: statistics.fxSourceUpdates,
            compositeFrames: statistics.fxCompositeFrames,
            cachedFXReuseFrames: statistics.fxCachedReuseFrames,
            gpuCommandErrors: gpuErrors.count,
            lastGPUError: gpuErrors.last,
            configuration: fxConfiguration,
            captureToSubmitLatency: CaptureLatencyInspection(
                samples: statistics.captureToSubmitSamples,
                lastMs: statistics.captureToSubmitLastMs,
                averageMs: averageLatency,
                maxMs: statistics.captureToSubmitMaxMs,
                includesDisplayScanout: false
            ),
            sourceDisplayToSubmitLatency: sourceDisplayLatency,
            metalGPUTime: gpuTimeInspection,
            motionSuppression: MotionSuppressionInspection(
                enabled: fxConfiguration.motionSuppression.enabled,
                strength: fxConfiguration.motionSuppression.strength,
                differenceLow: fxConfiguration.motionSuppression.differenceLow,
                differenceHigh: fxConfiguration.motionSuppression.differenceHigh,
                dilationTexels: fxConfiguration.motionSuppression.dilationTexels,
                framesObserved: statistics.motionFrameCount,
                lastSckDirtyRectCount: statistics.lastDirtyRectCount,
                lastSckDirtyAreaFraction: statistics.lastDirtyAreaFraction,
                averageSckDirtyAreaFraction: statistics.motionFrameCount > 0
                    ? statistics.dirtyAreaFractionTotal / Double(statistics.motionFrameCount) : 0
            ),
            debugView: debugView == .off ? nil : debugView.rawValue,
            modulePulseState: lastModulePulses,
            idleRenderSkips: statistics.idleRenderSkips,
            idleClearFrames: statistics.idleClearFrames,
            staticSourceReuseFrames: statistics.fxStaticSourceReuseFrames
            , compositeRenderSkips: statistics.compositeRenderSkips,
            adaptiveQuality: AdaptiveQualityInspection(
                mode: fxConfiguration.performance.mode.rawValue,
                adaptiveQualityEnabled: fxConfiguration.performance.adaptiveQuality,
                workloadLevel: qualityController.level,
                transitions: qualityController.transitions,
                luminanceStatsStride: qualityController.luminanceStatsStride,
                bloomUpdateStride: qualityController.bloomUpdateStride
            ),
            hdrEnabled: hdrActive,
            hdrPeakGain: hdrActive ? fxConfiguration.hdr.clampedPeakGain() : 0
        )
    }

    func waitUntilIdle() {
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
    }

    private func resetQualityWindow() {
        let snapshot = gpuTimingSnapshot()
        qualityWindowBaselineSamples = snapshot.samples
        qualityWindowBaselineMs = snapshot.totalMs
        lastQualityWindowTime = 0
        lastQualityWindowGPUMs = nil
    }

    private func updateAdaptiveQuality(at timestamp: CFTimeInterval) {
        let snapshot = gpuTimingSnapshot()
        if lastQualityWindowTime == 0 {
            lastQualityWindowTime = timestamp
            qualityWindowBaselineSamples = snapshot.samples
            qualityWindowBaselineMs = snapshot.totalMs
        } else if timestamp - lastQualityWindowTime >= 0.5 {
            let deltaSamples = snapshot.samples - qualityWindowBaselineSamples
            let deltaMs = snapshot.totalMs - qualityWindowBaselineMs
            lastQualityWindowGPUMs = deltaSamples > 0 ? deltaMs / Double(deltaSamples) : nil
            qualityWindowBaselineSamples = snapshot.samples
            qualityWindowBaselineMs = snapshot.totalMs
            lastQualityWindowTime = timestamp
        }
        let previousLevel = qualityController.level
        qualityController.update(
            mode: fxConfiguration.performance.mode,
            settings: fxConfiguration.performance,
            averageGPUMs: lastQualityWindowGPUMs,
            timestamp: timestamp
        )
        if qualityController.level != previousLevel {
            let detail = lastQualityWindowGPUMs.map { String(format: "%.2f", $0) } ?? "n/a"
            log.info("Adaptive quality: mode=\(fxConfiguration.performance.mode.rawValue) level \(previousLevel)->\(qualityController.level) rollingGPU=\(detail)ms transitions=\(qualityController.transitions) statsStride=\(qualityController.luminanceStatsStride) bloomStride=\(qualityController.bloomUpdateStride)")
        }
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
