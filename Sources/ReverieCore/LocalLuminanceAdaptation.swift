import Foundation

/// Spatial (not full-screen average) luminance adaptation parameters.
///
/// A blurred low-resolution analysis of the source desktop supplies local mean
/// luma, local contrast and local saturation. The GPU maps these to three
/// continuous zones (dark, neutral, bright/near-white). All transitions use
/// smoothstep; the photo metrics come from the captured source only, never from
/// the rendered effect, so the adaptation cannot feedback/pump.
public struct LocalLuminanceAdaptation: Codable, Equatable, Sendable {
    public var enabled: Bool = true
    /// Blend between identity gains (0) and the configured gains (1).
    public var strength: Float = 1.0

    /// Local mean-luma thresholds. dark: ≤ darkLuma, neutral: midLuma…brightLuma,
    /// bright: ≥ brightLuma, white: ≥ whiteLuma (SDR headroom protection).
    public var darkLuma: Float = 0.16
    public var midLuma: Float = 0.48
    public var brightLuma: Float = 0.56
    public var whiteLuma: Float = 0.90

    /// Local contrast (luma standard deviation) and saturation soft thresholds.
    public var contrastLow: Float = 0.035
    public var contrastHigh: Float = 0.20
    public var saturationLow: Float = 0.10
    public var saturationHigh: Float = 0.55

    /// Per-module gains in dark and bright zones at pulse=1.
    public var darkEdgeGain: Float = 1.25
    public var darkBloomGain: Float = 1.25
    public var darkExposureGain: Float = 1.10
    public var darkColorGain: Float = 1.12
    public var darkHighlightGain: Float = 1.08
    public var lightEdgeGain: Float = 0.56
    public var lightBloomGain: Float = 0.24
    public var lightExposureGain: Float = 0.24
    public var lightColorGain: Float = 0.56
    public var lightHighlightGain: Float = 0.06

    /// Near-white SDR headroom: exposure/highlight/Bloom collapse to almost
    /// zero; only a fine, bounded edge rim remains. No source re-display is used.
    public var whiteEdgeGain: Float = 0.58
    public var whiteBloomGain: Float = 0.02
    public var whiteExposureGain: Float = 0.04
    public var whiteColorGain: Float = 0.42
    public var whiteHighlightGain: Float = 0.0

    /// Extra dark-zone edge/Bloom gain for high local contrast, and extra
    /// saturation/grading gain for colorful local neighborhoods.
    public var contrastEdgeBoost: Float = 0.14
    public var contrastBloomBoost: Float = 0.08
    public var saturationColorBoost: Float = 0.14

    public init() {}
}

/// Source-colour-aware edge glow refinements (1.2.0). Existing numeric edge
/// parameters (thresholds, radius, saturation boost, cool accent) stay in
/// SourceColorAwareEdgeGlow for CLI/JSON compatibility.
public struct EdgeColorStyle: Codable, Equatable, Sendable {
    public var enabled: Bool = true
    /// Multiplier on the source-chroma gain before the glow is formed.
    public var originalColorGain: Float = 1.0
    /// 0…1: how much bright local backgrounds prefer chromatic neighbours
    /// instead of a white/neutral centre.
    public var backgroundInfluence: Float = 0.55
    /// Rotate the auxiliary cool accent hue (degrees) for preset colour offsets.
    public var accentHueDegrees: Float = 0.0
    /// Multiplier for the existing coolAccent amount.
    public var accentStrength: Float = 1.0
    /// 1.2.10: slowly rotate the generated light layer through the RGB hue
    /// circle. Desktop pixels are never sampled for output or modified; this
    /// only rotates the generated overlay light (white stays white).
    public var hueCycleEnabled: Bool = false
    /// Seconds for one complete 360° hue rotation (clamped to 5…120 at use).
    public var hueCyclePeriodSeconds: Float = 30.0

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, originalColorGain, backgroundInfluence, accentHueDegrees, accentStrength
        case hueCycleEnabled, hueCyclePeriodSeconds
    }

    /// Schema-2/3 files created before 1.2.10 have no hue-cycle keys. Decode
    /// them as off/default so all existing presets keep loading unchanged.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = EdgeColorStyle()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        originalColorGain = try c.decodeIfPresent(Float.self, forKey: .originalColorGain) ?? defaults.originalColorGain
        backgroundInfluence = try c.decodeIfPresent(Float.self, forKey: .backgroundInfluence) ?? defaults.backgroundInfluence
        accentHueDegrees = try c.decodeIfPresent(Float.self, forKey: .accentHueDegrees) ?? defaults.accentHueDegrees
        accentStrength = try c.decodeIfPresent(Float.self, forKey: .accentStrength) ?? defaults.accentStrength
        hueCycleEnabled = try c.decodeIfPresent(Bool.self, forKey: .hueCycleEnabled) ?? defaults.hueCycleEnabled
        hueCyclePeriodSeconds = try c.decodeIfPresent(Float.self, forKey: .hueCyclePeriodSeconds) ?? defaults.hueCyclePeriodSeconds
    }

    /// Hue rotation angle for a given elapsed time. Disabled or malformed
    /// settings return zero; period is clamped to the documented 5–120 s.
    public func hueCycleRadians(elapsedSeconds: Double) -> Float {
        guard hueCycleEnabled, elapsedSeconds.isFinite, hueCyclePeriodSeconds.isFinite else { return 0 }
        let period = Double(min(max(hueCyclePeriodSeconds, 5), 120))
        let phase = elapsedSeconds.truncatingRemainder(dividingBy: period) / period
        return Float(phase * 2.0 * Double.pi)
    }
}
