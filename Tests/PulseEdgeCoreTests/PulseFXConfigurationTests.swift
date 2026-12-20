import XCTest
@testable import PulseEdgeCore

final class PulseFXConfigurationTests: XCTestCase {
    func testDefaultModulesAreIndependentlyAddressable() {
        let config = PulseFXConfiguration.default
        XCTAssertTrue(config.highlightExtraction.enabled)
        XCTAssertTrue(config.audioReactiveExposure.enabled)
        XCTAssertTrue(config.multiScaleBloom.enabled)
        XCTAssertTrue(config.dynamicColorGrading.enabled)
        XCTAssertTrue(config.sourceColorAwareEdgeGlow.enabled)
        XCTAssertFalse(config.chromaticAberration.enabled, "CA is optional and off by default")
        XCTAssertEqual(config.multiScaleBloom.weightFine + config.multiScaleBloom.weightMid + config.multiScaleBloom.weightWide, 1.0, accuracy: 1e-6)
    }

    func testConfigurationRoundTripsThroughJSONAndSupportsModuleOverrides() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PulseEdgeConfigTests-\(UUID().uuidString)", isDirectory: true)
        let url = directory.appendingPathComponent("fx.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        var config = PulseFXConfiguration.default
        config.multiScaleBloom.strength = 0.42
        config.highlightExtraction.enabled = false
        config.chromaticAberration.enabled = true
        try config.write(to: url)

        let loaded = try PulseFXConfiguration.load(from: url)
        XCTAssertEqual(loaded, config)
        XCTAssertEqual(loaded.multiScaleBloom.strength, 0.42, accuracy: 1e-6)
        XCTAssertFalse(loaded.highlightExtraction.enabled)
        XCTAssertTrue(loaded.chromaticAberration.enabled)
    }

    func testQualityDefaultsUsePureBeatAndBoundedOverlay() {
        let config = PulseFXConfiguration.default
        XCTAssertEqual(config.schemaVersion, 2)
        XCTAssertFalse(config.ambient.enabled, "legacy haze must be opt-in")
        XCTAssertEqual(config.ambient.level, 0.18, accuracy: 1e-6)
        XCTAssertTrue(config.motionSuppression.enabled)
        XCTAssertLessThanOrEqual(config.overlayBlend.maxAlpha, 0.60)
        XCTAssertGreaterThan(config.overlayBlend.edgeOpacity, 0)
        XCTAssertGreaterThan(config.overlayBlend.glowOpacity, 0)
    }
}
