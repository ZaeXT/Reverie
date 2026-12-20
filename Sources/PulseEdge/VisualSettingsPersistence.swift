import Foundation
import PulseEdgeCore

/// Optional user-chosen startup default for the visual configuration. This is
/// separate from the immutable built-in presets: normal launches use it only
/// when no explicit --config/--preset is supplied, and never for headless
/// self-tests or --write-default-config.
enum VisualSettingsPersistence {
    private static var applicationSupportBase: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    private static var legacyDirectoryURL: URL {
        applicationSupportBase.appendingPathComponent("PulseEdge", isDirectory: true)
    }

    /// Rebranded data directory. If only the pre-rename directory exists, move
    /// it once so saved settings survive the PulseEdge → Reverie rename.
    private static var directoryURL: URL {
        let current = applicationSupportBase.appendingPathComponent("Reverie", isDirectory: true)
        let manager = FileManager.default
        if !manager.fileExists(atPath: current.path), manager.fileExists(atPath: legacyDirectoryURL.path) {
            try? manager.moveItem(at: legacyDirectoryURL, to: current)
        }
        return current
    }

    static var fileURL: URL {
        directoryURL
            .appendingPathComponent("visual-settings.json", isDirectory: false)
    }

    static var audioFileURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("audio-response.json", isDirectory: false)
    }

    static var captureFileURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("capture-settings.json", isDirectory: false)
    }

    static var exists: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    static var audioExists: Bool {
        FileManager.default.fileExists(atPath: audioFileURL.path)
    }

    static var captureExists: Bool {
        FileManager.default.fileExists(atPath: captureFileURL.path)
    }

    static func load() -> PulseFXConfiguration? {
        guard exists else { return nil }
        return try? PulseFXConfiguration.load(from: fileURL)
    }

    static func save(_ configuration: PulseFXConfiguration) throws {
        try configuration.write(to: fileURL)
    }

    static func loadAudio() -> AudioResponseTuning? {
        guard audioExists, let data = try? Data(contentsOf: audioFileURL) else { return nil }
        return try? JSONDecoder().decode(AudioResponseTuning.self, from: data)
    }

    static func saveAudio(_ tuning: AudioResponseTuning) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(tuning)
        try FileManager.default.createDirectory(at: audioFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: audioFileURL, options: .atomic)
    }

    static func loadCapture() -> CaptureSettings? {
        guard captureExists, let data = try? Data(contentsOf: captureFileURL) else { return nil }
        return try? JSONDecoder().decode(CaptureSettings.self, from: data).clamped()
    }

    static func saveCapture(_ settings: CaptureSettings) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings.clamped())
        try FileManager.default.createDirectory(at: captureFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: captureFileURL, options: .atomic)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    static func clearAudio() {
        try? FileManager.default.removeItem(at: audioFileURL)
    }

    static func clearCapture() {
        try? FileManager.default.removeItem(at: captureFileURL)
    }

    static func clearAll() {
        clear()
        clearAudio()
        clearCapture()
    }
}
