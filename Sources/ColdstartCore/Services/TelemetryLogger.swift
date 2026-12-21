import Foundation

public struct TelemetryEvent: Codable, Equatable, Sendable {
    public let timestamp: String
    public let level: String
    public let event: String
    public let message: String
    public let metadata: [String: String]

    public init(
        timestamp: String = ISO8601DateFormatter().string(from: Date()),
        level: String,
        event: String,
        message: String,
        metadata: [String: String] = [:]
    ) {
        self.timestamp = timestamp
        self.level = level
        self.event = event
        self.message = message
        self.metadata = metadata
    }
}

public actor TelemetryLogger {
    private let eventsFile: URL
    private let maxBytes: UInt64
    private let encoder: JSONEncoder

    public init(eventsFile: URL, maxBytes: UInt64 = 2 * 1024 * 1024) {
        self.eventsFile = eventsFile
        self.maxBytes = maxBytes
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        self.encoder = enc
    }

    public func log(
        level: String = "info",
        event: String,
        message: String,
        metadata: [String: String] = [:]
    ) {
        let entry = TelemetryEvent(level: level, event: event, message: message, metadata: metadata)
        guard var data = try? encoder.encode(entry) else { return }
        data.append(0x0A)

        let fm = FileManager.default
        let dir = eventsFile.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

        rotateIfNeeded()

        if !fm.fileExists(atPath: eventsFile.path) {
            fm.createFile(atPath: eventsFile.path, contents: data)
            return
        }

        if let handle = try? FileHandle(forWritingTo: eventsFile) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }

    public func recentEvents(limit: Int = 50) -> [TelemetryEvent] {
        guard let text = try? String(contentsOf: eventsFile, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        return lines.suffix(limit).compactMap { line in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(TelemetryEvent.self, from: data)
        }
    }

    public static func tailFile(_ url: URL, maxLines: Int = 80) -> [String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let lines = text.components(separatedBy: .newlines)
        return Array(lines.suffix(maxLines))
    }

    private func rotateIfNeeded() {
        let fm = FileManager.default
        guard
            let attrs = try? fm.attributesOfItem(atPath: eventsFile.path),
            let size = attrs[.size] as? UInt64,
            size >= maxBytes
        else { return }

        let backupURL = eventsFile.appendingPathExtension("1")
        try? fm.removeItem(at: backupURL)
        try? fm.moveItem(at: eventsFile, to: backupURL)
    }
}
