import Foundation

/// Quality-neutral workload modes. They are independent from the four visual
/// presets and live in `PulseFXConfiguration.performance` (optional in older
/// schema-2/3 documents, default `balanced`).
public enum PerformanceMode: String, Codable, CaseIterable, Sendable {
    case performance
    case balanced
    case quality
}

/// Extra parameters for the adaptive quality controller. Defaults are chosen
/// for the 60 Hz Apple-silicon machine used in this project's reports.
public struct PerformanceSettings: Codable, Equatable, Sendable {
    public var mode: PerformanceMode = .balanced
    /// Balanced/Performance only; Quality never degrades.
    public var adaptiveQuality: Bool = true
    public var gpuHighWaterMs: Double = 9.0
    public var gpuLowWaterMs: Double = 7.0
    /// Sustained time before stepping down/up, and minimum dwell after a step.
    public var minimumHoldSeconds: Double = 2.5
    public var recoveryHoldSeconds: Double = 4.0

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case mode, adaptiveQuality, gpuHighWaterMs, gpuLowWaterMs
        case minimumHoldSeconds, recoveryHoldSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PerformanceSettings()
        mode = try container.decodeIfPresent(PerformanceMode.self, forKey: .mode) ?? defaults.mode
        adaptiveQuality = try container.decodeIfPresent(Bool.self, forKey: .adaptiveQuality) ?? defaults.adaptiveQuality
        gpuHighWaterMs = try container.decodeIfPresent(Double.self, forKey: .gpuHighWaterMs) ?? defaults.gpuHighWaterMs
        gpuLowWaterMs = try container.decodeIfPresent(Double.self, forKey: .gpuLowWaterMs) ?? defaults.gpuLowWaterMs
        minimumHoldSeconds = try container.decodeIfPresent(Double.self, forKey: .minimumHoldSeconds) ?? defaults.minimumHoldSeconds
        recoveryHoldSeconds = try container.decodeIfPresent(Double.self, forKey: .recoveryHoldSeconds) ?? defaults.recoveryHoldSeconds
    }

    /// Correct values loaded from hand-edited JSON before using them as loop
    /// thresholds. Invalid non-finite values fall back to the defaults.
    public func sanitized() -> PerformanceSettings {
        var result = self
        if !result.gpuHighWaterMs.isFinite || result.gpuHighWaterMs <= 0 { result.gpuHighWaterMs = 9.0 }
        if !result.gpuLowWaterMs.isFinite || result.gpuLowWaterMs <= 0 { result.gpuLowWaterMs = 7.0 }
        if result.gpuLowWaterMs >= result.gpuHighWaterMs {
            result.gpuLowWaterMs = max(0.5, result.gpuHighWaterMs * 0.75)
        }
        if !result.minimumHoldSeconds.isFinite || result.minimumHoldSeconds < 0.1 { result.minimumHoldSeconds = 2.5 }
        if !result.recoveryHoldSeconds.isFinite || result.recoveryHoldSeconds < 0.1 { result.recoveryHoldSeconds = 4.0 }
        return result
    }
}

/// Pure state machine for dynamic quality. It only responds to sustained GPU
/// pressure (hysteresis high/low water marks), keeps each level for at least
/// `minimumHoldSeconds`, recovers one level at a time and never exceeds the
/// mode's base workload.
public struct AdaptiveQualityController: Sendable {
    public private(set) var level: Int
    public private(set) var transitions: Int = 0
    private var highSince: Double?
    private var lowSince: Double?
    private var lastTransitionAt: Double?
    private var lastMode: PerformanceMode

    public init(mode: PerformanceMode = .balanced) {
        self.level = Self.baseLevel(for: mode)
        self.lastMode = mode
    }

    public static func baseLevel(for mode: PerformanceMode) -> Int {
        switch mode {
        case .quality, .balanced: return 0
        case .performance: return 2
        }
    }

    /// Workload ladder (clear, documented degradation order):
    /// 0: full feature, luminance and bloom updates.
    /// 1: luminance statistics refreshed every second feature update.
    /// 2: additionally bloom pyramid refreshed every second feature update.
    /// 3: luminance statistics every fourth update, bloom every second.
    public var luminanceStatsStride: Int {
        switch level {
        case 0: return 1
        case 1, 2: return 2
        default: return 4
        }
    }

    public var bloomUpdateStride: Int {
        level >= 2 ? 2 : 1
    }

    /// Feed a rolling average of app Metal command-buffer time. Timestamp is in
    /// seconds and must be monotonic. Returns the current workload level.
    @discardableResult
    public mutating func update(
        mode: PerformanceMode,
        settings: PerformanceSettings,
        averageGPUMs: Double?,
        timestamp: Double
    ) -> Int {
        let settings = settings.sanitized()
        if mode != lastMode {
            lastMode = mode
            level = Self.baseLevel(for: mode)
            highSince = nil
            lowSince = nil
            lastTransitionAt = nil
            return level
        }
        let base = Self.baseLevel(for: mode)
        if mode == .quality || !settings.adaptiveQuality {
            level = base
            highSince = nil
            lowSince = nil
            return level
        }
        guard let gpu = averageGPUMs, gpu.isFinite else {
            highSince = nil
            lowSince = nil
            return level
        }

        if gpu >= settings.gpuHighWaterMs {
            lowSince = nil
            if highSince == nil { highSince = timestamp }
            guard level < 3, let since = highSince,
                  timestamp - since >= settings.minimumHoldSeconds,
                  lastTransitionAt.map({ timestamp - $0 >= settings.minimumHoldSeconds }) ?? true else {
                return level
            }
            level += 1
            transitions += 1
            lastTransitionAt = timestamp
            highSince = nil
        } else if gpu <= settings.gpuLowWaterMs {
            highSince = nil
            if lowSince == nil { lowSince = timestamp }
            guard level > base, let since = lowSince,
                  timestamp - since >= settings.recoveryHoldSeconds,
                  lastTransitionAt.map({ timestamp - $0 >= settings.minimumHoldSeconds }) ?? true else {
                return level
            }
            level -= 1
            transitions += 1
            lastTransitionAt = timestamp
            lowSince = nil
        } else {
            highSince = nil
            lowSince = nil
        }
        return level
    }
}
