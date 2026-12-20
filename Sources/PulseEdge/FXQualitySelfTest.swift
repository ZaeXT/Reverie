import AppKit
import CoreGraphics
import Foundation
import Metal
import PulseEdgeCore

struct FXQualityCheck: Codable {
    let name: String
    let passed: Bool
    let detail: String
}

struct FXModuleABResult: Codable {
    let module: String
    let disabled: Bool
    let maxAlphaByte: Int
    let meanAlpha: Double
    let meanPremultRGBByte: Double
    let sharpnessRatioVsOff: Double
    let meanLumaDeltaVsOff: Double
    let minLumaDeltaVsOff: Double
    let differingPixelsVsBaseline: Int
    let switchChangesOutput: Bool
}

struct FXQualitySelfTestReport: Codable {
    let stage: String
    let passed: Bool
    let metalDevice: String
    let textureSize: [Int]
    let checks: [FXQualityCheck]
    let modules: [FXModuleABResult]
    let measurements: [String: Double]
    let configuration: PulseFXConfiguration
}

enum FXQualitySelfTestError: LocalizedError {
    case textureCreationFailed(String)
    case encodingFailed(String)
    case commandBufferFailed(String)

    var errorDescription: String? {
        switch self {
        case .textureCreationFailed(let name): return "Quality test texture creation failed: \(name)"
        case .encodingFailed(let name): return "Quality test encoding failed: \(name)"
        case .commandBufferFailed(let message): return "Quality test command buffer failed: \(message)"
        }
    }
}

/// Headless regression suite for the rendering-quality fixes. It runs the real
/// PostFXProcessor (same MSL pipelines as live) on a synthetic sharp-text
/// desktop and asserts: pure overlay has zero bytes at pulse=0/ambient=off;
/// ambient is independently switchable; pulse=1 never exceeds maxAlpha and
/// does not dim/blur the source; each of the six FX modules is independently
/// switchable; and dirty-region motion suppression blanks stale light without
/// disabling the rest of the frame.
enum FXQualitySelfTest {
    static func run(configuration: PulseFXConfiguration) throws -> FXQualitySelfTestReport {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw FXQualitySelfTestError.commandBufferFailed("no Metal device/queue")
        }
        let width = 768
        let height = 384
        let processor = try PostFXProcessor(
            device: device,
            featureSize: PixelSize(width: width, height: height),
            storageMode: .shared
        )
        let source = try makeDesktopTexture(device: device, width: width, height: height)
        let sourceBytes = readBGRA(texture: source)

        var purity = configuration
        purity.ambient.enabled = false
        let offEnergy = scharrEnergy(sourceBytes, width: width, height: height)
        let offMeanLuma = meanLuma(sourceBytes)

        // 1) Pure-beat zero pulse: every output byte must be zero.
        let zeroOverlay = try renderOverlay(
            processor: processor,
            device: device,
            queue: queue,
            source: source,
            width: width,
            height: height,
            pulse: 0,
            configuration: purity,
        )
        let zeroNonZeroAlpha = stride(from: 3, to: zeroOverlay.count, by: 4).reduce(0) { accumulator, index in
            accumulator + (zeroOverlay[index] != 0 ? 1 : 0)
        }
        let zeroNonZeroRGB = stride(from: 0, to: zeroOverlay.count, by: 4).reduce(0) { accumulator, index in
            accumulator + ((zeroOverlay[index] != 0 || zeroOverlay[index + 1] != 0 || zeroOverlay[index + 2] != 0) ? 1 : 0)
        }
        let zeroOnScreen = alphaOver(source: sourceBytes, overlay: zeroOverlay)
        let zeroExactlyMatchesOff = zeroOnScreen == sourceBytes

        // 2) Ambient is opt-in: at pulse=0 ambient ON produces some light.
        var ambientConfig = configuration
        ambientConfig.ambient.enabled = true
        ambientConfig.ambient.level = 0.18
        let ambientOverlay = try renderOverlay(
            processor: processor,
            device: device,
            queue: queue,
            source: source,
            width: width,
            height: height,
            pulse: 0,
            configuration: ambientConfig,
        )
        let ambientMaxAlpha = maxAlpha(ambientOverlay)

        // 3) Pulse=1: alpha bounded, source-over result keeps sharpness/luma.
        let pulseOne = try renderOverlay(
            processor: processor,
            device: device,
            queue: queue,
            source: source,
            width: width,
            height: height,
            pulse: 1.0,
            configuration: purity,
        )
        let pulseOneOnScreen = alphaOver(source: sourceBytes, overlay: pulseOne)
        let pulseOneMaxAlpha = maxAlpha(pulseOne)
        let pulseOneMeanAlpha = meanAlpha(pulseOne)
        let onEnergy = scharrEnergy(pulseOneOnScreen, width: width, height: height)
        let sharpnessRatio = onEnergy / max(offEnergy, 1e-9)
        let lumaDeltas = perPixelLumaDeltas(source: sourceBytes, result: pulseOneOnScreen)
        let meanLumaDelta = lumaDeltas.reduce(0, +) / Double(max(lumaDeltas.count, 1))
        let minLumaDelta = lumaDeltas.min() ?? 0
        let alphaCeiling = Int((purity.overlayBlend.maxAlpha * 255.0).rounded(.up)) + 1

        // 4) Six-module A/B. Enable CA for this test so its switch is observable
        // even though the production default keeps it optional/off.
        var abBase = purity
        abBase.chromaticAberration.enabled = true
        let abBaseline = try renderOverlay(
            processor: processor,
            device: device,
            queue: queue,
            source: source,
            width: width,
            height: height,
            pulse: 1.0,
            configuration: abBase,
        )
        let baselOverall = alphaOver(source: sourceBytes, overlay: abBaseline)
        let baselDeltas = perPixelLumaDeltas(source: sourceBytes, result: baselOverall)
        var moduleResults: [FXModuleABResult] = []
        let moduleNames = ["highlight", "exposure", "bloom", "grading", "edge", "chromatic"]
        for module in moduleNames {
            var variant = abBase
            switch module {
            case "highlight": variant.highlightExtraction.enabled = false
            case "exposure": variant.audioReactiveExposure.enabled = false
            case "bloom": variant.multiScaleBloom.enabled = false
            case "grading": variant.dynamicColorGrading.enabled = false
            case "edge": variant.sourceColorAwareEdgeGlow.enabled = false
            case "chromatic": variant.chromaticAberration.enabled = false
            default: break
            }
            let output = try renderOverlay(
                processor: processor,
                device: device,
                queue: queue,
                source: source,
                width: width,
                height: height,
                pulse: 1.0,
                configuration: variant,
                )
            let on = alphaOver(source: sourceBytes, overlay: output)
            let deltas = perPixelLumaDeltas(source: sourceBytes, result: on)
            let differing = differingPixels(output, abBaseline)
            moduleResults.append(
                FXModuleABResult(
                    module: module,
                    disabled: true,
                    maxAlphaByte: maxAlpha(output),
                    meanAlpha: meanAlpha(output),
                    meanPremultRGBByte: meanPremultRGB(output),
                    sharpnessRatioVsOff: scharrEnergy(on, width: width, height: height) / max(offEnergy, 1e-9),
                    meanLumaDeltaVsOff: deltas.reduce(0, +) / Double(max(deltas.count, 1)),
                    minLumaDeltaVsOff: deltas.min() ?? 0,
                    differingPixelsVsBaseline: differing,
                    switchChangesOutput: differing > 0
                )
            )
        }
        let baselineModule = FXModuleABResult(
            module: "baseline(all six, CA enabled for A/B)",
            disabled: false,
            maxAlphaByte: maxAlpha(abBaseline),
            meanAlpha: meanAlpha(abBaseline),
            meanPremultRGBByte: meanPremultRGB(abBaseline),
            sharpnessRatioVsOff: scharrEnergy(baselOverall, width: width, height: height) / max(offEnergy, 1e-9),
            meanLumaDeltaVsOff: baselDeltas.reduce(0, +) / Double(max(baselDeltas.count, 1)),
            minLumaDeltaVsOff: baselDeltas.min() ?? 0,
            differingPixelsVsBaseline: 0,
            switchChangesOutput: false
        )

        // 5) Motion suppression using a two-frame luma-difference sensor.
        // Scene A has a white square at (540,250); scene B moves it to
        // (640,280). After A→B, light around B's new square must be suppressed
        // while static text elsewhere still receives effect.
        let squareA = CGRect(x: 540, y: 250, width: 88, height: 72)
        let squareB = CGRect(x: 640, y: 280, width: 88, height: 72)
        // NSGraphicsContext flips only the AppKit coordinate system passed to
        // drawing helpers in this headless bitmap; raw bitmap rows are the
        // vertical mirror of these AppKit coordinates.
        let squareBBitmap = CGRect(
            x: squareB.minX,
            y: CGFloat(height) - squareB.maxY,
            width: squareB.width,
            height: squareB.height
        )
        let sourceA = try makeDesktopTexture(device: device, width: width, height: height, extraSquare: squareA)
        let sourceB = try makeDesktopTexture(device: device, width: width, height: height, extraSquare: squareB)
        var motionOffConfig = purity
        motionOffConfig.motionSuppression.enabled = false
        let baseBytes = drawDesktopBytes(width: width, height: height)
        let baseTexture = try textureFromBytes(device: device, width: width, height: height, bytes: baseBytes)

        // Scrolling-text scene: shift a horizontal text band 12 px left in
        // bitmap space, filling the gap with the panel background.
        let scrollBand = CGRect(x: 44, y: 112, width: 332, height: 82)
        var scrollBytes = baseBytes
        let backgroundIndex = (Int(scrollBand.midY) * width + 396) * 4
        let backgroundPixel = Array(baseBytes[backgroundIndex..<(backgroundIndex + 4)])
        for y in Int(scrollBand.minY)..<Int(scrollBand.maxY) {
            for x in Int(scrollBand.minX)..<Int(scrollBand.maxX) {
                let sourceX = x + 12
                let destination = (y * width + x) * 4
                if sourceX < Int(scrollBand.maxX) {
                    let source = (y * width + sourceX) * 4
                    scrollBytes.replaceSubrange(destination..<(destination + 4), with: baseBytes[source..<(source + 4)])
                } else {
                    scrollBytes.replaceSubrange(destination..<(destination + 4), with: backgroundPixel)
                }
            }
        }
        let scrollTextureB = try textureFromBytes(device: device, width: width, height: height, bytes: scrollBytes)

        // Window-switch scene: a large bright window appears in the right panel
        // between frame A and frame B.
        let switchSquare = CGRect(x: 420, y: 170, width: 310, height: 190)
        let switchTextureB = try makeDesktopTexture(device: device, width: width, height: height, extraSquare: switchSquare)
        let switchBitmap = CGRect(x: switchSquare.minX, y: CGFloat(height) - switchSquare.maxY, width: switchSquare.width, height: switchSquare.height)
        let staticTextRegion = CGRect(x: 40, y: 292, width: 690, height: 82)

        let motionCases: [(name: String, a: MTLTexture, b: MTLTexture, region: CGRect)] = [
            ("windowMove", sourceA, sourceB, squareBBitmap),
            ("scrollingText", baseTexture, scrollTextureB, scrollBand),
            ("windowSwitch", baseTexture, switchTextureB, switchBitmap)
        ]
        var motionMeasurements: [String: Double] = [:]
        var motionChecks: [FXQualityCheck] = []
        for item in motionCases {
            let motionOff = try renderMotionSequence(
                processor: processor, device: device, queue: queue,
                sourceA: item.a, sourceB: item.b, width: width, height: height,
                pulse: 1.0, configuration: motionOffConfig
            )
            let motionOn = try renderMotionSequence(
                processor: processor, device: device, queue: queue,
                sourceA: item.a, sourceB: item.b, width: width, height: height,
                pulse: 1.0, configuration: purity
            )
            let movingPixel = strongestAlphaPixel(
                motionOff, width: width, height: height,
                within: item.region.insetBy(dx: -12, dy: -12)
            )
            let offAlpha = alphaByte(motionOff, width: width, x: movingPixel.x, y: movingPixel.y)
            let onAlpha = alphaByte(motionOn, width: width, x: movingPixel.x, y: movingPixel.y)
            let outsideAlpha = strongestAlphaPixel(
                motionOn, width: width, height: height, within: staticTextRegion
            ).alpha
            motionMeasurements["motion_\(item.name)_offAlpha"] = Double(offAlpha)
            motionMeasurements["motion_\(item.name)_onAlpha"] = Double(onAlpha)
            motionMeasurements["motion_\(item.name)_outsideAlpha"] = Double(outsideAlpha)
            motionChecks.append(
                FXQualityCheck(
                    name: "motionSuppression_\(item.name)",
                    passed: offAlpha > 0 && onAlpha == 0 && outsideAlpha > 0,
                    detail: "changed-region alpha: motionOff=\(offAlpha), motionOn=\(onAlpha); static text alpha=\(outsideAlpha)"
                )
            )
        }
        // 6) Toggle-off also guarantees zero-pulse transparency for every module.
        var everyModuleDisabledZeroAlpha = true
        for module in moduleNames {
            var variant = purity
            variant.highlightExtraction.enabled = module != "highlight"
            variant.audioReactiveExposure.enabled = module != "exposure"
            variant.multiScaleBloom.enabled = module != "bloom"
            variant.dynamicColorGrading.enabled = module != "grading"
            variant.sourceColorAwareEdgeGlow.enabled = module != "edge"
            variant.chromaticAberration.enabled = module != "chromatic"
            let output = try renderOverlay(
                processor: processor,
                device: device,
                queue: queue,
                source: source,
                width: width,
                height: height,
                pulse: 0,
                configuration: variant,
                )
            if output.contains(where: { $0 != 0 }) { everyModuleDisabledZeroAlpha = false }
        }

        let checks: [FXQualityCheck] = [
            FXQualityCheck(
                name: "zeroPulse_ambientOff_alphaExactlyZero",
                passed: zeroNonZeroAlpha == 0,
                detail: "nonzeroAlphaPixels=\(zeroNonZeroAlpha) / \(width * height)"
            ),
            FXQualityCheck(
                name: "zeroPulse_ambientOff_rgbExactlyZero",
                passed: zeroNonZeroRGB == 0,
                detail: "nonzeroRGBPixels=\(zeroNonZeroRGB)"
            ),
            FXQualityCheck(
                name: "zeroPulse_sourceOverEqualsEffectOFF",
                passed: zeroExactlyMatchesOff,
                detail: "byte-exact alpha-over comparison: \(zeroExactlyMatchesOff)"
            ),
            FXQualityCheck(
                name: "ambientModeIsOptInAndNonZeroAtPulseZero",
                passed: ambientMaxAlpha > 0 && ambientMaxAlpha < 255,
                detail: "ambient ON, pulse=0 maxAlphaByte=\(ambientMaxAlpha)"
            ),
            FXQualityCheck(
                name: "pulseOne_hasEffectAndRespectsMaxAlpha",
                passed: pulseOneMaxAlpha > 0 && pulseOneMaxAlpha <= alphaCeiling,
                detail: "maxAlphaByte=\(pulseOneMaxAlpha) (ceiling \(alphaCeiling)), meanAlphaByte=\(String(format: "%.2f", pulseOneMeanAlpha))"
            ),
            FXQualityCheck(
                name: "pulseOne_doesNotDarkenDesktop",
                passed: meanLumaDelta >= -0.002 && minLumaDelta >= -0.045,
                detail: "meanLumaDelta=\(String(format: "%.5f", meanLumaDelta)), minLumaDelta=\(String(format: "%.5f", minLumaDelta))"
            ),
            FXQualityCheck(
                name: "pulseOne_preservesSharpness",
                passed: sharpnessRatio >= 0.98,
                detail: "Scharr energy ratio ON/OFF=\(String(format: "%.4f", sharpnessRatio)) (OFF=\(String(format: "%.3f", offEnergy)), ON=\(String(format: "%.3f", onEnergy)))"
            ),
            FXQualityCheck(
                name: "allSixModulesIndependentlySwitchable",
                passed: moduleResults.allSatisfy(\.switchChangesOutput),
                detail: moduleResults.map { "\($0.module):\($0.differingPixelsVsBaseline)px" }.joined(separator: ", ")
            ),
            motionChecks[0],
            motionChecks[1],
            motionChecks[2],
            FXQualityCheck(
                name: "everyModuleSwitchKeepsZeroPulseTransparent",
                passed: everyModuleDisabledZeroAlpha,
                detail: "all zero at pulse=0, ambient off, with each module disabled in turn"
            )
        ]
        let passed = checks.allSatisfy(\.passed)
        let measurements: [String: Double] = [
            "zeroPulseNonZeroAlphaBytes": Double(zeroNonZeroAlpha),
            "zeroPulseNonZeroRGBBytes": Double(zeroNonZeroRGB),
            "ambientPulseZeroMaxAlpha": Double(ambientMaxAlpha),
            "pulseOneMaxAlpha": Double(pulseOneMaxAlpha),
            "pulseOneMeanAlpha": Double(pulseOneMeanAlpha),
            "scharrEnergyEffectOFF": Double(offEnergy),
            "scharrEnergyPulseOne": Double(onEnergy),
            "sharpnessRatio": Double(sharpnessRatio),
            "meanLumaDelta": Double(meanLumaDelta),
            "minLumaDelta": Double(minLumaDelta),
            "meanLumaEffectOFF": Double(offMeanLuma),
        ].merging(motionMeasurements) { _, new in new }
        return FXQualitySelfTestReport(
            stage: "FX-QUALITY",
            passed: passed,
            metalDevice: device.name,
            textureSize: [width, height],
            checks: checks,
            modules: [baselineModule] + moduleResults,
            measurements: measurements,
            configuration: configuration
        )
    }

    // MARK: - GPU helpers

    private static func renderOverlay(
        processor: PostFXProcessor,
        device: MTLDevice,
        queue: MTLCommandQueue,
        source: MTLTexture,
        width: Int,
        height: Int,
        pulse: Double,
        configuration: PulseFXConfiguration
    ) throws -> [UInt8] {
        let targetDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        targetDescriptor.usage = [.shaderRead, .renderTarget]
        targetDescriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: targetDescriptor) else {
            throw FXQualitySelfTestError.textureCreationFailed("overlay target")
        }
        guard let command = queue.makeCommandBuffer() else {
            throw FXQualitySelfTestError.commandBufferFailed("quality command buffer")
        }
        guard processor.encodeSourceUpdate(
            sourceTexture: source,
            commandBuffer: command,
            configuration: configuration
        ) else {
            throw FXQualitySelfTestError.encodingFailed("encodeSourceUpdate")
        }
        guard processor.encodeComposite(
            commandBuffer: command,
            target: target,
            targetSize: CGSize(width: width, height: height),
            pulse: pulse,
            configuration: configuration,
            postProcessMode: false,
            sourceTexture: nil
        ) else {
            throw FXQualitySelfTestError.encodingFailed("overlay encodeComposite without source texture")
        }
        command.label = "FXQualitySelfTest.pulse=\(pulse)"
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error {
            throw FXQualitySelfTestError.commandBufferFailed(error.localizedDescription)
        }
        return readBGRA(texture: target)
    }

    private static func renderMotionSequence(
        processor: PostFXProcessor,
        device: MTLDevice,
        queue: MTLCommandQueue,
        sourceA: MTLTexture,
        sourceB: MTLTexture,
        width: Int,
        height: Int,
        pulse: Double,
        configuration: PulseFXConfiguration
    ) throws -> [UInt8] {
        guard let commandA = queue.makeCommandBuffer() else {
            throw FXQualitySelfTestError.commandBufferFailed("motion A command buffer")
        }
        guard processor.encodeSourceUpdate(sourceTexture: sourceA, commandBuffer: commandA, configuration: configuration) else {
            throw FXQualitySelfTestError.encodingFailed("motion A source update")
        }
        commandA.commit()
        commandA.waitUntilCompleted()
        if let error = commandA.error {
            throw FXQualitySelfTestError.commandBufferFailed(error.localizedDescription)
        }

        let targetDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        targetDescriptor.usage = [.shaderRead, .renderTarget]
        targetDescriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: targetDescriptor) else {
            throw FXQualitySelfTestError.textureCreationFailed("motion output")
        }
        guard let commandB = queue.makeCommandBuffer() else {
            throw FXQualitySelfTestError.commandBufferFailed("motion B command buffer")
        }
        guard processor.encodeSourceUpdate(sourceTexture: sourceB, commandBuffer: commandB, configuration: configuration) else {
            throw FXQualitySelfTestError.encodingFailed("motion B source update")
        }
        guard processor.encodeComposite(
            commandBuffer: commandB,
            target: target,
            targetSize: CGSize(width: width, height: height),
            pulse: pulse,
            configuration: configuration,
            postProcessMode: false,
            sourceTexture: nil
        ) else {
            throw FXQualitySelfTestError.encodingFailed("motion B composite")
        }
        commandB.commit()
        commandB.waitUntilCompleted()
        if let error = commandB.error {
            throw FXQualitySelfTestError.commandBufferFailed(error.localizedDescription)
        }
        return readBGRA(texture: target)
    }

    private static func makeDesktopTexture(
        device: MTLDevice,
        width: Int,
        height: Int,
        extraSquare: CGRect? = nil
    ) throws -> MTLTexture {
        let bytes = drawDesktopBytes(width: width, height: height, extraSquare: extraSquare)
        return try textureFromBytes(device: device, width: width, height: height, bytes: bytes)
    }

    private static func drawDesktopBytes(width: Int, height: Int, extraSquare: CGRect? = nil) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let context = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else { return bytes }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSColor(calibratedRed: 0.05, green: 0.07, blue: 0.11, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSColor(calibratedRed: 0.08, green: 0.12, blue: 0.17, alpha: 1).setFill()
        NSRect(x: 24, y: 36, width: 360, height: height - 72).fill()
        NSColor(calibratedRed: 0.06, green: 0.10, blue: 0.15, alpha: 1).setFill()
        NSRect(x: 408, y: 36, width: width - 432, height: height - 72).fill()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: 48, y: 66, width: 150, height: 120), xRadius: 18, yRadius: 18).fill()
        NSColor(calibratedRed: 0.92, green: 0.34, blue: 0.18, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: 230, y: 70, width: 110, height: 110)).fill()
        NSColor(calibratedRed: 0.16, green: 0.72, blue: 0.44, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 450, y: 70, width: 130, height: 90), xRadius: 14, yRadius: 14).fill()
        NSColor(calibratedRed: 0.32, green: 0.64, blue: 1.0, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 600, y: 180, width: 120, height: 120), xRadius: 20, yRadius: 20).fill()
        if let extraSquare {
            let path = NSBezierPath(roundedRect: extraSquare, xRadius: 8, yRadius: 8)
            NSColor.white.setFill()
            path.fill()
            NSColor(calibratedRed: 0.96, green: 0.44, blue: 0.18, alpha: 1).setStroke()
            path.lineWidth = 4
            path.stroke()
        }

        let title = NSAttributedString(
            string: "PulseEdge 清晰文字 Quality 0123456789",
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 23, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
        )
        title.draw(at: NSPoint(x: 44, y: 26))
        let body = NSAttributedString(
            string: "The quick brown fox jumps over the lazy dog.\n"
                + "Sharp text must stay sharp during a beat.\n"
                + "RGB 255 · zero-pulse alpha = 0 · 60 Hz",
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 15, weight: .regular),
                .foregroundColor: NSColor(calibratedWhite: 0.92, alpha: 1)
            ]
        )
        body.draw(at: NSPoint(x: 52, y: 204))
        NSGraphicsContext.restoreGraphicsState()
        return bytes
    }

    private static func textureFromBytes(device: MTLDevice, width: Int, height: Int, bytes: [UInt8]) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw FXQualitySelfTestError.textureCreationFailed("desktop source")
        }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0,
            withBytes: bytes,
            bytesPerRow: width * 4
        )
        return texture
    }

    private static func readBGRA(texture: MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(
            &bytes,
            bytesPerRow: texture.width * 4,
            from: MTLRegionMake2D(0, 0, texture.width, texture.height),
            mipmapLevel: 0
        )
        return bytes
    }

    // MARK: - CPU quality metrics (readback only in this headless test)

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

    private static func meanLuma(_ bytes: [UInt8]) -> Double {
        var sum = 0.0
        var count = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            sum += luma(bytes, index: index)
            count += 1
        }
        return sum / Double(max(count, 1))
    }

    private static func perPixelLumaDeltas(source: [UInt8], result: [UInt8]) -> [Double] {
        var deltas: [Double] = []
        deltas.reserveCapacity(source.count / 4)
        for index in stride(from: 0, to: source.count, by: 4) {
            deltas.append(luma(result, index: index) - luma(source, index: index))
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
        stride(from: 3, to: bytes.count, by: 4).map { index in Int(bytes[index]) }.max() ?? 0
    }

    private static func meanAlpha(_ bytes: [UInt8]) -> Double {
        var sum = 0.0
        var count = 0
        for index in stride(from: 3, to: bytes.count, by: 4) {
            sum += Double(bytes[index])
            count += 1
        }
        return sum / Double(max(count, 1))
    }

    private static func meanPremultRGB(_ bytes: [UInt8]) -> Double {
        var sum = 0.0
        var count = 0
        for index in stride(from: 0, to: bytes.count, by: 4) {
            sum += Double(bytes[index]) + Double(bytes[index + 1]) + Double(bytes[index + 2])
            count += 3
        }
        return sum / Double(max(count, 1))
    }

    private static func differingPixels(_ a: [UInt8], _ b: [UInt8]) -> Int {
        var count = 0
        for index in stride(from: 0, to: min(a.count, b.count), by: 4) {
            if a[index] != b[index] || a[index + 1] != b[index + 1] || a[index + 2] != b[index + 2] || a[index + 3] != b[index + 3] {
                count += 1
            }
        }
        return count
    }

    private static func strongestAlphaPixel(
        _ bytes: [UInt8],
        width: Int,
        height: Int,
        within region: CGRect? = nil
    ) -> (x: Int, y: Int, alpha: Int) {
        var best = 0
        var bestX = width / 2
        var bestY = height / 2
        let bounds = region ?? CGRect(x: 4, y: 4, width: width - 8, height: height - 8)
        let minX = max(4, Int(bounds.minX.rounded(.down)))
        let maxX = min(width - 4, Int(bounds.maxX.rounded(.up)))
        let minY = max(4, Int(bounds.minY.rounded(.down)))
        let maxY = min(height - 4, Int(bounds.maxY.rounded(.up)))
        guard minX < maxX, minY < maxY else { return (width / 2, height / 2, 0) }
        for y in minY..<maxY {
            for x in minX..<maxX {
                let value = Int(bytes[(y * width + x) * 4 + 3])
                if value > best {
                    best = value
                    bestX = x
                    bestY = y
                }
            }
        }
        return (bestX, bestY, best)
    }

    private static func alphaByte(_ bytes: [UInt8], width: Int, x: Int, y: Int) -> Int {
        Int(bytes[(y * width + x) * 4 + 3])
    }

}
