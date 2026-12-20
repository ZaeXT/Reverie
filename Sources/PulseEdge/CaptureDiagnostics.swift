import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import QuartzCore

struct ExclusionProbeInspection: Codable {
    let enabled: Bool
    let analysisCompleted: Bool
    let sampledPixels: Int
    let matchingOverlayPixels: Int
    let matchedRatio: Double
    let passed: Bool
}

struct CaptureDumpInspection: Codable {
    let requested: Bool
    let path: String?
    let written: Bool
    let pixelWidth: Int?
    let pixelHeight: Int?
    let error: String?
}

struct CaptureDiagnosticsInspection: Codable {
    let framesObserved: Int
    let firstFrameObserved: Bool
    let exclusionProbe: ExclusionProbeInspection
    let dump: CaptureDumpInspection
}

/// Runs only on the first captured image frame. It samples raw BGRA pixels for
/// the unique magenta probe color and optionally writes a PNG for visual audit.
/// This is diagnostic code: the live render path never reads pixels on the CPU.
final class CaptureDiagnosticsCollector {
    private let lock = NSLock()
    private let analysisQueue = DispatchQueue(label: "com.pulseedge.capture.diagnostics", qos: .utility)
    private let dumpPath: String?
    private let exclusionProbeEnabled: Bool
    private let log = PulseLog.shared

    private var framesObserved = 0
    private var firstFrameObserved = false
    private var analysisScheduled = false
    private var analysisCompleted = false
    private var sampledPixels = 0
    private var matchingOverlayPixels = 0
    private var matchedRatio = 0.0
    private var dumpWritten = false
    private var dumpWidth: Int?
    private var dumpHeight: Int?
    private var dumpError: String?

    init(dumpPath: String?, exclusionProbeEnabled: Bool) {
        self.dumpPath = dumpPath
        self.exclusionProbeEnabled = exclusionProbeEnabled
    }

    func observe(pixelBuffer: CVPixelBuffer, presentationTime: CMTime) {
        lock.lock()
        framesObserved += 1
        let shouldAnalyze: Bool
        if !analysisScheduled {
            analysisScheduled = true
            firstFrameObserved = true
            shouldAnalyze = true
        } else {
            shouldAnalyze = false
        }
        lock.unlock()

        guard shouldAnalyze else { return }
        // CVPixelBuffer is reference counted; retaining it in this diagnostic
        // closure keeps it valid for the off-line analysis on analysisQueue.
        analysisQueue.async { [weak self, pixelBuffer] in
            self?.analyze(pixelBuffer)
        }
    }

    func waitForPendingAnalysis() {
        analysisQueue.sync {}
    }

    func inspection() -> CaptureDiagnosticsInspection {
        lock.lock()
        defer { lock.unlock() }
        let probe = ExclusionProbeInspection(
            enabled: exclusionProbeEnabled,
            analysisCompleted: analysisCompleted,
            sampledPixels: sampledPixels,
            matchingOverlayPixels: matchingOverlayPixels,
            matchedRatio: matchedRatio,
            passed: exclusionProbeEnabled ? (analysisCompleted && matchedRatio < 0.01) : true
        )
        let dump = CaptureDumpInspection(
            requested: dumpPath != nil,
            path: dumpPath,
            written: dumpWritten,
            pixelWidth: dumpWidth,
            pixelHeight: dumpHeight,
            error: dumpError
        )
        return CaptureDiagnosticsInspection(
            framesObserved: framesObserved,
            firstFrameObserved: firstFrameObserved,
            exclusionProbe: probe,
            dump: dump
        )
    }

    private func analyze(_ pixelBuffer: CVPixelBuffer) {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let format = CVPixelBufferGetPixelFormatType(pixelBuffer)

        var samples = 0
        var matches = 0
        if format == kCVPixelFormatType_32BGRA,
           CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly) == kCVReturnSuccess {
            if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
                let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
                let step = 12
                var y = 0
                while y < height {
                    let row = baseAddress.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                    var x = 0
                    while x < width {
                        let offset = x * 4
                        let blue = row[offset]
                        let green = row[offset + 1]
                        let red = row[offset + 2]
                        if red >= 248 && green <= 8 && blue >= 248 {
                            matches += 1
                        }
                        samples += 1
                        x += step
                    }
                    y += step
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly)
        }
        let ratio = samples > 0 ? Double(matches) / Double(samples) : 1.0

        var wroteDump = false
        var errorText: String?
        if let dumpPath {
            do {
                let url = URL(fileURLWithPath: dumpPath)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let image = CIImage(cvPixelBuffer: pixelBuffer)
                let context = CIContext(options: [.useSoftwareRenderer: false])
                guard let cgImage = context.createCGImage(image, from: image.extent) else {
                    throw DiagnosticError.imageConversionFailed
                }
                guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
                    throw DiagnosticError.imageDestinationFailed
                }
                CGImageDestinationAddImage(destination, cgImage, nil)
                guard CGImageDestinationFinalize(destination) else {
                    throw DiagnosticError.imageDestinationFailed
                }
                wroteDump = true
                log.info("Wrote first captured frame PNG (excluding overlay) to \(dumpPath): \(width)x\(height)")
            } catch {
                errorText = error.localizedDescription
                log.error("Unable to write captured frame dump: \(error.localizedDescription)")
            }
        }

        lock.lock()
        sampledPixels = samples
        matchingOverlayPixels = matches
        matchedRatio = ratio
        analysisCompleted = true
        dumpWritten = wroteDump
        dumpWidth = width
        dumpHeight = height
        dumpError = errorText
        lock.unlock()

        log.info("First captured frame analyzed: size=\(width)x\(height) magentaProbeMatches=\(matches)/\(samples) ratio=\(String(format: "%.6f", ratio))")
    }
}

enum DiagnosticError: LocalizedError {
    case imageConversionFailed
    case imageDestinationFailed

    var errorDescription: String? {
        switch self {
        case .imageConversionFailed: return "Core Image could not create a CGImage from the captured pixel buffer"
        case .imageDestinationFailed: return "ImageIO could not write the captured PNG"
        }
    }
}
