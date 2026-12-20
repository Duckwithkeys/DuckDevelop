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

        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("DuckDevelop", isDirectory: true)
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("DuckDevelop", isDirectory: true)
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
                let outURL = URL(fileURLWithPath: job.outputPath)
                try? fm.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

                let cacheKey = "\(job.sourcePath)|\(job.recipePath ?? "")|\(outURL.pathExtension.lowercased())|\(quality)"
                if let cached = renderedCache[cacheKey], fm.fileExists(atPath: cached.path) {
                    if fm.fileExists(atPath: outURL.path) { try? fm.removeItem(at: outURL) }
                    do {
                        try fm.copyItem(at: cached, to: outURL)
                        continue
                    } catch {
                        // Fall through to fresh render
                    }
                }

                let recipePath = job.recipePath.flatMap { fm.fileExists(atPath: $0) ? $0 : nil }
                do {
                    let key = editor.ask()
                    _ = try editor.open(key: key, path: job.sourcePath, recipePath: recipePath)
                    let snap = try editor.snapshot(key: key)
                    _ = try snap.exportWithQuality(path: outURL.path, quality: quality)
                    renderedCache[cacheKey] = outURL
                } catch {
                    failures += 1
                    fputs("DuckDevelop export failed for \(job.sourcePath): \(error)\n", stderr)
                }
            }
            return failures == 0 ? 0 : 2
        } catch {
            fputs("DuckDevelop engine startup failed: \(error)\n", stderr)
            return 1
        }
    }
}
