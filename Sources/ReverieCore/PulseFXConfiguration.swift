import Foundation

/// User-editable, module-independent post-processing configuration.
///
/// The unified audio pulse envelope is applied to every enabled module by the
/// GPU composite. All numeric fields are plain JSON numbers; the full document
/// can be written with `Reverie --write-default-config PATH`.
public struct PulseFXConfiguration: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var highlightExtraction: HighlightExtraction
    public var audioReactiveExposure: AudioReactiveExposure
    public var multiScaleBloom: MultiScaleBloom
    public var dynamicColorGrading: DynamicColorGrading
    public var sourceColorAwareEdgeGlow: SourceColorAwareEdgeGlow
    public var chromaticAberration: ChromaticAberration
    /// Optional legacy haze. Off by default in the pure-beat mode: at pulse=0
    /// with ambient disabled the overlay emits RGBA=(0,0,0,0) everywhere.
    public var ambient: AmbientMode
    /// Suppresses light inside freshly dirtied screen regions (motion-adaptive
    /// ghost prevention; it never writes light or source pixels into them).
    public var motionSuppression: MotionSuppression
    /// Overlay-only alpha/compositing controls. They change how generated light
    /// is source-over blended, never the original desktop pixels.
    public var overlayBlend: OverlayBlend
    /// 1.2.0: GPU local luminance adaptation (dark / neutral / bright / white zones).
    public var localAdaptation: LocalLuminanceAdaptation
    /// 1.2.0: improved source-colour-aware edge glow colour selection.
    public var edgeColorStyle: EdgeColorStyle
    /// 1.2.0: per-visual-module response curves over the shared audio envelope.
    public var modulePulseResponse: ModulePulseResponse
    /// Scales the additive light layers in the independent --post-process mode
    /// so the re-rendered frame stays close to the original desktop exposure.
    public var postProcessEffectStrength: Float
    /// 1.2.2 performance stage: independent workload mode and adaptive quality
    /// thresholds. Absent in older documents, where it defaults to balanced.
    public var performance: PerformanceSettings
    /// 1.2.11: opt-in EDR/HDR output for the generated light layer.
    public var hdr: HDRSettings

    public init(
        schemaVersion: Int = 3,
        highlightExtraction: HighlightExtraction = HighlightExtraction(),
        audioReactiveExposure: AudioReactiveExposure = AudioReactiveExposure(),
        multiScaleBloom: MultiScaleBloom = MultiScaleBloom(),
        dynamicColorGrading: DynamicColorGrading = DynamicColorGrading(),
        sourceColorAwareEdgeGlow: SourceColorAwareEdgeGlow = SourceColorAwareEdgeGlow(),
        chromaticAberration: ChromaticAberration = ChromaticAberration(),
        postProcessEffectStrength: Float = 0.55,
        ambient: AmbientMode = AmbientMode(),
        motionSuppression: MotionSuppression = MotionSuppression(),
        overlayBlend: OverlayBlend = OverlayBlend(),
        localAdaptation: LocalLuminanceAdaptation = LocalLuminanceAdaptation(),
        edgeColorStyle: EdgeColorStyle = EdgeColorStyle(),
        modulePulseResponse: ModulePulseResponse = ModulePulseResponse(),
        performance: PerformanceSettings = PerformanceSettings(),
        hdr: HDRSettings = HDRSettings()
    ) {
        self.schemaVersion = schemaVersion
        self.highlightExtraction = highlightExtraction
        self.audioReactiveExposure = audioReactiveExposure
        self.multiScaleBloom = multiScaleBloom
        self.dynamicColorGrading = dynamicColorGrading
        self.sourceColorAwareEdgeGlow = sourceColorAwareEdgeGlow
        self.chromaticAberration = chromaticAberration
        self.postProcessEffectStrength = postProcessEffectStrength
        self.ambient = ambient
        self.motionSuppression = motionSuppression
        self.overlayBlend = overlayBlend
        self.localAdaptation = localAdaptation
        self.edgeColorStyle = edgeColorStyle
        self.modulePulseResponse = modulePulseResponse
        self.performance = performance
        self.hdr = hdr
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, highlightExtraction, audioReactiveExposure, multiScaleBloom
        case dynamicColorGrading, sourceColorAwareEdgeGlow, chromaticAberration
        case postProcessEffectStrength, ambient, motionSuppression, overlayBlend
        case localAdaptation, edgeColorStyle, modulePulseResponse, performance, hdr
    }

    /// Schema 2 (1.1.0) documents do not contain the three 1.2.0 keys. Decode
    /// them as their defaults so existing customised presets keep loading.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        highlightExtraction = try container.decode(HighlightExtraction.self, forKey: .highlightExtraction)
        audioReactiveExposure = try container.decode(AudioReactiveExposure.self, forKey: .audioReactiveExposure)
        multiScaleBloom = try container.decode(MultiScaleBloom.self, forKey: .multiScaleBloom)
        dynamicColorGrading = try container.decode(DynamicColorGrading.self, forKey: .dynamicColorGrading)
        sourceColorAwareEdgeGlow = try container.decode(SourceColorAwareEdgeGlow.self, forKey: .sourceColorAwareEdgeGlow)
        chromaticAberration = try container.decode(ChromaticAberration.self, forKey: .chromaticAberration)
        postProcessEffectStrength = try container.decodeIfPresent(Float.self, forKey: .postProcessEffectStrength) ?? 0.55
        ambient = try container.decodeIfPresent(AmbientMode.self, forKey: .ambient) ?? AmbientMode()
        motionSuppression = try container.decodeIfPresent(MotionSuppression.self, forKey: .motionSuppression) ?? MotionSuppression()
        overlayBlend = try container.decodeIfPresent(OverlayBlend.self, forKey: .overlayBlend) ?? OverlayBlend()
        localAdaptation = try container.decodeIfPresent(LocalLuminanceAdaptation.self, forKey: .localAdaptation) ?? LocalLuminanceAdaptation()
        edgeColorStyle = try container.decodeIfPresent(EdgeColorStyle.self, forKey: .edgeColorStyle) ?? EdgeColorStyle()
        modulePulseResponse = try container.decodeIfPresent(ModulePulseResponse.self, forKey: .modulePulseResponse) ?? ModulePulseResponse()
        performance = try container.decodeIfPresent(PerformanceSettings.self, forKey: .performance) ?? PerformanceSettings()
        hdr = try container.decodeIfPresent(HDRSettings.self, forKey: .hdr) ?? HDRSettings()
    }

    public static let `default` = PulseFXConfiguration()

    public static func load(from url: URL) throws -> PulseFXConfiguration {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        var config = try decoder.decode(PulseFXConfiguration.self, from: data)
        guard (2...3).contains(config.schemaVersion) else {
            throw PulseFXConfigurationError.unsupportedSchema(config.schemaVersion)
        }
        // Upgrade schema-2 documents transparently; new keys were filled with
        // their 1.2.0 defaults by init(from:) above.
        config.schemaVersion = 3
        return config
    }

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public struct HighlightExtraction: Codable, Equatable, Sendable {
        public var enabled: Bool = true
        /// Rec.709 luma threshold where highlight extraction starts.
        public var lumaLow: Float = 0.76
        /// Rec.709 luma where highlight extraction is at full configured strength.
        public var lumaHigh: Float = 0.97
        /// Peak light weight added by a highlight. Kept modest to avoid a white veil.
        public var strength: Float = 0.38

        public init() {}
    }

    public struct AudioReactiveExposure: Codable, Equatable, Sendable {
        public var enabled: Bool = true
        /// Extra exposure (EV) applied to the transparent effect-light layer at pulse = 1.
        public var overlayEV: Float = 0.70
        /// Extra exposure (EV) applied to the whole frame in --post-process mode at pulse = 1.
        public var postProcessEV: Float = 0.35

        public init() {}
    }

    public struct MultiScaleBloom: Codable, Equatable, Sendable {
        public var enabled: Bool = true
        /// Overall blend weight of the blurred light added back to the effect layer.
        public var strength: Float = 1.10
        /// Relative weights for the three blurred mip levels (fine, mid, wide).
        public var weightFine: Float = 0.45
        public var weightMid: Float = 0.33
        public var weightWide: Float = 0.22

        public init() {}
    }

    public struct DynamicColorGrading: Codable, Equatable, Sendable {
        public var enabled: Bool = true
        // Overlay mode: grades the generated light only, never the original desktop.
        public var overlaySaturation: Float = 1.22
        public var overlayPulseSaturation: Float = 0.26
        public var overlayTemperature: Float = 0.0
        public var overlayPulseWarmth: Float = 0.08
        public var overlayContrast: Float = 1.04
        // Independent full-frame --post-process mode: grades captured source pixels.
        public var postProcessSaturation: Float = 1.06
        public var postProcessPulseSaturation: Float = 0.12
        public var postProcessTemperature: Float = 0.03
        public var postProcessPulseWarmth: Float = 0.05
        public var postProcessContrast: Float = 1.02

        public init() {}
    }

    public struct SourceColorAwareEdgeGlow: Codable, Equatable, Sendable {
        public var enabled: Bool = true
        /// Scharr gradient thresholds used for the edge mask.
        public var lowThreshold: Float = 0.055
        public var highThreshold: Float = 0.20
        /// Fraction of the local source colour retained in the glow. The remainder
        /// receives a small cool accent so low-saturation edges still read as light.
        public var sourceMix: Float = 0.88
        /// Chroma multiplier for the light taken from the source pixels.
        public var saturationBoost: Float = 1.65
        public var coolAccent: Float = 0.14
        /// Radius (in capture pixels) searched for the most chromatic nearby material.
        public var colorSampleRadiusPixels: Float = 10.0
        /// How much the most chromatic neighbour replaces the exact edge-pixel colour.
        public var neighborColorMix: Float = 0.85
        public init() {}
    }

    public struct ChromaticAberration: Codable, Equatable, Sendable {
        /// Off by default: opt in through a config JSON for a subtle colored fringe.
        public var enabled: Bool = false
        /// Radial red/blue sample offset at the display edge when pulse = 1.
        public var overlayPixelsAtFullPulse: Float = 2.4
        public var postProcessPixelsAtFullPulse: Float = 2.8

        public init() {}
    }

    public struct AmbientMode: Codable, Equatable, Sendable {
        /// Opt-in only. When false, pulse=0 produces exactly RGBA (0,0,0,0).
        public var enabled: Bool = false
        /// Legacy haze floor used only while ambient is enabled (0.18 = old look).
        public var level: Float = 0.18

        public init() {}
    }

    public struct MotionSuppression: Codable, Equatable, Sendable {
        public var enabled: Bool = true
        /// Fade strength inside moving regions; 1.0 suppresses light completely.
        public var strength: Float = 1.0
        /// Frame-to-frame luma difference where motion starts / reaches full mask.
        public var differenceLow: Float = 0.008
        public var differenceHigh: Float = 0.030
        /// Dilation radius in low-res motion texels (motion map = detail / 4).
        public var dilationTexels: Float = 8.0

        public init() {}
    }

    public struct OverlayBlend: Codable, Equatable, Sendable {
        /// Alpha contribution of the crisp edge core at full pulse.
        public var edgeOpacity: Float = 0.50
        /// Alpha contribution of the generated highlight/bloom light at full pulse.
        public var glowOpacity: Float = 0.30
        /// Soft shoulder applied to effect-only linear light before sRGB encode.
        public var toneScale: Float = 1.8
        /// Hard ceiling so the effect can never cover the source desktop.
        public var maxAlpha: Float = 0.60

        public init() {}
    }
}

public enum PulseFXConfigurationError: LocalizedError {
    case unsupportedSchema(Int)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version):
            return "Unsupported FX configuration schemaVersion \(version); expected 2 or 3 (regenerate with --write-default-config)"
        }
    }
}
