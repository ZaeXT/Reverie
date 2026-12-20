import Foundation
import ReverieCore

struct AudioTuningOverrides {
    var tuningPath: String?
    var lowHz: Double?
    var highHz: Double?
    var rmsMs: Double?
    var sensitivity: Double?
    var attackMs: Double?
    var releaseMs: Double?

    func applying(to base: AudioResponseTuning) -> AudioResponseTuning {
        var tuning = base
        if let lowHz { tuning.lowCutHz = lowHz }
        if let highHz { tuning.highCutHz = highHz }
        if let rmsMs { tuning.rmsWindowMs = rmsMs }
        if let sensitivity { tuning.sensitivity = sensitivity }
        if let attackMs { tuning.attackMs = attackMs }
        if let releaseMs { tuning.releaseMs = releaseMs }
        return tuning.clamped()
    }
}

struct CLIOptions {
    static let maxImplementedStage = 6
    static let defaultStage = 6

    let stage: Int
    let duration: TimeInterval?
    let reportPath: String?
    let logPath: String?
    let inputProbe: Bool
    let demoCanvas: Bool
    let captureDumpPath: String?
    let exclusionProbe: Bool
    let gpuSelfTest: Bool
    let configPath: String?
    let postProcess: Bool
    let writeDefaultConfigPath: String?
    let pulseTracePath: String?
    let audioOverrides: AudioTuningOverrides
    let excludedAudioAppNames: Set<String>
    let tuningProbe: Bool
    var captureFPS: Int
    var captureScale: Double
    let captureFPSExplicit: Bool
    let captureScaleExplicit: Bool
    let fxDisabledModules: Set<String>
    let ambientOverride: Bool?
    let motionSuppressionOverride: Bool?
    let effectsOff: Bool
    let startEffectsOff: Bool
    let demoCanvasStatic: Bool
    let fxQualitySelfTest: Bool
    let fxPresetQualitySelfTest: Bool
    let debugDumpDir: String?
    let pulseOverride: Double?
    let presetName: String?
    let debugView: String?
    let performanceMode: PerformanceMode?
    let hdrOverride: Bool?
    let hdrPeakGainOverride: Float?
    let ignoreUserSettings: Bool
    let openVisualSettings: Bool
    let showHelp: Bool

    static let usage = """
    Reverie — audio-reactive desktop edge overlay (macOS PoC)

    USAGE:
      Reverie [--stage N] [--duration SECONDS] [--report PATH] [--log PATH]
                [--input-probe] [--demo-canvas] [--capture-dump PATH]
                [--exclusion-probe] [--gpu-self-test] [--config PATH]
                [--post-process] [--write-default-config PATH] [--pulse-trace PATH]
                [--audio-tuning PATH] [--sensitivity N] [--attack-ms N]
                [--release-ms N] [--low-hz N] [--high-hz N] [--rms-ms N]
                [--exclude-audio-app NAME ...]
                [--tuning-probe]
                [--capture-fps N] [--capture-scale F] [--fx-disable LIST]
                [--ambient|--no-ambient] [--motion-suppression|--no-motion-suppression]
                [--effects-off] [--demo-canvas-static] [--fx-quality-self-test]
                [--pulse-override F]
                [--preset balanced|dark-neon|light-adaptive|immersive]
                [--debug-view off|luminance|adaptation|edge|bloom|light|motion]
                [--ignore-user-settings] [--open-settings]
                [--fx-preset-self-test] [--debug-dump-dir PATH]
      Reverie --help

    OPTIONS:
      --stage N          PoC stage to run (1...\(maxImplementedStage)).
      --duration SEC     Automatically stop and write diagnostics after SEC seconds.
      --report PATH      Write a JSON self-check report at exit.
      --log PATH         Also write timestamped logs to PATH.
      --input-probe      Post a synthetic click through the overlay into a test
                         window owned by Reverie and verify delivery.
      --demo-canvas      Show a controlled full-screen test canvas below the
                         overlay (useful for reproducible, privacy-safe captures).
      --capture-dump P   Save the first complete captured frame as PNG (diagnostic).
      --exclusion-probe  Render an opaque magenta overlay during POC-02 and verify
                         that captured frames contain none of it.
      --gpu-self-test    Run a headless synthetic Scharr/composite GPU test using
                         the real Metal shaders, write --report JSON, then exit.
      --config PATH      Load independent FX module parameters from a JSON file.
      --post-process     Opt-in full-frame mode: re-render captured pixels through
                         grading/CA/bloom. Default remains the transparent overlay.
      --write-default-config PATH
                         Write the complete default FX JSON and exit.
      --pulse-trace PATH Write rendered pulse samples as CSV (time_seconds,pulse).
      --audio-tuning PATH
                         Load partial/full AudioResponseTuning JSON (60-110 Hz,
                         30 ms RMS, 30 ms attack, 220 ms release defaults).
      --sensitivity N    Initial audio response sensitivity (0.25...3.0).
      --attack-ms N      Initial pulse attack time in milliseconds (5...150).
      --release-ms N     Initial pulse release time constant in ms (60...1200).
      --low-hz N / --high-hz N / --rms-ms N
                         Initial low-band cutoff and RMS window overrides.
      --exclude-audio-app NAME
                         Test isolation: exclude a named running app from both
                         video and audio capture (repeatable, case-insensitive).
                         Use e.g. Music while validating a controlled test WAV.
      --tuning-probe     POC-05 automation: after 3 s apply +0.10 sensitivity,
                         -5 ms attack, -20 ms release through the same runtime
                         tuning path used by the status-bar menu.
      --capture-fps N    Display capture target FPS: 15...120 (default 60;
                         actual delivery also depends on display refresh rate).
      --capture-scale F  Capture resolution as a fraction of native pixels:
                         0.25...1.0 (default 1.0; edge/detail resolution).
                         Bloom stays at an independent low-resolution pyramid.
      --fx-disable LIST  Comma-separated FX modules to disable (repeatable):
                         highlight, exposure, bloom, grading, edge, chromatic.
                         Use "all" for an Effect-OFF baseline.
      --ambient / --no-ambient
                         Enable/disable the optional legacy haze (default off).
                         In pure-beat mode pulse=0 emits RGBA (0,0,0,0).
      --motion-suppression / --no-motion-suppression
                         Toggle dirty-region ghost suppression (default on).
      --effects-off      Quality-test baseline: show only the demo canvas,
                         without an overlay or screen capture.
      --start-effects-off
                         Start the running app with Effect off (overlay hidden,
                         capture/audio still running); for performance tests.
      --demo-canvas-static
                         Freeze the controlled canvas for deterministic still A/B.
      --fx-quality-self-test
                         Headless GPU quality regression suite (zero-pulse alpha,
                         ambient, module A/B, motion mask); writes --report JSON.
      --pulse-override F Quality-test helper: force rendered pulse to F (0...1),
                         overriding the audio/fixed-beat source.
      --preset NAME      Visual preset: balanced (default), dark-neon,
                         light-adaptive, immersive. Cannot be combined with --config.
      --performance-mode MODE
                         Workload mode independent of the visual preset:
                         performance, balanced (default) or quality.
                         Balanced adapts with hysteresis; Quality never degrades.
      --hdr / --no-hdr   EDR HDR output for the generated light layer (rgba16Float
                         extendedLinearSRGB; takes effect at startup).
      --hdr-peak-gain F  Peak light gain above SDR white in HDR mode, 1...4 (default 2).
      --debug-view MODE  Opt-in diagnostic overlay: luminance (local luma map),
                         adaptation (R=dark weight,G=contrast,B=bright weight),
                         edge, bloom, light or motion. Opaque; not normal mode.
      --ignore-user-settings
                         Do not load the UI-saved startup default JSON; use the
                         built-in preset/default for this run.
      --open-settings    Open the live Settings window at launch (also
                         available from the menu: Settings…).
      --fx-preset-self-test
                         Headless 4-preset × 3-pulse luminance matrix (black,
                         dark gray, white, mixed, text, colour, window, motion);
                         checks zero pulse, headroom, adaptation and A/B metrics.
      --debug-dump-dir DIR
                         With --fx-preset-self-test, write PNG debug views
                         (luminance, adaptation, edge, bloom, light, motion).
      --help             Show this help.

    Without --duration, Reverie runs until "Quit Reverie" is chosen from its
    menu-bar item (or until it receives SIGTERM/SIGINT).
    """

    static func parse(_ arguments: [String]) throws -> CLIOptions {
        var stage: Int?
        var duration: TimeInterval?
        var reportPath: String?
        var logPath: String?
        var inputProbe = false
        var demoCanvas = false
        var captureDumpPath: String?
        var exclusionProbe = false
        var gpuSelfTest = false
        var configPath: String?
        var postProcess = false
        var writeDefaultConfigPath: String?
        var pulseTracePath: String?
        var audioOverrides = AudioTuningOverrides()
        var excludedAudioAppNames: Set<String> = []
        var tuningProbe = false
        var captureFPS = 60
        var captureScale = 1.0
        var captureFPSExplicit = false
        var captureScaleExplicit = false
        var fxDisabledModules: Set<String> = []
        var ambientOverride: Bool?
        var motionSuppressionOverride: Bool?
        var effectsOff = false
        var startEffectsOff = false
        var demoCanvasStatic = false
        var fxQualitySelfTest = false
        var fxPresetQualitySelfTest = false
        var debugDumpDir: String?
        var pulseOverride: Double?
        var presetName: String?
        var debugView: String?
        var performanceMode: PerformanceMode?
        var hdrOverride: Bool?
        var hdrPeakGainOverride: Float?
        var ignoreUserSettings = false
        var openVisualSettings = false
        var showHelp = false

        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--help", "-h":
                showHelp = true
                index += 1
            case "--stage":
                index += 1
                guard index < arguments.count, let value = Int(arguments[index]) else {
                    throw CLIError.invalidValue("--stage requires an integer")
                }
                stage = value
                index += 1
            case "--duration":
                index += 1
                guard index < arguments.count, let value = TimeInterval(arguments[index]), value > 0, value.isFinite else {
                    throw CLIError.invalidValue("--duration requires a positive number of seconds")
                }
                duration = value
                index += 1
            case "--report":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--report requires a path")
                }
                reportPath = arguments[index]
                index += 1
            case "--log":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--log requires a path")
                }
                logPath = arguments[index]
                index += 1
            case "--input-probe":
                inputProbe = true
                index += 1
            case "--demo-canvas":
                demoCanvas = true
                index += 1
            case "--capture-dump":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--capture-dump requires a path")
                }
                captureDumpPath = arguments[index]
                index += 1
            case "--exclusion-probe":
                exclusionProbe = true
                index += 1
            case "--gpu-self-test":
                gpuSelfTest = true
                index += 1
            case "--config":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--config requires a path")
                }
                configPath = arguments[index]
                index += 1
            case "--post-process":
                postProcess = true
                index += 1
            case "--write-default-config":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--write-default-config requires a path")
                }
                writeDefaultConfigPath = arguments[index]
                index += 1
            case "--pulse-trace":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--pulse-trace requires a path")
                }
                pulseTracePath = arguments[index]
                index += 1
            case "--audio-tuning":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--audio-tuning requires a path")
                }
                audioOverrides.tuningPath = arguments[index]
                index += 1
            case "--sensitivity", "--attack-ms", "--release-ms", "--low-hz", "--high-hz", "--rms-ms":
                index += 1
                guard index < arguments.count, let value = Double(arguments[index]), value.isFinite else {
                    throw CLIError.invalidValue("\(argument) requires a numeric value")
                }
                switch argument {
                case "--sensitivity": audioOverrides.sensitivity = value
                case "--attack-ms": audioOverrides.attackMs = value
                case "--release-ms": audioOverrides.releaseMs = value
                case "--low-hz": audioOverrides.lowHz = value
                case "--high-hz": audioOverrides.highHz = value
                case "--rms-ms": audioOverrides.rmsMs = value
                default: break
                }
                index += 1
            case "--exclude-audio-app":
                index += 1
                guard index < arguments.count, !arguments[index].isEmpty else {
                    throw CLIError.invalidValue("--exclude-audio-app requires an application name or bundle id")
                }
                excludedAudioAppNames.insert(arguments[index].lowercased())
                index += 1
            case "--tuning-probe":
                tuningProbe = true
                index += 1
            case "--capture-fps":
                index += 1
                guard index < arguments.count, let value = Int(arguments[index]), (CaptureSettings.minimumFPS...CaptureSettings.maximumFPS).contains(value) else {
                    throw CLIError.invalidValue("--capture-fps requires an integer between 15 and 120")
                }
                captureFPS = value
                captureFPSExplicit = true
                index += 1
            case "--capture-scale":
                index += 1
                guard index < arguments.count, let value = Double(arguments[index]), value.isFinite, (0.25...1.0).contains(value) else {
                    throw CLIError.invalidValue("--capture-scale requires a number between 0.25 and 1.0")
                }
                captureScale = value
                captureScaleExplicit = true
                index += 1
            case "--fx-disable":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--fx-disable requires a comma-separated module list")
                }
                for item in arguments[index].split(separator: ",") {
                    let name = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !name.isEmpty { fxDisabledModules.insert(name) }
                }
                index += 1
            case "--ambient":
                ambientOverride = true
                index += 1
            case "--no-ambient":
                ambientOverride = false
                index += 1
            case "--motion-suppression":
                motionSuppressionOverride = true
                index += 1
            case "--no-motion-suppression":
                motionSuppressionOverride = false
                index += 1
            case "--effects-off":
                effectsOff = true
                index += 1
            case "--start-effects-off":
                startEffectsOff = true
                index += 1
            case "--demo-canvas-static":
                demoCanvasStatic = true
                index += 1
            case "--fx-quality-self-test":
                fxQualitySelfTest = true
                index += 1
            case "--fx-preset-self-test":
                fxPresetQualitySelfTest = true
                index += 1
            case "--debug-dump-dir":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--debug-dump-dir requires a directory path")
                }
                debugDumpDir = arguments[index]
                index += 1
            case "--pulse-override":
                index += 1
                guard index < arguments.count, let value = Double(arguments[index]), value.isFinite, (0...1).contains(value) else {
                    throw CLIError.invalidValue("--pulse-override requires a number between 0 and 1")
                }
                pulseOverride = value
                index += 1
            case "--preset":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--preset requires a name: balanced, dark-neon, light-adaptive or immersive")
                }
                presetName = arguments[index]
                index += 1
            case "--debug-view":
                index += 1
                guard index < arguments.count else {
                    throw CLIError.invalidValue("--debug-view requires a mode: off, luminance, adaptation, edge, bloom, light or motion")
                }
                debugView = arguments[index]
                index += 1
            case "--performance-mode":
                index += 1
                guard index < arguments.count, let selected = PerformanceMode(rawValue: arguments[index]) else {
                    throw CLIError.invalidValue("--performance-mode requires one of: performance, balanced, quality")
                }
                performanceMode = selected
                index += 1
            case "--hdr":
                hdrOverride = true
                index += 1
            case "--no-hdr":
                hdrOverride = false
                index += 1
            case "--hdr-peak-gain":
                index += 1
                guard index < arguments.count, let value = Float(arguments[index]), value.isFinite, (1...4).contains(value) else {
                    throw CLIError.invalidValue("--hdr-peak-gain requires a number between 1 and 4")
                }
                hdrPeakGainOverride = value
                index += 1
            case "--ignore-user-settings":
                ignoreUserSettings = true
                index += 1
            case "--open-settings":
                openVisualSettings = true
                index += 1
            default:
                throw CLIError.unknownArgument(argument)
            }
        }

        if showHelp {
            return CLIOptions(stage: stage ?? defaultStage, duration: duration, reportPath: reportPath, logPath: logPath, inputProbe: inputProbe, demoCanvas: demoCanvas, captureDumpPath: captureDumpPath, exclusionProbe: exclusionProbe, gpuSelfTest: gpuSelfTest, configPath: configPath, postProcess: postProcess, writeDefaultConfigPath: writeDefaultConfigPath, pulseTracePath: pulseTracePath, audioOverrides: audioOverrides, excludedAudioAppNames: excludedAudioAppNames, tuningProbe: tuningProbe, captureFPS: captureFPS, captureScale: captureScale, captureFPSExplicit: captureFPSExplicit, captureScaleExplicit: captureScaleExplicit, fxDisabledModules: fxDisabledModules, ambientOverride: ambientOverride, motionSuppressionOverride: motionSuppressionOverride, effectsOff: effectsOff, startEffectsOff: startEffectsOff, demoCanvasStatic: demoCanvasStatic, fxQualitySelfTest: fxQualitySelfTest, fxPresetQualitySelfTest: fxPresetQualitySelfTest, debugDumpDir: debugDumpDir, pulseOverride: pulseOverride, presetName: presetName, debugView: debugView, performanceMode: performanceMode, hdrOverride: hdrOverride, hdrPeakGainOverride: hdrPeakGainOverride, ignoreUserSettings: ignoreUserSettings, openVisualSettings: openVisualSettings, showHelp: true)
        }

        let selectedStage = stage ?? defaultStage
        guard (1...6).contains(selectedStage) else {
            throw CLIError.invalidValue("--stage must be between 1 and 6")
        }
        guard selectedStage <= maxImplementedStage else {
            throw CLIError.invalidValue("stage \(selectedStage) is not implemented yet; max implemented stage is \(maxImplementedStage)")
        }

        return CLIOptions(stage: selectedStage, duration: duration, reportPath: reportPath, logPath: logPath, inputProbe: inputProbe, demoCanvas: demoCanvas, captureDumpPath: captureDumpPath, exclusionProbe: exclusionProbe, gpuSelfTest: gpuSelfTest, configPath: configPath, postProcess: postProcess, writeDefaultConfigPath: writeDefaultConfigPath, pulseTracePath: pulseTracePath, audioOverrides: audioOverrides, excludedAudioAppNames: excludedAudioAppNames, tuningProbe: tuningProbe, captureFPS: captureFPS, captureScale: captureScale, captureFPSExplicit: captureFPSExplicit, captureScaleExplicit: captureScaleExplicit, fxDisabledModules: fxDisabledModules, ambientOverride: ambientOverride, motionSuppressionOverride: motionSuppressionOverride, effectsOff: effectsOff, startEffectsOff: startEffectsOff, demoCanvasStatic: demoCanvasStatic, fxQualitySelfTest: fxQualitySelfTest, fxPresetQualitySelfTest: fxPresetQualitySelfTest, debugDumpDir: debugDumpDir, pulseOverride: pulseOverride, presetName: presetName, debugView: debugView, performanceMode: performanceMode, hdrOverride: hdrOverride, hdrPeakGainOverride: hdrPeakGainOverride, ignoreUserSettings: ignoreUserSettings, openVisualSettings: openVisualSettings, showHelp: false)
    }
}

enum CLIError: LocalizedError {
    case unknownArgument(String)
    case invalidValue(String)

    var errorDescription: String? {
        switch self {
        case .unknownArgument(let argument): return "Unknown argument: \(argument)"
        case .invalidValue(let message): return message
        }
    }
}
