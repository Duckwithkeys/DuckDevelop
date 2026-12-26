//
//  FilmstripCatalogOptimizer.swift
//  DuckDevelopCore
//
//  High-speed O(N) directory stem pairing, precompiled XMP rating/flag parsing,
//  and center-out filmstrip scheduling for multi-thousand-photo shoots.
//

import Foundation

public struct FastParsedXMP: Equatable, Sendable {
    public let rating: Int
    /// `1` = picked, `-1` = rejected, `0` = unflagged
    public let flagCode: Int

    public init(rating: Int, flagCode: Int) {
        self.rating = rating
        self.flagCode = flagCode
    }
}

public enum FastXMPMetadataParser {
    private static let ratingAttrRegex = try! NSRegularExpression(pattern: #"xmp:Rating="(-?\d+)""#)
    private static let ratingElemRegex = try! NSRegularExpression(pattern: #"<xmp:Rating>(-?\d+)</xmp:Rating>"#)
    private static let pickAttrRegex = try! NSRegularExpression(pattern: #"digiKam:PickLabel="(\d+)""#)
    private static let pickElemRegex = try! NSRegularExpression(pattern: #"<digiKam:PickLabel>(\d+)</digiKam:PickLabel>"#)

    public static func parse(xml text: String) -> FastParsedXMP {
        guard !text.isEmpty else { return FastParsedXMP(rating: 0, flagCode: 0) }
        let fullRange = NSRange(text.startIndex..., in: text)

        var rating = 0
        if text.contains("xmp:Rating") {
            if let r = firstInt(regex: ratingAttrRegex, in: text, range: fullRange)
                ?? firstInt(regex: ratingElemRegex, in: text, range: fullRange) {
                rating = min(5, max(0, r))
            }
        }

        var flagCode = 0
        if text.contains("PickLabel") {
            if let pick = firstInt(regex: pickAttrRegex, in: text, range: fullRange)
                ?? firstInt(regex: pickElemRegex, in: text, range: fullRange) {
                if pick == 3 { flagCode = 1 }
                else if pick == 1 { flagCode = -1 }
            }
        }
        if flagCode == 0 && text.contains("xmp:Label") {
            if text.contains("xmp:Label=\"Picked\"")
                || text.contains("xmp:Label=\"Green\"")
                || text.contains("<xmp:Label>Picked</xmp:Label>")
                || text.contains("<xmp:Label>Green</xmp:Label>") {
                flagCode = 1
            } else if text.contains("xmp:Label=\"Rejected\"")
                || text.contains("xmp:Label=\"Red\"")
                || text.contains("<xmp:Label>Rejected</xmp:Label>")
                || text.contains("<xmp:Label>Red</xmp:Label>") {
                flagCode = -1
            }
        }

        return FastParsedXMP(rating: rating, flagCode: flagCode)
    }

    public static func read(from xmpURL: URL) -> FastParsedXMP {
        guard let text = try? String(contentsOf: xmpURL, encoding: .utf8) else {
            return FastParsedXMP(rating: 0, flagCode: 0)
        }
        return parse(xml: text)
    }

    private static func firstInt(regex: NSRegularExpression, in text: String, range: NSRange) -> Int? {
        guard let match = regex.firstMatch(in: text, range: range),
              let sub = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Int(text[sub])
    }
}

public struct PairedCatalogEntry: Equatable, Sendable {
    public let rawURL: URL?
    public let renderedURL: URL?
    public let xmpURL: URL?
    public let hasEditSidecar: Bool

    public init(rawURL: URL?, renderedURL: URL?, xmpURL: URL?, hasEditSidecar: Bool) {
        self.rawURL = rawURL
        self.renderedURL = renderedURL
        self.xmpURL = xmpURL
        self.hasEditSidecar = hasEditSidecar
    }
}

public enum CatalogDirectoryIndexer {
    /// Pairs RAW + rendered (JPEG/HEIC/TIFF/PNG/JXL) files and detects `.xmp`, `.duckdevelop`,
    /// and `.duckdevelop-fx` sidecars in O(N) time using at most ONE directory listing per unique folder.
    public static func buildEntries(
        from inputURLs: [URL],
        rawExtensions: Set<String>,
        renderedExtensions: Set<String>,
        fileManager fm: FileManager = .default
    ) -> [PairedCatalogEntry] {
        let supported = rawExtensions.union(renderedExtensions)

        struct DirSnapshot {
            var rawByStem: [String: URL] = [:]
            var renderedByStem: [String: URL] = [:]
            var xmpByStem: [String: URL] = [:]
            var allLowerFileNames: Set<String> = []
        }

        var dirCache: [String: DirSnapshot] = [:]

        func snapshot(for dirURL: URL) -> DirSnapshot {
            let dirKey = dirURL.standardizedFileURL.path
            if let existing = dirCache[dirKey] {
                return existing
            }
            var snap = DirSnapshot()
            if let siblings = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                // Sort once deterministically so pairing picks consistent siblings across runs
                let sorted = siblings.sorted {
                    $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                }
                for sib in sorted {
                    let fileNameLower = sib.lastPathComponent.lowercased()
                    snap.allLowerFileNames.insert(fileNameLower)
                    let ext = sib.pathExtension.lowercased()
                    let stemLower = sib.deletingPathExtension().lastPathComponent.lowercased()
                    if rawExtensions.contains(ext) {
                        if snap.rawByStem[stemLower] == nil {
                            snap.rawByStem[stemLower] = sib
                        }
                    } else if renderedExtensions.contains(ext) {
                        if snap.renderedByStem[stemLower] == nil {
                            snap.renderedByStem[stemLower] = sib
                        }
                    } else if ext == "xmp" {
                        if snap.xmpByStem[stemLower] == nil {
                            snap.xmpByStem[stemLower] = sib
                        }
                    }
                }
            }
            dirCache[dirKey] = snap
            return snap
        }

        // Expand input folders & files while preserving user order
        var candidateFiles: [URL] = []
        for url in inputURLs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let entries = try? fm.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    let matching = entries
                        .filter { supported.contains($0.pathExtension.lowercased()) }
                        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                    candidateFiles.append(contentsOf: matching)
                }
            } else if supported.contains(url.pathExtension.lowercased()) {
                candidateFiles.append(url)
            }
        }

        var seenGlobalStems = Set<String>()
        var results: [PairedCatalogEntry] = []
        results.reserveCapacity(candidateFiles.count)

        for fileURL in candidateFiles {
            let dirURL = fileURL.deletingLastPathComponent()
            let dirPathLower = dirURL.standardizedFileURL.path.lowercased()
            let stemLower = fileURL.deletingPathExtension().lastPathComponent.lowercased()
            let globalKey = "\(dirPathLower)/\(stemLower)"
            guard seenGlobalStems.insert(globalKey).inserted else { continue }

            let snap = snapshot(for: dirURL)
            let ext = fileURL.pathExtension.lowercased()
            let rawURL = snap.rawByStem[stemLower] ?? (rawExtensions.contains(ext) ? fileURL : nil)
            let renderedURL = snap.renderedByStem[stemLower] ?? (renderedExtensions.contains(ext) ? fileURL : nil)
            guard rawURL != nil || renderedURL != nil else { continue }

            let primary = rawURL ?? renderedURL!
            let primaryStemLower = primary.deletingPathExtension().lastPathComponent.lowercased()
            let xmpURL = snap.xmpByStem[primaryStemLower]

            let recipeNameLower = "\(primaryStemLower).duckdevelop"
            // DevelopFXSidecar swaps extension to `.duckdevelop-fx` (`deletingPathExtension().appendingPathExtension("duckdevelop-fx")`)
            let fxNameLower = "\(primaryStemLower).duckdevelop-fx"
            let hasEdit = snap.allLowerFileNames.contains(recipeNameLower)
                || snap.allLowerFileNames.contains(fxNameLower)

            results.append(PairedCatalogEntry(
                rawURL: rawURL,
                renderedURL: renderedURL,
                xmpURL: xmpURL,
                hasEditSidecar: hasEdit
            ))
        }

        return results
    }
}

public enum CenterOutOrder {
    /// Returns all indices in `0..<count` ordered outward from `center`:
    /// `[center, center + 1, center - 1, center + 2, center - 2, ...]`.
    public static func indices(count: Int, center: Int) -> [Int] {
        guard count > 0 else { return [] }
        let clampedCenter = min(count - 1, max(0, center))
        var result: [Int] = []
        result.reserveCapacity(count)
        result.append(clampedCenter)

        var offset = 1
        while result.count < count {
            let right = clampedCenter + offset
            if right < count {
                result.append(right)
            }
            let left = clampedCenter - offset
            if left >= 0 {
                result.append(left)
            }
            offset += 1
        }
        return result
    }
}
