import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Metal
import PulseEdgeCore
import UniformTypeIdentifiers

struct FXPresetQualityCheck: Codable {
    let name: String
    let passed: Bool
    let detail: String
}

struct FXPresetSampleResult: Codable {
    let preset: String
    let scene: String
    let pulse: Double
    let meanAlphaByte: Double
    let maxAlphaByte: Int
    let darkRegionMeanAlphaByte: Double?
    let lightRegionMeanAlphaByte: Double?
    let meanLumaDelta255: Double
    let minLumaDelta255: Double
    let darkerFractionOver2: Double
    let brighterFractionOver12: Double
    let sharpnessRatio: Double
    let meanOverlayChroma: Double
    let dominantHueFraction: Double
    let changedFractionOver2: Double
}

struct FXPresetMotionResult: Codable {
    let preset: String
    let scenario: String
    let pulse: Double
    let motionOffChangedAlpha: Int
    let motionOnChangedAlpha: Int
    let staticOutsideAlpha: Int
    let changedX: Int
    let changedY: Int
    let changedSourceLumaDelta255: Double
    let motionOffChangedMeanAlpha: Double
    let motionOnChangedMeanAlpha: Double
    let changedMeanAlphaReduction: Double
    let passed: Bool
}

struct FXPresetQualityReport: Codable {
    let stage: String
    let passed: Bool
    let textureSize: [Int]
    let checks: [FXPresetQualityCheck]
    let results: [FXPresetSampleResult]
    let motionResults: [FXPresetMotionResult]
    let debugDumpDirectory: String?
}

enum FXPresetTestError: LocalizedError {
    case textureUnavailable(String)
    case encodingFailed(String)
    case commandBufferFailed(String)

    var errorDescription: String? {
        switch self {
        case .textureUnavailable(let name): return "Preset test texture unavailable: \(name)"
        case .encodingFailed(let name): return "Preset test encoding failed: \(name)"
        case .commandBufferFailed(let message): return "Preset test command buffer failed: \(message)"
        }
    }
}

/// Deterministic four-preset × three-pulse luminance/quality matrix on
/// synthetic desktops (black, dark gray, white, mixed terminal/web, high
/// contrast text, saturated colour, static window) plus scrolling-text and
/// fast-window-switch motion sequences.
enum FXPresetQualityTest {
    private struct Scene {
        let name: String
        let bytes: [UInt8]
        let darkRegion: CGRect?
        let lightRegion: CGRect?
    }

    static func run(debugDumpDir: String? = nil) throws -> FXPresetQualityReport {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw FXPresetTestError.commandBufferFailed("no Metal device/queue")
        }
        let width = 768
        let height = 384
        let processor = try PostFXProcessor(
            device: device,
            featureSize: PixelSize(width: width, height: height),
            storageMode: .shared
        )
        let scenes = makeScenes(width: width, height: height)
        var sceneTextures: [String: MTLTexture] = [:]
        for scene in scenes {
            sceneTextures[scene.name] = try textureFromBytes(device: device, width: width, height: height, bytes: scene.bytes)
        }

        let pulses: [Double] = [0, 0.5, 1]
        var results: [FXPresetSampleResult] = []
        var zeroAmbientNonZeroBytes = 0
        var immersiveAmbientZeroMaxAlpha = 0
        var maxAlphaViolations: [String] = []
        var darkMeanAlphas: [String: [Double]] = [:]
        var whiteSceneResults: [String: [FXPresetSampleResult]] = [:]
        var mixedResults: [String: [FXPresetSampleResult]] = [:]
        var sharpnessFailures: [String] = []
        var colorfulResults: [String: [FXPresetSampleResult]] = [:]

        for preset in VisualPreset.allCases {
            let presetConfig = preset.configuration()
            for scene in scenes {
                guard let source = sceneTextures[scene.name] else { continue }
                for pulse in pulses {
                    let overlay = try renderOverlay(
                        processor: processor, device: device, queue: queue,
                        source: source, width: width, height: height,
                        pulse: pulse, configuration: presetConfig
                    )
                    let metric = measure(
                        overlay: overlay,
                        source: scene.bytes,
                        width: width, height: height,
                        preset: preset.rawValue,
                        scene: scene.name,
                        pulse: pulse,
                        darkRegion: scene.darkRegion,
                        lightRegion: scene.lightRegion
                    )
                    results.append(metric)
                    let alphaLimit = Int((presetConfig.overlayBlend.maxAlpha * 255.0).rounded(.up)) + 1
                    if metric.maxAlphaByte > alphaLimit {
                        maxAlphaViolations.append("\(preset.rawValue)/\(scene.name)/p=\(pulse): \(metric.maxAlphaByte)>\(alphaLimit)")
                    }
                    if scene.name == "white" {
                        whiteSceneResults[preset.rawValue, default: []].append(metric)
                    }
                    if scene.name == "matchedSplit" {
                        mixedResults[preset.rawValue, default: []].append(metric)
                    }
                    if scene.name == "colorfulImage" {
                        colorfulResults[preset.rawValue, default: []].append(metric)
                    }
                    if scene.darkRegion != nil, pulse > 0 {
                        darkMeanAlphas[preset.rawValue, default: []].append(metric.meanAlphaByte)
                    }
                    if pulse > 0, scene.name == "highContrastText" {
                        let minimumRatio = pulse >= 0.99 ? 0.72 : 0.85
                        if metric.sharpnessRatio < minimumRatio {
                            sharpnessFailures.append("\(preset.rawValue)/p=\(pulse): \(String(format: "%.4f", metric.sharpnessRatio)) < \(minimumRatio)")
                        }
                    }
                }

                // Every preset must be byte-exact transparent at pulse=0 when
                // its Ambient option is turned off, on every scene.
                var noAmbient = presetConfig
                noAmbient.ambient.enabled = false
                let zeroOverlay = try renderOverlay(
                    processor: processor, device: device, queue: queue,
                    source: source, width: width, height: height,
                    pulse: 0, configuration: noAmbient
                )
                zeroAmbientNonZeroBytes += zeroOverlay.reduce(0) { $0 + ($1 == 0 ? 0 : 1) }

                // Immersive's ambient is an explicit optional floor: report how
                // strong it is at pulse=0 (it must stay visible but bounded).
                if preset == .immersive {
                    let ambientOverlay = try renderOverlay(
                        processor: processor, device: device, queue: queue,
                        source: source, width: width, height: height,
                        pulse: 0, configuration: presetConfig
                    )
                    immersiveAmbientZeroMaxAlpha = max(immersiveAmbientZeroMaxAlpha, maxAlpha(ambientOverlay))
                }
            }
        }

        // Motion: scrolling text and fast window switching, all presets, pulse .5/1.
        let motionBase = try makeMotionScenes(width: width, height: height, device: device)
        var motionResults: [FXPresetMotionResult] = []
        for preset in VisualPreset.allCases {
            let config = preset.configuration()
            var motionOffConfig = config
            motionOffConfig.motionSuppression.enabled = false
            let scenarios: [(name: String, a: MTLTexture, b: MTLTexture, bytesA: [UInt8], bytesB: [UInt8], region: CGRect)] = [
                ("scrollingText", motionBase.scrollA, motionBase.scrollB, motionBase.scrollABytes, motionBase.scrollBBytes, motionBase.scrollRegion),
                ("fastWindowSwitch", motionBase.switchA, motionBase.switchB, motionBase.switchABytes, motionBase.switchBBytes, motionBase.switchRegion)
            ]
            for scenario in scenarios {
                for pulse in [0.5, 1.0] {
                    let off = try renderMotion(
                        processor: processor, device: device, queue: queue,
                        sourceA: scenario.a, sourceB: scenario.b,
                        width: width, height: height, pulse: pulse, configuration: motionOffConfig
                    )
                    let on = try renderMotion(
                        processor: processor, device: device, queue: queue,
                        sourceA: scenario.a, sourceB: scenario.b,
                        width: width, height: height, pulse: pulse, configuration: config
                    )
                    let changedPoint = strongestChangedAlphaPixel(
                        off, sourceA: scenario.bytesA, sourceB: scenario.bytesB,
                        width: width, height: height, within: scenario.region
                    )
                    let offAlpha = alphaByte(off, width: width, x: changedPoint.x, y: changedPoint.y)
                    let onAlpha = alphaByte(on, width: width, x: changedPoint.x, y: changedPoint.y)
                    let changeIndex = (changedPoint.y * width + changedPoint.x) * 4
                    let sourceDelta = abs(luma(scenario.bytesA, index: changeIndex) - luma(scenario.bytesB, index: changeIndex)) * 255.0
                    let offMean = meanChangedAlpha(
                        off, sourceA: scenario.bytesA, sourceB: scenario.bytesB,
                        width: width, height: height, within: scenario.region
                    )
                    let onMean = meanChangedAlpha(
                        on, sourceA: scenario.bytesA, sourceB: scenario.bytesB,
                        width: width, height: height, within: scenario.region
                    )
                    let reduction = offMean > 0 ? 1 - onMean / offMean : 0
                    let outside = strongestAlphaPixel(
                        on, width: width, height: height,
                        within: CGRect(x: 24, y: 20, width: 350, height: 150)
                    ).alpha
                    motionResults.append(
                        FXPresetMotionResult(
                            preset: preset.rawValue, scenario: scenario.name, pulse: pulse,
                            motionOffChangedAlpha: offAlpha, motionOnChangedAlpha: onAlpha,
                            staticOutsideAlpha: outside,
                            changedX: changedPoint.x, changedY: changedPoint.y,
                            changedSourceLumaDelta255: sourceDelta,
                            motionOffChangedMeanAlpha: offMean,
                            motionOnChangedMeanAlpha: onMean,
                            changedMeanAlphaReduction: reduction,
                            passed: offAlpha > 0
                                && Double(onAlpha) <= Double(offAlpha) * 0.5
                                && reduction >= 0.65
                                && outside > 0
                        )
                    )
                }
            }
        }

        // Determinism / no random flicker: same cached source + same static
        // pulse state produces byte-identical overlay output.
        var deterministicFailures: [String] = []
        for preset in VisualPreset.allCases {
            let config = preset.configuration()
            guard let source = sceneTextures["mixed"] else { continue }
            // Warm up history (motion luma) with the same source first; then two
            // consecutive renders must be byte-identical.
            _ = try renderOverlay(processor: processor, device: device, queue: queue, source: source, width: width, height: height, pulse: 0.5, configuration: config)
            let a = try renderOverlay(processor: processor, device: device, queue: queue, source: source, width: width, height: height, pulse: 0.5, configuration: config)
            let b = try renderOverlay(processor: processor, device: device, queue: queue, source: source, width: width, height: height, pulse: 0.5, configuration: config)
            if a != b { deterministicFailures.append(preset.rawValue) }
        }

        // White scene: no severe dimming/grey veil or hot overexposure. Evaluate
        // pulse .5 and 1 (pulse 0 is the exact transparency check above).
        var whiteSevereDim: [String] = []
        var whiteOverexposed: [String] = []
        for (preset, rows) in whiteSceneResults {
            for row in rows where row.pulse > 0 {
                if row.meanLumaDelta255 < -3.0 || row.darkerFractionOver2 > 0.75 || row.minLumaDelta255 < -12.0 {
                    whiteSevereDim.append("\(preset)/p=\(row.pulse): mean=\(String(format: "%.2f", row.meanLumaDelta255)) darker=\(String(format: "%.3f", row.darkerFractionOver2))")
                }
                if row.brighterFractionOver12 > 0.06 {
                    whiteOverexposed.append("\(preset)/p=\(row.pulse): \(String(format: "%.3f", row.brighterFractionOver12))")
                }
            }
        }

        // Mixed scene: dark terminal region must receive more glow than the
        // light webpage region at the same pulse, for every preset.
        var mixedAdaptationFailures: [String] = []
        for (preset, rows) in mixedResults {
            for row in rows where row.pulse > 0 {
                guard let dark = row.darkRegionMeanAlphaByte, let light = row.lightRegionMeanAlphaByte else { continue }
                if dark < light * 1.15 {
                    mixedAdaptationFailures.append("\(preset)/p=\(row.pulse): dark=\(String(format: "%.2f", dark)) light=\(String(format: "%.2f", light))")
                }
            }
        }

        var darkGlowTooLow: [String] = []
        for preset in VisualPreset.allCases {
            for sceneName in ["black", "darkGray"] {
                let rows = results.filter { $0.preset == preset.rawValue && $0.scene == sceneName && $0.pulse == 0.5 }
                let darkAlpha = rows.first?.meanAlphaByte ?? 0
                if darkAlpha < 1.0 { darkGlowTooLow.append("\(preset.rawValue)/\(sceneName): \(darkAlpha)") }
            }
        }

        var colorDiversityFailures: [String] = []
        for (preset, rows) in colorfulResults {
            for row in rows where row.pulse > 0 {
                if row.meanOverlayChroma < 0.012 || row.dominantHueFraction > 0.85 {
                    colorDiversityFailures.append("\(preset)/p=\(row.pulse): chroma=\(String(format: "%.4f", row.meanOverlayChroma)) dominant=\(String(format: "%.3f", row.dominantHueFraction))")
                }
            }
        }

        let checks: [FXPresetQualityCheck] = [
            FXPresetQualityCheck(
                name: "zeroPulse_ambientOff_allPresetsAllScenes_byteExactZero",
                passed: zeroAmbientNonZeroBytes == 0,
                detail: "nonzero bytes across all ambient-off pulse=0 renders: \(zeroAmbientNonZeroBytes)"
            ),
            FXPresetQualityCheck(
                name: "immersive_ambientPulseZero_isBoundedOptional",
                passed: immersiveAmbientZeroMaxAlpha > 0 && immersiveAmbientZeroMaxAlpha <= 40,
                detail: "Immersive ambient-on pulse=0 maxAlphaByte=\(immersiveAmbientZeroMaxAlpha) (0...40); --no-ambient makes it zero"
            ),
            FXPresetQualityCheck(
                name: "allPresets_alphaNeverExceedsConfiguredMaxAlpha",
                passed: maxAlphaViolations.isEmpty,
                detail: maxAlphaViolations.isEmpty ? "no violations across \(results.count) samples" : maxAlphaViolations.prefix(4).joined(separator: "; ")
            ),
            FXPresetQualityCheck(
                name: "whiteScene_noSevereDimmingOrGreyVeil",
                passed: whiteSevereDim.isEmpty,
                detail: whiteSevereDim.isEmpty ? "mean luma >= -3/255, pixels darker >2/255 <=75%, min >= -12/255; all presets pulse .5/1" : whiteSevereDim.prefix(5).joined(separator: "; ")
            ),
            FXPresetQualityCheck(
                name: "whiteScene_noSevereHotOverexposure",
                passed: whiteOverexposed.isEmpty,
                detail: whiteOverexposed.isEmpty ? "pixels brighter by >12/255 stay below 6% of the white scene" : whiteOverexposed.prefix(5).joined(separator: "; ")
            ),
            FXPresetQualityCheck(
                name: "mixedScene_darkRegionGlowsMoreThanLightRegion",
                passed: mixedAdaptationFailures.isEmpty,
                detail: mixedAdaptationFailures.isEmpty ? "dark/light split adapts independently for all presets at pulse .5/1" : mixedAdaptationFailures.prefix(5).joined(separator: "; ")
            ),
            FXPresetQualityCheck(
                name: "darkScene_hasNoticeableAdaptiveGlow",
                passed: darkGlowTooLow.isEmpty,
                detail: darkGlowTooLow.isEmpty ? "black and dark-gray scenes have mean alpha > 1 at pulse=.5 for every preset" : darkGlowTooLow.prefix(6).joined(separator: "; ")
            ),
            FXPresetQualityCheck(
                name: "highContrastText_preservesSharpness",
                passed: sharpnessFailures.isEmpty,
                detail: sharpnessFailures.isEmpty ? "dense high-contrast text: Scharr ratio >= 0.85 at pulse .5 and >= 0.72 at peak (glow fills dark gaps by design)" : sharpnessFailures.prefix(5).joined(separator: "; ")
            ),
            FXPresetQualityCheck(
                name: "colorfulScene_glowIsChromaAwareNotAllCyan",
                passed: colorDiversityFailures.isEmpty,
                detail: colorDiversityFailures.isEmpty ? "alpha-weighted chroma present and no single hue bin >85% for all presets" : colorDiversityFailures.prefix(5).joined(separator: "; ")
            ),
            FXPresetQualityCheck(
                name: "allPresets_motionSuppressionStillEffective",
                passed: motionResults.allSatisfy(\.passed),
                detail: "\(motionResults.filter(\.passed).count)/\(motionResults.count) scroll/switch samples passed (changed mean alpha reduced >=65%, peak <=50%, static outside>0)"
            ),
            FXPresetQualityCheck(
                name: "sameInputSamePulse_isByteDeterministic",
                passed: deterministicFailures.isEmpty,
                detail: deterministicFailures.isEmpty ? "two renders at mixed/pulse=.5 byte-identical for every preset" : deterministicFailures.joined(separator: ", ")
            )
        ]

        let dumpDir = debugDumpDir
        if let dumpDir {
            try writeDebugDumps(
                directory: URL(fileURLWithPath: dumpDir, isDirectory: true),
                device: device, queue: queue, processor: processor,
                scenes: scenes, sceneTextures: sceneTextures,
                motionBase: motionBase, width: width, height: height
            )
        }

        return FXPresetQualityReport(
            stage: "FX-PRESET-QUALITY",
            passed: checks.allSatisfy(\.passed),
            textureSize: [width, height],
            checks: checks,
            results: results,
            motionResults: motionResults,
            debugDumpDirectory: dumpDir
        )
    }

    // MARK: - measurement / rendering

    private static func measure(
        overlay: [UInt8], source: [UInt8], width: Int, height: Int,
        preset: String, scene: String, pulse: Double,
        darkRegion: CGRect?, lightRegion: CGRect?
    ) -> FXPresetSampleResult {
        let deltas = lumaDeltas(source: source, overlay: overlay)
        let meanDelta = deltas.reduce(0, +) / Double(max(deltas.count, 1))
        let minDelta = deltas.min() ?? 0
        let darkFraction = deltas.filter { $0 < -2 }.count
        let brightFraction = deltas.filter { $0 > 12 }.count
        let overlayOn = alphaOver(source: source, overlay: overlay)
        let ratio = scharrEnergy(overlayOn, width: width, height: height)
            / max(scharrEnergy(source, width: width, height: height), 1e-9)
        let chroma = overlayChroma(overlay, width: width, height: height)
        return FXPresetSampleResult(
            preset: preset, scene: scene, pulse: pulse,
            meanAlphaByte: meanAlpha(overlay),
            maxAlphaByte: maxAlpha(overlay),
            darkRegionMeanAlphaByte: darkRegion.map { regionMeanAlpha(overlay, width: width, height: height, region: $0) },
            lightRegionMeanAlphaByte: lightRegion.map { regionMeanAlpha(overlay, width: width, height: height, region: $0) },
            meanLumaDelta255: meanDelta,
            minLumaDelta255: minDelta,
            darkerFractionOver2: Double(darkFraction) / Double(max(deltas.count, 1)),
            brighterFractionOver12: Double(brightFraction) / Double(max(deltas.count, 1)),
            sharpnessRatio: ratio,
            meanOverlayChroma: chroma.meanChroma,
            dominantHueFraction: chroma.dominantHueFraction,
            changedFractionOver2: Double(deltas.filter { abs($0) > 2 }.count) / Double(max(deltas.count, 1))
        )
    }

    private static func renderOverlay(
        processor: PostFXProcessor, device: MTLDevice, queue: MTLCommandQueue,
        source: MTLTexture, width: Int, height: Int, pulse: Double,
        configuration: PulseFXConfiguration
    ) throws -> [UInt8] {
        let target = try makeTarget(device: device, width: width, height: height)
        guard let command = queue.makeCommandBuffer() else {
            throw FXPresetTestError.commandBufferFailed("overlay command buffer")
        }
        guard processor.encodeSourceUpdate(sourceTexture: source, commandBuffer: command, configuration: configuration) else {
            throw FXPresetTestError.encodingFailed("preset source update")
        }
        guard processor.encodeComposite(
            commandBuffer: command, target: target, targetSize: CGSize(width: width, height: height),
            pulse: pulse, configuration: configuration, postProcessMode: false, sourceTexture: nil
        ) else {
            throw FXPresetTestError.encodingFailed("preset composite")
        }
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw FXPresetTestError.commandBufferFailed(error.localizedDescription) }
        return readBGRA(target)
    }

    private static func renderMotion(
        processor: PostFXProcessor, device: MTLDevice, queue: MTLCommandQueue,
        sourceA: MTLTexture, sourceB: MTLTexture, width: Int, height: Int,
        pulse: Double, configuration: PulseFXConfiguration
    ) throws -> [UInt8] {
        guard let commandA = queue.makeCommandBuffer() else {
            throw FXPresetTestError.commandBufferFailed("motion A command buffer")
        }
        guard processor.encodeSourceUpdate(sourceTexture: sourceA, commandBuffer: commandA, configuration: configuration) else {
            throw FXPresetTestError.encodingFailed("motion A source update")
        }
        commandA.commit()
        commandA.waitUntilCompleted()
        if let error = commandA.error { throw FXPresetTestError.commandBufferFailed(error.localizedDescription) }

        let target = try makeTarget(device: device, width: width, height: height)
        guard let commandB = queue.makeCommandBuffer() else {
            throw FXPresetTestError.commandBufferFailed("motion B command buffer")
        }
        guard processor.encodeSourceUpdate(sourceTexture: sourceB, commandBuffer: commandB, configuration: configuration) else {
            throw FXPresetTestError.encodingFailed("motion B source update")
        }
        guard processor.encodeComposite(
            commandBuffer: commandB, target: target, targetSize: CGSize(width: width, height: height),
            pulse: pulse, configuration: configuration, postProcessMode: false, sourceTexture: nil
        ) else {
            throw FXPresetTestError.encodingFailed("motion composite")
        }
        commandB.commit()
        commandB.waitUntilCompleted()
        if let error = commandB.error { throw FXPresetTestError.commandBufferFailed(error.localizedDescription) }
        return readBGRA(target)
    }

    private static func makeTarget(device: MTLDevice, width: Int, height: Int) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.shaderRead, .renderTarget]
        descriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: descriptor) else {
            throw FXPresetTestError.textureUnavailable("overlay target")
        }
        return target
    }

    private static func readBGRA(_ texture: MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(
            &bytes, bytesPerRow: texture.width * 4,
            from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0
        )
        return bytes
    }

    private static func textureFromBytes(device: MTLDevice, width: Int, height: Int, bytes: [UInt8]) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw FXPresetTestError.textureUnavailable("scene source")
        }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4
        )
        return texture
    }

    // MARK: - CPU metrics (readback only in this test)

    private static func alphaOver(source: [UInt8], overlay: [UInt8]) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: source.count)
        for index in stride(from: 0, to: source.count, by: 4) {
            let alpha = Double(overlay[index + 3]) / 255.0
            for channel in 0..<3 {
                let value = Double(overlay[index + channel]) / 255.0
                    + (1.0 - alpha) * Double(source[index + channel]) / 255.0
                result[index + channel] = UInt8(min(1.0, max(0.0, value)) * 255.0 + 0.5)
            }
            result[index + 3] = 255
        }
        return result
    }

    private static func luma(_ bytes: [UInt8], index: Int) -> Double {
        let blue = Double(bytes[index]) / 255.0
        let green = Double(bytes[index + 1]) / 255.0
        let red = Double(bytes[index + 2]) / 255.0
        return 0.0722 * blue + 0.7152 * green + 0.2126 * red
    }

    private static func lumaDeltas(source: [UInt8], overlay: [UInt8]) -> [Double] {
        var deltas: [Double] = []
        deltas.reserveCapacity(source.count / 4)
        for index in stride(from: 0, to: source.count, by: 4) {
            let a = Double(overlay[index + 3]) / 255.0
            let outB = Double(overlay[index]) / 255.0 + (1 - a) * Double(source[index]) / 255.0
            let outG = Double(overlay[index + 1]) / 255.0 + (1 - a) * Double(source[index + 1]) / 255.0
            let outR = Double(overlay[index + 2]) / 255.0 + (1 - a) * Double(source[index + 2]) / 255.0
            let outLuma = 0.0722 * outB + 0.7152 * outG + 0.2126 * outR
            deltas.append((outLuma - luma(source, index: index)) * 255.0)
        }
        return deltas
    }

    private static func scharrEnergy(_ bytes: [UInt8], width: Int, height: Int) -> Double {
        guard width > 2, height > 2 else { return 0 }
        func l(_ x: Int, _ y: Int) -> Double { luma(bytes, index: (y * width + x) * 4) }
        var total = 0.0
        var count = 0
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let tl = l(x - 1, y - 1), tc = l(x, y - 1), tr = l(x + 1, y - 1)
                let ml = l(x - 1, y), mr = l(x + 1, y)
                let bl = l(x - 1, y + 1), bc = l(x, y + 1), br = l(x + 1, y + 1)
                let gx = 3 * (tr - tl) + 10 * (mr - ml) + 3 * (br - bl)
                let gy = 3 * (bl - tl) + 10 * (bc - tc) + 3 * (br - tr)
                total += sqrt(gx * gx + gy * gy) / 16.0
                count += 1
            }
        }
        return total / Double(max(count, 1))
    }

    private static func maxAlpha(_ bytes: [UInt8]) -> Int {
        stride(from: 3, to: bytes.count, by: 4).map { Int(bytes[$0]) }.max() ?? 0
    }

    private static func meanAlpha(_ bytes: [UInt8]) -> Double {
        var sum = 0.0
        var count = 0
        for index in stride(from: 3, to: bytes.count, by: 4) {
            sum += Double(bytes[index]); count += 1
        }
        return sum / Double(max(count, 1))
    }

    private static func regionMeanAlpha(_ bytes: [UInt8], width: Int, height: Int, region: CGRect) -> Double {
        let x0 = max(0, Int(region.minX.rounded(.down)))
        let y0 = max(0, Int(region.minY.rounded(.down)))
        let x1 = min(width, Int(region.maxX.rounded(.up)))
        let y1 = min(height, Int(region.maxY.rounded(.up)))
        guard x0 < x1, y0 < y1 else { return 0 }
        var sum = 0.0
        var count = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                sum += Double(bytes[(y * width + x) * 4 + 3]); count += 1
            }
        }
        return sum / Double(max(count, 1))
    }

    private static func overlayChroma(_ bytes: [UInt8], width: Int, height: Int) -> (meanChroma: Double, dominantHueFraction: Double) {
        var chromaSum = 0.0
        var weightSum = 0.0
        var hueWeights = [Double](repeating: 0, count: 12)
        for index in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = Double(bytes[index + 3]) / 255.0
            guard alpha >= 8.0 / 255.0 else { continue }
            let b = Double(bytes[index]) / alpha / 255.0
            let g = Double(bytes[index + 1]) / alpha / 255.0
            let r = Double(bytes[index + 2]) / alpha / 255.0
            let mx = max(r, max(g, b))
            let mn = min(r, min(g, b))
            let chroma = mx - mn
            let weight = alpha
            chromaSum += chroma * weight
            weightSum += weight
            guard chroma > 0.05, weightSum > 0 else { continue }
            let hue: Double
            if mx == r { hue = ((g - b) / (mx - mn)).truncatingRemainder(dividingBy: 6) }
            else if mx == g { hue = (b - r) / (mx - mn) + 2 }
            else { hue = (r - g) / (mx - mn) + 4 }
            let degrees = (hue * 60 + 360).truncatingRemainder(dividingBy: 360)
            let bin = min(11, max(0, Int(degrees / 30)))
            hueWeights[bin] += weight * chroma
        }
        let meanChroma = weightSum > 0 ? chromaSum / weightSum : 0
        let hueTotal = hueWeights.reduce(0, +)
        let dominant = hueTotal > 0 ? (hueWeights.max() ?? 0) / hueTotal : 0
        return (meanChroma, dominant)
    }

    private static func strongestAlphaPixel(_ bytes: [UInt8], width: Int, height: Int, within region: CGRect) -> (x: Int, y: Int, alpha: Int) {
        let x0 = max(0, Int(region.minX.rounded(.down)))
        let x1 = min(width, Int(region.maxX.rounded(.up)))
        let y0 = max(0, Int(region.minY.rounded(.down)))
        let y1 = min(height, Int(region.maxY.rounded(.up)))
        var best = 0
        var bestX = width / 2
        var bestY = height / 2
        guard x0 < x1, y0 < y1 else { return (bestX, bestY, 0) }
        for y in y0..<y1 {
            for x in x0..<x1 {
                let value = Int(bytes[(y * width + x) * 4 + 3])
                if value > best { best = value; bestX = x; bestY = y }
            }
        }
        return (bestX, bestY, best)
    }

    private static func alphaByte(_ bytes: [UInt8], width: Int, x: Int, y: Int) -> Int {
        Int(bytes[(y * width + x) * 4 + 3])
    }

    /// Choose the strongest effect pixel that actually changed between the two
    /// source frames (frame luma delta > 6%). Checking alpha only at a pixel
    /// that did not change would be an invalid motion-suppression assertion.
    private static func strongestChangedAlphaPixel(
        _ overlay: [UInt8], sourceA: [UInt8], sourceB: [UInt8],
        width: Int, height: Int, within region: CGRect
    ) -> (x: Int, y: Int, alpha: Int) {
        let x0 = max(0, Int(region.minX.rounded(.down)))
        let x1 = min(width, Int(region.maxX.rounded(.up)))
        let y0 = max(0, Int(region.minY.rounded(.down)))
        let y1 = min(height, Int(region.maxY.rounded(.up)))
        var best = 0
        var bestX = width / 2
        var bestY = height / 2
        guard x0 < x1, y0 < y1 else { return (bestX, bestY, 0) }
        for y in y0..<y1 {
            for x in x0..<x1 {
                let index = (y * width + x) * 4
                let delta = abs(luma(sourceA, index: index) - luma(sourceB, index: index))
                guard delta > 0.06 else { continue }
                let value = Int(overlay[index + 3])
                if value > best { best = value; bestX = x; bestY = y }
            }
        }
        return (bestX, bestY, best)
    }

    private static func meanChangedAlpha(
        _ overlay: [UInt8], sourceA: [UInt8], sourceB: [UInt8],
        width: Int, height: Int, within region: CGRect
    ) -> Double {
        let x0 = max(0, Int(region.minX.rounded(.down)))
        let x1 = min(width, Int(region.maxX.rounded(.up)))
        let y0 = max(0, Int(region.minY.rounded(.down)))
        let y1 = min(height, Int(region.maxY.rounded(.up)))
        guard x0 < x1, y0 < y1 else { return 0 }
        var sum = 0.0
        var count = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let index = (y * width + x) * 4
                guard abs(luma(sourceA, index: index) - luma(sourceB, index: index)) > 0.06 else { continue }
                sum += Double(overlay[index + 3])
                count += 1
            }
        }
        return count > 0 ? sum / Double(count) : 0
    }

    // MARK: - synthetic desktop scenes

    private static func makeCanvas(width: Int, height: Int, draw: (CGFloat, CGFloat) -> Void) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace, bitmapInfo: bitmapInfo.rawValue
        ) else { return bytes }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw(CGFloat(width), CGFloat(height))
        NSGraphicsContext.restoreGraphicsState()
        return bytes
    }

    private static func text(
        _ string: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular,
        color: NSColor = .white, width: CGFloat? = nil, monospaced: Bool = false
    ) {
        let font = monospaced
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let attributed = NSAttributedString(string: string, attributes: attributes)
        if let width {
            attributed.draw(in: NSRect(x: x, y: y, width: width, height: size * 5))
        } else {
            attributed.draw(at: NSPoint(x: x, y: y))
        }
    }

    private static func fill(_ rect: NSRect, _ color: NSColor, radius: CGFloat = 0) {
        color.setFill()
        if radius > 0 {
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        } else {
            rect.fill()
        }
    }

    private static func makeScenes(width: Int, height: Int) -> [Scene] {
        let w = CGFloat(width)
        let h = CGFloat(height)
        let full = CGRect(x: 0, y: 0, width: width, height: height)

        let black = makeCanvas(width: width, height: height) { _, _ in
            fill(NSRect(x: 0, y: 0, width: w, height: h), .black)
            text("PulseEdge  /  DARK TERMINAL", x: 34, y: 24, size: 26, weight: .bold, color: .white, monospaced: true)
            text("$ audio-reactive luminance probe\n> local adaptation · dark zone · high contrast\n> bloom + edge glow should stay crisp", x: 34, y: 78, size: 16, color: NSColor(calibratedWhite: 0.93, alpha: 1), width: w - 100, monospaced: true)
            fill(NSRect(x: 34, y: 250, width: 150, height: 54), NSColor(calibratedRed: 0.1, green: 0.75, blue: 0.82, alpha: 1), radius: 12)
            fill(NSRect(x: 200, y: 250, width: 150, height: 54), NSColor(calibratedRed: 0.98, green: 0.46, blue: 0.24, alpha: 1), radius: 12)
            text("NEON", x: 54, y: 264, size: 18, weight: .bold, color: .black, monospaced: true)
            text("AMBER", x: 214, y: 264, size: 18, weight: .bold, color: .black, monospaced: true)
        }
        let darkGray = makeCanvas(width: width, height: height) { _, _ in
            fill(NSRect(x: 0, y: 0, width: w, height: h), NSColor(calibratedRed: 0.14, green: 0.145, blue: 0.155, alpha: 1))
            fill(NSRect(x: 26, y: 26, width: w - 52, height: h - 52), NSColor(calibratedRed: 0.19, green: 0.20, blue: 0.22, alpha: 1), radius: 18)
            text("Developer Console", x: 50, y: 48, size: 25, weight: .semibold, color: .white)
            text("dark gray panel · soft bright text · local contrast", x: 50, y: 88, size: 15, color: NSColor(calibratedWhite: 0.82, alpha: 1))
            text("func adapt(localLuma: Float) -> Glow", x: 50, y: 138, size: 18, color: NSColor(calibratedRed: 0.62, green: 0.84, blue: 1.0, alpha: 1), monospaced: true)
            text("if luma < 0.16 { glow.boost(dark: true) }", x: 50, y: 174, size: 18, color: NSColor(calibratedWhite: 0.90, alpha: 1), monospaced: true)
            fill(NSRect(x: 50, y: 240, width: 220, height: 10), NSColor(calibratedWhite: 0.60, alpha: 1), radius: 5)
            fill(NSRect(x: 50, y: 264, width: 330, height: 10), NSColor(calibratedWhite: 0.50, alpha: 1), radius: 5)
            fill(NSRect(x: 520, y: 232, width: 150, height: 54), NSColor(calibratedRed: 0.72, green: 0.42, blue: 1.0, alpha: 1), radius: 12)
            fill(NSRect(x: 520, y: 296, width: 150, height: 54), NSColor(calibratedRed: 0.22, green: 0.78, blue: 0.55, alpha: 1), radius: 12)
        }
        let white = makeCanvas(width: width, height: height) { _, _ in
            fill(NSRect(x: 0, y: 0, width: w, height: h), NSColor(calibratedRed: 0.965, green: 0.965, blue: 0.95, alpha: 1))
            text("Designing for light desktops", x: 42, y: 28, size: 28, weight: .bold, color: NSColor(calibratedWhite: 0.10, alpha: 1))
            text("White pages need restraint: no grey veil, no blowout, crisp coloured edges.", x: 42, y: 76, size: 16, color: NSColor(calibratedWhite: 0.24, alpha: 1))
            text("Local luminance adaptation lowers Bloom and highlight gain near white, while preserving a fine chromatic rim around text and icons.", x: 42, y: 124, size: 17, color: NSColor(calibratedWhite: 0.18, alpha: 1), width: w - 100)
            fill(NSRect(x: 42, y: 222, width: w - 84, height: 108), NSColor(calibratedWhite: 0.91, alpha: 1), radius: 14)
            text("light adaptive / measured not guessed", x: 62, y: 248, size: 20, weight: .semibold, color: NSColor(calibratedWhite: 0.16, alpha: 1), monospaced: true)
            fill(NSRect(x: 500, y: 28, width: 76, height: 38), NSColor(calibratedRed: 0.20, green: 0.45, blue: 0.92, alpha: 1), radius: 10)
            fill(NSRect(x: 588, y: 28, width: 76, height: 38), NSColor(calibratedRed: 0.92, green: 0.36, blue: 0.22, alpha: 1), radius: 10)
            fill(NSRect(x: 676, y: 28, width: 46, height: 38), NSColor(calibratedRed: 0.18, green: 0.68, blue: 0.42, alpha: 1), radius: 10)
        }
        let mixed = makeCanvas(width: width, height: height) { _, _ in
            fill(NSRect(x: 0, y: 0, width: w * 0.48, height: h), NSColor(calibratedRed: 0.025, green: 0.04, blue: 0.035, alpha: 1))
            fill(NSRect(x: w * 0.48, y: 0, width: w * 0.52, height: h), NSColor(calibratedRed: 0.965, green: 0.96, blue: 0.94, alpha: 1))
            text("$ zsh — mixed desktop", x: 28, y: 26, size: 21, weight: .bold, color: .white, monospaced: true)
            text("local luminance map\nreads dark terminal\nand light webpage\nindependently", x: 28, y: 76, size: 18, color: NSColor(calibratedRed: 0.55, green: 0.95, blue: 0.72, alpha: 1), monospaced: true)
            fill(NSRect(x: 28, y: 260, width: 250, height: 44), NSColor(calibratedRed: 0.02, green: 0.30, blue: 0.28, alpha: 1), radius: 8)
            text("status: steady", x: 42, y: 270, size: 18, color: NSColor(calibratedRed: 0.55, green: 1.0, blue: 0.8, alpha: 1), monospaced: true)
            text("Light webpage / bright zones", x: w * 0.48 + 28, y: 26, size: 25, weight: .bold, color: NSColor(calibratedWhite: 0.12, alpha: 1))
            text("Bloom and exposure ease off here.\nFine colourful edges keep icons clear.", x: w * 0.48 + 28, y: 76, size: 17, color: NSColor(calibratedWhite: 0.25, alpha: 1), width: w * 0.46)
            fill(NSRect(x: w * 0.48 + 28, y: 180, width: 150, height: 110), NSColor(calibratedRed: 0.21, green: 0.48, blue: 0.9, alpha: 1), radius: 16)
            fill(NSRect(x: w * 0.48 + 194, y: 180, width: 150, height: 110), NSColor(calibratedRed: 0.95, green: 0.55, blue: 0.22, alpha: 1), radius: 16)
            fill(NSRect(x: w * 0.48 + 360, y: 180, width: 100, height: 110), NSColor(calibratedRed: 0.22, green: 0.68, blue: 0.50, alpha: 1), radius: 16)
            fill(NSRect(x: w * 0.48 + 28, y: 308, width: 420, height: 44), NSColor(calibratedWhite: 0.87, alpha: 1), radius: 10)
            text("light adaptive: keep this text sharp", x: w * 0.48 + 42, y: 318, size: 16, color: NSColor(calibratedWhite: 0.18, alpha: 1), monospaced: true)
        }
        let matchedSplit = makeCanvas(width: width, height: height) { _, _ in
            let half = w * 0.5
            fill(NSRect(x: 0, y: 0, width: half, height: h), NSColor(calibratedRed: 0.035, green: 0.045, blue: 0.055, alpha: 1))
            fill(NSRect(x: half, y: 0, width: half, height: h), NSColor(calibratedRed: 0.955, green: 0.95, blue: 0.93, alpha: 1))
            for side in 0..<2 {
                let x0 = CGFloat(side) * half
                let isDark = side == 0
                let primary = isDark ? NSColor.white : NSColor(calibratedWhite: 0.12, alpha: 1)
                let secondary = isDark ? NSColor(calibratedWhite: 0.82, alpha: 1) : NSColor(calibratedWhite: 0.27, alpha: 1)
                text(isDark ? "Dark terminal panel" : "Light document panel", x: x0 + 26, y: 24, size: 23, weight: .bold, color: primary)
                text("identical geometry · local luminance should choose the gain", x: x0 + 26, y: 64, size: 15, color: secondary)
                text("0011 0101   luminance map   contrast   saturation\nlocal gain must differ while geometry stays sharp", x: x0 + 26, y: 96, size: 17, color: isDark ? NSColor(calibratedRed: 0.55, green: 0.95, blue: 0.72, alpha: 1) : NSColor(calibratedWhite: 0.20, alpha: 1), width: half - 52, monospaced: true)
                fill(NSRect(x: x0 + 26, y: 188, width: 150, height: 62), NSColor(calibratedRed: 0.22, green: 0.48, blue: 0.92, alpha: 1), radius: 12)
                fill(NSRect(x: x0 + 192, y: 188, width: 150, height: 62), NSColor(calibratedRed: 0.94, green: 0.48, blue: 0.20, alpha: 1), radius: 12)
                text("RIM", x: x0 + 68, y: 206, size: 20, weight: .bold, color: .white, monospaced: true)
                text("GLOW", x: x0 + 220, y: 206, size: 20, weight: .bold, color: .white, monospaced: true)
                text("The same layout sits on two very different local backgrounds. Only the generated light is adjusted; source pixels are never rewritten.", x: x0 + 26, y: 274, size: 15, color: secondary, width: half - 52)
            }
        }
        let highContrastText = makeCanvas(width: width, height: height) { _, _ in
            fill(NSRect(x: 0, y: 0, width: w, height: h), .black)
            text("HIGH CONTRAST", x: 36, y: 20, size: 58, weight: .heavy, color: .white)
            text("Sharpen the beat, never the words.", x: 40, y: 94, size: 24, weight: .semibold, color: .white)
            text("When the local background is dark, edge glow and bloom may grow. When it is white, they recess. Text strokes remain crisp in both cases because the overlay only adds bounded light and never blocks the source.", x: 40, y: 146, size: 18, color: NSColor(calibratedWhite: 0.92, alpha: 1), width: w - 90)
            text("0123456789  ABCDEFGHIJKLMNOPQRSTUVWXYZ  abcdefghijklmnopqrstuvwxyz", x: 40, y: 314, size: 18, color: .white, monospaced: true)
        }
        let colorfulImage = makeCanvas(width: width, height: height) { _, _ in
            fill(NSRect(x: 0, y: 0, width: w, height: h), NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.09, alpha: 1))
            let colors: [(CGFloat, CGFloat, CGFloat)] = [
                (0.95, 0.16, 0.18), (0.98, 0.48, 0.12), (0.98, 0.84, 0.16), (0.22, 0.76, 0.34),
                (0.10, 0.72, 0.82), (0.18, 0.36, 0.94), (0.62, 0.30, 0.92), (0.94, 0.24, 0.66)
            ]
            for (index, color) in colors.enumerated() {
                let x = CGFloat(index % 4) * (w - 40) / 4 + 20
                let y = CGFloat(index / 4) * 130 + 38
                fill(NSRect(x: x, y: y, width: (w - 74) / 4, height: 108),
                     NSColor(calibratedRed: color.0, green: color.1, blue: color.2, alpha: 1), radius: 18)
            }
            fill(NSRect(x: 230, y: 148, width: 310, height: 92), NSColor(calibratedWhite: 0.96, alpha: 1), radius: 26)
            text("source colour, not a cyan filter", x: 252, y: 180, size: 18, weight: .semibold, color: NSColor(calibratedWhite: 0.12, alpha: 1))
            text("saturated photo-like fields • gradient of hues • local chroma sampling", x: 24, y: 318, size: 14, color: NSColor(calibratedWhite: 0.82, alpha: 1))
        }
        let staticWindow = makeCanvas(width: width, height: height) { _, _ in
            fill(NSRect(x: 0, y: 0, width: w, height: h), NSColor(calibratedRed: 0.075, green: 0.085, blue: 0.10, alpha: 1))
            let frame = NSRect(x: w * 0.12, y: h * 0.12, width: w * 0.76, height: h * 0.76)
            fill(frame, NSColor(calibratedWhite: 0.93, alpha: 1), radius: 18)
            fill(NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: 42), NSColor(calibratedWhite: 0.82, alpha: 1), radius: 18)
            fill(NSRect(x: frame.minX, y: frame.minY + 26, width: 150, height: frame.height - 26), NSColor(calibratedRed: 0.13, green: 0.15, blue: 0.18, alpha: 1))
            text("Static window", x: frame.minX + 24, y: frame.minY + 12, size: 17, weight: .semibold, color: NSColor(calibratedWhite: 0.20, alpha: 1))
            text("Documents\nInbox\nDesign", x: frame.minX + 18, y: frame.minY + 62, size: 16, color: NSColor(calibratedWhite: 0.86, alpha: 1), monospaced: true)
            text("Static window, readable document", x: frame.minX + 180, y: frame.minY + 68, size: 24, weight: .bold, color: NSColor(calibratedWhite: 0.14, alpha: 1))
            text("A flat bright document should stay white. Local adaptation dims bloom here and keeps a fine coloured edge around text and controls. No source pixels are repainted.", x: frame.minX + 180, y: frame.minY + 112, size: 16, color: NSColor(calibratedWhite: 0.28, alpha: 1), width: frame.width - 220)
            fill(NSRect(x: frame.minX + 180, y: frame.minY + 216, width: 120, height: 40), NSColor(calibratedRed: 0.20, green: 0.44, blue: 0.90, alpha: 1), radius: 10)
            fill(NSRect(x: frame.minX + 314, y: frame.minY + 216, width: 120, height: 40), NSColor(calibratedRed: 0.92, green: 0.38, blue: 0.22, alpha: 1), radius: 10)
        }

        return [
            Scene(name: "black", bytes: black, darkRegion: full, lightRegion: nil),
            Scene(name: "darkGray", bytes: darkGray, darkRegion: full, lightRegion: nil),
            Scene(name: "white", bytes: white, darkRegion: nil, lightRegion: full),
            Scene(name: "mixed", bytes: mixed, darkRegion: CGRect(x: 0, y: 0, width: CGFloat(width) * 0.45, height: CGFloat(height)), lightRegion: CGRect(x: CGFloat(width) * 0.55, y: 0, width: CGFloat(width) * 0.39, height: CGFloat(height))),
            Scene(name: "matchedSplit", bytes: matchedSplit, darkRegion: CGRect(x: 0, y: 0, width: CGFloat(width) * 0.44, height: CGFloat(height)), lightRegion: CGRect(x: CGFloat(width) * 0.56, y: 0, width: CGFloat(width) * 0.40, height: CGFloat(height))),
            Scene(name: "highContrastText", bytes: highContrastText, darkRegion: full, lightRegion: nil),
            Scene(name: "colorfulImage", bytes: colorfulImage, darkRegion: full, lightRegion: nil),
            Scene(name: "staticWindow", bytes: staticWindow, darkRegion: nil, lightRegion: CGRect(x: CGFloat(width) * 0.55, y: CGFloat(height) * 0.30, width: CGFloat(width) * 0.25, height: CGFloat(height) * 0.30))
        ]
    }

    // MARK: - motion scenes

    private struct MotionScenes {
        let scrollA: MTLTexture
        let scrollB: MTLTexture
        let scrollABytes: [UInt8]
        let scrollBBytes: [UInt8]
        let scrollRegion: CGRect
        let switchA: MTLTexture
        let switchB: MTLTexture
        let switchABytes: [UInt8]
        let switchBBytes: [UInt8]
        let switchRegion: CGRect
    }

    private static func makeMotionScenes(width: Int, height: Int, device: MTLDevice) throws -> MotionScenes {
        let w = CGFloat(width)
        let h = CGFloat(height)
        let base = makeCanvas(width: width, height: height) { _, _ in
            fill(NSRect(x: 0, y: 0, width: w, height: h), NSColor(calibratedRed: 0.045, green: 0.055, blue: 0.065, alpha: 1))
            text("SCROLLING TERMINAL TEXT", x: 28, y: 22, size: 28, weight: .bold, color: .white, monospaced: true)
            text("delta t   luminance   accent   adaptive edge glow   bloom   temporal stability", x: 28, y: 70, size: 19, color: NSColor(calibratedRed: 0.6, green: 0.95, blue: 0.7, alpha: 1), width: w - 60, monospaced: true)
            text("A moving line must not leave a ghost behind. Only the current frame may emit light.", x: 28, y: 108, size: 19, color: NSColor(calibratedWhite: 0.92, alpha: 1), width: w - 60)
            fill(NSRect(x: 28, y: 186, width: 200, height: 62), NSColor(calibratedRed: 0.95, green: 0.44, blue: 0.20, alpha: 1), radius: 12)
            fill(NSRect(x: 246, y: 186, width: 200, height: 62), NSColor(calibratedRed: 0.20, green: 0.58, blue: 0.92, alpha: 1), radius: 12)
            fill(NSRect(x: 464, y: 186, width: 200, height: 62), NSColor(calibratedRed: 0.22, green: 0.74, blue: 0.46, alpha: 1), radius: 12)
            text("static label: keep this glowing", x: 28, y: 312, size: 18, color: NSColor(calibratedWhite: 0.88, alpha: 1))
        }
        let baseBytes = readBytesFromCanvas(base)
        // Raw bitmap row order is vertically flipped relative to AppKit y; use
        // a wide horizontal band that is safely non-empty in either orientation.
        let band = CGRect(x: 24, y: 160, width: w * 0.78, height: 170)
        var scrollBytes = baseBytes
        let bgIndex = (Int(band.midY) * width + 20) * 4
        let bgPixel = Array(baseBytes[bgIndex..<(bgIndex + 4)])
        for y in Int(band.minY)..<Int(band.maxY) {
            for x in Int(band.minX)..<Int(band.maxX) {
                let destination = (y * width + x) * 4
                let sourceX = x + 18
                if sourceX < Int(band.maxX) {
                    let source = (y * width + sourceX) * 4
                    scrollBytes.replaceSubrange(destination..<(destination + 4), with: baseBytes[source..<(source + 4)])
                } else {
                    scrollBytes.replaceSubrange(destination..<(destination + 4), with: bgPixel)
                }
            }
        }
        // Fast window switch: a large light pane appears over the dark scene.
        var switchBytes = baseBytes
        let switchRect = CGRect(x: 30, y: 150, width: w * 0.68, height: 190)
        for y in Int(switchRect.minY)..<min(height, Int(switchRect.maxY)) {
            for x in Int(switchRect.minX)..<min(width, Int(switchRect.maxX)) {
                let i = (y * width + x) * 4
                switchBytes[i] = 242; switchBytes[i + 1] = 238; switchBytes[i + 2] = 248; switchBytes[i + 3] = 255
            }
        }
        let scrollA = try textureFromBytes(device: device, width: width, height: height, bytes: base)
        let scrollB = try textureFromBytes(device: device, width: width, height: height, bytes: scrollBytes)
        let switchA = try textureFromBytes(device: device, width: width, height: height, bytes: base)
        let switchB = try textureFromBytes(device: device, width: width, height: height, bytes: switchBytes)
        return MotionScenes(
            scrollA: scrollA, scrollB: scrollB,
            scrollABytes: base, scrollBBytes: scrollBytes, scrollRegion: band,
            switchA: switchA, switchB: switchB,
            switchABytes: base, switchBBytes: switchBytes, switchRegion: switchRect
        )
    }

    /// `makeCanvas` returns BGRA bytes; the helper is just the identity here to
    /// document that we operate on the bitmap directly.
    private static func readBytesFromCanvas(_ bytes: [UInt8]) -> [UInt8] { bytes }

    // MARK: - debug dump

    private static func writeDebugDumps(
        directory: URL, device: MTLDevice, queue: MTLCommandQueue, processor: PostFXProcessor,
        scenes: [Scene], sceneTextures: [String: MTLTexture], motionBase: MotionScenes,
        width: Int, height: Int
    ) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let balanced = VisualPreset.balanced.configuration()
        guard let mixed = scenes.first(where: { $0.name == "mixed" }), let mixedTexture = sceneTextures["mixed"] else { return }
        if let sourceURL = try writePNG(bytes: mixed.bytes, width: width, height: height, to: directory.appendingPathComponent("balanced-mixed-source.png")) {
            _ = sourceURL
        }
        let sourceUpdate = queue.makeCommandBuffer()!
        _ = processor.encodeSourceUpdate(sourceTexture: mixedTexture, commandBuffer: sourceUpdate, configuration: balanced)
        sourceUpdate.commit(); sourceUpdate.waitUntilCompleted()
        for mode in [FXDebugView.luminance, .adaptation, .edge, .bloom, .light] {
            let target = try makeTarget(device: device, width: width, height: height)
            guard let command = queue.makeCommandBuffer() else { continue }
            guard processor.encodeDebugView(commandBuffer: command, target: target, targetSize: CGSize(width: width, height: height), mode: mode, configuration: balanced) else { continue }
            command.commit(); command.waitUntilCompleted()
            _ = try writePNG(bytes: readBGRA(target), width: width, height: height, to: directory.appendingPathComponent("balanced-mixed-\(mode.rawValue).png"))
        }
        // Motion debug view after a two-frame scroll update.
        guard let cmdA = queue.makeCommandBuffer(), let cmdB = queue.makeCommandBuffer() else { return }
        _ = processor.encodeSourceUpdate(sourceTexture: motionBase.scrollA, commandBuffer: cmdA, configuration: balanced)
        cmdA.commit(); cmdA.waitUntilCompleted()
        _ = processor.encodeSourceUpdate(sourceTexture: motionBase.scrollB, commandBuffer: cmdB, configuration: balanced)
        let target = try makeTarget(device: device, width: width, height: height)
        _ = processor.encodeDebugView(commandBuffer: cmdB, target: target, targetSize: CGSize(width: width, height: height), mode: .motion, configuration: balanced)
        cmdB.commit(); cmdB.waitUntilCompleted()
        _ = try writePNG(bytes: readBGRA(target), width: width, height: height, to: directory.appendingPathComponent("balanced-scrolling-motion.png"))
    }

    @discardableResult
    private static func writePNG(bytes: [UInt8], width: Int, height: Int, to url: URL) throws -> URL? {
        let data = Data(bytes)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let image = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info,
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ) else { return nil }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return url
    }
}
