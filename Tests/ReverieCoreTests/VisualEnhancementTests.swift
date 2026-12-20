import XCTest
@testable import ReverieCore

final class VisualEnhancementTests: XCTestCase {
    func testLocalAdaptationDefaultsAreOrderedAndDirectional() {
        let a = LocalLuminanceAdaptation()
        XCTAssertTrue(a.enabled)
        XCTAssertLessThan(a.darkLuma, a.midLuma)
        XCTAssertLessThan(a.midLuma, a.brightLuma)
        XCTAssertLessThan(a.brightLuma, a.whiteLuma)
        XCTAssertLessThan(a.contrastLow, a.contrastHigh)
        XCTAssertLessThan(a.saturationLow, a.saturationHigh)

        // Dark: stronger glow; bright: restrained; near-white: SDR headroom guard.
        XCTAssertGreaterThan(a.darkEdgeGain, 1)
        XCTAssertGreaterThan(a.darkBloomGain, 1)
        XCTAssertGreaterThan(a.darkExposureGain, 1)
        XCTAssertLessThan(a.lightEdgeGain, 1)
        XCTAssertLessThan(a.lightBloomGain, a.lightEdgeGain)
        XCTAssertLessThan(a.lightExposureGain, 1)
        XCTAssertLessThan(a.lightHighlightGain, a.lightBloomGain)
        XCTAssertLessThan(a.whiteBloomGain, a.lightBloomGain)
        XCTAssertEqual(a.whiteHighlightGain, 0, accuracy: 1e-6)
        XCTAssertGreaterThan(a.whiteEdgeGain, a.whiteBloomGain)
        XCTAssertGreaterThan(a.contrastEdgeBoost, 0)
        XCTAssertGreaterThan(a.saturationColorBoost, 0)
    }

    func testLocalAdaptationAndEdgeStyleRoundTrip() throws {
        var config = PulseFXConfiguration.default
        config.localAdaptation.enabled = true
        config.localAdaptation.darkBloomGain = 1.9
        config.localAdaptation.whiteLuma = 0.86
        config.edgeColorStyle.accentHueDegrees = 33
        config.edgeColorStyle.backgroundInfluence = 0.72
        config.edgeColorStyle.accentStrength = 1.4

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(PulseFXConfiguration.self, from: data)
        XCTAssertEqual(decoded, config)
        XCTAssertEqual(decoded.localAdaptation.darkBloomGain, 1.9, accuracy: 1e-6)
        XCTAssertEqual(decoded.edgeColorStyle.accentHueDegrees, 33, accuracy: 1e-6)
    }

    func testSchema2ConfigWithoutNewKeysMigratesToSchema3Defaults() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReverieSchema2-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("fx.json")

        let encoded = try JSONEncoder().encode(PulseFXConfiguration.default)
        var dictionary = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        dictionary["schemaVersion"] = 2
        dictionary.removeValue(forKey: "localAdaptation")
        dictionary.removeValue(forKey: "edgeColorStyle")
        dictionary.removeValue(forKey: "modulePulseResponse")
        let oldData = try JSONSerialization.data(withJSONObject: dictionary)
        try oldData.write(to: url)

        let loaded = try PulseFXConfiguration.load(from: url)
        XCTAssertEqual(loaded.schemaVersion, 3)
        XCTAssertEqual(loaded.localAdaptation, LocalLuminanceAdaptation())
        XCTAssertEqual(loaded.edgeColorStyle, EdgeColorStyle())
        XCTAssertEqual(loaded.modulePulseResponse, ModulePulseResponse())
    }

    func testModulePulseTargetsFormADistinctAudioVisualHierarchy() {
        let response = ModulePulseResponse()
        let zero = ModulePulseMapper.staticState(rawPulse: 0, response: response)
        XCTAssertEqual(zero, .zero)

        let mid = ModulePulseMapper.staticState(rawPulse: 0.5, response: response)
        XCTAssertGreaterThan(mid.edge, mid.bloom)
        XCTAssertGreaterThan(mid.bloom, mid.exposure)
        XCTAssertGreaterThan(mid.grading, mid.exposure)
        XCTAssertEqual(mid.chromatic, 0, "CA is reserved for strong transients")

        let strong = ModulePulseMapper.staticState(rawPulse: 0.85, response: response)
        XCTAssertGreaterThan(strong.chromatic, 0.3)
        XCTAssertGreaterThan(strong.edge, strong.bloom)

        let full = ModulePulseMapper.staticState(rawPulse: 1, response: response)
        XCTAssertGreaterThanOrEqual(full.edge, 0.999)
        XCTAssertGreaterThanOrEqual(full.bloom, 0.999)
        XCTAssertGreaterThanOrEqual(full.exposure, 0.999)
        XCTAssertGreaterThanOrEqual(full.grading, 0.999)
        XCTAssertGreaterThanOrEqual(full.chromatic, 0.999)
    }

    func testModulePulseTemporalCurvesDifferAndEventuallySnapToZero() {
        var mapper = ModulePulseMapper(configuration: ModulePulseResponse())
        _ = mapper.update(rawPulse: 1, deltaTime: 0.016) // first call starts at target
        let afterDrop = mapper.update(rawPulse: 0, deltaTime: 0.05)
        XCTAssertLessThan(afterDrop.edge, afterDrop.bloom)
        XCTAssertLessThan(afterDrop.bloom, afterDrop.grading)
        XCTAssertLessThan(afterDrop.exposure, afterDrop.edge)
        XCTAssertGreaterThan(afterDrop.chromatic, 0)

        for _ in 0..<200 {
            _ = mapper.update(rawPulse: 0, deltaTime: 0.05)
        }
        XCTAssertEqual(mapper.state, .zero, "tiny decay tails snap exactly to zero")
    }

    func testFourPresetsExistAreDistinctAndEncodeRoundTrip() throws {
        XCTAssertEqual(VisualPreset.allCases.map(\.rawValue), ["balanced", "dark-neon", "light-adaptive", "immersive"])
        XCTAssertEqual(VisualPreset.balanced.configuration(), .default)
        XCTAssertEqual(VisualPreset(cliName: "DARK_NEON"), .darkNeon)
        XCTAssertEqual(VisualPreset(cliName: "light-adaptive"), .lightAdaptive)
        XCTAssertNil(VisualPreset(cliName: "does-not-exist"))
        XCTAssertThrowsError(try VisualPreset.configuration(named: "nope"))

        let configs = VisualPreset.allCases.map { $0.configuration() }
        for config in configs {
            let decoded = try JSONDecoder().decode(
                PulseFXConfiguration.self,
                from: JSONEncoder().encode(config)
            )
            XCTAssertEqual(decoded, config)
        }
        XCTAssertEqual(Set(configs.map { try! JSONEncoder().encode($0) }).count, 4)

        let darkNeon = VisualPreset.darkNeon.configuration()
        let lightAdaptive = VisualPreset.lightAdaptive.configuration()
        let immersive = VisualPreset.immersive.configuration()
        XCTAssertFalse(darkNeon.ambient.enabled)
        XCTAssertFalse(lightAdaptive.ambient.enabled)
        XCTAssertTrue(immersive.ambient.enabled)
        XCTAssertLessThan(lightAdaptive.multiScaleBloom.strength, darkNeon.multiScaleBloom.strength)
        XCTAssertLessThan(lightAdaptive.overlayBlend.glowOpacity, darkNeon.overlayBlend.glowOpacity)
        XCTAssertGreaterThan(darkNeon.localAdaptation.darkBloomGain, lightAdaptive.localAdaptation.darkBloomGain)
        XCTAssertLessThan(lightAdaptive.localAdaptation.lightBloomGain, darkNeon.localAdaptation.lightBloomGain)
        XCTAssertTrue(darkNeon.chromaticAberration.enabled)
        XCTAssertFalse(lightAdaptive.chromaticAberration.enabled)
        XCTAssertGreaterThan(darkNeon.edgeColorStyle.accentStrength, 1)
        XCTAssertNotEqual(darkNeon.edgeColorStyle.accentHueDegrees, lightAdaptive.edgeColorStyle.accentHueDegrees)
    }

    func testCaptureSettingsDefaultsClampAndRoundTrip() throws {
        let defaults = CaptureSettings()
        XCTAssertEqual(defaults.captureFPS, 60)
        XCTAssertEqual(defaults.captureScale, 1.0, accuracy: 1e-9)
        XCTAssertEqual(CaptureSettings(captureFPS: 5, captureScale: 4).clamped(), CaptureSettings(captureFPS: 15, captureScale: 1.0))
        XCTAssertEqual(CaptureSettings(captureFPS: 200, captureScale: 0.01).clamped(), CaptureSettings(captureFPS: 120, captureScale: 0.25))
        XCTAssertEqual(CaptureSettings(captureFPS: 120).clamped().captureFPS, 120)
        let custom = CaptureSettings(captureFPS: 45, captureScale: 0.75)
        let decoded = try JSONDecoder().decode(CaptureSettings.self, from: JSONEncoder().encode(custom))
        XCTAssertEqual(decoded, custom)
        let scaled = DisplayGeometry.captureSize(nativeWidth: 6016, nativeHeight: 3384, fraction: custom.captureScale)
        XCTAssertEqual(scaled, PixelSize(width: 4512, height: 2538))
        XCTAssertEqual(ReverieConstants.renderTargetFPS(displayRefreshRate: 60), 60)
        XCTAssertEqual(ReverieConstants.renderTargetFPS(displayRefreshRate: 120), 120)
        XCTAssertEqual(ReverieConstants.renderTargetFPS(displayRefreshRate: 240), 120)
        XCTAssertEqual(ReverieConstants.renderTargetFPS(displayRefreshRate: 0), 60)
    }

    func testDarkNeonHueCycleConfigurationAndLegacyDecode() throws {
        let darkNeon = VisualPreset.darkNeon.configuration()
        XCTAssertTrue(darkNeon.edgeColorStyle.hueCycleEnabled)
        XCTAssertEqual(darkNeon.edgeColorStyle.hueCyclePeriodSeconds, 30)
        XCTAssertFalse(VisualPreset.balanced.configuration().edgeColorStyle.hueCycleEnabled)
        let style = darkNeon.edgeColorStyle
        XCTAssertEqual(style.hueCycleRadians(elapsedSeconds: 0), 0, accuracy: 1e-6)
        XCTAssertEqual(style.hueCycleRadians(elapsedSeconds: 15), Float.pi, accuracy: 1e-5)
        XCTAssertEqual(style.hueCycleRadians(elapsedSeconds: 30), 0, accuracy: 1e-5)
        var disabled = style
        disabled.hueCycleEnabled = false
        XCTAssertEqual(disabled.hueCycleRadians(elapsedSeconds: 7), 0)
        var fast = style
        fast.hueCyclePeriodSeconds = 1
        XCTAssertEqual(fast.hueCycleRadians(elapsedSeconds: 2.5), Float.pi, accuracy: 1e-5) // 5 s clamp

        // Pre-1.2.10 config JSON has no hue-cycle keys: it must decode as off.
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(PulseFXConfiguration.default)) as! [String: Any]
        var edge = object["edgeColorStyle"] as! [String: Any]
        edge.removeValue(forKey: "hueCycleEnabled")
        edge.removeValue(forKey: "hueCyclePeriodSeconds")
        object["edgeColorStyle"] = edge
        let decoded = try JSONDecoder().decode(PulseFXConfiguration.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(decoded.edgeColorStyle.hueCycleEnabled)
        XCTAssertEqual(decoded.edgeColorStyle.hueCyclePeriodSeconds, 30)
    }

    func testHDRSettingsClampAndLegacyDecode() throws {
        let defaults = HDRSettings()
        XCTAssertFalse(defaults.enabled)
        XCTAssertEqual(defaults.peakGain, 2.0)
        var low = defaults
        low.peakGain = 0.1
        XCTAssertEqual(low.clampedPeakGain(), 1.0)
        var high = defaults
        high.peakGain = 9
        XCTAssertEqual(high.clampedPeakGain(), 4.0)
        var nan = defaults
        nan.peakGain = .nan
        XCTAssertEqual(nan.clampedPeakGain(), 2.0)
        let partial = try JSONDecoder().decode(HDRSettings.self, from: Data("{\"enabled\":true}".utf8))
        XCTAssertTrue(partial.enabled)
        XCTAssertEqual(partial.peakGain, 2.0)

        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(PulseFXConfiguration.default)) as! [String: Any]
        object.removeValue(forKey: "hdr")
        let legacy = try JSONDecoder().decode(PulseFXConfiguration.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(legacy.hdr.enabled)
        XCTAssertEqual(legacy.hdr.peakGain, 2.0)
        XCTAssertFalse(VisualPreset.darkNeon.configuration().hdr.enabled)
    }
}
