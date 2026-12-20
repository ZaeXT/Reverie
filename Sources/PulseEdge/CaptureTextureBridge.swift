import CoreVideo
import Metal

enum CaptureTextureBridgeError: LocalizedError {
    case cacheCreationFailed(CVReturn)
    case textureCreationFailed(CVReturn)

    var errorDescription: String? {
        switch self {
        case .cacheCreationFailed(let code):
            return "CVMetalTextureCacheCreate failed with CVReturn \(code)"
        case .textureCreationFailed(let code):
            return "CVMetalTextureCacheCreateTextureFromImage failed with CVReturn \(code)"
        }
    }
}

/// Zero-copy CVPixelBuffer -> Metal texture bridge backed by CVMetalTextureCache.
/// The caller keeps the returned CVMetalTexture alive alongside its MTLTexture;
/// both are released after the next edge update has been encoded.
final class CaptureTextureBridge {
    let device: MTLDevice

    private let cache: CVMetalTextureCache
    private(set) var textureCreations = 0
    private(set) var textureFailures = 0
    private(set) var lastError: String?
    private(set) var lastWidth = 0
    private(set) var lastHeight = 0
    private(set) var lastSourcePixelFormat: OSType = 0

    init(device: MTLDevice) throws {
        self.device = device
        var createdCache: CVMetalTextureCache?
        let status = CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &createdCache)
        guard status == kCVReturnSuccess, let createdCache else {
            throw CaptureTextureBridgeError.cacheCreationFailed(status)
        }
        self.cache = createdCache
    }

    func makeTexture(from pixelBuffer: CVPixelBuffer) -> (cvTexture: CVMetalTexture, texture: MTLTexture)? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else {
            textureFailures += 1
            lastError = "Captured pixel buffer has zero dimensions"
            return nil
        }
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else {
            textureFailures += 1
            let fourCC = CVPixelBufferGetPixelFormatType(pixelBuffer)
            lastError = "Unexpected captured pixel format \(fourCC)"
            return nil
        }

        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            cache,
            pixelBuffer,
            nil,
            .bgra8Unorm,
            width,
            height,
            0,
            &cvTexture
        )
        guard status == kCVReturnSuccess, let cvTexture, let texture = CVMetalTextureGetTexture(cvTexture) else {
            textureFailures += 1
            lastError = "CVMetalTextureCacheCreateTextureFromImage failed with CVReturn \(status)"
            return nil
        }

        textureCreations += 1
        lastWidth = width
        lastHeight = height
        lastSourcePixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        return (cvTexture, texture)
    }

    func flush() {
        CVMetalTextureCacheFlush(cache, 0)
    }
}

