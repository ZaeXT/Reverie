import Foundation

/// Stable, user-visible project constants. Kept in the core module so tests and
/// diagnostics use exactly the same values as the running application.
public enum PulseEdgeConstants {
    public static let bundleIdentifier = "com.pulseedge.PulseEdge"
    public static let displayName = "PulseEdge"
    public static let version = "1.2.5"
    public static let build = "13"

    public static let captureFramesPerSecond = 60
    public static let renderFramesPerSecond = 60
    public static let captureResolutionFraction = 1.0

    public static let lowFrequencyRangeHz: ClosedRange<Double> = 60.0...110.0
    public static let audioSampleRate = 48_000
    public static let audioChannelCount = 2
    public static let pulseReleaseSeconds = 0.2
    public static let pulseAttackSeconds = 0.012
}
