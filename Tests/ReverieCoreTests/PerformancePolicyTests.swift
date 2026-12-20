import XCTest
@testable import ReverieCore

final class PerformancePolicyTests: XCTestCase {
    func testModesAndLadder() {
        XCTAssertEqual(AdaptiveQualityController.baseLevel(for: .balanced), 0)
        XCTAssertEqual(AdaptiveQualityController.baseLevel(for: .performance), 2)
        XCTAssertEqual(AdaptiveQualityController.baseLevel(for: .quality), 0)
        let settings = PerformanceSettings()
        XCTAssertEqual(settings.mode, .balanced)
        XCTAssertEqual(AdaptiveQualityController(mode: .balanced).luminanceStatsStride, 1)
        XCTAssertEqual(AdaptiveQualityController(mode: .balanced).bloomUpdateStride, 1)
        XCTAssertEqual(AdaptiveQualityController(mode: .performance).level, 2)
        XCTAssertEqual(AdaptiveQualityController(mode: .performance).bloomUpdateStride, 2)
    }

    func testBalancedHysteresisHoldAndSmoothRecovery() {
        var controller = AdaptiveQualityController(mode: .balanced)
        let settings = PerformanceSettings()
        // A single high sample must not immediately change quality.
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 12, timestamp: 0)
        XCTAssertEqual(controller.level, 0)
        // Sustained high for the minimum hold steps down exactly one level.
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 12, timestamp: 2.6)
        XCTAssertEqual(controller.level, 1)
        XCTAssertEqual(controller.transitions, 1)
        // Minimum dwell blocks immediate further changes.
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 12, timestamp: 3.0)
        XCTAssertEqual(controller.level, 1)
        // Sustained high again steps to level 2 after hold.
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 12, timestamp: 5.6)
        XCTAssertEqual(controller.level, 2)
        // In the hysteresis dead band nothing happens, even for a long time.
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 8, timestamp: 6)
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 8, timestamp: 20)
        XCTAssertEqual(controller.level, 2)
        // Low water sustains for recoveryHoldSeconds, then recovers one level.
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 5, timestamp: 21)
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 5, timestamp: 24)
        XCTAssertEqual(controller.level, 2)
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 5, timestamp: 25.1)
        XCTAssertEqual(controller.level, 1)
        XCTAssertEqual(controller.transitions, 3)
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 5, timestamp: 25.2)
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 5, timestamp: 29.3)
        XCTAssertEqual(controller.level, 0)
        XCTAssertEqual(controller.transitions, 4)
    }

    func testQualityNeverDegradesAndPerformanceRecoveryStopsAtBase() {
        var quality = AdaptiveQualityController(mode: .quality)
        let settings = PerformanceSettings()
        for t in stride(from: 0.0, through: 20.0, by: 1.0) {
            quality.update(mode: .quality, settings: settings, averageGPUMs: 20, timestamp: t)
        }
        XCTAssertEqual(quality.level, 0)
        XCTAssertEqual(quality.transitions, 0)

        var performance = AdaptiveQualityController(mode: .performance)
        XCTAssertEqual(performance.level, 2)
        // Performance can still step down from 2 to 3 under sustained pressure.
        performance.update(mode: .performance, settings: settings, averageGPUMs: 12, timestamp: 0)
        performance.update(mode: .performance, settings: settings, averageGPUMs: 12, timestamp: 2.6)
        XCTAssertEqual(performance.level, 3)
        // Recovery returns no further than the Performance base (level 2).
        performance.update(mode: .performance, settings: settings, averageGPUMs: 5, timestamp: 3)
        performance.update(mode: .performance, settings: settings, averageGPUMs: 5, timestamp: 7.1)
        performance.update(mode: .performance, settings: settings, averageGPUMs: 5, timestamp: 12)
        XCTAssertEqual(performance.level, 2)
        XCTAssertGreaterThanOrEqual(performance.level, AdaptiveQualityController.baseLevel(for: .performance))
    }

    func testDisabledAdaptiveReturnsToModeBase() {
        var controller = AdaptiveQualityController(mode: .balanced)
        var settings = PerformanceSettings()
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 12, timestamp: 0)
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 12, timestamp: 2.6)
        XCTAssertEqual(controller.level, 1)
        settings.adaptiveQuality = false
        controller.update(mode: .balanced, settings: settings, averageGPUMs: 12, timestamp: 5)
        XCTAssertEqual(controller.level, 0)
    }

    func testPerformanceSettingsAreBackwardCompatibleAndRoundTrip() throws {
        let defaultConfig = PulseFXConfiguration.default
        XCTAssertEqual(defaultConfig.performance, PerformanceSettings())
        // A schema-3 preset JSON produced before this stage has no "performance"
        // key; it must load with Balanced defaults and still round-trip.
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(defaultConfig)) as! [String: Any]
        object.removeValue(forKey: "performance")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let legacy = try JSONDecoder().decode(PulseFXConfiguration.self, from: legacyData)
        XCTAssertEqual(legacy.performance.mode, .balanced)
        XCTAssertEqual(legacy.schemaVersion, 3)

        var custom = PulseFXConfiguration()
        custom.performance.mode = .quality
        custom.performance.gpuHighWaterMs = 11.5
        let decoded = try JSONDecoder().decode(PulseFXConfiguration.self, from: JSONEncoder().encode(custom))
        XCTAssertEqual(decoded.performance.mode, .quality)
        XCTAssertEqual(decoded.performance.gpuHighWaterMs, 11.5)

        // Partial performance objects in hand-edited configs use defaults.
        let partial = try JSONDecoder().decode(PerformanceSettings.self, from: Data("{\"mode\":\"performance\"}".utf8))
        XCTAssertEqual(partial.mode, .performance)
        XCTAssertEqual(partial.minimumHoldSeconds, 2.5)
        var risky = PerformanceSettings()
        risky.gpuHighWaterMs = 100
        risky.gpuLowWaterMs = 1
        risky.minimumHoldSeconds = 0
        risky.recoveryHoldSeconds = 0
        let fixed = risky.sanitized()
        XCTAssertGreaterThanOrEqual(fixed.minimumHoldSeconds, 0.1)
        XCTAssertGreaterThanOrEqual(fixed.recoveryHoldSeconds, 0.1)
    }
}
