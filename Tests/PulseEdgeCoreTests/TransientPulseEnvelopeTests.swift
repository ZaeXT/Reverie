import XCTest
@testable import PulseEdgeCore

final class TransientPulseEnvelopeTests: XCTestCase {
    func testDelayThenAttackReachesNinetyFivePercentAtAttackTime() {
        var envelope = TransientPulseEnvelope()
        envelope.trigger(amplitude: 1.0, delaySeconds: 0.045)
        _ = envelope.step(deltaTime: 0.045, attackSeconds: 0.030, releaseSeconds: 0.220)
        XCTAssertEqual(envelope.value, 0, accuracy: 1e-9, "value stays released during alignment delay")
        _ = envelope.step(deltaTime: 0.030, attackSeconds: 0.030, releaseSeconds: 0.220)
        XCTAssertEqual(envelope.value, 0.95, accuracy: 0.01)
    }

    func testReleaseUsesExponentialTimeConstant() {
        var envelope = TransientPulseEnvelope(initialValue: 1.0)
        let value = envelope.step(deltaTime: 0.220, attackSeconds: 0.030, releaseSeconds: 0.220)
        XCTAssertEqual(value, exp(-1.0), accuracy: 1e-6)
    }

    func testStepIsPartitionInvariant() {
        var fine = TransientPulseEnvelope()
        fine.trigger(amplitude: 0.9, delaySeconds: 0.045)
        for _ in 0..<180 {
            fine.step(deltaTime: 0.001, attackSeconds: 0.030, releaseSeconds: 0.220)
        }

        var coarse = TransientPulseEnvelope()
        coarse.trigger(amplitude: 0.9, delaySeconds: 0.045)
        coarse.step(deltaTime: 0.180, attackSeconds: 0.030, releaseSeconds: 0.220)
        XCTAssertEqual(fine.value, coarse.value, accuracy: 1e-6)
    }

    func testPeakOccursDelayPlusAttackAfterTrigger() {
        var envelope = TransientPulseEnvelope()
        envelope.trigger(amplitude: 1.0, delaySeconds: 0.045)
        var peak = 0.0
        var peakTime = 0.0
        let dt = 0.001
        for step in 1...500 {
            let value = envelope.step(deltaTime: dt, attackSeconds: 0.030, releaseSeconds: 0.220)
            if value > peak {
                peak = value
                peakTime = Double(step) * dt
            }
        }
        XCTAssertEqual(peak, 0.95, accuracy: 0.015)
        XCTAssertEqual(peakTime, 0.075, accuracy: 0.003)
        XCTAssertLessThan(envelope.value, 0.4, "one second after trigger should be on the release tail")
    }

    func testFixedBeatSourceTriggersAtHalfSecondIntervals() {
        var source = FixedBeatPulseSource(intervalSeconds: 0.5, triggerImmediately: false)
        var triggerTimes: [Double] = []
        var peakTimes: [Double] = []
        var peakValues: [Double] = []
        var time = 0.0
        let dt = 1.0 / 120.0
        for _ in 0..<624 { // 5.2 seconds: 10 beats plus time for the last pulse to peak
            let result = source.step(deltaTime: dt)
            time += dt
            if result.triggered { triggerTimes.append(time) }
            if triggerTimes.count > peakValues.count {
                peakTimes.append(time)
                peakValues.append(result.pulse)
            } else if !peakValues.isEmpty, result.pulse > (peakValues.last ?? 0) {
                peakValues[peakValues.count - 1] = result.pulse
                peakTimes[peakTimes.count - 1] = time
            }
        }
        XCTAssertEqual(source.beatCount, 10, "fixed simulator at 2 Hz for 5 s must emit 10 beats")
        XCTAssertEqual(triggerTimes.count, 10)
        if triggerTimes.count > 1 {
            let intervals = zip(triggerTimes.dropFirst(), triggerTimes).map(-)
            for interval in intervals {
                XCTAssertEqual(interval, 0.5, accuracy: 0.02)
            }
        }
        for (index, trigger) in triggerTimes.enumerated() where index < peakTimes.count {
            XCTAssertEqual(peakTimes[index] - trigger, 0.075, accuracy: 0.03)
            XCTAssertGreaterThan(peakValues[index], 0.90)
        }
    }

    func testClampingRejectsUnsafeTuning() {
        var tuning = AudioResponseTuning()
        tuning.lowCutHz = 500
        tuning.highCutHz = 10
        tuning.rmsWindowMs = 1
        tuning.attackMs = -3
        tuning.releaseMs = 100_000
        tuning.sensitivity = 20
        let clamped = tuning.clamped()
        XCTAssertLessThan(clamped.lowCutHz, clamped.highCutHz)
        XCTAssertEqual(clamped.rmsWindowMs, 20)
        XCTAssertEqual(clamped.attackMs, 5)
        XCTAssertEqual(clamped.releaseMs, 1200)
        XCTAssertEqual(clamped.sensitivity, 3.0)
    }
}
