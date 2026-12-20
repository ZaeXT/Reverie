import Foundation

/// Small deterministic signal generators used by tests and diagnostic tools.
/// These are not part of the live rendering path.
public enum TestSignals {
    public static func sine(
        frequencyHz: Double,
        sampleRate: Double,
        amplitude: Float,
        durationSeconds: Double,
        phase: Double = 0
    ) -> [Float] {
        let count = max(0, Int((durationSeconds * sampleRate).rounded()))
        return (0..<count).map { index in
            let t = Double(index) / sampleRate
            return amplitude * Float(sin(2.0 * Double.pi * frequencyHz * t + phase))
        }
    }
}

