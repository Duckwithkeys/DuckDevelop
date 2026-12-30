//
//  DuckSortExportStatus.swift
//  DuckDevelopCore
//
//  Shared status model, atomic file persistence, stale-PID validation,
//  ETA formatting, and NDJSON stdout event encoding for DuckSort `--export-job`.
//

import Darwin
import Foundation

public enum DuckSortExportState: String, Codable, Sendable, Equatable {
    case running
    case completed
    case failed
    case cancelled
}

public struct DuckSortExportStatus: Codable, Sendable, Equatable {
    public let jobID: UUID
    public let pid: Int32
    public let state: DuckSortExportState
    public let completed: Int
    public let total: Int
    public let failedCount: Int
    public let currentFilename: String
    public let startedAt: Date
    public let updatedAt: Date
    public let errorMessage: String?

    public init(
        jobID: UUID,
        pid: Int32,
        state: DuckSortExportState,
        completed: Int,
        total: Int,
        failedCount: Int = 0,
        currentFilename: String,
        startedAt: Date,
        updatedAt: Date = Date(),
        errorMessage: String? = nil
    ) {
        self.jobID = jobID
        self.pid = pid
        self.state = state
        self.completed = max(0, completed)
        self.total = max(0, total)
        self.failedCount = max(0, failedCount)
        self.currentFilename = currentFilename
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.errorMessage = errorMessage
    }

    private enum CodingKeys: String, CodingKey {
        case jobID
        case pid
        case state
        case completed
        case total
        case failedCount
        case currentFilename
        case startedAt
        case updatedAt
        case errorMessage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.jobID = try c.decode(UUID.self, forKey: .jobID)
        self.pid = try c.decode(Int32.self, forKey: .pid)
        self.state = try c.decode(DuckSortExportState.self, forKey: .state)
        self.completed = max(0, try c.decode(Int.self, forKey: .completed))
        self.total = max(0, try c.decode(Int.self, forKey: .total))
        self.failedCount = max(0, try c.decodeIfPresent(Int.self, forKey: .failedCount) ?? 0)
        self.currentFilename = try c.decodeIfPresent(String.self, forKey: .currentFilename) ?? ""
        let start = try c.decode(Date.self, forKey: .startedAt)
        self.startedAt = start
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? start
        self.errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
    }

    public var progressFraction: Double {
        guard total > 0 else {
            return state == .completed ? 1.0 : 0.0
        }
        return min(1.0, max(0.0, Double(completed) / Double(total)))
    }

    public var progressPercent: Int {
        Int((progressFraction * 100.0).rounded())
    }

    public func elapsedSeconds(now: Date = Date()) -> TimeInterval {
        let reference = (state == .running) ? now : updatedAt
        return max(0, reference.timeIntervalSince(startedAt))
    }

    public func estimatedRemainingSeconds(now: Date = Date()) -> TimeInterval? {
        guard state == .running, completed > 0, total > completed else { return nil }
        let elapsed = elapsedSeconds(now: now)
        guard elapsed >= 0.05 else { return nil }
        let rate = Double(completed) / elapsed
        guard rate > 0 else { return nil }
        return Double(total - completed) / rate
    }

    public static func formatDuration(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        if clamped < 60 {
            return "\(clamped)s"
        }
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%dh %02dm", hours, minutes)
        }
        return String(format: "%dm %02ds", minutes, secs)
    }
}

public struct DuckSortExportProgressEvent: Codable, Sendable, Equatable {
    public let event: String
    public let completed: Int
    public let total: Int
    public let file: String

    public init(event: String = "progress", completed: Int, total: Int, file: String) {
        self.event = event
        self.completed = completed
        self.total = total
        self.file = file
    }

    public func encodeNDJSONLine() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(self),
              let json = String(data: data, encoding: .utf8) else {
            return nil
        }
        return json + "\n"
    }
}

public enum DuckSortExportStatusStore {
    public static let notificationName = Notification.Name("com.duckdevelop.exportStatusChanged")
    public static let fileName = "active-export.json"

    public static func defaultStatusFileURL(fileManager: FileManager = .default) -> URL? {
        if let override = ProcessInfo.processInfo.environment["DUCKDEVELOP_EXPORT_STATUS_FILE"],
           !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        guard let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return appSupport
            .appendingPathComponent("DuckDevelop", isDirectory: true)
            .appendingPathComponent(fileName)
    }

    public static func isProcessAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            try container.encode(fmt.string(from: date))
        }
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let str = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = fractional.date(from: str) { return d }
            let basic = ISO8601DateFormatter()
            basic.formatOptions = [.withInternetDateTime]
            if let d = basic.date(from: str) { return d }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
        }
        return decoder
    }

    public static func write(_ status: DuckSortExportStatus, to url: URL) throws {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let data = try makeEncoder().encode(status)
        try data.write(to: url, options: .atomic)
    }

    public static func remove(at url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    public static func readValidated(
        from url: URL,
        now: Date = Date(),
        maxTerminalAge: TimeInterval? = 15,
        isProcessAlive: (Int32) -> Bool = Self.isProcessAlive,
        removeIfStale: Bool = true
    ) -> DuckSortExportStatus? {
        guard let data = try? Data(contentsOf: url),
              let status = try? makeDecoder().decode(DuckSortExportStatus.self, from: data) else {
            return nil
        }

        switch status.state {
        case .running:
            guard status.pid > 0, isProcessAlive(status.pid) else {
                if removeIfStale { remove(at: url) }
                return nil
            }
            return status
        case .completed, .failed, .cancelled:
            if let maxTerminalAge, now.timeIntervalSince(status.updatedAt) > maxTerminalAge {
                if removeIfStale { remove(at: url) }
                return nil
            }
            return status
        }
    }
}
