import Foundation

/// One visual module's response curve applied to the shared audio envelope.
/// The audio analyzer and TransientPulseEnvelope are untouched; only the
/// displayed value passed to the GPU composite is shaped.
public struct PulseCurve: Codable, Equatable, Sendable {
    /// Value curve: pow(pulse, exponent). <1 reacts earlier, >1 is peak-biased.
    public var exponent: Float
    /// Smooth high-pass gate: 0 below threshold, rising over softness.
    public var threshold: Float
    public var softness: Float
    /// One-pole visual attack/release time constants (seconds).
    public var attackSeconds: Float
    public var releaseSeconds: Float
    /// Hard output ceiling (0...1).
    public var ceiling: Float

    public init(
        exponent: Float = 1,
        threshold: Float = 0,
        softness: Float = 0.18,
        attackSeconds: Float = 0.02,
        releaseSeconds: Float = 0.12,
        ceiling: Float = 1
    ) {
        self.exponent = exponent
        self.threshold = threshold
        self.softness = softness
        self.attackSeconds = attackSeconds
        self.releaseSeconds = releaseSeconds
        self.ceiling = ceiling
    }
}

public struct ModulePulseResponse: Codable, Equatable, Sendable {
    public var edge: PulseCurve
    public var bloom: PulseCurve
    public var exposure: PulseCurve
    public var grading: PulseCurve
    public var chromatic: PulseCurve

    public init(
        edge: PulseCurve = PulseCurve(exponent: 0.72, threshold: 0.02, softness: 0.15, attackSeconds: 0.010, releaseSeconds: 0.070),
        bloom: PulseCurve = PulseCurve(exponent: 1.10, threshold: 0.0, softness: 0.15, attackSeconds: 0.045, releaseSeconds: 0.170),
        exposure: PulseCurve = PulseCurve(exponent: 1.80, threshold: 0.0, softness: 0.15, attackSeconds: 0.018, releaseSeconds: 0.060),
        grading: PulseCurve = PulseCurve(exponent: 1.0, threshold: 0.05, softness: 0.20, attackSeconds: 0.140, releaseSeconds: 0.360),
        chromatic: PulseCurve = PulseCurve(exponent: 1.0, threshold: 0.55, softness: 0.22, attackSeconds: 0.010, releaseSeconds: 0.080)
    ) {
        self.edge = edge
        self.bloom = bloom
        self.exposure = exposure
        self.grading = grading
        self.chromatic = chromatic
    }
}

public struct ModulePulseState: Codable, Equatable, Sendable {
    public var edge: Float
    public var bloom: Float
    public var exposure: Float
    public var grading: Float
    public var chromatic: Float

    public init(edge: Float = 0, bloom: Float = 0, exposure: Float = 0, grading: Float = 0, chromatic: Float = 0) {
        self.edge = edge
        self.bloom = bloom
        self.exposure = exposure
        self.grading = grading
        self.chromatic = chromatic
    }

    public static let zero = ModulePulseState()
}

/// Stateful per-module visual envelope shaper. `update` is deterministic for a
/// given sequence of (pulse, dt) values; the static mapper is used by tests and
/// by the direct PostFXProcessor API when no temporal state is supplied.
public struct ModulePulseMapper: Sendable {
    public private(set) var configuration: ModulePulseResponse
    public private(set) var state: ModulePulseState = .zero
    private var hasState = false

    public init(configuration: ModulePulseResponse = ModulePulseResponse()) {
        self.configuration = configuration
    }

    public static func target(for curve: PulseCurve, rawPulse: Float) -> Float {
        let p = min(max(rawPulse.isFinite ? rawPulse : 0, 0), 1)
        guard p > 0 else { return 0 }
        let threshold = min(max(curve.threshold, 0), 0.99)
        let soft = max(curve.softness, 0.001)
        let gate = threshold <= 0 ? 1.0 : smoothstep(threshold, threshold + soft, p)
        let exponent = max(0.05, curve.exponent)
        let value = pow(p, exponent) * gate * max(0, curve.ceiling)
        return min(max(value, 0), 1)
    }

    public static func staticState(rawPulse: Float, response: ModulePulseResponse) -> ModulePulseState {
        ModulePulseState(
            edge: target(for: response.edge, rawPulse: rawPulse),
            bloom: target(for: response.bloom, rawPulse: rawPulse),
            exposure: target(for: response.exposure, rawPulse: rawPulse),
            grading: target(for: response.grading, rawPulse: rawPulse),
            chromatic: target(for: response.chromatic, rawPulse: rawPulse)
        )
    }

    /// Advance the visual filters. The first call starts from the target state
    /// (not from zero) so a pre-existing pulse is shown immediately. When a
    /// mapped value decays below the tiny floor it snaps exactly to zero; this
    /// keeps long-term zero-pulse output byte-exact.
    @discardableResult
    public mutating func update(rawPulse: Float, deltaTime: Float) -> ModulePulseState {
        let targets = Self.staticState(rawPulse: rawPulse, response: configuration)
        let dt = min(max(deltaTime.isFinite ? deltaTime : 0, 0), 0.25)
        guard hasState else {
            state = targets
            hasState = true
            return state
        }
        state.edge = advance(current: state.edge, target: targets.edge, curve: configuration.edge, dt: dt)
        state.bloom = advance(current: state.bloom, target: targets.bloom, curve: configuration.bloom, dt: dt)
        state.exposure = advance(current: state.exposure, target: targets.exposure, curve: configuration.exposure, dt: dt)
        state.grading = advance(current: state.grading, target: targets.grading, curve: configuration.grading, dt: dt)
        state.chromatic = advance(current: state.chromatic, target: targets.chromatic, curve: configuration.chromatic, dt: dt)
        return state
    }

    public mutating func reset() {
        state = .zero
        hasState = false
    }

    private func advance(current: Float, target: Float, curve: PulseCurve, dt: Float) -> Float {
        guard dt > 0 else { return current }
        let tau = max(0.001, target > current ? curve.attackSeconds : curve.releaseSeconds)
        let alpha = 1 - exp(-dt / tau)
        var next = current + (target - current) * alpha
        if target <= 0.00001 && next < 0.0005 { next = 0 }
        return min(max(next, 0), 1)
    }
}

@inline(__always)
public func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
    let width = edge1 - edge0
    guard width > 1e-6 else { return x >= edge1 ? 1 : 0 }
    let t = min(max((x - edge0) / width, 0), 1)
    return t * t * (3 - 2 * t)
}
