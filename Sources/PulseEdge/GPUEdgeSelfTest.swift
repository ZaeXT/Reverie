import Foundation
import Metal
import PulseEdgeCore

struct GPUEdgeCheck: Codable {
    let name: String
    let passed: Bool
    let detail: String
}

struct GPUEdgeSelfTestReport: Codable {
    let stage: String
    let passed: Bool
    let metalDevice: String
    let sourceSize: [Int]
    let checks: [GPUEdgeCheck]
    let measurements: [String: Double]
    let moduleConfiguration: PulseFXConfiguration
}

enum GPUEdgeSelfTestError: LocalizedError {
    case noDevice
    case textureCreationFailed(String)
    case commandBufferFailed(String)
    case encodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .noDevice: return "No Metal device available for GPU FX self-test"
        case .textureCreationFailed(let name): return "Could not create test texture: \(name)"
        case .commandBufferFailed(let message): return "GPU self-test command buffer failed: \(message)"
        case .encodingFailed(let name): return "GPU self-test encoder failed: \(name)"
        }
    }
}

/// Headless integration test of the real Metal FX pipeline: synthetic BGRA
/// source -> feature extraction -> 3-level bloom -> overlay / post composite.
/// CPU readback is diagnostic only.
enum GPUEdgeSelfTest {
    static func run() throws -> GPUEdgeSelfTestReport {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw GPUEdgeSelfTestError.noDevice
        }
        let width = 256
        let height = 128
        let featureSize = PixelSize(width: width, height: height)
        let configuration = PulseFXConfiguration.default
        let processor = try PostFXProcessor(device: device, featureSize: featureSize, storageMode: .shared)

        let sourceTexture = try makeSourceTexture(device: device, width: width, height: height)
        guard let queue = device.makeCommandQueue() else {
            throw GPUEdgeSelfTestError.commandBufferFailed("no command queue")
        }

        guard let updateCommand = queue.makeCommandBuffer() else {
            throw GPUEdgeSelfTestError.commandBufferFailed("source update command buffer")
        }
        guard processor.encodeSourceUpdate(
            sourceTexture: sourceTexture,
            commandBuffer: updateCommand,
            configuration: configuration
        ) else {
            throw GPUEdgeSelfTestError.encodingFailed("encodeSourceUpdate")
        }
        updateCommand.label = "GPUEdgeSelfTest.SourceUpdate"
        updateCommand.commit()
        updateCommand.waitUntilCompleted()
        if let error = updateCommand.error {
            throw GPUEdgeSelfTestError.commandBufferFailed(error.localizedDescription)
        }

        // Feature texture: RGBA16Float (R,G,B = linear light; A = edge mask).
        let featureBits = readHalfRGBA(texture: processor.featureTexture)
        func featureAlpha(_ x: Int, _ y: Int) -> Float {
            let bit = featureBits[(y * width + x) * 4 + 3]
            return Float(Float16(bitPattern: bit))
        }
        func featureRGB(_ x: Int, _ y: Int) -> (Float, Float, Float) {
            let offset = (y * width + x) * 4
            return (
                Float(Float16(bitPattern: featureBits[offset])),
                Float(Float16(bitPattern: featureBits[offset + 1])),
                Float(Float16(bitPattern: featureBits[offset + 2]))
            )
        }

        let edgeAlphaBoundary = featureAlpha(48, 64)
        let edgeAlphaRectangleInterior = featureAlpha(128, 64)
        let edgeAlphaFarOutside = featureAlpha(2, 2)
        let highlightLight = featureRGB(128, 64)
        let highlightBrightness = highlightLight.0 + highlightLight.1 + highlightLight.2
        let outsideLight = featureRGB(2, 2)
        let outsideBrightness = outsideLight.0 + outsideLight.1 + outsideLight.2

        let overlay0 = try composite(
            processor: processor,
            device: device,
            queue: queue,
            sourceTexture: sourceTexture,
            width: width,
            height: height,
            pulse: 0.0,
            configuration: configuration,
            postProcessMode: false
        )
        let overlay075 = try composite(
            processor: processor,
            device: device,
            queue: queue,
            sourceTexture: sourceTexture,
            width: width,
            height: height,
            pulse: 0.75,
            configuration: configuration,
            postProcessMode: false
        )
        let overlay1 = try composite(
            processor: processor,
            device: device,
            queue: queue,
            sourceTexture: sourceTexture,
            width: width,
            height: height,
            pulse: 1.0,
            configuration: configuration,
            postProcessMode: false
        )
        let post075 = try composite(
            processor: processor,
            device: device,
            queue: queue,
            sourceTexture: sourceTexture,
            width: width,
            height: height,
            pulse: 0.75,
            configuration: configuration,
            postProcessMode: true
        )

        func pixel(_ bytes: [UInt8], _ x: Int, _ y: Int) -> [Int] {
            let offset = (y * width + x) * 4
            return [Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]), Int(bytes[offset + 3])]
        }
        let edge0 = pixel(overlay0, 48, 64)
        let edge075 = pixel(overlay075, 48, 64)
        let edge1 = pixel(overlay1, 48, 64)
        let far0 = pixel(overlay075, 2, 2)
        let highlight075 = pixel(overlay075, 128, 64)
        let postInterior = pixel(post075, 128, 64)
        let postEdge = pixel(post075, 48, 64)

        let checks: [GPUEdgeCheck] = [
            GPUEdgeCheck(
                name: "featureTextureAllocated",
                passed: processor.featureTexture.width == width && processor.featureTexture.height == height,
                detail: "\(processor.featureTexture.width)x\(processor.featureTexture.height), pixelFormat=rgba16Float"
            ),
            GPUEdgeCheck(
                name: "scharrEdgeDetectedAtBoundary",
                passed: edgeAlphaBoundary > 0.5,
                detail: "feature alpha at (48,64)=\(edgeAlphaBoundary)"
            ),
            GPUEdgeCheck(
                name: "edgeMaskZeroOnFlatInterior",
                passed: edgeAlphaRectangleInterior == 0 && edgeAlphaFarOutside == 0,
                detail: "feature alpha rectangle interior=\(edgeAlphaRectangleInterior), far outside=\(edgeAlphaFarOutside)"
            ),
            GPUEdgeCheck(
                name: "luminanceHighlightExtracted",
                passed: highlightBrightness > 0.02 && outsideBrightness < 0.01,
                detail: "1.2.0 near-white headroom reduces the white-rectangle highlight to a residual: linear light sum=\(highlightBrightness), dark corner=\(outsideBrightness)"
            ),
            GPUEdgeCheck(
                name: "bloomPyramidHasThreeScales",
                passed: processor.bloomLevels.count == 3
                    && processor.bloomLevels[0].width == width / 2
                    && processor.bloomLevels[1].width == width / 4
                    && processor.bloomLevels[2].width == width / 8,
                detail: processor.bloomLevels.map { "\($0.width)x\($0.height)" }.joined(separator: " -> ")
            ),
            GPUEdgeCheck(
                name: "overlayEdgeIsTranslucentAndBright",
                passed: edge075[3] > 80 && edge075[0] >= edge075[2] && edge075[1] >= edge075[2],
                detail: "BGRA at edge, pulse 0.75=\(edge075)"
            ),
            GPUEdgeCheck(
                name: "overlayFarCornerTransparent",
                passed: far0[3] <= 2,
                detail: "BGRA at (2,2), pulse 0.75=\(far0)"
            ),
            GPUEdgeCheck(
                name: "highlightContributesLight",
                passed: highlight075[3] > far0[3],
                detail: "BGRA at white rectangle interior=\(highlight075)"
            ),
            GPUEdgeCheck(
                name: "zeroPulseAmbientOffFullyTransparent",
                passed: overlay0.allSatisfy { $0 == 0 },
                detail: "all RGBA bytes at pulse=0, ambient off: \(overlay0.reduce(0) { $0 + ($1 == 0 ? 0 : 1) }) non-zero bytes"
            ),
            GPUEdgeCheck(
                name: "pulseRaisesOverlayMonotonically",
                passed: edge0[3] == 0 && edge075[3] > 0 && edge1[3] > edge075[3],
                detail: "edge alpha \(edge0[3]) -> \(edge075[3]) -> \(edge1[3])"
            ),
            GPUEdgeCheck(
                name: "postProcessModeIsOpaque",
                passed: postInterior[3] == 255 && postEdge[3] == 255,
                detail: "post-process alpha interior=\(postInterior[3]), edge=\(postEdge[3])"
            ),
            GPUEdgeCheck(
                name: "postProcessModeAddsGlow",
                passed: (postEdge[0] + postEdge[1] + postEdge[2]) > 20,
                detail: "post-process edge BGRA=\(postEdge)"
            ),
            GPUEdgeCheck(
                name: "noCommandBufferErrors",
                passed: updateCommand.error == nil,
                detail: "Metal errors surfaced via MTLCommandBuffer.error"
            )
        ]
        let passed = checks.allSatisfy { $0.passed }
        let measurements: [String: Double] = [
            "edgeAlphaBoundary": Double(edgeAlphaBoundary),
            "edgeAlphaRectangleInterior": Double(edgeAlphaRectangleInterior),
            "edgeAlphaFarOutside": Double(edgeAlphaFarOutside),
            "highlightLightSum": Double(highlightBrightness),
            "outsideLightSum": Double(outsideBrightness),
            "overlayEdgeAlphaPulse0": Double(edge0[3]),
            "overlayEdgeAlphaPulse075": Double(edge075[3]),
            "overlayEdgeAlphaPulse1": Double(edge1[3]),
            "overlayFarCornerAlpha": Double(far0[3]),
            "overlayHighlightInteriorAlpha": Double(highlight075[3]),
            "postProcessInteriorAlpha": Double(postInterior[3]),
            "bloomLevelCount": Double(processor.bloomLevels.count)
        ]
        return GPUEdgeSelfTestReport(
            stage: "POC-03-GPU",
            passed: passed,
            metalDevice: device.name,
            sourceSize: [width, height],
            checks: checks,
            measurements: measurements,
            moduleConfiguration: configuration
        )
    }

    private static func makeSourceTexture(device: MTLDevice, width: Int, height: Int) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else {
            throw GPUEdgeSelfTestError.textureCreationFailed("source")
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let inRectangle = (x >= 48 && x < 208 && y >= 28 && y < 100)
                let inLine = (x >= 120 && x < 124 && y >= 8 && y < 120)
                let inWarmColorPatch = (x >= 68 && x < 104 && y >= 44 && y < 76) // orange highlight
                let b: UInt8
                let g: UInt8
                let r: UInt8
                if inWarmColorPatch {
                    b = 35; g = 125; r = 235
                } else if inRectangle || inLine {
                    b = 235; g = 235; r = 235
                } else {
                    b = 30; g = 24; r = 16
                }
                let offset = (y * width + x) * 4
                bytes[offset] = b
                bytes[offset + 1] = g
                bytes[offset + 2] = r
                bytes[offset + 3] = 255
            }
        }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0,
            withBytes: bytes,
            bytesPerRow: width * 4
        )
        return texture
    }

    private static func readHalfRGBA(texture: MTLTexture) -> [UInt16] {
        let byteCount = texture.width * texture.height * 8
        var raw = [UInt8](repeating: 0, count: byteCount)
        texture.getBytes(
            &raw,
            bytesPerRow: texture.width * 8,
            from: MTLRegionMake2D(0, 0, texture.width, texture.height),
            mipmapLevel: 0
        )
        var halves = [UInt16](repeating: 0, count: raw.count / 2)
        for index in halves.indices {
            halves[index] = UInt16(raw[index * 2]) | (UInt16(raw[index * 2 + 1]) << 8)
        }
        return halves
    }

    private static func composite(
        processor: PostFXProcessor,
        device: MTLDevice,
        queue: MTLCommandQueue,
        sourceTexture: MTLTexture,
        width: Int,
        height: Int,
        pulse: Double,
        configuration: PulseFXConfiguration,
        postProcessMode: Bool
    ) throws -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead, .renderTarget]
        descriptor.storageMode = .shared
        guard let output = device.makeTexture(descriptor: descriptor) else {
            throw GPUEdgeSelfTestError.textureCreationFailed("composite output")
        }
        guard let command = queue.makeCommandBuffer() else {
            throw GPUEdgeSelfTestError.commandBufferFailed("composite command buffer")
        }
        guard processor.encodeComposite(
            commandBuffer: command,
            target: output,
            targetSize: CGSize(width: width, height: height),
            pulse: pulse,
            configuration: configuration,
            postProcessMode: postProcessMode,
            sourceTexture: sourceTexture
        ) else {
            throw GPUEdgeSelfTestError.encodingFailed("encodeComposite")
        }
        command.label = "GPUEdgeSelfTest.Composite.p\(pulse).post=\(postProcessMode)"
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error {
            throw GPUEdgeSelfTestError.commandBufferFailed(error.localizedDescription)
        }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        output.getBytes(
            &bytes,
            bytesPerRow: width * 4,
            from: MTLRegionMake2D(0, 0, width, height),
            mipmapLevel: 0
        )
        return bytes
    }
}
