import Foundation

struct CLIOptions {
    static let maxImplementedStage = 1
    static let defaultStage = 1

    let stage: Int
    let duration: TimeInterval?
    let reportPath: String?
    let logPath: String?
    let inputProbe: Bool
    let demoCanvas: Bool
    let showHelp: Bool

    static let usage = """
    PulseEdge — audio-reactive desktop edge overlay (macOS PoC)

    USAGE:
      PulseEdge [--stage N] [--duration SECONDS] [--report PATH] [--log PATH]
                [--input-probe] [--demo-canvas]
      PulseEdge --help

    OPTIONS:
      --stage N          PoC stage to run (1...\(maxImplementedStage)).
      --duration SEC     Automatically stop and write diagnostics after SEC seconds.
      --report PATH      Write a JSON self-check report at exit.
      --log PATH         Also write timestamped logs to PATH.
      --input-probe      Post a synthetic click through the overlay into a test
                         window owned by PulseEdge and verify delivery.
      --demo-canvas      Show a controlled full-screen test canvas below the
                         overlay (useful for reproducible, privacy-safe captures).
      --help             Show this help.

    Without --duration, PulseEdge runs until "Quit PulseEdge" is chosen from its
    menu-bar item (or until it receives SIGTERM/SIGINT).
    """

    static func parse(_ arguments: [String]) throws -> CLIOptions {
        var stage: Int?
        var duration: TimeInterval?
        var reportPath: String?
        var logPath: String?
        var inputProbe = false
        var demoCanvas = false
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
            default:
                throw CLIError.unknownArgument(argument)
            }
        }

        if showHelp {
            return CLIOptions(stage: stage ?? defaultStage, duration: duration, reportPath: reportPath, logPath: logPath, inputProbe: inputProbe, demoCanvas: demoCanvas, showHelp: true)
        }

        let selectedStage = stage ?? defaultStage
        guard (1...6).contains(selectedStage) else {
            throw CLIError.invalidValue("--stage must be between 1 and 6")
        }
        guard selectedStage <= maxImplementedStage else {
            throw CLIError.invalidValue("stage \(selectedStage) is not implemented yet; max implemented stage is \(maxImplementedStage)")
        }

        return CLIOptions(stage: selectedStage, duration: duration, reportPath: reportPath, logPath: logPath, inputProbe: inputProbe, demoCanvas: demoCanvas, showHelp: false)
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
