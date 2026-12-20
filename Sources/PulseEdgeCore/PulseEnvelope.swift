import Foundation

public struct PulseEnvelopeConfiguration: Equatable, Sendable {
    public var attackSeconds: Double
    public var releaseSeconds: Double

    public init(
        attackSeconds: Double = PulseEdgeConstants.pulseAttackSeconds,
        releaseSeconds: Double = PulseEdgeConstants.pulseReleaseSeconds
    ) {
        self.attackSeconds = max(0, attackSeconds)
        self.releaseSeconds = max(0, releaseSeconds)
    }
}

/// Asymmetric one-pole envelope follower.
///
/// A rising input uses the attack time constant; a falling input uses the
/// release time constant. The default release constant is 200 ms, meaning a
/// trigger falls to 1/e (~36.8%) after 200 ms and below 5% after ~600 ms.
public struct PulseEnvelope: Equatable, Sendable {
    public let configuration: PulseEnvelopeConfiguration
    public private(set) var value: Double

    public init(
        configuration: PulseEnvelopeConfiguration = PulseEnvelopeConfiguration(),
        initialValue: Double = 0
    ) {
        self.configuration = configuration
        self.value = min(max(initialValue, 0), 1)
    }

    @discardableResult
    public mutating func step(toward target: Double, deltaTime: Double) -> Double {
        let clampedTarget = min(max(target.isFinite ? target : 0, 0), 1)
        guard deltaTime > 0, deltaTime.isFinite else { return value }

        let timeConstant = clampedTarget > value
            ? configuration.attackSeconds
            : configuration.releaseSeconds
        if timeConstant <= 0 {
            value = clampedTarget
        } else {
            let alpha = 1.0 - exp(-deltaTime / timeConstant)
            value += (clampedTarget - value) * alpha
        }
        value = min(max(value, 0), 1)
        return value
    }

    public mutating func reset(to newValue: Double = 0) {
        value = min(max(newValue, 0), 1)
    }
}

/// Deterministic internal timing source used by POC-04. It produces a short
/// unity target at a fixed interval and sends that target through the same
/// envelope follower eventually used by the audio path.
public struct InternalPulseClock: Equatable, Sendable {
    public let interval: Double
    public let holdSeconds: Double
    public var envelope: PulseEnvelope

    private var timeUntilNextTrigger: Double
    private var triggerAge: Double = .infinity

    public init(
        interval: Double = 0.8,
        holdSeconds: Double = 0.035,
        envelope: PulseEnvelope = PulseEnvelope(),
        triggerImmediately: Bool = true
    ) {
        self.interval = max(interval, 0.05)
        self.holdSeconds = min(max(holdSeconds, 0), self.interval)
        self.envelope = envelope
        self.timeUntilNextTrigger = triggerImmediately ? 0 : self.interval
    }

    public mutating func step(deltaTime: Double) -> (pulse: Double, triggered: Bool) {
        let dt = min(max(deltaTime, 0), 0.25)
        guard dt > 0 else {
            return (envelope.value, false)
        }

        var remaining = dt
        var triggered = false
        while remaining > 0 {
            let wait = max(timeUntilNextTrigger, 0)
            if wait <= remaining {
                remaining -= wait
                timeUntilNextTrigger = interval
                triggerAge = 0
                triggered = true
            } else {
                timeUntilNextTrigger -= remaining
                triggerAge += remaining
                remaining = 0
            }
        }

        let target: Double = triggerAge < holdSeconds ? 1.0 : 0.0
        let pulse = envelope.step(toward: target, deltaTime: dt)
        return (pulse, triggered)
    }

    public mutating func reset() {
        envelope.reset()
        timeUntilNextTrigger = interval
        triggerAge = .infinity
    }
}
