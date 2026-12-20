import Foundation

public struct PixelSize: Codable, Equatable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Pure geometry helpers shared by the live app and unit tests.
public enum DisplayGeometry {
    /// Computes the capture surface size from a display mode's native pixel
    /// dimensions. ScreenCaptureKit requires even dimensions for 4:2:0-friendly
    /// pipelines, so a half-pixel is rounded to the next even value (at most
    /// one pixel more than an exact 50% scale on each odd axis).
    public static func captureSize(
        nativeWidth: Int,
        nativeHeight: Int,
        fraction: Double = PulseEdgeConstants.captureResolutionFraction
    ) -> PixelSize {
        precondition(nativeWidth > 0 && nativeHeight > 0, "Native display size must be positive")
        let clampedFraction = min(max(fraction, 0.05), 1.0)

        func evenRounded(_ value: Double) -> Int {
            // Round to the nearest even integer ("banker's rounding" is not
            // important here; ties simply go to the upper even pixel).
            let even = Int((value / 2.0).rounded()) * 2
            return max(2, even)
        }

        return PixelSize(
            width: evenRounded(Double(nativeWidth) * clampedFraction),
            height: evenRounded(Double(nativeHeight) * clampedFraction)
        )
    }
}
