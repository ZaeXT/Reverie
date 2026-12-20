import Foundation
import Metal
import ReverieCore

enum FXDebugView: String, CaseIterable {
    case off
    case luminance
    case adaptation
    case edge
    case bloom
    case light
    case motion

    init?(cliName: String) {
        let normalized = cliName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let view = FXDebugView(rawValue: normalized) else { return nil }
        self = view
    }

    /// Shader mode index: luminance=0, adaptation=1, edge=2, bloom=3, light=4, motion=5.
    var shaderMode: Float {
        switch self {
        case .off: return -1
        case .luminance: return 0
        case .adaptation: return 1
        case .edge: return 2
        case .bloom: return 3
        case .light: return 4
        case .motion: return 5
        }
    }
}

struct AdaptationUniforms {
    var enabled: Float
    var strength: Float
    var darkLuma: Float
    var midLuma: Float
    var brightLuma: Float
    var whiteLuma: Float
    var contrastLow: Float
    var contrastHigh: Float
    var saturationLow: Float
    var saturationHigh: Float
    var darkEdgeGain: Float
    var darkBloomGain: Float
    var darkExposureGain: Float
    var darkColorGain: Float
    var darkHighlightGain: Float
    var lightEdgeGain: Float
    var lightBloomGain: Float
    var lightExposureGain: Float
    var lightColorGain: Float
    var lightHighlightGain: Float
    var whiteEdgeGain: Float
    var whiteBloomGain: Float
    var whiteExposureGain: Float
    var whiteColorGain: Float
    var whiteHighlightGain: Float
    var contrastEdgeBoost: Float
    var contrastBloomBoost: Float
    var saturationColorBoost: Float
}

struct FeatureUniforms {
    var texelSize: SIMD2<Float>
    var edgeEnabled: Float
    var edgeLow: Float
    var edgeHigh: Float
    var highlightEnabled: Float
    var highlightLow: Float
    var highlightHigh: Float
    var highlightStrength: Float
    var glowEnabled: Float
    var glowSourceMix: Float
    var glowSaturation: Float
    var glowCoolAccent: Float
    var glowColorRadius: Float
    var glowNeighborMix: Float
    var glowOriginalColorGain: Float
    var glowBackgroundInfluence: Float
    var glowAccentHueRadians: Float
    var glowAccentStrength: Float
    var pad2: Float = 0
    var adaptation: AdaptationUniforms
}

struct BloomDownsampleUniforms {
    var sourceTexelSize: SIMD2<Float>
    var pad: SIMD2<Float> = .zero
}

struct BloomBlurUniforms {
    var sourceTexelSize: SIMD2<Float>
    var direction: SIMD2<Float>
}

struct MotionAnalysisUniforms {
    var texelSize: SIMD2<Float>
    var differenceLow: Float
    var differenceHigh: Float
    var dilationTexels: Float
    var pad0: Float = 0
    var pad1: Float = 0
    var pad2: Float = 0
}

struct LuminancePrefilterUniforms {
    var stepUV: SIMD2<Float>
    var pad: SIMD2<Float> = .zero
}

struct DebugViewUniforms {
    var mode: Float
    var bloomStrength: Float
    var bloomWeight0: Float
    var bloomWeight1: Float
    var bloomWeight2: Float
    var adaptation: AdaptationUniforms
}

struct CompositeUniforms {
    var pulse: Float
    var featureInvW: Float
    var featureInvH: Float
    var bloom0InvW: Float
    var bloom0InvH: Float
    var bloom1InvW: Float
    var bloom1InvH: Float
    var bloom2InvW: Float
    var bloom2InvH: Float
    var bloomStrength: Float
    var bloomWeight0: Float
    var bloomWeight1: Float
    var bloomWeight2: Float
    var exposureGain: Float
    var edgeActivity: Float
    var bloomActivity: Float
    var exposureActivity: Float
    var gradeSaturation: Float
    var gradeTemperature: Float
    var gradeContrast: Float
    var caPixels: Float
    var dstWidth: Float
    var dstHeight: Float
    var bloomEnabled: Float
    var gradeEnabled: Float
    var caEnabled: Float
    var edgeEnabled: Float
    var toneScale: Float
    var edgeOpacity: Float
    var glowOpacity: Float
    var maxAlpha: Float
    var motionEnabled: Float
    var motionStrength: Float
    var adaptation: AdaptationUniforms
    var hueCycleEnabled: Float
    var hueCycleRadians: Float
    var hdrOutput: Float
    var hdrPeakGain: Float
}

struct BloomLevel {
    let width: Int
    let height: Int
    let final: MTLTexture
    let scratch: MTLTexture
}

enum SourceUpdateOutcome {
    case fullUpdate
    case reusedStaticSource
    case failed
}

enum PostFXError: LocalizedError {
    case textureUnavailable(String)
    case samplerUnavailable

    var errorDescription: String? {
        switch self {
        case .textureUnavailable(let label): return "Could not create FX texture: \(label)"
        case .samplerUnavailable: return "Could not create FX sampler"
        }
    }
}

/// Owns the GPU-only intermediate textures and encodes the complete visual FX
/// pipeline: feature extraction -> 3-level bloom pyramid -> overlay / post
/// composite. The same processor is used by the live renderer and the headless
/// GPU self-test; only texture storage mode differs (`.private` vs `.shared`).
final class PostFXProcessor {
    let device: MTLDevice
    let pipelines: EdgeMetalPipelines
    let featureTexture: MTLTexture
    let motionMaskTexture: MTLTexture
    let lumaTextures: [MTLTexture]
    let motionWidth: Int
    let motionHeight: Int
    let adaptationWidth: Int
    let adaptationHeight: Int
    let luminanceStatsTexture: MTLTexture
    let luminanceStatsScratch: MTLTexture
    let bloomLevels: [BloomLevel]
    let featureWidth: Int
    let featureHeight: Int
    let storageMode: MTLStorageMode
    let linearSampler: MTLSamplerState
    private let motionReadbackBuffers: [MTLBuffer]
    private let motionReadbackBytesPerRow: Int
    private let motionReadbackZero: Data
    private let motionReadbackLock = NSLock()
    private var motionReadbackBusy: [Bool]
    private var motionReadbackCursor = 0
    private var motionReadbackGeneration: UInt64 = 0
    private var lastAppliedMotionGeneration: UInt64 = 0
    private var lastMotionWasStatic = false

    private(set) var hasSourceState = false
    private var lumaIndex = 0
    private var hasPreviousLuma = false
    private var fullSourceUpdateSequence: UInt64 = 0

    init(
        device: MTLDevice,
        featureSize: PixelSize,
        storageMode: MTLStorageMode = .private,
        hdrEnabled: Bool = false
    ) throws {
        self.device = device
        self.featureWidth = max(featureSize.width, 2)
        self.featureHeight = max(featureSize.height, 2)
        self.motionWidth = max(2, self.featureWidth / 4)
        self.motionHeight = max(2, self.featureHeight / 4)
        self.adaptationWidth = max(2, self.featureWidth / 16)
        self.adaptationHeight = max(2, self.featureHeight / 16)
        self.storageMode = storageMode
        let library = try MetalEdgeFactory.loadLibrary(device: device)
        self.pipelines = try MetalEdgeFactory.makeEdgePipelines(
            device: device,
            library: library,
            outputPixelFormat: hdrEnabled ? .rgba16Float : .bgra8Unorm
        )

        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else {
            throw PostFXError.samplerUnavailable
        }
        self.linearSampler = sampler

        let readbackBytesPerRow = ((self.motionWidth + 255) / 256) * 256
        var readbackBuffers: [MTLBuffer] = []
        for _ in 0..<3 {
            guard let buffer = device.makeBuffer(
                length: readbackBytesPerRow * self.motionHeight,
                options: .storageModeShared
            ) else {
                throw PostFXError.textureUnavailable("motion readback buffer")
            }
            buffer.label = "Reverie.FX.MotionReadback"
            readbackBuffers.append(buffer)
        }
        self.motionReadbackBuffers = readbackBuffers
        self.motionReadbackBytesPerRow = readbackBytesPerRow
        self.motionReadbackBusy = [Bool](repeating: false, count: readbackBuffers.count)
        self.motionReadbackZero = Data(count: readbackBytesPerRow * self.motionHeight)

        self.featureTexture = try Self.makeLightTexture(
            device: device,
            width: self.featureWidth,
            height: self.featureHeight,
            label: "Reverie.FX.Feature",
            storageMode: storageMode
        )
        let motionDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: self.motionWidth,
            height: self.motionHeight,
            mipmapped: false
        )
        motionDescriptor.usage = [.shaderRead, .renderTarget]
        motionDescriptor.storageMode = storageMode
        guard let motionMask = device.makeTexture(descriptor: motionDescriptor) else {
            throw PostFXError.textureUnavailable("motion mask")
        }
        motionMask.label = "Reverie.FX.MotionMask"
        self.motionMaskTexture = motionMask
        var lumas: [MTLTexture] = []
        for index in 0..<2 {
            guard let luma = device.makeTexture(descriptor: motionDescriptor) else {
                throw PostFXError.textureUnavailable("motion luma \(index)")
            }
            luma.label = "Reverie.FX.Luma\(index)"
            lumas.append(luma)
        }
        self.lumaTextures = lumas
        self.luminanceStatsTexture = try Self.makeLightTexture(
            device: device,
            width: self.adaptationWidth,
            height: self.adaptationHeight,
            label: "Reverie.FX.LuminanceStats",
            storageMode: storageMode
        )
        self.luminanceStatsScratch = try Self.makeLightTexture(
            device: device,
            width: self.adaptationWidth,
            height: self.adaptationHeight,
            label: "Reverie.FX.LuminanceStats.Scratch",
            storageMode: storageMode
        )

        var levels: [BloomLevel] = []
        var levelWidth = self.featureWidth
        var levelHeight = self.featureHeight
        for index in 0..<3 {
            levelWidth = max(1, levelWidth / 2)
            levelHeight = max(1, levelHeight / 2)
            let finalTexture = try Self.makeLightTexture(
                device: device,
                width: levelWidth,
                height: levelHeight,
                label: "Reverie.FX.Bloom\(index)",
                storageMode: storageMode
            )
            let scratchTexture = try Self.makeLightTexture(
                device: device,
                width: levelWidth,
                height: levelHeight,
                label: "Reverie.FX.Bloom\(index).Scratch",
                storageMode: storageMode
            )
            levels.append(BloomLevel(width: levelWidth, height: levelHeight, final: finalTexture, scratch: scratchTexture))
        }
        self.bloomLevels = levels
    }

    private static func makeLightTexture(
        device: MTLDevice,
        width: Int,
        height: Int,
        label: String,
        storageMode: MTLStorageMode
    ) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead, .renderTarget]
        descriptor.storageMode = storageMode
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw PostFXError.textureUnavailable(label)
        }
        texture.label = label
        return texture
    }

    // MARK: - Source update passes (run only when a new capture frame arrives)

    @discardableResult
    func encodeSourceUpdate(
        sourceTexture: MTLTexture,
        commandBuffer: MTLCommandBuffer,
        configuration: PulseFXConfiguration
    ) -> Bool {
        guard sourceTexture.width == featureWidth, sourceTexture.height == featureHeight else {
            return false
        }

        guard encodeLuminanceStats(
            sourceTexture: sourceTexture,
            commandBuffer: commandBuffer
        ) else { return false }

        guard encodeFeatureExtract(
            sourceTexture: sourceTexture,
            commandBuffer: commandBuffer,
            configuration: configuration
        ) else { return false }

        guard encodeMotionAnalysis(
            sourceTexture: sourceTexture,
            commandBuffer: commandBuffer,
            configuration: configuration
        ) else { return false }

        if configuration.multiScaleBloom.enabled {
            var downsampleSource: MTLTexture = featureTexture
            for level in bloomLevels {
                guard encodeDownsample(
                    source: downsampleSource,
                    destination: level.final,
                    commandBuffer: commandBuffer
                ) else { return false }
                guard encodeBlur(
                    source: level.final,
                    destination: level.scratch,
                    direction: SIMD2<Float>(1, 0),
                    commandBuffer: commandBuffer,
                    label: "FX.Bloom.H"
                ) else { return false }
                guard encodeBlur(
                    source: level.scratch,
                    destination: level.final,
                    direction: SIMD2<Float>(0, 1),
                    commandBuffer: commandBuffer,
                    label: "FX.Bloom.V"
                ) else { return false }
                downsampleSource = level.final
            }
        }

        hasSourceState = true
        return true
    }

    /// Live-renderer entry point with a GPU-side static-screen fast path.
    ///
    /// The motion mask is the existing whole-screen change sensor. It is
    /// copied into a tiny shared staging buffer (async, after the command buffer
    /// completes) so the next source update can skip luminance stats, feature
    /// extraction and the whole bloom pyramid when the screen is unchanged.
    /// The screen's feature textures stay valid, and the composite still runs
    /// at the display refresh rate for pulse animation and Ambient.
    ///
    /// If the first changed frame is still classified from the previous quiet
    /// result, its freshly encoded motion mask suppresses light in the changed
    /// regions for that one frame; the next frame does a full feature update.
    /// `resetStaticSourceReuse()` is called on idle wake and config changes.
    @discardableResult
    func encodeSourceUpdateWithStaticReuse(
        sourceTexture: MTLTexture,
        commandBuffer: MTLCommandBuffer,
        configuration: PulseFXConfiguration,
        allowStaticReuse: Bool,
        workloadLevel: Int
    ) -> SourceUpdateOutcome {
        guard sourceTexture.width == featureWidth, sourceTexture.height == featureHeight else {
            return .failed
        }
        let motionAvailable = configuration.motionSuppression.enabled
        if !allowStaticReuse || !motionAvailable {
            return encodeSourceUpdate(
                sourceTexture: sourceTexture,
                commandBuffer: commandBuffer,
                configuration: configuration
            ) ? .fullUpdate : .failed
        }

        guard encodeMotionAnalysis(
            sourceTexture: sourceTexture,
            commandBuffer: commandBuffer,
            configuration: configuration
        ) else { return .failed }
        scheduleMotionReadback(commandBuffer: commandBuffer)

        if hasSourceState, isPreviousSourceStatic() {
            return .reusedStaticSource
        }

        fullSourceUpdateSequence &+= 1
        let firstUpdate = !hasSourceState
        let statsStride = Self.luminanceStatsStride(for: workloadLevel)
        let bloomStride = Self.bloomUpdateStride(for: workloadLevel)
        if firstUpdate || fullSourceUpdateSequence % UInt64(statsStride) == 0 {
            guard encodeLuminanceStats(sourceTexture: sourceTexture, commandBuffer: commandBuffer) else {
                return .failed
            }
        }
        guard encodeFeatureExtract(
            sourceTexture: sourceTexture,
            commandBuffer: commandBuffer,
            configuration: configuration
        ) else { return .failed }
        if configuration.multiScaleBloom.enabled,
           firstUpdate || fullSourceUpdateSequence % UInt64(bloomStride) == 0 {
            guard encodeBloom(commandBuffer: commandBuffer) else { return .failed }
        }
        hasSourceState = true
        return .fullUpdate
    }

    static func luminanceStatsStride(for workloadLevel: Int) -> Int {
        switch workloadLevel {
        case ...0: return 1
        case 1...2: return 2
        default: return 4
        }
    }

    static func bloomUpdateStride(for workloadLevel: Int) -> Int {
        workloadLevel >= 2 ? 2 : 1
    }

    /// Invalidate the GPU static-screen hint after idle/settings changes. The
    /// next source update is forced through the full feature path so a resumé
    /// from Idle never uses a stale feature texture or motion history.
    func resetStaticSourceReuse() {
        motionReadbackLock.lock()
        lastAppliedMotionGeneration = motionReadbackGeneration
        lastMotionWasStatic = false
        motionReadbackLock.unlock()
        hasPreviousLuma = false
        // Force the next update through the complete luminance/feature/bloom
        // path after a wake or configuration change.
        hasSourceState = false
    }

    private func isPreviousSourceStatic() -> Bool {
        motionReadbackLock.lock()
        defer { motionReadbackLock.unlock() }
        return lastAppliedMotionGeneration > 0 && lastMotionWasStatic
    }

    private func scheduleMotionReadback(commandBuffer: MTLCommandBuffer) {
        motionReadbackLock.lock()
        var slot: Int?
        for offset in 0..<motionReadbackBuffers.count {
            let candidate = (motionReadbackCursor + offset) % motionReadbackBuffers.count
            if !motionReadbackBusy[candidate] {
                slot = candidate
                break
            }
        }
        guard let slot else {
            motionReadbackLock.unlock()
            return
        }
        motionReadbackBusy[slot] = true
        motionReadbackCursor = (slot + 1) % motionReadbackBuffers.count
        motionReadbackGeneration &+= 1
        let generation = motionReadbackGeneration
        motionReadbackLock.unlock()

        let buffer = motionReadbackBuffers[slot]
        guard let blit = commandBuffer.makeBlitCommandEncoder() else {
            motionReadbackLock.lock()
            motionReadbackBusy[slot] = false
            motionReadbackLock.unlock()
            return
        }
        blit.label = "FX.MotionReadback"
        blit.copy(
            from: motionMaskTexture,
            sourceSlice: 0,
            sourceLevel: 0,
            sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: motionWidth, height: motionHeight, depth: 1),
            to: buffer,
            destinationOffset: 0,
            destinationBytesPerRow: motionReadbackBytesPerRow,
            destinationBytesPerImage: motionReadbackBytesPerRow * motionHeight
        )
        blit.endEncoding()

        let byteCount = motionReadbackBytesPerRow * motionHeight
        commandBuffer.addCompletedHandler { [weak self] completed in
            guard let self else { return }
            var isStatic = false
            if completed.error == nil {
                isStatic = self.motionReadbackZero.withUnsafeBytes { zero in
                    memcmp(buffer.contents(), zero.baseAddress!, byteCount) == 0
                }
            }
            self.motionReadbackLock.lock()
            if completed.error == nil, generation >= self.lastAppliedMotionGeneration {
                self.lastAppliedMotionGeneration = generation
                self.lastMotionWasStatic = isStatic
            }
            self.motionReadbackBusy[slot] = false
            self.motionReadbackLock.unlock()
        }
    }

    private func encodeFeatureExtract(
        sourceTexture: MTLTexture,
        commandBuffer: MTLCommandBuffer,
        configuration: PulseFXConfiguration
    ) -> Bool {
        guard let featureEncoder = commandBuffer.makeRenderCommandEncoder(
            descriptor: colorPass(target: featureTexture, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
        ) else {
            return false
        }
        featureEncoder.label = "FX.FeatureExtract"
        var featureUniforms = Self.makeFeatureUniforms(
            configuration: configuration,
            featureWidth: featureWidth,
            featureHeight: featureHeight
        )
        featureEncoder.setRenderPipelineState(pipelines.featureExtract)
        featureEncoder.setFragmentTexture(sourceTexture, index: 0)
        featureEncoder.setFragmentTexture(luminanceStatsTexture, index: 1)
        featureEncoder.setFragmentSamplerState(linearSampler, index: 0)
        featureEncoder.setFragmentBytes(&featureUniforms, length: MemoryLayout<FeatureUniforms>.stride, index: 0)
        featureEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        featureEncoder.endEncoding()
        return true
    }

    private func encodeBloom(commandBuffer: MTLCommandBuffer) -> Bool {
        var downsampleSource: MTLTexture = featureTexture
        for level in bloomLevels {
            guard encodeDownsample(
                source: downsampleSource,
                destination: level.final,
                commandBuffer: commandBuffer
            ) else { return false }
            guard encodeBlur(
                source: level.final,
                destination: level.scratch,
                direction: SIMD2<Float>(1, 0),
                commandBuffer: commandBuffer,
                label: "FX.Bloom.H"
            ) else { return false }
            guard encodeBlur(
                source: level.scratch,
                destination: level.final,
                direction: SIMD2<Float>(0, 1),
                commandBuffer: commandBuffer,
                label: "FX.Bloom.V"
            ) else { return false }
            downsampleSource = level.final
        }
        return true
    }

    private func encodeLuminanceStats(
        sourceTexture: MTLTexture,
        commandBuffer: MTLCommandBuffer
    ) -> Bool {
        // 1) 9-tap prefilter at detail/16 produces (mean luma, luma stddev,
        //    mean saturation). 2) separable 9-tap Gaussian blurs the map so
        //    thresholds transition smoothly across dark/light region borders.
        guard let encoder = commandBuffer.makeRenderCommandEncoder(
            descriptor: colorPass(target: luminanceStatsTexture, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
        ) else { return false }
        encoder.label = "FX.LuminancePrefilter"
        var uniforms = LuminancePrefilterUniforms(
            stepUV: SIMD2<Float>(
                0.85 / Float(max(adaptationWidth, 1)),
                0.85 / Float(max(adaptationHeight, 1))
            ),
            pad: .zero
        )
        encoder.setRenderPipelineState(pipelines.luminancePrefilter)
        encoder.setFragmentTexture(sourceTexture, index: 0)
        encoder.setFragmentSamplerState(linearSampler, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<LuminancePrefilterUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()

        guard encodeBlur(
            source: luminanceStatsTexture,
            destination: luminanceStatsScratch,
            direction: SIMD2<Float>(1, 0),
            commandBuffer: commandBuffer,
            label: "FX.LuminanceStats.H"
        ) else { return false }
        guard encodeBlur(
            source: luminanceStatsScratch,
            destination: luminanceStatsTexture,
            direction: SIMD2<Float>(0, 1),
            commandBuffer: commandBuffer,
            label: "FX.LuminanceStats.V"
        ) else { return false }
        return true
    }

    private func encodeMotionAnalysis(
        sourceTexture: MTLTexture,
        commandBuffer: MTLCommandBuffer,
        configuration: PulseFXConfiguration
    ) -> Bool {
        let nextLumaIndex = 1 - lumaIndex
        let currentLuma = lumaTextures[nextLumaIndex]
        let previousLuma = lumaTextures[lumaIndex]

        // 1) Low-res luma snapshot of the current frame (fullscreen sample).
        guard let lumaEncoder = commandBuffer.makeRenderCommandEncoder(
            descriptor: colorPass(target: currentLuma, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
        ) else { return false }
        lumaEncoder.label = "FX.MotionLuma"
        lumaEncoder.setRenderPipelineState(pipelines.motionLuma)
        lumaEncoder.setFragmentTexture(sourceTexture, index: 0)
        lumaEncoder.setFragmentSamplerState(linearSampler, index: 0)
        lumaEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        lumaEncoder.endEncoding()

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = motionMaskTexture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let maskEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return false
        }
        maskEncoder.label = "FX.MotionMask"
        if hasPreviousLuma {
            let motion = configuration.motionSuppression
            var uniforms = MotionAnalysisUniforms(
                texelSize: SIMD2<Float>(1.0 / Float(max(motionWidth, 1)), 1.0 / Float(max(motionHeight, 1))),
                differenceLow: max(0, motion.differenceLow),
                differenceHigh: max(motion.differenceLow + 0.001, motion.differenceHigh),
                dilationTexels: max(0, motion.dilationTexels)
            )
            maskEncoder.setRenderPipelineState(pipelines.motionMask)
            maskEncoder.setFragmentTexture(currentLuma, index: 0)
            maskEncoder.setFragmentTexture(previousLuma, index: 1)
            maskEncoder.setFragmentSamplerState(linearSampler, index: 0)
            maskEncoder.setFragmentBytes(&uniforms, length: MemoryLayout<MotionAnalysisUniforms>.stride, index: 0)
            maskEncoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        maskEncoder.endEncoding()

        lumaIndex = nextLumaIndex
        hasPreviousLuma = true
        return true
    }

    private func encodeDownsample(
        source: MTLTexture,
        destination: MTLTexture,
        commandBuffer: MTLCommandBuffer
    ) -> Bool {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(
            descriptor: colorPass(target: destination, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
        ) else { return false }
        encoder.label = "FX.Bloom.Downsample"
        var uniforms = BloomDownsampleUniforms(
            sourceTexelSize: SIMD2<Float>(1.0 / Float(max(source.width, 1)), 1.0 / Float(max(source.height, 1)))
        )
        encoder.setRenderPipelineState(pipelines.bloomDownsample)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentSamplerState(linearSampler, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<BloomDownsampleUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    private func encodeBlur(
        source: MTLTexture,
        destination: MTLTexture,
        direction: SIMD2<Float>,
        commandBuffer: MTLCommandBuffer,
        label: String
    ) -> Bool {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(
            descriptor: colorPass(target: destination, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
        ) else { return false }
        encoder.label = label
        var uniforms = BloomBlurUniforms(
            sourceTexelSize: SIMD2<Float>(1.0 / Float(max(source.width, 1)), 1.0 / Float(max(source.height, 1))),
            direction: direction
        )
        encoder.setRenderPipelineState(pipelines.bloomBlur)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentSamplerState(linearSampler, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<BloomBlurUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    // MARK: - Composite pass (runs at render rate, reuses cached feature/bloom)

    @discardableResult
    func encodeComposite(
        commandBuffer: MTLCommandBuffer,
        target: MTLTexture,
        targetSize: CGSize,
        pulse: Double,
        modulePulses: ModulePulseState? = nil,
        configuration: PulseFXConfiguration,
        postProcessMode: Bool,
        sourceTexture: MTLTexture?,
        hueCycleRadians: Float = 0,
        hdrPeakGain: Float = 0,
        clear: Bool = true
    ) -> Bool {
        guard hasSourceState else { return false }
        if postProcessMode && sourceTexture == nil {
            return false
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = clear ? .clear : .load
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return false
        }
        encoder.label = postProcessMode ? "FX.PostComposite" : "FX.OverlayComposite"

        var uniforms = Self.makeCompositeUniforms(
            configuration: configuration,
            pulse: pulse,
            modulePulses: modulePulses,
            hueCycleRadians: hueCycleRadians,
            hdrPeakGain: hdrPeakGain,
            targetWidth: Int(targetSize.width.rounded()),
            targetHeight: Int(targetSize.height.rounded()),
            featureWidth: featureWidth,
            featureHeight: featureHeight,
            bloomLevels: bloomLevels,
            postProcessMode: postProcessMode
        )
        encoder.setRenderPipelineState(postProcessMode ? pipelines.postComposite : pipelines.overlayComposite)
        encoder.setFragmentTexture(featureTexture, index: 0)
        encoder.setFragmentTexture(bloomLevels[0].final, index: 1)
        encoder.setFragmentTexture(bloomLevels[1].final, index: 2)
        encoder.setFragmentTexture(bloomLevels[2].final, index: 3)
        if postProcessMode, let sourceTexture {
            // Only the independent full-frame post-process shader ever receives
            // a source texture. The default overlay must not sample/re-display it.
            encoder.setFragmentTexture(sourceTexture, index: 4)
            encoder.setFragmentTexture(motionMaskTexture, index: 5)
            encoder.setFragmentTexture(luminanceStatsTexture, index: 6)
        } else {
            encoder.setFragmentTexture(motionMaskTexture, index: 4)
            encoder.setFragmentTexture(luminanceStatsTexture, index: 5)
        }
        encoder.setFragmentSamplerState(linearSampler, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<CompositeUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    @discardableResult
    func encodeDebugView(
        commandBuffer: MTLCommandBuffer,
        target: MTLTexture,
        targetSize: CGSize,
        mode: FXDebugView,
        configuration: PulseFXConfiguration
    ) -> Bool {
        guard hasSourceState, mode != .off else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else {
            return false
        }
        encoder.label = "FX.DebugView.\(mode.rawValue)"
        var uniforms = Self.makeDebugViewUniforms(configuration: configuration, mode: mode)
        encoder.setRenderPipelineState(pipelines.debugView)
        encoder.setFragmentTexture(luminanceStatsTexture, index: 0)
        encoder.setFragmentTexture(featureTexture, index: 1)
        encoder.setFragmentTexture(bloomLevels[0].final, index: 2)
        encoder.setFragmentTexture(bloomLevels[1].final, index: 3)
        encoder.setFragmentTexture(bloomLevels[2].final, index: 4)
        encoder.setFragmentTexture(motionMaskTexture, index: 5)
        encoder.setFragmentSamplerState(linearSampler, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<DebugViewUniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    static func makeDebugViewUniforms(
        configuration: PulseFXConfiguration,
        mode: FXDebugView
    ) -> DebugViewUniforms {
        let bloom = configuration.multiScaleBloom
        let w0 = max(0, bloom.weightFine)
        let w1 = max(0, bloom.weightMid)
        let w2 = max(0, bloom.weightWide)
        let sum = w0 + w1 + w2
        let weights = sum > 1e-6 ? (w0 / sum, w1 / sum, w2 / sum) : (0, 0, 0)
        return DebugViewUniforms(
            mode: mode.shaderMode,
            bloomStrength: bloom.enabled ? max(0, bloom.strength) : 0,
            bloomWeight0: weights.0,
            bloomWeight1: weights.1,
            bloomWeight2: weights.2,
            adaptation: makeAdaptationUniforms(configuration.localAdaptation)
        )
    }

    private func colorPass(target: MTLTexture, clear: MTLClearColor) -> MTLRenderPassDescriptor {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = target
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].storeAction = .store
        descriptor.colorAttachments[0].clearColor = clear
        return descriptor
    }

    // MARK: - Uniform construction

    static func makeAdaptationUniforms(_ a: LocalLuminanceAdaptation) -> AdaptationUniforms {
        AdaptationUniforms(
            enabled: a.enabled ? 1 : 0,
            strength: min(max(a.strength, 0), 1),
            darkLuma: min(max(a.darkLuma, 0), 0.95),
            midLuma: min(max(a.midLuma, a.darkLuma + 0.01), 0.98),
            brightLuma: min(max(a.brightLuma, 0), 0.99),
            whiteLuma: min(max(a.whiteLuma, a.brightLuma + 0.01), 0.995),
            contrastLow: max(a.contrastLow, 0),
            contrastHigh: max(a.contrastHigh, a.contrastLow + 0.001),
            saturationLow: max(a.saturationLow, 0),
            saturationHigh: max(a.saturationHigh, a.saturationLow + 0.001),
            darkEdgeGain: max(a.darkEdgeGain, 0),
            darkBloomGain: max(a.darkBloomGain, 0),
            darkExposureGain: max(a.darkExposureGain, 0),
            darkColorGain: max(a.darkColorGain, 0),
            darkHighlightGain: max(a.darkHighlightGain, 0),
            lightEdgeGain: max(a.lightEdgeGain, 0),
            lightBloomGain: max(a.lightBloomGain, 0),
            lightExposureGain: max(a.lightExposureGain, 0),
            lightColorGain: max(a.lightColorGain, 0),
            lightHighlightGain: max(a.lightHighlightGain, 0),
            whiteEdgeGain: max(a.whiteEdgeGain, 0),
            whiteBloomGain: max(a.whiteBloomGain, 0),
            whiteExposureGain: max(a.whiteExposureGain, 0),
            whiteColorGain: max(a.whiteColorGain, 0),
            whiteHighlightGain: max(a.whiteHighlightGain, 0),
            contrastEdgeBoost: max(a.contrastEdgeBoost, 0),
            contrastBloomBoost: max(a.contrastBloomBoost, 0),
            saturationColorBoost: max(a.saturationColorBoost, 0)
        )
    }

    static func makeFeatureUniforms(
        configuration: PulseFXConfiguration,
        featureWidth: Int,
        featureHeight: Int
    ) -> FeatureUniforms {
        let edge = configuration.sourceColorAwareEdgeGlow
        let highlight = configuration.highlightExtraction
        let low = min(max(edge.lowThreshold, 0.001), 0.98)
        let high = min(max(edge.highThreshold, low + 0.002), 1.5)
        let hlLow = min(max(highlight.lumaLow, 0.0), 0.98)
        let hlHigh = min(max(highlight.lumaHigh, hlLow + 0.002), 1.5)
        let style = configuration.edgeColorStyle
        return FeatureUniforms(
            texelSize: SIMD2<Float>(1.0 / Float(max(featureWidth, 1)), 1.0 / Float(max(featureHeight, 1))),
            edgeEnabled: edge.enabled ? 1 : 0,
            edgeLow: low,
            edgeHigh: high,
            highlightEnabled: highlight.enabled ? 1 : 0,
            highlightLow: hlLow,
            highlightHigh: hlHigh,
            highlightStrength: max(0, highlight.strength),
            glowEnabled: edge.enabled ? 1 : 0,
            glowSourceMix: min(max(edge.sourceMix, 0), 1),
            glowSaturation: max(0, edge.saturationBoost),
            glowCoolAccent: min(max(edge.coolAccent, 0), 1),
            glowColorRadius: max(1, edge.colorSampleRadiusPixels),
            glowNeighborMix: min(max(edge.neighborColorMix, 0), 1),
            glowOriginalColorGain: style.enabled ? max(0.01, style.originalColorGain) : 1,
            glowBackgroundInfluence: style.enabled ? min(max(style.backgroundInfluence, 0), 1) : 0,
            glowAccentHueRadians: style.enabled ? style.accentHueDegrees * .pi / 180 : 0,
            glowAccentStrength: style.enabled ? max(0, style.accentStrength) : 1,
            adaptation: Self.makeAdaptationUniforms(configuration.localAdaptation)
        )
    }

    static func makeCompositeUniforms(
        configuration: PulseFXConfiguration,
        pulse: Double,
        modulePulses: ModulePulseState? = nil,
        hueCycleRadians: Float = 0,
        hdrPeakGain: Float = 0,
        targetWidth: Int,
        targetHeight: Int,
        featureWidth: Int,
        featureHeight: Int,
        bloomLevels: [BloomLevel],
        postProcessMode: Bool
    ) -> CompositeUniforms {
        let p = Float(min(max(pulse.isFinite ? pulse : 0, 0), 1))
        let edge = configuration.sourceColorAwareEdgeGlow
        let grade = configuration.dynamicColorGrading
        let exposure = configuration.audioReactiveExposure
        let bloom = configuration.multiScaleBloom
        let chromatic = configuration.chromaticAberration

        let state = modulePulses ?? ModulePulseMapper.staticState(
            rawPulse: p,
            response: configuration.modulePulseResponse
        )
        let ambientLevel = min(max(configuration.ambient.level, 0), 0.8)
        let postStrength = min(max(configuration.postProcessEffectStrength, 0), 2)
        func activity(_ modulePulse: Float) -> Float {
            let raw = configuration.ambient.enabled
                ? ambientLevel + (1 - ambientLevel) * modulePulse
                : modulePulse
            return postProcessMode ? raw * postStrength : raw
        }
        let edgeActivity = activity(state.edge)
        let bloomActivity = activity(state.bloom)
        let exposureActivity = activity(state.exposure)

        let rawWeight0 = max(0, bloom.weightFine)
        let rawWeight1 = max(0, bloom.weightMid)
        let rawWeight2 = max(0, bloom.weightWide)
        let weightSum = rawWeight0 + rawWeight1 + rawWeight2
        let weights: (Float, Float, Float)
        if bloom.enabled && weightSum > 1e-6 {
            weights = (rawWeight0 / weightSum, rawWeight1 / weightSum, rawWeight2 / weightSum)
        } else {
            weights = (0, 0, 0)
        }

        let exposureGain: Float
        let enabledGrade: Bool
        let saturation: Float
        let temperature: Float
        let contrast: Float
        let caPixels: Float

        if postProcessMode {
            exposureGain = exposure.enabled ? exp2(state.exposure * exposure.postProcessEV) : 1
            enabledGrade = grade.enabled
            saturation = grade.postProcessSaturation + state.grading * grade.postProcessPulseSaturation
            temperature = grade.postProcessTemperature + state.grading * grade.postProcessPulseWarmth
            contrast = grade.postProcessContrast
            caPixels = chromatic.enabled ? max(0, chromatic.postProcessPixelsAtFullPulse) * state.chromatic : 0
        } else {
            exposureGain = exposure.enabled ? exp2(state.exposure * exposure.overlayEV) : 1
            enabledGrade = grade.enabled
            saturation = grade.overlaySaturation + state.grading * grade.overlayPulseSaturation
            temperature = grade.overlayTemperature + state.grading * grade.overlayPulseWarmth
            contrast = grade.overlayContrast
            caPixels = chromatic.enabled ? max(0, chromatic.overlayPixelsAtFullPulse) * state.chromatic : 0
        }

        let inv0 = bloomLevels.count > 0 ? bloomLevels[0] : nil
        let inv1 = bloomLevels.count > 1 ? bloomLevels[1] : nil
        let inv2 = bloomLevels.count > 2 ? bloomLevels[2] : nil

        return CompositeUniforms(
            pulse: p,
            featureInvW: 1.0 / Float(max(featureWidth, 1)),
            featureInvH: 1.0 / Float(max(featureHeight, 1)),
            bloom0InvW: 1.0 / Float(max(inv0?.width ?? 1, 1)),
            bloom0InvH: 1.0 / Float(max(inv0?.height ?? 1, 1)),
            bloom1InvW: 1.0 / Float(max(inv1?.width ?? 1, 1)),
            bloom1InvH: 1.0 / Float(max(inv1?.height ?? 1, 1)),
            bloom2InvW: 1.0 / Float(max(inv2?.width ?? 1, 1)),
            bloom2InvH: 1.0 / Float(max(inv2?.height ?? 1, 1)),
            bloomStrength: bloom.enabled ? max(0, bloom.strength) : 0,
            bloomWeight0: weights.0,
            bloomWeight1: weights.1,
            bloomWeight2: weights.2,
            exposureGain: exposureGain,
            edgeActivity: edgeActivity,
            bloomActivity: bloomActivity,
            exposureActivity: exposureActivity,
            gradeSaturation: enabledGrade ? saturation : 1,
            gradeTemperature: enabledGrade ? temperature : 0,
            gradeContrast: enabledGrade ? contrast : 1,
            caPixels: caPixels,
            dstWidth: Float(max(targetWidth, 1)),
            dstHeight: Float(max(targetHeight, 1)),
            bloomEnabled: bloom.enabled ? 1 : 0,
            gradeEnabled: enabledGrade ? 1 : 0,
            caEnabled: (chromatic.enabled && caPixels > 0.001) ? 1 : 0,
            edgeEnabled: edge.enabled ? 1 : 0,
            toneScale: max(0.01, configuration.overlayBlend.toneScale),
            edgeOpacity: min(max(configuration.overlayBlend.edgeOpacity, 0), 1),
            glowOpacity: min(max(configuration.overlayBlend.glowOpacity, 0), 1),
            maxAlpha: min(max(configuration.overlayBlend.maxAlpha, 0), 1),
            motionEnabled: configuration.motionSuppression.enabled ? 1 : 0,
            motionStrength: min(max(configuration.motionSuppression.strength, 0), 1),
            adaptation: Self.makeAdaptationUniforms(configuration.localAdaptation),
            hueCycleEnabled: configuration.edgeColorStyle.hueCycleEnabled ? 1 : 0,
            hueCycleRadians: hueCycleRadians,
            hdrOutput: hdrPeakGain > 0 ? 1 : 0,
            hdrPeakGain: max(1, hdrPeakGain)
        )
    }
}
