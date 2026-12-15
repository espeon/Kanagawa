import Foundation
import os
@preconcurrency import SwiftyTube
import Synchronization

public enum AppLogLevel: String, Codable, CaseIterable, Sendable, Comparable {
    case debug
    case info
    case warning
    case error

    public static func < (lhs: AppLogLevel, rhs: AppLogLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    private var rank: Int {
        switch self {
        case .debug: 0
        case .info: 1
        case .warning: 2
        case .error: 3
        }
    }

    public var label: String {
        rawValue.uppercased()
    }
}

public struct AppLogEntry: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: AppLogLevel
    public let category: String
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: AppLogLevel,
        category: String,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
    }

    public var formattedLine: String {
        "\(Self.formatTimestamp(timestamp)) [\(level.label)] [\(category)] \(message)"
    }

    private static let formatterLock = Mutex<DateFormatter>(makeFormatter())

    private static func makeFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }

    static func formatTimestamp(_ date: Date) -> String {
        formatterLock.withLock { $0.string(from: date) }
    }
}

public final class AppLogStore: Sendable {
    public static let shared = AppLogStore()

    private let maxEntries: Int
    private let maxFileBytes: UInt64
    private let logFileURL: URL?
    private let buffer = Mutex<[AppLogEntry]>([])
    private let swiftyTubeInstalled = Mutex(false)
    private let ioQueue = DispatchQueue(label: "vg.nat.Kanagawa.logIO", qos: .utility)

    public init(
        maxEntries: Int = 2000,
        maxFileBytes: UInt64 = 2 * 1024 * 1024,
        logFileURL: URL? = nil
    ) {
        self.maxEntries = max(1, maxEntries)
        self.maxFileBytes = max(64 * 1024, maxFileBytes)
        if let logFileURL {
            self.logFileURL = logFileURL
        } else if let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            self.logFileURL = cachesDir
                .appendingPathComponent("KanagawaLogs", isDirectory: true)
                .appendingPathComponent("kanagawa.log")
        } else {
            self.logFileURL = nil
        }
    }

    public func installSwiftyTubeBridge() {
        let shouldInstall = swiftyTubeInstalled.withLock { installed -> Bool in
            guard !installed else { return false }
            installed = true
            return true
        }
        guard shouldInstall else { return }

        SwiftyTubeLog.handler = { [weak self] message, level in
            let mapped: AppLogLevel = switch level {
            case .debug: .debug
            case .info: .info
            case .notice: .warning
            case .error: .error
            }
            self?.log(message, level: mapped, category: "SwiftyTube")
        }
    }

    public func log(_ message: String, level: AppLogLevel = .info, category: String) {
        let sanitized = Self.redactSensitive(message)
        let entry = AppLogEntry(level: level, category: category, message: sanitized)

        buffer.withLock { list in
            list.append(entry)
            if list.count > maxEntries {
                list.removeFirst(list.count - maxEntries)
            }
        }

        let logger = Logger(subsystem: "vg.nat.Kanagawa", category: category)
        switch level {
        case .debug:
            logger.debug("\(sanitized, privacy: .public)")
        case .info:
            logger.info("\(sanitized, privacy: .public)")
        case .warning:
            logger.warning("\(sanitized, privacy: .public)")
        case .error:
            logger.error("\(sanitized, privacy: .public)")
        }

        if let logFileURL {
            let line = entry.formattedLine + "\n"
            let maxBytes = maxFileBytes
            ioQueue.async {
                Self.appendLine(line, to: logFileURL, maxFileBytes: maxBytes)
            }
        }
    }

    public func entries() -> [AppLogEntry] {
        buffer.withLock { $0 }
    }

    public func clear() {
        buffer.withLock { $0.removeAll() }
        if let logFileURL {
            ioQueue.async {
                try? FileManager.default.removeItem(at: logFileURL)
            }
        }
    }

    public func exportText(
        header: String? = nil,
        minimumLevel: AppLogLevel = .debug,
        category: String? = nil
    ) -> String {
        let filtered = entries().filter { entry in
            entry.level >= minimumLevel && (category == nil || entry.category == category)
        }
        var lines: [String] = []
        if let header, !header.isEmpty {
            lines.append(header)
            lines.append("")
        }
        lines.append(contentsOf: filtered.map(\.formattedLine))
        return lines.joined(separator: "\n")
    }

    public func writeExportFile(
        header: String? = nil,
        minimumLevel: AppLogLevel = .debug,
        category: String? = nil
    ) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let filename = "kanagawa-logs-\(formatter.string(from: Date())).txt"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        let text = exportText(header: header, minimumLevel: minimumLevel, category: category)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }

    public static func redactSensitive(_ message: String) -> String {
        var result = message
        result = result.replacingOccurrences(
            of: #"([?&]pot=)[^&\s]+"#,
            with: "$1<redacted>",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"(?i)\bSAPISID(?:1P|3P)?HASH\s+[^\s]+"#,
            with: "SAPISIDHASH <redacted>",
            options: .regularExpression
        )
        result = result.replacingOccurrences(
            of: #"(?im)^(\s*Cookie\s*:\s*).*$"#,
            with: "$1<redacted>",
            options: .regularExpression
        )
        return result
    }

    private static func appendLine(_ line: String, to fileURL: URL, maxFileBytes: UInt64) {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
           let size = (attrs[.size] as? NSNumber)?.uint64Value,
           size >= maxFileBytes {
            try? fm.removeItem(at: fileURL)
        }

        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: nil)
        }

        guard let data = line.data(using: .utf8),
              let handle = try? FileHandle(forWritingTo: fileURL) else {
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }
}
