//
//  HeadlessExportRunner.swift
//  DuckDevelop
//
//  Runs headless full-resolution batch exports when DuckDevelop is invoked with
//  `--export-job=/path/to/manifest.json` (used by DuckSort's Export Rules to
//  populate the sibling "Edited" folder tree without opening a GUI window).
//

import DuckDevelopBinding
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

enum HeadlessExportRunner {
    static func runIfRequested() -> Bool {
        guard let arg = CommandLine.arguments.first(where: { $0.hasPrefix("--export-job=") }) else {
            return false
        }
        let manifestPath = String(arg.dropFirst("--export-job=".count))
        let exitCode = execute(manifestPath: manifestPath)
        exit(exitCode)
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
                let sourcePath: String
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

            let renderGroups: [RenderGroup] = groupOrder.compactMap { key in
                guard let meta = groupMeta[key], let outs = groupedPaths[key], !outs.isEmpty else { return nil }
                return RenderGroup(
                    sourcePath: meta.sourcePath,
                    recipePath: meta.recipePath,
                    format: meta.format,
                    ext: meta.ext,
                    outputPaths: outs
                )
            }

            let maxWorkers = DuckDevelopModel.recommendedBatchExportConcurrency
            let sem = DispatchSemaphore(value: 0)
            nonisolated(unsafe) var totalFailures = 0

            Task.detached(priority: .userInitiated) {
                let failedCount = await withTaskGroup(of: Int.self) { taskGroup in
                    var nextIdx = 0
                    var inFlight = 0
                    var failures = 0

                    func launchNext() {
                        while inFlight < maxWorkers && nextIdx < renderGroups.count {
                            let rg = renderGroups[nextIdx]
                            nextIdx += 1
                            inFlight += 1
                            taskGroup.addTask {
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
                                    fputs("DuckDevelop export failed for \(rg.sourcePath): \(error)\n", stderr)
                                    return rg.outputPaths.count
                                }

                                // Fan out atomic copies to any additional destination folders (e.g. multiple People folders)
                                var copyFailures = 0
                                for extraPath in rg.outputPaths.dropFirst() {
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
                                return copyFailures
                            }
                        }
                    }

                    launchNext()
                    while let groupFailed = await taskGroup.next() {
                        inFlight -= 1
                        failures += groupFailed
                        launchNext()
                    }
                    return failures
                }
                totalFailures = failedCount
                sem.signal()
            }
            sem.wait()
            return totalFailures == 0 ? 0 : 2
        } catch {
            fputs("DuckDevelop engine startup failed: \(error)\n", stderr)
            return 1
        }
    }
}
