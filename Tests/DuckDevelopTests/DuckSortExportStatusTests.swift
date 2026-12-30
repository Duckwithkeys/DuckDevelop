//
//  DuckSortExportStatusTests.swift
//  DuckDevelopTests
//
//  Unit tests for DuckSortExportStatus, atomic active-export.json persistence,
//  stale PID cleanup, elapsed/ETA calculations, and NDJSON stdout event encoding.
//

import DuckDevelopCore
import Foundation
import Testing

@Suite("DuckSort Export Status & NDJSON Tests")
struct DuckSortExportStatusTests {

    @Test("Atomic write and readValidated round-trip all status fields for a live worker PID")
    func atomicWriteAndReadRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-export-status-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent(DuckSortExportStatusStore.fileName)

        let started = Date(timeIntervalSince1970: 1_767_000_000)
        let updated = Date(timeIntervalSince1970: 1_767_000_042)
        let expected = DuckSortExportStatus(
            jobID: UUID(),
            pid: 4242,
            state: .running,
            completed: 51,
            total: 77,
            failedCount: 1,
            currentFilename: "DSCF0401.RAF",
            startedAt: started,
            updatedAt: updated,
            errorMessage: nil
        )

        try DuckSortExportStatusStore.write(expected, to: fileURL)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))

        let loaded = try #require(
            DuckSortExportStatusStore.readValidated(
                from: fileURL,
                now: updated,
                isProcessAlive: { $0 == 4242 }
            )
        )
        #expect(loaded.jobID == expected.jobID)
        #expect(loaded.pid == 4242)
        #expect(loaded.state == .running)
        #expect(loaded.completed == 51)
        #expect(loaded.total == 77)
        #expect(loaded.failedCount == 1)
        #expect(loaded.currentFilename == "DSCF0401.RAF")
        #expect(abs(loaded.startedAt.timeIntervalSince(started)) < 0.01)
        #expect(abs(loaded.updatedAt.timeIntervalSince(updated)) < 0.01)
    }

    @Test("readValidated ignores and removes stale running status when worker PID is dead")
    func staleRunningStatusIsCleanedUp() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-export-stale-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent(DuckSortExportStatusStore.fileName)

        let stale = DuckSortExportStatus(
            jobID: UUID(),
            pid: 99999,
            state: .running,
            completed: 12,
            total: 50,
            currentFilename: "DSCF0012.RAF",
            startedAt: Date().addingTimeInterval(-30)
        )
        try DuckSortExportStatusStore.write(stale, to: fileURL)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))

        let result = DuckSortExportStatusStore.readValidated(
            from: fileURL,
            isProcessAlive: { _ in false },
            removeIfStale: true
        )
        #expect(result == nil)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test("readValidated returns fresh completed status and cleans up expired completed status")
    func terminalStatusFreshnessWindow() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-export-terminal-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent(DuckSortExportStatusStore.fileName)

        let t0 = Date(timeIntervalSince1970: 1_767_000_000)
        let done = DuckSortExportStatus(
            jobID: UUID(),
            pid: 99999, // Dead after exit — must still be accepted while fresh!
            state: .completed,
            completed: 77,
            total: 77,
            currentFilename: "DSCF0077.RAF",
            startedAt: t0.addingTimeInterval(-60),
            updatedAt: t0
        )
        try DuckSortExportStatusStore.write(done, to: fileURL)

        let fresh = DuckSortExportStatusStore.readValidated(
            from: fileURL,
            now: t0.addingTimeInterval(3),
            maxTerminalAge: 15,
            isProcessAlive: { _ in false }
        )
        #expect(fresh?.state == .completed)
        #expect(fresh?.completed == 77)

        let expired = DuckSortExportStatusStore.readValidated(
            from: fileURL,
            now: t0.addingTimeInterval(30),
            maxTerminalAge: 15,
            isProcessAlive: { _ in false },
            removeIfStale: true
        )
        #expect(expired == nil)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test("Progress percentage, elapsed time, ETA, and duration formatting handle running and edge states")
    func progressAndETACalculations() {
        let start = Date(timeIntervalSince1970: 1_767_000_000)
        let mid = DuckSortExportStatus(
            jobID: UUID(),
            pid: 123,
            state: .running,
            completed: 51,
            total: 77,
            currentFilename: "DSCF0401.RAF",
            startedAt: start
        )
        let now = start.addingTimeInterval(51)
        #expect(abs(mid.progressFraction - (51.0 / 77.0)) < 1e-6)
        #expect(mid.progressPercent == 66)
        #expect(abs(mid.elapsedSeconds(now: now) - 51.0) < 1e-6)
        let eta = mid.estimatedRemainingSeconds(now: now)
        #expect(eta != nil)
        #expect(abs((eta ?? 0) - 26.0) < 0.01)

        // Before first photo completes, ETA should be nil
        let initial = DuckSortExportStatus(
            jobID: UUID(),
            pid: 123,
            state: .running,
            completed: 0,
            total: 77,
            currentFilename: "DSCF0001.RAF",
            startedAt: start
        )
        #expect(initial.progressPercent == 0)
        #expect(initial.estimatedRemainingSeconds(now: start.addingTimeInterval(2)) == nil)

        // Duration formatting
        #expect(DuckSortExportStatus.formatDuration(0) == "0s")
        #expect(DuckSortExportStatus.formatDuration(42.4) == "42s")
        #expect(DuckSortExportStatus.formatDuration(83) == "1m 23s")
        #expect(DuckSortExportStatus.formatDuration(3665) == "1h 01m")
    }

    @Test("NDJSON progress event encodes valid single-line JSON matching DuckSort schema")
    func ndjsonProgressEventEncoding() throws {
        let event = DuckSortExportProgressEvent(
            completed: 51,
            total: 77,
            file: "DSCF0401 \"Final\".RAF"
        )
        let line = try #require(event.encodeNDJSONLine())
        #expect(line.hasSuffix("\n"))
        let trimmed = String(line.dropLast())
        #expect(!trimmed.contains("\n"))

        let decoded = try JSONDecoder().decode(DuckSortExportProgressEvent.self, from: Data(trimmed.utf8))
        #expect(decoded.event == "progress")
        #expect(decoded.completed == 51)
        #expect(decoded.total == 77)
        #expect(decoded.file == "DSCF0401 \"Final\".RAF")
    }

    @Test("isProcessAlive reports true for current PID and false for invalid PIDs")
    func processLivenessCheck() {
        let myPID = ProcessInfo.processInfo.processIdentifier
        #expect(DuckSortExportStatusStore.isProcessAlive(myPID))
        #expect(!DuckSortExportStatusStore.isProcessAlive(0))
        #expect(!DuckSortExportStatusStore.isProcessAlive(-1))
    }
}
