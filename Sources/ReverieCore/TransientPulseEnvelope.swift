import Foundation

/// Independent-of-sample-rate envelope used by both the fixed-beat simulator
/// and the audio transient detector.
///
/// Timeline after `trigger(amplitude:delaySeconds:)`:
///   delay → attack (reaches 95% of amplitude exactly at attackSeconds) → release.
/// During the release phase the value follows exp(-t / releaseSeconds), i.e.
/// releaseSeconds is the exponential time constant. `step(deltaTime:)` is
/// partition-invariant: advancing by 1 ms twice gives the same value as 2 ms once.
public struct TransientPulseEnvelope: Equatable, Sendable {
    public private(set) var value: Double = 0
    private var delayRemaining: Double = 0
    private var attackRemaining: Double = 0
    private var attackPeak: Double = 0
    private var attacking = false

    public init(initialValue: Double = 0) {
        value = min(max(initialValue, 0), 1)
    }

    public mutating func trigger(amplitude: Double, delaySeconds: Double = 0) {
        let clampedAmplitude = min(max(amplitude.isFinite ? amplitude : 0, 0), 1)
        let clampedDelay = max(0, delaySeconds.isFinite ? delaySeconds : 0)
        attackPeak = max(clampedAmplitude, value)
        delayRemaining = clampedDelay
        attacking = clampedDelay <= 0
        attackRemaining = 0 // initialized on the first attack step (or when delay ends)
    }

    @discardableResult
    public mutating func step(
        deltaTime: Double,
        attackSeconds: Double,
        releaseSeconds: Double
    ) -> Double {
        guard deltaTime > 0, deltaTime.isFinite else { return value }
        let safeAttack = max(attackSeconds.isFinite ? attackSeconds : 0.03, 0.0001)
        let safeRelease = max(releaseSeconds.isFinite ? releaseSeconds : 0.22, 0.0001)
        var remaining = deltaTime

        while remaining > 1e-12 {
            if delayRemaining > 0 {
                let slice = min(remaining, delayRemaining)
                release(slice, timeConstant: safeRelease)
                delayRemaining -= slice
                remaining -= slice
                if delayRemaining <= 1e-12 {
                    delayRemaining = 0
                    attacking = true
                    attackRemaining = safeAttack
                }
                continue
            }

            if attacking {
                if attackRemaining <= 0 {
                    attackRemaining = safeAttack
                }
                let slice = min(remaining, max(attackRemaining, 0))
                if slice > 1e-12 {
                    let alpha = 1.0 - exp(-slice * log(20.0) / safeAttack)
                    value += (attackPeak - value) * alpha
                    attackRemaining -= slice
                    remaining -= slice
                }
                if attackRemaining <= 1e-12 {
                    attacking = false
                    attackRemaining = 0
                }
                continue
            }

            release(remaining, timeConstant: safeRelease)
            remaining = 0
        }

        value = min(max(value, 0), 1)
        return value
    }

    private mutating func release(_ duration: Double, timeConstant: Double) {
        guard duration > 0 else { return }
        value *= exp(-duration / timeConstant)
    }

    public mutating func reset(to newValue: Double = 0) {
        value = min(max(newValue, 0), 1)
        delayRemaining = 0
        attackRemaining = 0
        attackPeak = value
        attacking = false
    }
}

/// Deterministic fixed-beat source used by POC-04. It intentionally uses a
/// fixed 2 Hz (500 ms) timing signal to exercise the GPU rendering and envelope
/// without involving audio capture; the audio path never hard-codes this BPM.
public struct FixedBeatPulseSource: Equatable, Sendable {
    public let intervalSeconds: Double
    public var tuning: AudioResponseTuning
    public private(set) var beatCount: Int = 0
    public private(set) var envelope: TransientPulseEnvelope = TransientPulseEnvelope()

    private var timeUntilNextBeat: Double

    public init(
        intervalSeconds: Double = 0.5,
        tuning: AudioResponseTuning = AudioResponseTuning(),
        triggerImmediately: Bool = false
    ) {
        self.intervalSeconds = min(max(intervalSeconds, 0.1), 10)
        self.tuning = tuning.clamped()
        self.timeUntilNextBeat = triggerImmediately ? 0 : self.intervalSeconds
    }

    public mutating func step(deltaTime: Double) -> (pulse: Double, triggered: Bool) {
        let dt = min(max(deltaTime, 0), 0.25)
        guard dt > 0 else { return (envelope.value, false) }

        var triggered = false
        timeUntilNextBeat -= dt
        if timeUntilNextBeat <= 0 {
            triggered = true
            beatCount += 1
            envelope.trigger(amplitude: 1.0, delaySeconds: tuning.peakAlignmentDelayMs / 1000.0)
            timeUntilNextBeat += intervalSeconds
            if timeUntilNextBeat <= 0 {
                timeUntilNextBeat = intervalSeconds
            }
        }
        envelope.step(
            deltaTime: dt,
            attackSeconds: tuning.attackMs / 1000.0,
            releaseSeconds: tuning.releaseMs / 1000.0
        )
        return (envelope.value, triggered)
    }

    public mutating func triggerNow() {
        beatCount += 1
        envelope.trigger(amplitude: 1.0, delaySeconds: tuning.peakAlignmentDelayMs / 1000.0)
    }

    public mutating func updateTuning(_ newTuning: AudioResponseTuning) {
        tuning = newTuning.clamped()
    }

    public mutating func reset() {
        envelope.reset()
        timeUntilNextBeat = intervalSeconds
        beatCount = 0
    }
}
