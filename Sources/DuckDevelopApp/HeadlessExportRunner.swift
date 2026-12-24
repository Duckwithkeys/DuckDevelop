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
                buildId: "duckdevelop-headless",
                gpu: true
            )
            let editor = try Editor(config: cfg, sink: NullFrameSink())
            let quality = max(1, min(100, manifest.quality))

            // Deduplicate renders when the same photo+recipe goes to multiple person folders
            var renderedCache: [String: URL] = [:]
            var failures = 0

            for job in manifest.jobs {
                autoreleasepool {
                    let sourceURL = URL(fileURLWithPath: job.sourcePath)
                    let outURL = URL(fileURLWithPath: job.outputPath)
                    try? fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

                    let ext = outURL.pathExtension.lowercased()
                    let format: ExportFormat = {
                        switch ext {
                        case "heic", "heif": return .heif
                        case "tif", "tiff": return .tiff
                        case "jxl": return .jxl
                        default: return .jpeg
                        }
                    }()
                    let cacheKey = "\(job.sourcePath)|\(job.recipePath ?? "")|\(ext)|\(quality)"
                    if let cached = renderedCache[cacheKey], fm.fileExists(atPath: cached.path) {
                        let tmpCopy = fm.temporaryDirectory.appendingPathComponent("dd-copy-\(UUID().uuidString).\(ext)")
                        defer { try? fm.removeItem(at: tmpCopy) }
                        do {
                            try fm.copyItem(at: cached, to: tmpCopy)
                            if fm.fileExists(atPath: outURL.path) {
                                _ = try fm.replaceItemAt(outURL, withItemAt: tmpCopy)
                            } else {
                                try fm.moveItem(at: tmpCopy, to: outURL)
                            }
                            return
                        } catch {
                            // Fall through to fresh render without disturbing any existing outURL
                        }
                    }

                    let recipePath = job.recipePath.flatMap { fm.fileExists(atPath: $0) ? $0 : nil }
                    let isRAW = PairedPhotoSource.rawExtensions.contains(sourceURL.pathExtension.lowercased())
                    let sem = DispatchSemaphore(value: 0)
                    nonisolated(unsafe) var exportError: Error? = nil
                    Task.detached {
                        do {
                            try await DuckDevelopModel.exportSingleWithSidecarFX(
                                editor: editor,
                                photoURL: sourceURL,
                                recipePath: recipePath,
                                isRAW: isRAW,
                                destURL: outURL,
                                format: format,
                                quality: quality
                            )
                        } catch {
                            exportError = error
                        }
                        sem.signal()
                    }
                    sem.wait()
                    if let error = exportError {
                        failures += 1
                        fputs("DuckDevelop export failed for \(job.sourcePath): \(error)\n", stderr)
                    } else {
                        renderedCache[cacheKey] = outURL
                    }
                }
            }
            return failures == 0 ? 0 : 2
        } catch {
            fputs("DuckDevelop engine startup failed: \(error)\n", stderr)
            return 1
        }
    }
}
