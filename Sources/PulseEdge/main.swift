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
    let durationText: String
    if let duration = options.duration {
        durationText = String(duration)
    } else {
        durationText = "until quit"
    }
    PulseLog.shared.info("PulseEdge \(PulseEdgeConstants.version) (build \(PulseEdgeConstants.build)); options: stage=\(options.stage) duration=\(durationText)")

    let application = NSApplication.shared
    let delegate = AppDelegate(options: options)
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
} catch {
    FileHandle.standardError.write(Data(("PulseEdge: \(error.localizedDescription)\n\n" + CLIOptions.usage + "\n").utf8))
    exit(2)
}
