import Foundation

/// Runtime-adjustable parameters for the low-frequency response path.
///
/// Defaults follow the requested initial tuning: 60–110 Hz band, 30 ms
/// short-time RMS window, 30 ms attack, 220 ms release. The 45 ms peak-alignment
/// delay is an optional offset after a detected onset; it lets the visual peak
/// land closer to the reference-video observation (~100 ms after energy peak,
/// including capture/display latency) without changing the band detector.
public struct AudioResponseTuning: Codable, Equatable, Sendable {
    public var lowCutHz: Double = 60
    public var highCutHz: Double = 110
    public var rmsWindowMs: Double = 30
    public var hopMs: Double = 5
    public var attackMs: Double = 30
    public var releaseMs: Double = 220
    public var sensitivity: Double = 1.0
    public var refractoryMs: Double = 160
    public var peakAlignmentDelayMs: Double = 45
    public var warmupMs: Double = 220
    public var baselineRiseMs: Double = 380
    public var baselineFallMs: Double = 180
    public var noiseFloorRiseDbPerSecond: Double = 0.75
    public var noiseGateDb: Double = 8.0
    public var confirmFrames: Int = 2
    /// Absolute band-RMS floor (linear) below which no trigger is allowed. This
    /// prevents residual/noise-floor ripples from producing visual pulses.
    public var minimumBandRMS: Double = 0.012

    public init() {}

    /// Clamp every value into a safe, documented range before it reaches the
    /// real-time DSP state.
    public func clamped() -> AudioResponseTuning {
        var result = self
        result.lowCutHz = min(max(lowCutHz.isFinite ? lowCutHz : 60, 30), 300)
        result.highCutHz = min(max(highCutHz.isFinite ? highCutHz : 110, 40), 600)
        if result.highCutHz < result.lowCutHz + 10 {
            result.highCutHz = min(600, result.lowCutHz + 10)
        }
        result.rmsWindowMs = min(max(rmsWindowMs.isFinite ? rmsWindowMs : 30, 20), 40)
        result.hopMs = min(max(hopMs.isFinite ? hopMs : 5, 2), 20)
        result.attackMs = min(max(attackMs.isFinite ? attackMs : 30, 5), 150)
        result.releaseMs = min(max(releaseMs.isFinite ? releaseMs : 220, 60), 1200)
        result.sensitivity = min(max(sensitivity.isFinite ? sensitivity : 1.0, 0.25), 3.0)
        result.refractoryMs = min(max(refractoryMs.isFinite ? refractoryMs : 160, 40), 600)
        result.peakAlignmentDelayMs = min(max(peakAlignmentDelayMs.isFinite ? peakAlignmentDelayMs : 45, 0), 150)
        result.warmupMs = min(max(warmupMs.isFinite ? warmupMs : 220, 50), 1000)
        result.baselineRiseMs = min(max(baselineRiseMs.isFinite ? baselineRiseMs : 380, 20), 3000)
        result.baselineFallMs = min(max(baselineFallMs.isFinite ? baselineFallMs : 180, 20), 2000)
        result.noiseFloorRiseDbPerSecond = min(max(noiseFloorRiseDbPerSecond.isFinite ? noiseFloorRiseDbPerSecond : 0.75, 0), 20)
        result.noiseGateDb = min(max(noiseGateDb.isFinite ? noiseGateDb : 8, 0), 40)
        result.confirmFrames = min(max(confirmFrames, 1), 8)
        result.minimumBandRMS = min(max(minimumBandRMS.isFinite ? minimumBandRMS : 0.012, 0), 0.25)
        return result
    }

    // Codable with defaults for absent keys so small user override files remain
    // ergonomic (only the keys being changed need to be present).
    private enum CodingKeys: String, CodingKey {
        case lowCutHz, highCutHz, rmsWindowMs, hopMs, attackMs, releaseMs, sensitivity,
             refractoryMs, peakAlignmentDelayMs, warmupMs, baselineRiseMs, baselineFallMs,
             noiseFloorRiseDbPerSecond, noiseGateDb, confirmFrames, minimumBandRMS
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AudioResponseTuning()
        lowCutHz = try container.decodeIfPresent(Double.self, forKey: .lowCutHz) ?? defaults.lowCutHz
        highCutHz = try container.decodeIfPresent(Double.self, forKey: .highCutHz) ?? defaults.highCutHz
        rmsWindowMs = try container.decodeIfPresent(Double.self, forKey: .rmsWindowMs) ?? defaults.rmsWindowMs
        hopMs = try container.decodeIfPresent(Double.self, forKey: .hopMs) ?? defaults.hopMs
        attackMs = try container.decodeIfPresent(Double.self, forKey: .attackMs) ?? defaults.attackMs
        releaseMs = try container.decodeIfPresent(Double.self, forKey: .releaseMs) ?? defaults.releaseMs
        sensitivity = try container.decodeIfPresent(Double.self, forKey: .sensitivity) ?? defaults.sensitivity
        refractoryMs = try container.decodeIfPresent(Double.self, forKey: .refractoryMs) ?? defaults.refractoryMs
        peakAlignmentDelayMs = try container.decodeIfPresent(Double.self, forKey: .peakAlignmentDelayMs) ?? defaults.peakAlignmentDelayMs
        warmupMs = try container.decodeIfPresent(Double.self, forKey: .warmupMs) ?? defaults.warmupMs
        baselineRiseMs = try container.decodeIfPresent(Double.self, forKey: .baselineRiseMs) ?? defaults.baselineRiseMs
        baselineFallMs = try container.decodeIfPresent(Double.self, forKey: .baselineFallMs) ?? defaults.baselineFallMs
        noiseFloorRiseDbPerSecond = try container.decodeIfPresent(Double.self, forKey: .noiseFloorRiseDbPerSecond) ?? defaults.noiseFloorRiseDbPerSecond
        noiseGateDb = try container.decodeIfPresent(Double.self, forKey: .noiseGateDb) ?? defaults.noiseGateDb
        confirmFrames = try container.decodeIfPresent(Int.self, forKey: .confirmFrames) ?? defaults.confirmFrames
        minimumBandRMS = try container.decodeIfPresent(Double.self, forKey: .minimumBandRMS) ?? defaults.minimumBandRMS
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(lowCutHz, forKey: .lowCutHz)
        try container.encode(highCutHz, forKey: .highCutHz)
        try container.encode(rmsWindowMs, forKey: .rmsWindowMs)
        try container.encode(hopMs, forKey: .hopMs)
        try container.encode(attackMs, forKey: .attackMs)
        try container.encode(releaseMs, forKey: .releaseMs)
        try container.encode(sensitivity, forKey: .sensitivity)
        try container.encode(refractoryMs, forKey: .refractoryMs)
        try container.encode(peakAlignmentDelayMs, forKey: .peakAlignmentDelayMs)
        try container.encode(warmupMs, forKey: .warmupMs)
        try container.encode(baselineRiseMs, forKey: .baselineRiseMs)
        try container.encode(baselineFallMs, forKey: .baselineFallMs)
        try container.encode(noiseFloorRiseDbPerSecond, forKey: .noiseFloorRiseDbPerSecond)
        try container.encode(noiseGateDb, forKey: .noiseGateDb)
        try container.encode(confirmFrames, forKey: .confirmFrames)
        try container.encode(minimumBandRMS, forKey: .minimumBandRMS)
    }
}
