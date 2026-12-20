import XCTest
@testable import PulseEdgeCore

final class EdgeMathTests: XCTestCase {
    func testFlatNeighborhoodHasZeroGradient() {
        let magnitude = EdgeMath.scharrMagnitude(
            topLeft: 0.3, top: 0.3, topRight: 0.3,
            left: 0.3, center: 0.3, right: 0.3,
            bottomLeft: 0.3, bottom: 0.3, bottomRight: 0.3
        )
        XCTAssertEqual(magnitude, 0, accuracy: 1e-7)
    }

    func testVerticalFullStepNormalizesToOne() {
        let magnitude = EdgeMath.scharrMagnitude(
            topLeft: 0, top: 0, topRight: 1,
            left: 0, center: 0, right: 1,
            bottomLeft: 0, bottom: 0, bottomRight: 1
        )
        XCTAssertEqual(magnitude, 1, accuracy: 1e-6)
    }

    func testHorizontalFullStepNormalizesToOne() {
        let magnitude = EdgeMath.scharrMagnitude(
            topLeft: 0, top: 0, topRight: 0,
            left: 0, center: 0, right: 0,
            bottomLeft: 1, bottom: 1, bottomRight: 1
        )
        XCTAssertEqual(magnitude, 1, accuracy: 1e-6)
    }

    func testThresholdsMapSubThresholdNoiseToZeroAndStrongEdgesToOne() {
        XCTAssertEqual(EdgeMath.edgeStrength(magnitude: 0.01), 0)
        XCTAssertEqual(EdgeMath.edgeStrength(magnitude: 0.50), 1)
        XCTAssertGreaterThan(EdgeMath.edgeStrength(magnitude: 0.11), 0.2)
        XCTAssertLessThan(EdgeMath.edgeStrength(magnitude: 0.11), 0.5)
    }

    func testCoreAlphaMultiplierIsClippedAndPulseResponsive() {
        let base = EdgeMath.coreAlphaMultiplier(pulse: 0)
        let high = EdgeMath.coreAlphaMultiplier(pulse: 1)
        XCTAssertEqual(base, Double(EdgeMath.defaultBaseAlpha), accuracy: 1e-6)
        XCTAssertEqual(high, 1, accuracy: 1e-6)
        XCTAssertGreaterThan(high, base)
        XCTAssertEqual(EdgeMath.coreAlphaMultiplier(pulse: -1), base)
        XCTAssertEqual(EdgeMath.coreAlphaMultiplier(pulse: 4), 1)
    }
}
