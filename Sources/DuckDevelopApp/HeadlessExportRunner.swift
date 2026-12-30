//
//  HeadlessExportRunner.swift
//  DuckDevelop
//
//  Runs full-resolution batch exports when DuckDevelop is invoked with
//  `--export-job=/path/to/manifest.json` (used by DuckSort's Export Rules).
//  Publishes live progress to `active-export.json`, posts DistributedNotificationCenter
//  updates, flushes NDJSON progress lines to `stdout` (never `stderr`), handles
//  `SIGTERM` cleanly, and auto-opens the DuckDevelop GUI window if not already running.
//

import AppKit
import Darwin
import DuckDevelopBinding
import DuckDevelopCore
import Foundation

struct HeadlessExportManifest: Codable {
    struct Job: Codable {
        let sourcePath: String
        let recipePath: String?
        let outputPath: String
    }

    let quality: UInt8
    let jobs: [Job]
}

private final class NullFrameSink: FrameSink, @unchecked Sendable {
    func frame(frame _: Frame) {}
    func failed(revision _: UInt64, message _: String) {}
}

private final class ExportProgressTracker: @unchecked Sendable {
    private let lock = NSLock()
    let jobID: UUID
    let pid: Int32
    let total: Int
    let startedAt: Date
    let statusURL: URL

    private var completed: Int = 0
    private var failedCount: Int = 0
    private var currentFilename: String
    private var activeFilenames: [Int: String] = [:]
    private var cancelled = false
    private var finished = false
    private var exportTask: Task<Void, Never>?

    init(jobID: UUID, pid: Int32, total: Int, initialFilename: String, startedAt: Date, statusURL: URL) {
        self.jobID = jobID
        self.pid = pid
        self.total = total
        self.currentFilename = initialFilename
        self.startedAt = startedAt
        self.statusURL = statusURL
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func attachTask(_ task: Task<Void, Never>) {
        lock.lock()
        exportTask = task
        let alreadyCancelled = cancelled
        lock.unlock()
        if alreadyCancelled {
            task.cancel()
        }
    }

    func publishStart() {
        let status = makeStatusLocked(state: .running, errorMessage: nil)
        writeAndNotify(status)
    }

    func markGroupStarted(index: Int, filename: String) {
        lock.lock()
        guard !cancelled, !finished else {
            lock.unlock()
            return
        }
        activeFilenames[index] = filename
        if currentFilename.isEmpty {
            currentFilename = filename
        }
        lock.unlock()
    }

    func recordGroupCompleted(
        index: Int,
        filename: String,
        completedDelta: Int,
        failedDelta: Int
    ) {
        lock.lock()
        guard !cancelled, !finished else {
            lock.unlock()
            return
        }
        activeFilenames.removeValue(forKey: index)
        completed = min(total, completed + max(0, completedDelta))
        failedCount += max(0, failedDelta)
        if let nextActive = activeFilenames.min(by: { $0.key < $1.key })?.value {
            currentFilename = nextActive
        } else {
            currentFilename = filename
        }
        let status = DuckSortExportStatus(
            jobID: jobID,
            pid: pid,
            state: .running,
            completed: completed,
            total: total,
            failedCount: failedCount,
            currentFilename: currentFilename,
            startedAt: startedAt,
            updatedAt: Date()
        )
        let event = DuckSortExportProgressEvent(
            completed: completed,
            total: total,
            file: filename
        )
        lock.unlock()

        writeAndNotify(status)
        emitStdoutNDJSON(event)
    }

    func finish(totalFailures: Int, errorMessage: String? = nil) -> Bool {
        lock.lock()
        guard !cancelled, !finished else {
            lock.unlock()
            return false
        }
        finished = true
        failedCount = max(failedCount, totalFailures)
        let finalState: DuckSortExportState = (failedCount == 0 && errorMessage == nil) ? .completed : .failed
        let finalError = errorMessage ?? (failedCount > 0 ? "\(failedCount) photo\(failedCount == 1 ? "" : "s") failed to export" : nil)
        let status = DuckSortExportStatus(
            jobID: jobID,
            pid: pid,
            state: finalState,
            completed: completed,
            total: total,
            failedCount: failedCount,
            currentFilename: currentFilename,
            startedAt: startedAt,
            updatedAt: Date(),
            errorMessage: finalError
        )
        lock.unlock()

        writeAndNotify(status)
        return true
    }

    func handleTerminationSignal(exitCode: Int32) {
        lock.lock()
        guard !finished, !cancelled else {
            lock.unlock()
            return
        }
        cancelled = true
        let task = exportTask
        let status = DuckSortExportStatus(
            jobID: jobID,
            pid: pid,
            state: .cancelled,
            completed: completed,
            total: total,
            failedCount: failedCount,
            currentFilename: currentFilename,
            startedAt: startedAt,
            updatedAt: Date()
        )
        lock.unlock()

        task?.cancel()
        writeAndNotify(status)
        fflush(stdout)
        // Brief flush window so distnoted delivers the cancellation notification before exiting.
        usleep(80_000)
        _exit(exitCode)
    }

    private func makeStatusLocked(state: DuckSortExportState, errorMessage: String?) -> DuckSortExportStatus {
        lock.lock()
        defer { lock.unlock() }
        return DuckSortExportStatus(
            jobID: jobID,
            pid: pid,
            state: state,
            completed: completed,
            total: total,
            failedCount: failedCount,
            currentFilename: currentFilename,
            startedAt: startedAt,
            updatedAt: Date(),
            errorMessage: errorMessage
        )
    }

    private func writeAndNotify(_ status: DuckSortExportStatus) {
        try? DuckSortExportStatusStore.write(status, to: statusURL)
        DistributedNotificationCenter.default().postNotificationName(
            DuckSortExportStatusStore.notificationName,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    private func emitStdoutNDJSON(_ event: DuckSortExportProgressEvent) {
        guard let line = event.encodeNDJSONLine() else { return }
        fputs(line, stdout)
        fflush(stdout)
    }
}

enum HeadlessExportRunner {
    static func runIfRequested() -> Bool {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--export-job=") }) else {
            return false
        }
        let manifestPath = String(arg.dropFirst("--export-job=".count))
        let exitCode = execute(manifestPath: manifestPath)
        exit(exitCode)
    }

    private static func ensureGUIAppRunningIfNeeded(workerPID: Int32) -> DispatchGroup? {
        if ProcessInfo.processInfo.environment["DUCKDEVELOP_NO_AUTO_GUI"] == "1" {
            return nil
        }
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return nil }

        let bundleID = Bundle.main.bundleIdentifier ?? "com.duckwithkeys.DuckDevelop"
        let guiRunning = NSRunningApplication
            .runningApplications(withBundleIdentifier: bundleID)
            .contains { app in
                app.processIdentifier != workerPID
                    && !app.isTerminated
                    && app.activationPolicy == .regular
            }

        if guiRunning {
            DistributedNotificationCenter.default().postNotificationName(
                DuckSortExportStatusStore.notificationName,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            return nil
        }

        let group = DispatchGroup()
        group.enter()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.arguments = []
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
            group.leave()
        }
        return group
    }

    private static func execute(manifestPath: String) -> Int32 {
        let fm = FileManager.default
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)),
              let manifest = try? JSONDecoder().decode(HeadlessExportManifest.self, from: data) else {
            fputs("DuckDevelop: failed to read export manifest at \(manifestPath)\n", stderr)
            return 1
        }

        guard let appSupportBase = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let cachesBase = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            fputs("DuckDevelop: could not locate Application Support or Caches directory\n", stderr)
            return 1
        }
        let appSupport = appSupportBase.appendingPathComponent("DuckDevelop", isDirectory: true)
        let caches = cachesBase.appendingPathComponent("DuckDevelop", isDirectory: true)
        try? fm.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try? fm.createDirectory(at: caches, withIntermediateDirectories: true)

        let statusURL = DuckSortExportStatusStore.defaultStatusFileURL(fileManager: fm)
            ?? appSupport.appendingPathComponent(DuckSortExportStatusStore.fileName)
        let workerPID = ProcessInfo.processInfo.processIdentifier
        let totalJobs = manifest.jobs.count
        let initialFilename = manifest.jobs.first.map {
            URL(fileURLWithPath: $0.sourcePath).lastPathComponent
        } ?? ""

        let tracker = ExportProgressTracker(
            jobID: UUID(),
            pid: workerPID,
            total: totalJobs,
            initialFilename: initialFilename,
            startedAt: Date(),
            statusURL: statusURL
        )

        if totalJobs == 0 {
            _ = tracker.finish(totalFailures: 0)
            return 0
        }

        // Write `active-export.json` BEFORE opening/notifying the GUI app so frame 1 shows live progress.
        tracker.publishStart()
        let guiLaunchGroup = ensureGUIAppRunningIfNeeded(workerPID: workerPID)

        // Install clean SIGTERM / SIGINT handlers so cancelling from DuckSort or DuckDevelop
        // marks the status as cancelled, notifies the GUI, and exits promptly without stderr noise.
        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        let signalQueue = DispatchQueue(label: "com.duckdevelop.export-signals", qos: .userInitiated)
        let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: signalQueue)
        termSource.setEventHandler {
            tracker.handleTerminationSignal(exitCode: 128 + SIGTERM)
        }
        termSource.resume()

        let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: signalQueue)
        intSource.setEventHandler {
            tracker.handleTerminationSignal(exitCode: 128 + SIGINT)
        }
        intSource.resume()

        defer {
            termSource.cancel()
            intSource.cancel()
        }

        do {
            let cfg = Config(
                dataDir: appSupport.path,
                cacheDir: caches.path,
                buildId: "duckdevelop-0.2",
                gpu: true
            )
            let editor = try Editor(config: cfg, sink: NullFrameSink())
            let quality = max(1, min(100, manifest.quality))

            // Group jobs by `(sourcePath, recipePath, ext, quality)` BEFORE parallel dispatch so
            // when DuckSort routes one photo to multiple Person folders, we render it ONCE and
            // atomically fan out copies to every sibling destination with zero duplicate work or races!
            struct RenderGroup: Sendable {
                let index: Int
                let sourcePath: String
                let filename: String
                let recipePath: String?
                let format: ExportFormat
                let ext: String
                let outputPaths: [String]
            }

            var groupOrder: [String] = []
            var groupedPaths: [String: [String]] = [:]
            var groupMeta: [String: (sourcePath: String, recipePath: String?, format: ExportFormat, ext: String)] = [:]

            for job in manifest.jobs {
                let outURL = URL(fileURLWithPath: job.outputPath)
                let ext = outURL.pathExtension.lowercased()
                let format: ExportFormat = {
                    switch ext {
                    case "heic", "heif": return .heif
                    case "tif", "tiff": return .tiff
                    case "jxl": return .jxl
                    default: return .jpeg
                    }
                }()
                let key = "\(job.sourcePath)|\(job.recipePath ?? "")|\(ext)|\(quality)"
                if groupedPaths[key] == nil {
                    groupOrder.append(key)
                    groupedPaths[key] = [job.outputPath]
                    groupMeta[key] = (job.sourcePath, job.recipePath, format, ext)
                } else {
                    groupedPaths[key]?.append(job.outputPath)
                }
            }

            let renderGroups: [RenderGroup] = groupOrder.enumerated().compactMap { idx, key in
                guard let meta = groupMeta[key], let outs = groupedPaths[key], !outs.isEmpty else { return nil }
                return RenderGroup(
                    index: idx,
                    sourcePath: meta.sourcePath,
                    filename: URL(fileURLWithPath: meta.sourcePath).lastPathComponent,
                    recipePath: meta.recipePath,
                    format: meta.format,
                    ext: meta.ext,
                    outputPaths: outs
                )
            }

            let maxWorkers = DuckDevelopModel.recommendedBatchExportConcurrency
            let sem = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var totalFailures = 0

            struct GroupResult: Sendable {
                let index: Int
                let filename: String
                let completedDelta: Int
                let failedDelta: Int
                let wasCancelled: Bool
            }

            let exportTask = Task.detached(priority: .userInitiated) {
                let failedCount = await withTaskGroup(of: GroupResult.self) { taskGroup in
                    var nextIdx = 0
                    var inFlight = 0
                    var failures = 0

                    func launchNext() {
                        while inFlight < maxWorkers && nextIdx < renderGroups.count {
                            if tracker.isCancelled || Task.isCancelled { break }
                            let rg = renderGroups[nextIdx]
                            nextIdx += 1
                            inFlight += 1
                            tracker.markGroupStarted(index: rg.index, filename: rg.filename)
                            taskGroup.addTask {
                                if tracker.isCancelled || Task.isCancelled {
                                    return GroupResult(
                                        index: rg.index,
                                        filename: rg.filename,
                                        completedDelta: 0,
                                        failedDelta: 0,
                                        wasCancelled: true
                                    )
                                }

                                let localFM = FileManager.default
                                let sourceURL = URL(fileURLWithPath: rg.sourcePath)
                                let primaryOutURL = URL(fileURLWithPath: rg.outputPaths[0])
                                try? localFM.createDirectory(
                                    at: primaryOutURL.deletingLastPathComponent(),
                                    withIntermediateDirectories: true
                                )
                                let validRecipePath = rg.recipePath.flatMap {
                                    localFM.fileExists(atPath: $0) ? $0 : nil
                                }
                                let isRAW = PairedPhotoSource.rawExtensions.contains(
                                    sourceURL.pathExtension.lowercased()
                                )

                                do {
                                    try await DuckDevelopModel.exportSingleWithSidecarFX(
                                        editor: editor,
                                        photoURL: sourceURL,
                                        recipePath: validRecipePath,
                                        isRAW: isRAW,
                                        destURL: primaryOutURL,
                                        format: rg.format,
                                        quality: quality
                                    )
                                } catch {
                                    if tracker.isCancelled || Task.isCancelled {
                                        return GroupResult(
                                            index: rg.index,
                                            filename: rg.filename,
                                            completedDelta: 0,
                                            failedDelta: 0,
                                            wasCancelled: true
                                        )
                                    }
                                    fputs("DuckDevelop export failed for \(rg.sourcePath): \(error)\n", stderr)
                                    return GroupResult(
                                        index: rg.index,
                                        filename: rg.filename,
                                        completedDelta: rg.outputPaths.count,
                                        failedDelta: rg.outputPaths.count,
                                        wasCancelled: false
                                    )
                                }

                                // Fan out atomic copies to any additional destination folders (e.g. multiple People folders)
                                var copyFailures = 0
                                for extraPath in rg.outputPaths.dropFirst() {
                                    if tracker.isCancelled || Task.isCancelled {
                                        return GroupResult(
                                            index: rg.index,
                                            filename: rg.filename,
                                            completedDelta: 0,
                                            failedDelta: 0,
                                            wasCancelled: true
                                        )
                                    }
                                    let extraURL = URL(fileURLWithPath: extraPath)
                                    try? localFM.createDirectory(
                                        at: extraURL.deletingLastPathComponent(),
                                        withIntermediateDirectories: true
                                    )
                                    let tmpCopy = extraURL.deletingLastPathComponent()
                                        .appendingPathComponent(".dd-copy-\(UUID().uuidString).\(rg.ext)")
                                    defer { try? localFM.removeItem(at: tmpCopy) }
                                    do {
                                        try localFM.copyItem(at: primaryOutURL, to: tmpCopy)
                                        if localFM.fileExists(atPath: extraURL.path) {
                                            _ = try localFM.replaceItemAt(extraURL, withItemAt: tmpCopy)
                                        } else {
                                            try localFM.moveItem(at: tmpCopy, to: extraURL)
                                        }
                                    } catch {
                                        copyFailures += 1
                                        fputs("DuckDevelop duplicate copy failed for \(extraPath): \(error)\n", stderr)
                                    }
                                }
                                return GroupResult(
                                    index: rg.index,
                                    filename: rg.filename,
                                    completedDelta: rg.outputPaths.count,
                                    failedDelta: copyFailures,
                                    wasCancelled: false
                                )
                            }
                        }
                    }

                    launchNext()
                    while let result = await taskGroup.next() {
                        inFlight -= 1
                        if !result.wasCancelled {
                            failures += result.failedDelta
                            tracker.recordGroupCompleted(
                                index: result.index,
                                filename: result.filename,
                                completedDelta: result.completedDelta,
                                failedDelta: result.failedDelta
                            )
                        }
                        launchNext()
                    }
                    return failures
                }
                totalFailures = failedCount
                sem.signal()
            }
            tracker.attachTask(exportTask)
            sem.wait()

            if tracker.isCancelled {
                return 128 + SIGTERM
            }
            _ = tracker.finish(totalFailures: totalFailures)
            fflush(stdout)
            _ = guiLaunchGroup?.wait(timeout: .now() + .milliseconds(400))
            return totalFailures == 0 ? 0 : 2
        } catch {
            _ = tracker.finish(totalFailures: totalJobs, errorMessage: error.localizedDescription)
            fputs("DuckDevelop engine startup failed: \(error)\n", stderr)
            return 1
        }
    }
}
