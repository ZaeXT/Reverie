import XCTest
@testable import PulseEdgeCore

final class PulseEnvelopeTests: XCTestCase {
    func testAttackRisesTowardOne() {
        var envelope = PulseEnvelope()
        for _ in 0..<240 {
            envelope.step(toward: 1, deltaTime: 1.0 / 120.0)
        }
        XCTAssertGreaterThan(envelope.value, 0.99)
        XCTAssertLessThanOrEqual(envelope.value, 1.0)
    }

    func testReleaseUses200MillisecondTimeConstant() {
        var envelope = PulseEnvelope(initialValue: 1)
        let value = envelope.step(toward: 0, deltaTime: 0.2)
        XCTAssertEqual(value, exp(-1.0), accuracy: 1e-6)
    }

    func testStepIsClampedAndHandlesInvalidInput() {
        var envelope = PulseEnvelope()
        XCTAssertEqual(envelope.step(toward: .infinity, deltaTime: 0.016), 0)
        let afterRise = envelope.step(toward: 2, deltaTime: 0.016)
        XCTAssertGreaterThan(afterRise, 0)
        XCTAssertLessThanOrEqual(afterRise, 1)
        _ = envelope.step(toward: 1, deltaTime: 100)
        XCTAssertEqual(envelope.value, 1, accuracy: 1e-12)
        XCTAssertEqual(envelope.step(toward: 0, deltaTime: -1), 1, accuracy: 1e-12)
        XCTAssertEqual(envelope.step(toward: 0, deltaTime: .nan), 1, accuracy: 1e-12)
    }

    func testInternalClockTriggersDeterministicallyAndDecays() {
        var clock = InternalPulseClock(interval: 0.6, holdSeconds: 0.02)
        var triggers = 0
        var pulses: [Double] = []
        for _ in 0..<60 {
            let tick = clock.step(deltaTime: 1.0 / 120.0)
            if tick.triggered { triggers += 1 }
            pulses.append(tick.pulse)
        }
        XCTAssertEqual(triggers, 1, "0.5 seconds should contain the immediate trigger but not the 0.6 s repeat")
        XCTAssertGreaterThan(pulses.max() ?? 0, 0.7)
        XCTAssertLessThan(pulses.last ?? 1, 0.2)
    }
}
