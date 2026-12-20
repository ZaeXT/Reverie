import Foundation

/// CPU-side reference math for the Scharr edge and alpha mapping used by the
/// Metal shaders. The live path runs only on the GPU; these helpers let unit
/// tests pin down thresholds, normalization and alpha expectations.
public enum EdgeMath {
    public static let defaultLowThreshold: Float = 0.055
    public static let defaultHighThreshold: Float = 0.20
    public static let defaultBaseAlpha: Float = 0.22
    public static let defaultHaloScale: Float = 0.65
    public static let defaultHaloFloor: Float = 0.15

    /// Normalized Scharr gradient magnitude for a 3×3 luma neighborhood.
    /// For a full 0→1 vertical or horizontal step the result is exactly 1.
    public static func scharrMagnitude(
        topLeft: Float, top: Float, topRight: Float,
        left: Float, center: Float, right: Float,
        bottomLeft: Float, bottom: Float, bottomRight: Float
    ) -> Float {
        let gx = 3 * (topRight - topLeft) + 10 * (right - left) + 3 * (bottomRight - bottomLeft)
        let gy = 3 * (bottomLeft - topLeft) + 10 * (bottom - top) + 3 * (bottomRight - topRight)
        return sqrt(gx * gx + gy * gy) / 16.0
    }

    /// Same smoothstep(low, high, magnitude) transfer as the edge shader.
    public static func edgeStrength(
        magnitude: Float,
        lowThreshold: Float = defaultLowThreshold,
        highThreshold: Float = defaultHighThreshold
    ) -> Float {
        guard highThreshold > lowThreshold else {
            return magnitude >= highThreshold ? 1 : 0
        }
        let t = min(max((magnitude - lowThreshold) / (highThreshold - lowThreshold), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Core-edge alpha multiplier as a function of pulse intensity. At pulse 0
    /// edges remain visible at base alpha; at pulse 1 core alpha reaches the
    /// full edge strength.
    public static func coreAlphaMultiplier(
        pulse: Double,
        baseAlpha: Double = Double(defaultBaseAlpha)
    ) -> Double {
        let clampedPulse = min(max(pulse.isFinite ? pulse : 0, 0), 1)
        return baseAlpha + (1 - baseAlpha) * clampedPulse
    }

    public static func haloAlphaMultiplier(
        pulse: Double,
        haloFloor: Double = Double(defaultHaloFloor)
    ) -> Double {
        let clampedPulse = min(max(pulse.isFinite ? pulse : 0, 0), 1)
        return haloFloor + (1 - haloFloor) * clampedPulse
    }
}

