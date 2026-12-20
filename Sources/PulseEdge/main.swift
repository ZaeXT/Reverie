import AppKit
import Foundation
import PulseEdgeCore

do {
    let options = try CLIOptions.parse(Array(CommandLine.arguments.dropFirst()))
    if options.showHelp {
        print(CLIOptions.usage)
        exit(0)
    }

    PulseLog.shared.configure(filePath: options.logPath)

    if let path = options.writeDefaultConfigPath {
        let url = URL(fileURLWithPath: path)
        try PulseFXConfiguration.default.write(to: url)
        print("Wrote default FX configuration to \(url.path)")
        exit(0)
    }

    let fxConfiguration: PulseFXConfiguration
    if let configPath = options.configPath {
        let url = URL(fileURLWithPath: configPath)
        fxConfiguration = try PulseFXConfiguration.load(from: url)
        PulseLog.shared.info("Loaded FX configuration from \(url.path) (schemaVersion=\(fxConfiguration.schemaVersion))")
    } else {
        fxConfiguration = .default
    }

    var audioTuning = AudioResponseTuning()
    if let tuningPath = options.audioOverrides.tuningPath {
        let data = try Data(contentsOf: URL(fileURLWithPath: tuningPath))
        audioTuning = try JSONDecoder().decode(AudioResponseTuning.self, from: data)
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

    let durationText: String
    if let duration = options.duration {
        durationText = String(duration)
    } else {
        durationText = "until quit"
    }
    PulseLog.shared.info("PulseEdge \(PulseEdgeConstants.version) (build \(PulseEdgeConstants.build)); options: stage=\(options.stage) duration=\(durationText) postProcess=\(options.postProcess)")

    let application = NSApplication.shared
    let delegate = AppDelegate(options: options, fxConfiguration: fxConfiguration, audioTuning: audioTuning)
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
} catch {
    FileHandle.standardError.write(Data(("PulseEdge: \(error.localizedDescription)\n\n" + CLIOptions.usage + "\n").utf8))
    exit(2)
}
