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
    public var darkEdgeGain: Float = 1.28
    public var darkBloomGain: Float = 1.35
    public var darkExposureGain: Float = 1.12
    public var darkColorGain: Float = 1.12
    public var darkHighlightGain: Float = 1.15
    public var lightEdgeGain: Float = 0.80
    public var lightBloomGain: Float = 0.38
    public var lightExposureGain: Float = 0.35
    public var lightColorGain: Float = 0.68
    public var lightHighlightGain: Float = 0.14

    /// Near-white SDR headroom: exposure/highlight/Bloom collapse to almost
    /// zero; only a fine, bounded edge rim remains. No source re-display is used.
    public var whiteEdgeGain: Float = 0.85
    public var whiteBloomGain: Float = 0.04
    public var whiteExposureGain: Float = 0.08
    public var whiteColorGain: Float = 0.55
    public var whiteHighlightGain: Float = 0.0

    /// Extra dark-zone edge/Bloom gain for high local contrast, and extra
    /// saturation/grading gain for colorful local neighborhoods.
    public var contrastEdgeBoost: Float = 0.22
    public var contrastBloomBoost: Float = 0.18
    public var saturationColorBoost: Float = 0.18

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

    public init() {}
}
