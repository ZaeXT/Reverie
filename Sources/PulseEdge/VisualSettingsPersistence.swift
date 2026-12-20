import Foundation
import PulseEdgeCore

/// Optional user-chosen startup default for the visual configuration. This is
/// separate from the immutable built-in presets: normal launches use it only
/// when no explicit --config/--preset is supplied, and never for headless
/// self-tests or --write-default-config.
enum VisualSettingsPersistence {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("PulseEdge", isDirectory: true)
            .appendingPathComponent("visual-settings.json", isDirectory: false)
    }

    static var exists: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    static func load() -> PulseFXConfiguration? {
        guard exists else { return nil }
        return try? PulseFXConfiguration.load(from: fileURL)
    }

    static func save(_ configuration: PulseFXConfiguration) throws {
        try configuration.write(to: fileURL)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}
