import Foundation

/// Normalized second-order IIR coefficients (a0 is divided out).
public struct BiquadCoefficients: Equatable, Sendable {
    public let b0: Double
    public let b1: Double
    public let b2: Double
    public let a1: Double
    public let a2: Double

    public static func highPass(sampleRate: Double, cutoffHz: Double, q: Double = 0.7071067811865476) -> BiquadCoefficients {
        let w0 = 2.0 * Double.pi * cutoffHz / sampleRate
        let cosine = cos(w0)
        let alpha = sin(w0) / (2.0 * max(q, 1e-4))
        let a0 = 1.0 + alpha
        return BiquadCoefficients(
            b0: (1.0 + cosine) / 2.0 / a0,
            b1: -(1.0 + cosine) / a0,
            b2: (1.0 + cosine) / 2.0 / a0,
            a1: -2.0 * cosine / a0,
            a2: (1.0 - alpha) / a0
        )
    }

    public static func lowPass(sampleRate: Double, cutoffHz: Double, q: Double = 0.7071067811865476) -> BiquadCoefficients {
        let w0 = 2.0 * Double.pi * cutoffHz / sampleRate
        let cosine = cos(w0)
        let alpha = sin(w0) / (2.0 * max(q, 1e-4))
        let a0 = 1.0 + alpha
        return BiquadCoefficients(
            b0: (1.0 - cosine) / 2.0 / a0,
            b1: (1.0 - cosine) / a0,
            b2: (1.0 - cosine) / 2.0 / a0,
            a1: -2.0 * cosine / a0,
            a2: (1.0 - alpha) / a0
        )
    }
}

/// Transposed Direct Form II biquad state. Double precision avoids zero-signal
/// limit cycles at low cutoff frequencies.
public struct BiquadFilter: Equatable, Sendable {
    public var coefficients: BiquadCoefficients
    private var z1: Double = 0
    private var z2: Double = 0

    public init(coefficients: BiquadCoefficients) {
        self.coefficients = coefficients
    }

    public mutating func process(_ input: Double) -> Double {
        let output = coefficients.b0 * input + z1
        z1 = coefficients.b1 * input - coefficients.a1 * output + z2
        z2 = coefficients.b2 * input - coefficients.a2 * output
        return output
    }

    public mutating func reset() {
        z1 = 0
        z2 = 0
    }
}

/// Configurable 4th-order band-pass: two cascaded high-pass biquads followed
/// by two cascaded low-pass biquads (24 dB/oct slopes on both sides).
public struct BandPassFilter: Equatable, Sendable {
    public private(set) var sampleRate: Double
    public private(set) var lowCutHz: Double
    public private(set) var highCutHz: Double

    private var highPass1: BiquadFilter
    private var highPass2: BiquadFilter
    private var lowPass1: BiquadFilter
    private var lowPass2: BiquadFilter

    public init(sampleRate: Double, lowCutHz: Double, highCutHz: Double) {
        let sr = max(sampleRate, 1)
        let nyquist = sr / 2.0
        let low = min(max(lowCutHz, 1), nyquist * 0.45)
        let high = min(max(highCutHz, low + 1), nyquist * 0.9)
        self.sampleRate = sr
        self.lowCutHz = low
        self.highCutHz = high
        let highCoeffs = BiquadCoefficients.highPass(sampleRate: sr, cutoffHz: low)
        let lowCoeffs = BiquadCoefficients.lowPass(sampleRate: sr, cutoffHz: high)
        self.highPass1 = BiquadFilter(coefficients: highCoeffs)
        self.highPass2 = BiquadFilter(coefficients: highCoeffs)
        self.lowPass1 = BiquadFilter(coefficients: lowCoeffs)
        self.lowPass2 = BiquadFilter(coefficients: lowCoeffs)
    }

    public mutating func configure(sampleRate: Double, lowCutHz: Double, highCutHz: Double) {
        guard sampleRate != self.sampleRate || lowCutHz != self.lowCutHz || highCutHz != self.highCutHz else { return }
        self = BandPassFilter(sampleRate: sampleRate, lowCutHz: lowCutHz, highCutHz: highCutHz)
    }

    public mutating func process(_ sample: Float) -> Double {
        var value = Double(sample)
        value = highPass1.process(value)
        value = highPass2.process(value)
        value = lowPass1.process(value)
        value = lowPass2.process(value)
        return value
    }

    public mutating func reset() {
        highPass1.reset()
        highPass2.reset()
        lowPass1.reset()
        lowPass2.reset()
    }
}

