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
            /// Matched RAW + rendered photo URLs in deterministic order (populated during single scan).
            var matchedPhotos: [URL] = []
        }

        var dirCache: [String: DirSnapshot] = [:]

        func populateSnapshot(dirURL: URL, dirKey: String) -> DirSnapshot {
            if let existing = dirCache[dirKey] {
                return existing
            }
            var snap = DirSnapshot()
            if let siblings = try? fm.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) {
                snap.allLowerFileNames.reserveCapacity(siblings.count)
                var rawHits: [URL] = []
                var renderedHits: [URL] = []
                var xmpHits: [URL] = []
                rawHits.reserveCapacity(siblings.count / 2)
                renderedHits.reserveCapacity(siblings.count / 2)

                // Single O(N) partition pass without sorting sidecars (.duckdevelop / .duckdevelop-fx).
                for sib in siblings {
                    let name = sib.lastPathComponent
                    let fileNameLower = name.lowercased()
                    snap.allLowerFileNames.insert(fileNameLower)
                    let ext = sib.pathExtension.lowercased()
                    if rawExtensions.contains(ext) {
                        rawHits.append(sib)
                    } else if renderedExtensions.contains(ext) {
                        renderedHits.append(sib)
                    } else if ext == "xmp" {
                        xmpHits.append(sib)
                    }
                }

                // Deterministic ASCII-fast / locale-consistent sort only on actual photo/XMP hits.
                let compareURL: (URL, URL) -> Bool = {
                    $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                }
                rawHits.sort(by: compareURL)
                renderedHits.sort(by: compareURL)
                xmpHits.sort(by: compareURL)

                for sib in rawHits {
                    let stemLower = sib.deletingPathExtension().lastPathComponent.lowercased()
                    if snap.rawByStem[stemLower] == nil {
                        snap.rawByStem[stemLower] = sib
                    }
                }
                for sib in renderedHits {
                    let stemLower = sib.deletingPathExtension().lastPathComponent.lowercased()
                    if snap.renderedByStem[stemLower] == nil {
                        snap.renderedByStem[stemLower] = sib
                    }
                }
                for sib in xmpHits {
                    let stemLower = sib.deletingPathExtension().lastPathComponent.lowercased()
                    if snap.xmpByStem[stemLower] == nil {
                        snap.xmpByStem[stemLower] = sib
                    }
                }

                // Merge sorted RAW + rendered lists for directory-expansion callers (no second scan!).
                var combined: [URL] = []
                combined.reserveCapacity(rawHits.count + renderedHits.count)
                var i = 0, j = 0
                while i < rawHits.count && j < renderedHits.count {
                    if compareURL(rawHits[i], renderedHits[j]) {
                        combined.append(rawHits[i]); i += 1
                    } else {
                        combined.append(renderedHits[j]); j += 1
                    }
                }
                if i < rawHits.count { combined.append(contentsOf: rawHits[i...]) }
                if j < renderedHits.count { combined.append(contentsOf: renderedHits[j...]) }
                snap.matchedPhotos = combined
            }
            dirCache[dirKey] = snap
            return snap
        }

        // Expand input folders & files while preserving user order, carrying the canonical dirKey
        // so we never re-call `standardizedFileURL` or re-scan any directory.
        var candidateFiles: [(url: URL, dirKey: String, dirKeyLower: String)] = []
        var dirKeyCache: [String: (String, String)] = [:]

        func canonicalDirKeys(for dirURL: URL) -> (String, String) {
            let rawPath = dirURL.path
            if let hit = dirKeyCache[rawPath] { return hit }
            let std = dirURL.standardizedFileURL.path
            let pair = (std, std.lowercased())
            dirKeyCache[rawPath] = pair
            return pair
        }

        for url in inputURLs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let (dirKey, dirKeyLower) = canonicalDirKeys(for: url)
                let snap = populateSnapshot(dirURL: url, dirKey: dirKey)
                candidateFiles.reserveCapacity(candidateFiles.count + snap.matchedPhotos.count)
                for photoURL in snap.matchedPhotos {
                    candidateFiles.append((photoURL, dirKey, dirKeyLower))
                }
            } else if supported.contains(url.pathExtension.lowercased()) {
                let dirURL = url.deletingLastPathComponent()
                let (dirKey, dirKeyLower) = canonicalDirKeys(for: dirURL)
                _ = populateSnapshot(dirURL: dirURL, dirKey: dirKey)
                candidateFiles.append((url, dirKey, dirKeyLower))
            }
        }

        var seenGlobalStems = Set<String>()
        seenGlobalStems.reserveCapacity(candidateFiles.count)
        var results: [PairedCatalogEntry] = []
        results.reserveCapacity(candidateFiles.count)

        for (fileURL, dirKey, dirPathLower) in candidateFiles {
            let stemLower = fileURL.deletingPathExtension().lastPathComponent.lowercased()
            let globalKey = "\(dirPathLower)/\(stemLower)"
            guard seenGlobalStems.insert(globalKey).inserted else { continue }

            guard let snap = dirCache[dirKey] else { continue }
            let ext = fileURL.pathExtension.lowercased()
            let rawURL = snap.rawByStem[stemLower] ?? (rawExtensions.contains(ext) ? fileURL : nil)
            let renderedURL = snap.renderedByStem[stemLower] ?? (renderedExtensions.contains(ext) ? fileURL : nil)
            guard rawURL != nil || renderedURL != nil else { continue }

            let primary = rawURL ?? renderedURL!
            let primaryStemLower = primary.deletingPathExtension().lastPathComponent.lowercased()
            let xmpURL = snap.xmpByStem[primaryStemLower]

            let recipeNameLower = "\(primaryStemLower).duckdevelop"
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
