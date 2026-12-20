import Foundation

/// Stable, user-visible project constants. Kept in the core module so tests and
/// diagnostics use exactly the same values as the running application.
public enum PulseEdgeConstants {
    public static let bundleIdentifier = "com.pulseedge.PulseEdge"
    public static let displayName = "PulseEdge"
    public static let version = "0.1.0"
    public static let build = "1"

    public static let captureFramesPerSecond = 30
    public static let renderFramesPerSecond = 60
    public static let captureResolutionFraction = 0.5

    public static let lowFrequencyRangeHz: ClosedRange<Double> = 40.0...150.0
    public static let pulseReleaseSeconds = 0.2
    public static let pulseAttackSeconds = 0.012
}

