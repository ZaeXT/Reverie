import Foundation

struct CLIOptions {
    static let maxImplementedStage = 4
    static let defaultStage = 4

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
    let showHelp: Bool

    static let usage = """
    PulseEdge — audio-reactive desktop edge overlay (macOS PoC)

    USAGE:
      PulseEdge [--stage N] [--duration SECONDS] [--report PATH] [--log PATH]
                [--input-probe] [--demo-canvas] [--capture-dump PATH]
                [--exclusion-probe] [--gpu-self-test] [--config PATH]
                [--post-process] [--write-default-config PATH] [--pulse-trace PATH]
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
        var captureDumpPath: String?
        var exclusionProbe = false
        var gpuSelfTest = false
        var configPath: String?
        var postProcess = false
        var writeDefaultConfigPath: String?
        var pulseTracePath: String?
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
            default:
                throw CLIError.unknownArgument(argument)
            }
        }

        if showHelp {
            return CLIOptions(stage: stage ?? defaultStage, duration: duration, reportPath: reportPath, logPath: logPath, inputProbe: inputProbe, demoCanvas: demoCanvas, captureDumpPath: captureDumpPath, exclusionProbe: exclusionProbe, gpuSelfTest: gpuSelfTest, configPath: configPath, postProcess: postProcess, writeDefaultConfigPath: writeDefaultConfigPath, pulseTracePath: pulseTracePath, showHelp: true)
        }

        let selectedStage = stage ?? defaultStage
        guard (1...6).contains(selectedStage) else {
            throw CLIError.invalidValue("--stage must be between 1 and 6")
        }
        guard selectedStage <= maxImplementedStage else {
            throw CLIError.invalidValue("stage \(selectedStage) is not implemented yet; max implemented stage is \(maxImplementedStage)")
        }

        return CLIOptions(stage: selectedStage, duration: duration, reportPath: reportPath, logPath: logPath, inputProbe: inputProbe, demoCanvas: demoCanvas, captureDumpPath: captureDumpPath, exclusionProbe: exclusionProbe, gpuSelfTest: gpuSelfTest, configPath: configPath, postProcess: postProcess, writeDefaultConfigPath: writeDefaultConfigPath, pulseTracePath: pulseTracePath, showHelp: false)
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
