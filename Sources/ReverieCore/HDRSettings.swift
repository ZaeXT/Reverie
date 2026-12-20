import Foundation

/// 1.2.11: opt-in extended-dynamic-range output for the generated light layer.
/// The whole pipeline still runs at full resolution; this only changes the
/// final composite target to an EDR rgba16Float layer in extended linear sRGB
/// and allows the light to exceed SDR white by `peakGain` (1…4×).
/// The desktop is never sampled for output or recoloured.
public struct HDRSettings: Codable, Equatable, Sendable {
    public var enabled: Bool = false
    /// Peak generated-light gain relative to SDR white when HDR output is on.
    public var peakGain: Float = 2.0

    public init() {}

    public func clampedPeakGain() -> Float {
        min(max(peakGain.isFinite ? peakGain : 2.0, 1.0), 4.0)
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, peakGain
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = HDRSettings()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        peakGain = try container.decodeIfPresent(Float.self, forKey: .peakGain) ?? defaults.peakGain
    }
}
