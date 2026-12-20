import XCTest
@testable import PulseEdgeCore

final class DisplayGeometryTests: XCTestCase {
    func testHalfOfMainDisplayNativeResolution() {
        let size = DisplayGeometry.captureSize(nativeWidth: 6016, nativeHeight: 3384, fraction: 0.5)
        XCTAssertEqual(size, PixelSize(width: 3008, height: 1692))
    }

    func testOddNativeHeightIsRoundedToAnEvenCaptureDimension() {
        let size = DisplayGeometry.captureSize(nativeWidth: 3456, nativeHeight: 2234, fraction: 0.5)
        XCTAssertEqual(size, PixelSize(width: 1728, height: 1118))
        XCTAssertEqual(size.width % 2, 0)
        XCTAssertEqual(size.height % 2, 0)
    }

    func testSmallDisplayNeverProducesZeroSizedSurface() {
        let size = DisplayGeometry.captureSize(nativeWidth: 1, nativeHeight: 1)
        XCTAssertEqual(size, PixelSize(width: 2, height: 2))
    }

    func testFullScaleKeepsNativePixels() {
        let size = DisplayGeometry.captureSize(nativeWidth: 3024, nativeHeight: 1964, fraction: 1.0)
        XCTAssertEqual(size, PixelSize(width: 3024, height: 1964))
    }
}
