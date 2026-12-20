import Foundation

/// Capture-side startup options that the Settings UI can persist. These are
/// applied before ScreenGeometry / ScreenCaptureController / PostFXProcessor
/// are constructed, so changing them requires restarting the app.
public struct CaptureSettings: Codable, Equatable, Sendable {
    public static let minimumFPS = 15
    public static let maximumFPS = 120
    public static let defaultFPS = 60

    public var captureFPS: Int
    public var captureScale: Double

    public init(captureFPS: Int = 60, captureScale: Double = 1.0) {
        self.captureFPS = captureFPS
        self.captureScale = captureScale
    }

    public func clamped() -> CaptureSettings {
        CaptureSettings(
            captureFPS: min(max(captureFPS, Self.minimumFPS), Self.maximumFPS),
            captureScale: min(max(captureScale.isFinite ? captureScale : 1.0, 0.25), 1.0)
        )
    }
}
