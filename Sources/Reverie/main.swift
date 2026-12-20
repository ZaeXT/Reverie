import AppKit
import Foundation
import ReverieCore

do {
    var options = try CLIOptions.parse(Array(CommandLine.arguments.dropFirst()))
    if options.showHelp {
        print(CLIOptions.usage)
        exit(0)
    }

    PulseLog.shared.configure(filePath: options.logPath)
    if let debugViewName = options.debugView, FXDebugView(cliName: debugViewName) == nil {
        throw CLIError.invalidValue("Unknown --debug-view '\(debugViewName)'; use off, luminance, adaptation, edge, bloom, light or motion")
    }

    if options.configPath != nil, options.presetName != nil {
        throw CLIError.invalidValue("--config and --preset cannot be combined")
    }
    let allowUserSavedStartup = !options.ignoreUserSettings
        && !options.gpuSelfTest
        && !options.fxQualitySelfTest
        && !options.fxPresetQualitySelfTest
        && !options.effectsOff
        && options.writeDefaultConfigPath == nil
    if allowUserSavedStartup, let savedCapture = VisualSettingsPersistence.loadCapture() {
        var used = false
        if !options.captureFPSExplicit {
            options.captureFPS = savedCapture.captureFPS
            used = true
        }
        if !options.captureScaleExplicit {
            options.captureScale = savedCapture.captureScale
            used = true
        }
        if used {
            PulseLog.shared.info("Loaded UI-saved startup capture settings: captureFPS=\(options.captureFPS) captureScale=\(options.captureScale) (explicit CLI fields keep precedence)")
        }
    }
    var fxConfiguration: PulseFXConfiguration
    if let configPath = options.configPath {
        let url = URL(fileURLWithPath: configPath)
        fxConfiguration = try PulseFXConfiguration.load(from: url)
        PulseLog.shared.info("Loaded FX configuration from \(url.path) (schemaVersion=\(fxConfiguration.schemaVersion))")
    } else if let presetName = options.presetName {
        guard let preset = VisualPreset(cliName: presetName) else {
            throw PulseFXPresetError.unknownPreset(presetName)
        }
        fxConfiguration = preset.configuration()
        PulseLog.shared.info("Loaded visual preset \(preset.displayName) (\(preset.rawValue))")
    } else if allowUserSavedStartup,
              let saved = VisualSettingsPersistence.load() {
        fxConfiguration = saved
        PulseLog.shared.info("Loaded UI-saved startup visual settings from \(VisualSettingsPersistence.fileURL.path)")
    } else {
        fxConfiguration = .default
    }
    if let path = options.writeDefaultConfigPath {
        let url = URL(fileURLWithPath: path)
        try fxConfiguration.write(to: url)
        print("Wrote FX configuration to \(url.path)")
        exit(0)
    }
    for name in options.fxDisabledModules {
        switch name {
        case "all":
            fxConfiguration.highlightExtraction.enabled = false
            fxConfiguration.audioReactiveExposure.enabled = false
            fxConfiguration.multiScaleBloom.enabled = false
            fxConfiguration.dynamicColorGrading.enabled = false
            fxConfiguration.sourceColorAwareEdgeGlow.enabled = false
            fxConfiguration.chromaticAberration.enabled = false
        case "highlight", "highlightextraction", "highlight_extraction":
            fxConfiguration.highlightExtraction.enabled = false
        case "exposure", "audioreactiveexposure", "audio_reactive_exposure":
            fxConfiguration.audioReactiveExposure.enabled = false
        case "bloom", "multiscalebloom", "multi_scale_bloom":
            fxConfiguration.multiScaleBloom.enabled = false
        case "grading", "colorgrading", "dynamiccolorgrading", "color_grading":
            fxConfiguration.dynamicColorGrading.enabled = false
        case "edge", "edgeglow", "sourcecolorawareedgeglow", "source_color_aware_edge_glow":
            fxConfiguration.sourceColorAwareEdgeGlow.enabled = false
        case "chromatic", "ca", "chromaticaberration", "chromatic_aberration":
            fxConfiguration.chromaticAberration.enabled = false
        default:
            throw CLIError.invalidValue("Unknown FX module '\(name)'; use highlight, exposure, bloom, grading, edge, chromatic or all")
        }
    }
    if let ambient = options.ambientOverride {
        fxConfiguration.ambient.enabled = ambient
    }
    if let motion = options.motionSuppressionOverride {
        fxConfiguration.motionSuppression.enabled = motion
    }
    if let performanceMode = options.performanceMode {
        fxConfiguration.performance.mode = performanceMode
    }
    if let performanceMode = options.performanceMode {
        PulseLog.shared.info("Performance mode override: \(performanceMode.rawValue) (independent of visual preset)")
    }
    if let hdr = options.hdrOverride {
        fxConfiguration.hdr.enabled = hdr
    }
    if let hdrPeakGain = options.hdrPeakGainOverride {
        fxConfiguration.hdr.peakGain = hdrPeakGain
    }
    if options.hdrOverride != nil || options.hdrPeakGainOverride != nil {
        PulseLog.shared.info("HDR override: enabled=\(fxConfiguration.hdr.enabled) peakGain=\(fxConfiguration.hdr.clampedPeakGain())")
    }

    var audioTuning = AudioResponseTuning()
    if let tuningPath = options.audioOverrides.tuningPath {
        let data = try Data(contentsOf: URL(fileURLWithPath: tuningPath))
        audioTuning = try JSONDecoder().decode(AudioResponseTuning.self, from: data)
    } else if allowUserSavedStartup, let savedAudio = VisualSettingsPersistence.loadAudio() {
        audioTuning = savedAudio
        PulseLog.shared.info("Loaded UI-saved startup audio tuning from \(VisualSettingsPersistence.audioFileURL.path)")
    }
    audioTuning = options.audioOverrides.applying(to: audioTuning)
    PulseLog.shared.info(
        String(
            format: "Audio response tuning: band=%.0f-%.0fHz rms=%.0fms attack=%.0fms release=%.0fms sensitivity=%.2f refractory=%.0fms peakDelay=%.0fms",
            audioTuning.lowCutHz, audioTuning.highCutHz, audioTuning.rmsWindowMs,
            audioTuning.attackMs, audioTuning.releaseMs, audioTuning.sensitivity,
            audioTuning.refractoryMs, audioTuning.peakAlignmentDelayMs
        )
    )

    if options.gpuSelfTest {
        let report = try GPUEdgeSelfTest.run()
        if let reportPath = options.reportPath {
            try ReportWriter.write(report, to: reportPath)
        }
        let passedCount = report.checks.filter(\.passed).count
        let summary = "GPU FX self-test: passed=\(report.passed) checks=\(passedCount)/\(report.checks.count) device=\(report.metalDevice) edgeAlpha0/075/1=\(Int(report.measurements["overlayEdgeAlphaPulse0"] ?? -1))/\(Int(report.measurements["overlayEdgeAlphaPulse075"] ?? -1))/\(Int(report.measurements["overlayEdgeAlphaPulse1"] ?? -1))"
        PulseLog.shared.info(summary)
        print(summary)
        exit(report.passed ? 0 : 1)
    }

    if options.fxQualitySelfTest {
        let report = try FXQualitySelfTest.run(configuration: fxConfiguration)
        if let reportPath = options.reportPath {
            try ReportWriter.write(report, to: reportPath)
        }
        let passedCount = report.checks.filter(\.passed).count
        let summary = "FX quality self-test: passed=\(report.passed) checks=\(passedCount)/\(report.checks.count)"
        PulseLog.shared.info(summary)
        print(summary)
        exit(report.passed ? 0 : 1)
    }

    if options.fxPresetQualitySelfTest {
        let report = try FXPresetQualityTest.run(debugDumpDir: options.debugDumpDir)
        if let reportPath = options.reportPath {
            try ReportWriter.write(report, to: reportPath)
        }
        let passedCount = report.checks.filter(\.passed).count
        let summary = "FX preset quality self-test: passed=\(report.passed) checks=\(passedCount)/\(report.checks.count) samples=\(report.results.count)"
        PulseLog.shared.info(summary)
        print(summary)
        exit(report.passed ? 0 : 1)
    }

    let durationText: String
    if let duration = options.duration {
        durationText = String(duration)
    } else {
        durationText = "until quit"
    }
    PulseLog.shared.info("Reverie \(ReverieConstants.version) (build \(ReverieConstants.build)); options: stage=\(options.stage) duration=\(durationText) postProcess=\(options.postProcess) captureFPS=\(options.captureFPS) captureScale=\(options.captureScale) ambient=\(fxConfiguration.ambient.enabled) motionSuppression=\(fxConfiguration.motionSuppression.enabled) fxDisabled=\(options.fxDisabledModules.sorted())")

    let application = NSApplication.shared
    let delegate = AppDelegate(options: options, fxConfiguration: fxConfiguration, audioTuning: audioTuning)
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
} catch {
    FileHandle.standardError.write(Data(("Reverie: \(error.localizedDescription)\n\n" + CLIOptions.usage + "\n").utf8))
    exit(2)
}
