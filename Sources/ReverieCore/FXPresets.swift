import Foundation

/// Original 1.2.0 visual presets. Every preset is a complete, plain-data
/// PulseFXConfiguration document; no user content or external media is shipped.
public enum VisualPreset: String, CaseIterable, Codable, Sendable {
    case balanced
    case darkNeon = "dark-neon"
    case lightAdaptive = "light-adaptive"
    case immersive

    public var displayName: String {
        switch self {
        case .balanced: return "Balanced"
        case .darkNeon: return "Dark Neon"
        case .lightAdaptive: return "Light Adaptive"
        case .immersive: return "Immersive"
        }
    }

    public init?(cliName: String) {
        let normalized = cliName.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        switch normalized {
        case "balanced", "default": self = .balanced
        case "dark-neon", "darkneon", "neon": self = .darkNeon
        case "light-adaptive", "lightadaptive", "light": self = .lightAdaptive
        case "immersive": self = .immersive
        default: return nil
        }
    }

    public func configuration() -> PulseFXConfiguration {
        switch self {
        case .balanced:
            return .default
        case .darkNeon:
            return Self.darkNeonConfiguration()
        case .lightAdaptive:
            return Self.lightAdaptiveConfiguration()
        case .immersive:
            return Self.immersiveConfiguration()
        }
    }

    public static func configuration(named name: String) throws -> PulseFXConfiguration {
        guard let preset = VisualPreset(cliName: name) else {
            throw PulseFXPresetError.unknownPreset(name)
        }
        return preset.configuration()
    }

    private static func darkNeonConfiguration() -> PulseFXConfiguration {
        var c = PulseFXConfiguration.default
        c.highlightExtraction.lumaLow = 0.70
        c.highlightExtraction.lumaHigh = 0.95
        c.highlightExtraction.strength = 0.40
        c.audioReactiveExposure.overlayEV = 0.90
        c.audioReactiveExposure.postProcessEV = 0.40
        c.multiScaleBloom.strength = 1.30
        c.multiScaleBloom.weightFine = 0.40
        c.multiScaleBloom.weightMid = 0.34
        c.multiScaleBloom.weightWide = 0.26
        c.dynamicColorGrading.overlaySaturation = 1.34
        c.dynamicColorGrading.overlayPulseSaturation = 0.34
        c.dynamicColorGrading.overlayTemperature = -0.02
        c.dynamicColorGrading.overlayPulseWarmth = 0.06
        c.dynamicColorGrading.overlayContrast = 1.06
        c.sourceColorAwareEdgeGlow.lowThreshold = 0.045
        c.sourceColorAwareEdgeGlow.highThreshold = 0.17
        c.sourceColorAwareEdgeGlow.sourceMix = 0.86
        c.sourceColorAwareEdgeGlow.saturationBoost = 2.0
        c.sourceColorAwareEdgeGlow.coolAccent = 0.22
        c.sourceColorAwareEdgeGlow.colorSampleRadiusPixels = 12
        c.sourceColorAwareEdgeGlow.neighborColorMix = 0.90
        c.chromaticAberration.enabled = true
        c.chromaticAberration.overlayPixelsAtFullPulse = 3.0
        c.overlayBlend.edgeOpacity = 0.58
        c.overlayBlend.glowOpacity = 0.40
        c.overlayBlend.toneScale = 2.0
        c.overlayBlend.maxAlpha = 0.66

        c.localAdaptation.darkEdgeGain = 1.45
        c.localAdaptation.darkBloomGain = 1.30
        c.localAdaptation.darkExposureGain = 1.18
        c.localAdaptation.darkColorGain = 1.22
        c.localAdaptation.darkHighlightGain = 1.05
        c.localAdaptation.lightEdgeGain = 0.60
        c.localAdaptation.lightBloomGain = 0.24
        c.localAdaptation.lightExposureGain = 0.25
        c.localAdaptation.lightColorGain = 0.55
        c.localAdaptation.lightHighlightGain = 0.05
        c.localAdaptation.whiteEdgeGain = 0.60
        c.localAdaptation.whiteBloomGain = 0.02
        c.localAdaptation.whiteExposureGain = 0.04
        c.localAdaptation.whiteColorGain = 0.40
        c.localAdaptation.contrastEdgeBoost = 0.12
        c.localAdaptation.contrastBloomBoost = 0.05
        c.localAdaptation.saturationColorBoost = 0.25

        c.edgeColorStyle.originalColorGain = 1.22
        c.edgeColorStyle.backgroundInfluence = 0.55
        c.edgeColorStyle.accentHueDegrees = -40
        c.edgeColorStyle.accentStrength = 1.45
        // 1.2.10: neon light slowly cycles through RGB; one full turn per 30 s.
        c.edgeColorStyle.hueCycleEnabled = true
        c.edgeColorStyle.hueCyclePeriodSeconds = 30

        c.modulePulseResponse.edge.exponent = 0.65
        c.modulePulseResponse.edge.attackSeconds = 0.008
        c.modulePulseResponse.edge.releaseSeconds = 0.065
        c.modulePulseResponse.bloom.exponent = 1.05
        c.modulePulseResponse.bloom.attackSeconds = 0.050
        c.modulePulseResponse.bloom.releaseSeconds = 0.200
        c.modulePulseResponse.exposure.exponent = 1.90
        c.modulePulseResponse.exposure.releaseSeconds = 0.055
        c.modulePulseResponse.grading.exponent = 0.95
        c.modulePulseResponse.grading.releaseSeconds = 0.380
        c.modulePulseResponse.chromatic.threshold = 0.50
        c.modulePulseResponse.chromatic.softness = 0.20
        return c
    }

    private static func lightAdaptiveConfiguration() -> PulseFXConfiguration {
        var c = PulseFXConfiguration.default
        c.highlightExtraction.lumaLow = 0.82
        c.highlightExtraction.lumaHigh = 0.98
        c.highlightExtraction.strength = 0.24
        c.audioReactiveExposure.overlayEV = 0.42
        c.audioReactiveExposure.postProcessEV = 0.25
        c.multiScaleBloom.strength = 0.70
        c.multiScaleBloom.weightFine = 0.50
        c.multiScaleBloom.weightMid = 0.32
        c.multiScaleBloom.weightWide = 0.18
        c.dynamicColorGrading.overlaySaturation = 1.16
        c.dynamicColorGrading.overlayPulseSaturation = 0.15
        c.dynamicColorGrading.overlayTemperature = 0.01
        c.dynamicColorGrading.overlayPulseWarmth = 0.04
        c.dynamicColorGrading.overlayContrast = 1.02
        c.sourceColorAwareEdgeGlow.lowThreshold = 0.065
        c.sourceColorAwareEdgeGlow.highThreshold = 0.21
        c.sourceColorAwareEdgeGlow.sourceMix = 0.93
        c.sourceColorAwareEdgeGlow.saturationBoost = 1.42
        c.sourceColorAwareEdgeGlow.coolAccent = 0.07
        c.sourceColorAwareEdgeGlow.neighborColorMix = 0.90
        c.chromaticAberration.enabled = false
        c.chromaticAberration.overlayPixelsAtFullPulse = 1.8
        c.overlayBlend.edgeOpacity = 0.42
        c.overlayBlend.glowOpacity = 0.20
        c.overlayBlend.toneScale = 1.7
        c.overlayBlend.maxAlpha = 0.50

        c.localAdaptation.darkEdgeGain = 1.16
        c.localAdaptation.darkBloomGain = 1.18
        c.localAdaptation.darkExposureGain = 1.05
        c.localAdaptation.darkColorGain = 1.06
        c.localAdaptation.darkHighlightGain = 1.04
        c.localAdaptation.lightEdgeGain = 0.44
        c.localAdaptation.lightBloomGain = 0.16
        c.localAdaptation.lightExposureGain = 0.18
        c.localAdaptation.lightColorGain = 0.50
        c.localAdaptation.lightHighlightGain = 0.04
        c.localAdaptation.whiteEdgeGain = 0.48
        c.localAdaptation.whiteBloomGain = 0.005
        c.localAdaptation.whiteExposureGain = 0.015
        c.localAdaptation.whiteColorGain = 0.35
        c.localAdaptation.whiteHighlightGain = 0.0
        c.localAdaptation.contrastEdgeBoost = 0.06
        c.localAdaptation.contrastBloomBoost = 0.04
        c.localAdaptation.saturationColorBoost = 0.06

        c.edgeColorStyle.originalColorGain = 0.95
        c.edgeColorStyle.backgroundInfluence = 0.80
        c.edgeColorStyle.accentHueDegrees = 50
        c.edgeColorStyle.accentStrength = 0.60

        c.modulePulseResponse.edge.exponent = 0.80
        c.modulePulseResponse.edge.releaseSeconds = 0.060
        c.modulePulseResponse.bloom.exponent = 1.25
        c.modulePulseResponse.bloom.releaseSeconds = 0.160
        c.modulePulseResponse.exposure.exponent = 2.10
        c.modulePulseResponse.exposure.releaseSeconds = 0.050
        c.modulePulseResponse.grading.exponent = 1.05
        c.modulePulseResponse.grading.threshold = 0.06
        c.modulePulseResponse.grading.releaseSeconds = 0.380
        return c
    }

    private static func immersiveConfiguration() -> PulseFXConfiguration {
        var c = PulseFXConfiguration.default
        c.ambient.enabled = true
        c.ambient.level = 0.10
        c.highlightExtraction.lumaLow = 0.68
        c.highlightExtraction.lumaHigh = 0.95
        c.highlightExtraction.strength = 0.42
        c.audioReactiveExposure.overlayEV = 0.95
        c.audioReactiveExposure.postProcessEV = 0.42
        c.multiScaleBloom.strength = 1.38
        c.multiScaleBloom.weightFine = 0.36
        c.multiScaleBloom.weightMid = 0.34
        c.multiScaleBloom.weightWide = 0.30
        c.dynamicColorGrading.overlaySaturation = 1.42
        c.dynamicColorGrading.overlayPulseSaturation = 0.40
        c.dynamicColorGrading.overlayTemperature = 0.02
        c.dynamicColorGrading.overlayPulseWarmth = 0.14
        c.dynamicColorGrading.overlayContrast = 1.08
        c.sourceColorAwareEdgeGlow.lowThreshold = 0.045
        c.sourceColorAwareEdgeGlow.highThreshold = 0.17
        c.sourceColorAwareEdgeGlow.sourceMix = 0.86
        c.sourceColorAwareEdgeGlow.saturationBoost = 2.05
        c.sourceColorAwareEdgeGlow.coolAccent = 0.20
        c.sourceColorAwareEdgeGlow.colorSampleRadiusPixels = 14
        c.sourceColorAwareEdgeGlow.neighborColorMix = 0.92
        c.chromaticAberration.enabled = true
        c.chromaticAberration.overlayPixelsAtFullPulse = 3.2
        c.chromaticAberration.postProcessPixelsAtFullPulse = 3.0
        c.overlayBlend.edgeOpacity = 0.56
        c.overlayBlend.glowOpacity = 0.42
        c.overlayBlend.toneScale = 2.1
        c.overlayBlend.maxAlpha = 0.68

        c.localAdaptation.darkEdgeGain = 1.42
        c.localAdaptation.darkBloomGain = 1.30
        c.localAdaptation.darkExposureGain = 1.18
        c.localAdaptation.darkColorGain = 1.25
        c.localAdaptation.darkHighlightGain = 1.05
        c.localAdaptation.lightEdgeGain = 0.56
        c.localAdaptation.lightBloomGain = 0.22
        c.localAdaptation.lightExposureGain = 0.24
        c.localAdaptation.lightColorGain = 0.58
        c.localAdaptation.lightHighlightGain = 0.06
        c.localAdaptation.whiteEdgeGain = 0.56
        c.localAdaptation.whiteBloomGain = 0.02
        c.localAdaptation.whiteExposureGain = 0.04
        c.localAdaptation.whiteColorGain = 0.42
        c.localAdaptation.whiteHighlightGain = 0.0
        c.localAdaptation.contrastEdgeBoost = 0.12
        c.localAdaptation.contrastBloomBoost = 0.05
        c.localAdaptation.saturationColorBoost = 0.28

        c.edgeColorStyle.originalColorGain = 1.25
        c.edgeColorStyle.backgroundInfluence = 0.65
        c.edgeColorStyle.accentHueDegrees = 35
        c.edgeColorStyle.accentStrength = 1.50

        c.modulePulseResponse.edge.exponent = 0.68
        c.modulePulseResponse.edge.attackSeconds = 0.009
        c.modulePulseResponse.edge.releaseSeconds = 0.070
        c.modulePulseResponse.bloom.exponent = 1.0
        c.modulePulseResponse.bloom.attackSeconds = 0.060
        c.modulePulseResponse.bloom.releaseSeconds = 0.240
        c.modulePulseResponse.exposure.exponent = 1.70
        c.modulePulseResponse.exposure.releaseSeconds = 0.070
        c.modulePulseResponse.grading.exponent = 0.90
        c.modulePulseResponse.grading.threshold = 0.03
        c.modulePulseResponse.grading.releaseSeconds = 0.420
        c.modulePulseResponse.chromatic.threshold = 0.45
        c.modulePulseResponse.chromatic.softness = 0.25
        c.modulePulseResponse.chromatic.releaseSeconds = 0.090
        return c
    }
}

public enum PulseFXPresetError: LocalizedError {
    case unknownPreset(String)

    public var errorDescription: String? {
        switch self {
        case .unknownPreset(let name):
            return "Unknown preset '\(name)'. Use: \(VisualPreset.allCases.map(\.rawValue).joined(separator: ", "))"
        }
    }
}
