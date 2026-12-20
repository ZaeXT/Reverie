import Foundation

enum ReportWriter {
    static func write<T: Encodable>(_ value: T, to path: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

struct HostDescription: Codable {
    let osVersion: String
    let architecture: String
    let hardwareModel: String

    static func current() -> HostDescription {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        if size > 0 {
            sysctlbyname("hw.model", &model, &size, nil, 0)
        }
        let truncated = model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return HostDescription(
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            architecture: "arm64",
            hardwareModel: String(decoding: truncated, as: UTF8.self)
        )
    }
}

