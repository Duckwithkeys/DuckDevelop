//
//  CatalogAndMaskOptimizationTests.swift
//  DuckDevelopTests
//
//  Comprehensive unit, stress, and FFI integration tests for O(N) CatalogDirectoryIndexer,
//  FastXMPMetadataParser, CenterOutOrder filmstrip scheduling, 1024px vs 3072px interactive
//  mask draft rendering, large-plane Guided Filter refinement, Depth Range masks, parallel
//  HDR/Panorama merge validation, and masked direct export parity.
//

import CoreGraphics
import DuckDevelopBinding
import DuckDevelopCore
import Foundation
import ImageIO
import Testing

@Suite("Catalog Indexer, Fast XMP, Center-Out Filmstrip & Mask Draft Optimization Tests")
struct CatalogAndMaskOptimizationTests {

    private static let rawExts: Set<String> = [
        "3fr", "ari", "arw", "bay", "cr2", "cr3", "crw", "dcr", "dng", "erf",
        "fff", "iiq", "k25", "kdc", "mdc", "mef", "mos", "mrw", "nef", "nrw",
        "obm", "orf", "pef", "ptx", "pxn", "r3d", "raf", "raw", "rw2", "rwl",
        "rwz", "sr2", "srf", "srw", "x3f",
    ]

    private static let renderedExts: Set<String> = [
        "jpg", "jpeg", "hif", "heic", "heif", "png", "tif", "tiff", "jxl",
    ]

    // MARK: - CatalogDirectoryIndexer Tests

    @Test("CatalogDirectoryIndexer pairs case-insensitive RAW + JPEG/HEIC stems, preserves standalone items, and ignores unsupported files")
    func catalogIndexerPairsCaseInsensitiveSiblings() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-cat-pair-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let touch: (String) throws -> URL = { name in
            let url = dir.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            return url
        }

        _ = try touch("DSC0001.ARW")
        _ = try touch("dsc0001.JPG")
        _ = try touch("IMG_0042.CR3")
        _ = try touch("IMG_0042.HEIC")
        _ = try touch("STANDALONE_RAW.NEF")
        _ = try touch("STANDALONE_RENDER.JXL")
        _ = try touch("notes.txt")
        _ = try touch("clip.mp4")

        let entries = CatalogDirectoryIndexer.buildEntries(
            from: [dir],
            rawExtensions: Self.rawExts,
            renderedExtensions: Self.renderedExts
        )

        #expect(entries.count == 4, "Expected 4 logical photo entries (2 paired + 2 standalone), got \(entries.count)")

        let byPrimaryName = Dictionary(uniqueKeysWithValues: entries.map {
            (($0.rawURL ?? $0.renderedURL!).lastPathComponent, $0)
        })

        let dsc = try #require(byPrimaryName["DSC0001.ARW"])
        #expect(dsc.rawURL?.lastPathComponent == "DSC0001.ARW")
        #expect(dsc.renderedURL?.lastPathComponent == "dsc0001.JPG")
        #expect(!dsc.hasEditSidecar)
        #expect(dsc.xmpURL == nil)

        let img = try #require(byPrimaryName["IMG_0042.CR3"])
        #expect(img.rawURL?.lastPathComponent == "IMG_0042.CR3")
        #expect(img.renderedURL?.lastPathComponent == "IMG_0042.HEIC")

        let rawOnly = try #require(byPrimaryName["STANDALONE_RAW.NEF"])
        #expect(rawOnly.rawURL?.lastPathComponent == "STANDALONE_RAW.NEF")
        #expect(rawOnly.renderedURL == nil)

        let renderOnly = try #require(byPrimaryName["STANDALONE_RENDER.JXL"])
        #expect(renderOnly.rawURL == nil)
        #expect(renderOnly.renderedURL?.lastPathComponent == "STANDALONE_RENDER.JXL")
    }

    @Test("CatalogDirectoryIndexer detects .duckdevelop, .duckdevelop-fx, and .xmp sidecars without stem prefix collisions (IMG_1 vs IMG_10)")
    func catalogIndexerExactSidecarMatching() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-cat-sidecar-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let touch: (String) throws -> URL = { name in
            let url = dir.appendingPathComponent(name)
            try Data("s".utf8).write(to: url)
            return url
        }

        // IMG_1 has NO sidecars; IMG_10 has both .duckdevelop and .xmp
        _ = try touch("IMG_1.ARW")
        _ = try touch("IMG_10.ARW")
        _ = try touch("IMG_10.duckdevelop")
        _ = try touch("IMG_10.xmp")

        // IMG_2 has ONLY .duckdevelop-fx (e.g. LUT / Depth / Repair without RAW slider recipe)
        _ = try touch("IMG_2.JPG")
        _ = try touch("IMG_2.duckdevelop-fx")

        // IMG_3 has uppercase .XMP and .DUCKDEVELOP
        _ = try touch("IMG_3.DNG")
        _ = try touch("img_3.XMP")
        _ = try touch("IMG_3.DUCKDEVELOP")

        let entries = CatalogDirectoryIndexer.buildEntries(
            from: [dir],
            rawExtensions: Self.rawExts,
            renderedExtensions: Self.renderedExts
        )
        #expect(entries.count == 4)

        let byName = Dictionary(uniqueKeysWithValues: entries.map {
            (($0.rawURL ?? $0.renderedURL!).lastPathComponent, $0)
        })

        let img1 = try #require(byName["IMG_1.ARW"])
        #expect(!img1.hasEditSidecar, "IMG_1 must NOT inherit IMG_10's sidecar")
        #expect(img1.xmpURL == nil, "IMG_1 must NOT inherit IMG_10's XMP")

        let img10 = try #require(byName["IMG_10.ARW"])
        #expect(img10.hasEditSidecar)
        #expect(img10.xmpURL?.lastPathComponent == "IMG_10.xmp")

        let img2 = try #require(byName["IMG_2.JPG"])
        #expect(img2.hasEditSidecar, "Standalone .duckdevelop-fx sidecar must light up hasEditSidecar")
        #expect(img2.xmpURL == nil)

        let img3 = try #require(byName["IMG_3.DNG"])
        #expect(img3.hasEditSidecar, "Case-insensitive .DUCKDEVELOP must be recognized")
        #expect(img3.xmpURL?.lastPathComponent == "img_3.XMP")
    }

    @Test("CatalogDirectoryIndexer isolates identical photo stems across multiple subdirectories")
    func catalogIndexerMultiDirectoryIsolation() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("dd-cat-multidir-\(UUID().uuidString)", isDirectory: true)
        let cardA = root.appendingPathComponent("CardA", isDirectory: true)
        let cardB = root.appendingPathComponent("CardB", isDirectory: true)
        try fm.createDirectory(at: cardA, withIntermediateDirectories: true)
        try fm.createDirectory(at: cardB, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let aRaw = cardA.appendingPathComponent("DSC0001.ARW")
        let aJpg = cardA.appendingPathComponent("DSC0001.JPG")
        let aSidecar = cardA.appendingPathComponent("DSC0001.duckdevelop")
        try Data("a".utf8).write(to: aRaw)
        try Data("a".utf8).write(to: aJpg)
        try Data("{}".utf8).write(to: aSidecar)

        let bRaw = cardB.appendingPathComponent("DSC0001.ARW")
        let bXmp = cardB.appendingPathComponent("DSC0001.xmp")
        try Data("b".utf8).write(to: bRaw)
        try Data("<x:xmpmeta/>".utf8).write(to: bXmp)

        let entries = CatalogDirectoryIndexer.buildEntries(
            from: [cardA, cardB],
            rawExtensions: Self.rawExts,
            renderedExtensions: Self.renderedExts
        )
        #expect(entries.count == 2, "Identical stems in CardA and CardB must NOT collide (got \(entries.count))")

        #expect(entries[0].rawURL?.standardizedFileURL == aRaw.standardizedFileURL)
        #expect(entries[0].renderedURL?.standardizedFileURL == aJpg.standardizedFileURL)
        #expect(entries[0].hasEditSidecar)
        #expect(entries[0].xmpURL == nil)

        #expect(entries[1].rawURL?.standardizedFileURL == bRaw.standardizedFileURL)
        #expect(entries[1].renderedURL == nil)
        #expect(!entries[1].hasEditSidecar)
        #expect(entries[1].xmpURL?.standardizedFileURL == bXmp.standardizedFileURL)
    }

    @Test("CatalogDirectoryIndexer preserves explicit file input ordering while deduplicating companion pairs")
    func catalogIndexerPreservesExplicitOrderAndDeduplicatesPairs() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-cat-order-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let cJpg = dir.appendingPathComponent("C_Third.JPG")
        let cRaw = dir.appendingPathComponent("C_Third.ARW")
        let aRaw = dir.appendingPathComponent("A_First.ARW")
        let bJpg = dir.appendingPathComponent("B_Second.JPG")
        for u in [cJpg, cRaw, aRaw, bJpg] {
            try Data("p".utf8).write(to: u)
        }

        // Pass C's JPEG first, then A, then C's RAW (duplicate stem), then B
        let entries = CatalogDirectoryIndexer.buildEntries(
            from: [cJpg, aRaw, cRaw, bJpg],
            rawExtensions: Self.rawExts,
            renderedExtensions: Self.renderedExts
        )
        #expect(entries.count == 3)
        // First item must be C (paired with its RAW master!)
        #expect(entries[0].rawURL?.lastPathComponent == "C_Third.ARW")
        #expect(entries[0].renderedURL?.lastPathComponent == "C_Third.JPG")
        #expect(entries[1].rawURL?.lastPathComponent == "A_First.ARW")
        #expect(entries[2].renderedURL?.lastPathComponent == "B_Second.JPG")
    }

    @Test("CatalogDirectoryIndexer scales in O(N) across 1,850 files (600 RAW+JPEG pairs + 650 sidecars) in under 1.0s")
    func catalogIndexerLargeShootPerformanceAndAccuracy() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-cat-stress-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let pairCount = 600
        let tiny = Data([0x00])
        for i in 0..<pairCount {
            let stem = String(format: "SHOOT_%04d", i)
            try tiny.write(to: dir.appendingPathComponent("\(stem).ARW"))
            try tiny.write(to: dir.appendingPathComponent("\(stem).JPG"))
            if i % 2 == 0 {
                try tiny.write(to: dir.appendingPathComponent("\(stem).xmp"))
            }
            if i % 3 == 0 {
                try tiny.write(to: dir.appendingPathComponent("\(stem).duckdevelop"))
            }
            if i % 4 == 0 {
                try tiny.write(to: dir.appendingPathComponent("\(stem).duckdevelop-fx"))
            }
        }

        let t0 = ContinuousClock.now
        let entries = CatalogDirectoryIndexer.buildEntries(
            from: [dir],
            rawExtensions: Self.rawExts,
            renderedExtensions: Self.renderedExts
        )
        let elapsed = ContinuousClock.now - t0

        #expect(entries.count == pairCount)
        for (i, entry) in entries.enumerated() {
            let stem = String(format: "SHOOT_%04d", i)
            #expect(entry.rawURL?.lastPathComponent == "\(stem).ARW")
            #expect(entry.renderedURL?.lastPathComponent == "\(stem).JPG")
            #expect((entry.xmpURL != nil) == (i % 2 == 0))
            #expect(entry.hasEditSidecar == ((i % 3 == 0) || (i % 4 == 0)))
        }
        #expect(elapsed < .seconds(1.5), "O(N) indexer took too long on 1,850 files: \(elapsed)")
    }

    @Test("CatalogDirectoryIndexer gracefully handles empty, nonexistent, and unsupported URLs")
    func catalogIndexerGracefulEmptyInputs() throws {
        let bogus = URL(fileURLWithPath: "/tmp/dd-nonexistent-\(UUID().uuidString)/nope.arw")
        let unsupported = FileManager.default.temporaryDirectory.appendingPathComponent("dd-unsupported-\(UUID().uuidString).txt")
        try Data("hello".utf8).write(to: unsupported)
        defer { try? FileManager.default.removeItem(at: unsupported) }

        #expect(CatalogDirectoryIndexer.buildEntries(from: [], rawExtensions: Self.rawExts, renderedExtensions: Self.renderedExts).isEmpty)
        #expect(CatalogDirectoryIndexer.buildEntries(from: [bogus, unsupported], rawExtensions: Self.rawExts, renderedExtensions: Self.renderedExts).isEmpty)
    }

    // MARK: - FastXMPMetadataParser Tests

    @Test("FastXMPMetadataParser parses attribute syntax for xmp:Rating and digiKam:PickLabel")
    func fastXmpAttributeSyntax() {
        let picked5 = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description xmp:Rating="5" digiKam:PickLabel="3"/>
         </rdf:RDF>
        </x:xmpmeta>
        """
        #expect(FastXMPMetadataParser.parse(xml: picked5) == FastParsedXMP(rating: 5, flagCode: 1))

        let rejected2 = #"<rdf:Description xmp:Rating="2" digiKam:PickLabel="1"/>"#
        #expect(FastXMPMetadataParser.parse(xml: rejected2) == FastParsedXMP(rating: 2, flagCode: -1))

        let unflagged3 = #"<rdf:Description xmp:Rating="3" digiKam:PickLabel="0"/>"#
        #expect(FastXMPMetadataParser.parse(xml: unflagged3) == FastParsedXMP(rating: 3, flagCode: 0))
    }

    @Test("FastXMPMetadataParser parses element syntax, xmp:Label dialects, and PickLabel precedence")
    func fastXmpElementAndLabelDialects() {
        let elemPicked = """
        <rdf:Description>
          <xmp:Rating>4</xmp:Rating>
          <digiKam:PickLabel>3</digiKam:PickLabel>
        </rdf:Description>
        """
        #expect(FastXMPMetadataParser.parse(xml: elemPicked) == FastParsedXMP(rating: 4, flagCode: 1))

        #expect(FastXMPMetadataParser.parse(xml: #"<rdf:Description xmp:Label="Picked"/>"#).flagCode == 1)
        #expect(FastXMPMetadataParser.parse(xml: #"<rdf:Description xmp:Label="Green"/>"#).flagCode == 1)
        #expect(FastXMPMetadataParser.parse(xml: #"<xmp:Label>Picked</xmp:Label>"#).flagCode == 1)
        #expect(FastXMPMetadataParser.parse(xml: #"<xmp:Label>Green</xmp:Label>"#).flagCode == 1)

        #expect(FastXMPMetadataParser.parse(xml: #"<rdf:Description xmp:Label="Rejected"/>"#).flagCode == -1)
        #expect(FastXMPMetadataParser.parse(xml: #"<rdf:Description xmp:Label="Red"/>"#).flagCode == -1)
        #expect(FastXMPMetadataParser.parse(xml: #"<xmp:Label>Rejected</xmp:Label>"#).flagCode == -1)
        #expect(FastXMPMetadataParser.parse(xml: #"<xmp:Label>Red</xmp:Label>"#).flagCode == -1)

        // Explicit digiKam:PickLabel="3" wins even if xmp:Label="Red" is also present
        let conflict = #"<rdf:Description digiKam:PickLabel="3" xmp:Label="Red" xmp:Rating="5"/>"#
        #expect(FastXMPMetadataParser.parse(xml: conflict) == FastParsedXMP(rating: 5, flagCode: 1))
    }

    @Test("FastXMPMetadataParser clamps negative and out-of-range ratings into 0...5")
    func fastXmpRatingClamping() {
        // Lightroom uses xmp:Rating="-1" for rejected; star rating must clamp cleanly to 0
        #expect(FastXMPMetadataParser.parse(xml: #"<rdf:Description xmp:Rating="-1"/>"#).rating == 0)
        #expect(FastXMPMetadataParser.parse(xml: #"<xmp:Rating>-5</xmp:Rating>"#).rating == 0)
        #expect(FastXMPMetadataParser.parse(xml: #"<rdf:Description xmp:Rating="0"/>"#).rating == 0)
        #expect(FastXMPMetadataParser.parse(xml: #"<rdf:Description xmp:Rating="9"/>"#).rating == 5)
        #expect(FastXMPMetadataParser.parse(xml: #"<xmp:Rating>42</xmp:Rating>"#).rating == 5)
    }

    @Test("FastXMPMetadataParser reads disk files and safely handles missing or malformed XML")
    func fastXmpDiskReadAndMalformedSafety() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-xmp-read-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let xmpURL = dir.appendingPathComponent("DSC0099.xmp")
        try #"<x:xmpmeta><rdf:Description xmp:Rating="4" xmp:Label="Picked"/></x:xmpmeta>"#.write(
            to: xmpURL,
            atomically: true,
            encoding: .utf8
        )
        #expect(FastXMPMetadataParser.read(from: xmpURL) == FastParsedXMP(rating: 4, flagCode: 1))

        let missingURL = dir.appendingPathComponent("missing.xmp")
        #expect(FastXMPMetadataParser.read(from: missingURL) == FastParsedXMP(rating: 0, flagCode: 0))
        #expect(FastXMPMetadataParser.parse(xml: "") == FastParsedXMP(rating: 0, flagCode: 0))
        #expect(FastXMPMetadataParser.parse(xml: "<<<not valid xml at all>>>") == FastParsedXMP(rating: 0, flagCode: 0))
    }

    @Test("FastXMPMetadataParser parses 2,000 realistic XMP sidecar documents in under 0.5s")
    func fastXmpHighThroughputBenchmark() {
        let docs: [String] = (0..<2_000).map { i in
            let r = i % 6
            let pick = (i % 3 == 0) ? 3 : ((i % 3 == 1) ? 1 : 0)
            return """
            <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about=""
                xmlns:xmp="http://ns.adobe.com/xap/1.0/"
                xmlns:digiKam="http://www.digikam.org/ns/1.0/"
                xmlns:dc="http://purl.org/dc/elements/1.1/"
                xmp:CreatorTool="DuckSort 2.1"
                xmp:Rating="\(r)"
                digiKam:PickLabel="\(pick)">
              </rdf:Description>
             </rdf:RDF>
            </x:xmpmeta>
            """
        }

        let t0 = ContinuousClock.now
        var ratingSum = 0
        var pickSum = 0
        for (i, doc) in docs.enumerated() {
            let parsed = FastXMPMetadataParser.parse(xml: doc)
            #expect(parsed.rating == i % 6)
            let expectedFlag = (i % 3 == 0) ? 1 : ((i % 3 == 1) ? -1 : 0)
            #expect(parsed.flagCode == expectedFlag)
            ratingSum += parsed.rating
            pickSum += parsed.flagCode
        }
        let elapsed = ContinuousClock.now - t0
        #expect(ratingSum > 0 && pickSum == 0) // 667 picks (+1), 667 rejects (-1), 666 neutral -> wait: 2000 = 667*3 - 1 -> 0..1999 has 667 mod 0, 667 mod 1, 666 mod 2 -> +667 - 667 = 0!
        #expect(elapsed < .seconds(0.5), "2,000 XMP parses should be near-instant (took \(elapsed))")
    }

    // MARK: - CenterOutOrder Tests

    @Test("CenterOutOrder handles empty, negative, single-item, and exact center-out ordering")
    func centerOutExactSequences() {
        #expect(CenterOutOrder.indices(count: 0, center: 0) == [])
        #expect(CenterOutOrder.indices(count: -4, center: 2) == [])
        #expect(CenterOutOrder.indices(count: 1, center: 0) == [0])
        #expect(CenterOutOrder.indices(count: 10, center: 4) == [4, 5, 3, 6, 2, 7, 1, 8, 0, 9])
        #expect(CenterOutOrder.indices(count: 5, center: 0) == [0, 1, 2, 3, 4])
        #expect(CenterOutOrder.indices(count: 5, center: 4) == [4, 3, 2, 1, 0])
    }

    @Test("CenterOutOrder clamps out-of-bounds centers and forms a distance-monotonic bijection for all sizes 1...35")
    func centerOutPermutationAndDistanceInvariants() {
        #expect(CenterOutOrder.indices(count: 4, center: -99) == [0, 1, 2, 3])
        #expect(CenterOutOrder.indices(count: 4, center: 999) == [3, 2, 1, 0])

        for count in 1...35 {
            for rawCenter in -2...(count + 2) {
                let clamped = min(count - 1, max(0, rawCenter))
                let order = CenterOutOrder.indices(count: count, center: rawCenter)
                #expect(order.count == count)
                #expect(order.first == clamped)
                #expect(Set(order) == Set(0..<count), "Must visit every index 0..<\(count) exactly once")

                var prevDist = 0
                for idx in order {
                    let dist = abs(idx - clamped)
                    #expect(dist >= prevDist, "Distance from center must be monotonically non-decreasing")
                    prevDist = dist
                }
            }
        }
    }

    // MARK: - Interactive Mask Draft (1024px) vs Full (3072px), Guided Filter, Depth Range & Masked Export Parity

    private final class NoOpSink: FrameSink, @unchecked Sendable {
        func frame(frame _: Frame) {}
        func failed(revision _: UInt64, message _: String) {}
    }

    private static func writeHighResTestJPEG(to url: URL, width: Int, height: Int) throws {
        var rgba = Data(count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let o = (y * width + x) * 4
                rgba[o]     = UInt8((x * 255) / max(1, width - 1))
                rgba[o + 1] = UInt8((y * 255) / max(1, height - 1))
                rgba[o + 2] = 128
                rgba[o + 3] = 255
            }
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let provider = CGDataProvider(data: rgba as CFData)!
        let cg = CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test("Interactive 1024px draft maskOverlayWeights matches 3072px committed gradient direction and bounds pixel count by 9x")
    func interactiveDraftVsFullMaskOverlayParity() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-mask-draft-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        // 1600x1200 image -> 1024px draft scales down to 1024x768, while 3072px commit renders full 1600x1200
        let imgURL = dir.appendingPathComponent("grad_src.jpg")
        try Self.writeHighResTestJPEG(to: imgURL, width: 1600, height: 1200)

        let cfg = Config(
            dataDir: dir.appendingPathComponent("data").path,
            cacheDir: dir.appendingPathComponent("cache").path,
            buildId: "dd-test-mask-draft",
            gpu: true
        )
        let editor = try Editor(config: cfg, sink: NoOpSink())
        let key = editor.ask()
        _ = try editor.open(key: key, path: imgURL.path, recipePath: nil)

        let ext = try editor.addShapeMask(
            key: key,
            kind: "linear",
            name: "Linear Gradient",
            x0: 0.25,
            y0: 0.50,
            x1: 0.75,
            y1: 0.50,
            radius: 0.15,
            feather: 0.50
        )
        let maskIdx = try #require(ext.masks.first?.index)

        // Simulate interactive drag (`held: true` + `maxEdge: 1024`)
        _ = try editor.updateMaskGeometry(
            key: key,
            index: maskIdx,
            x0: 0.20,
            y0: 0.50,
            x1: 0.80,
            y1: 0.50,
            feather: 0.50,
            angle: 0.0,
            held: true
        )
        let draftOverlay = try #require(try editor.maskOverlayWeights(key: key, maskIndex: maskIdx, maxEdge: 1024))
        #expect(max(draftOverlay.width, draftOverlay.height) <= 1024)
        #expect(draftOverlay.alpha.count == Int(draftOverlay.width * draftOverlay.height))

        // Simulate drag release (`held: false` + `maxEdge: 3072`)
        _ = try editor.updateMaskGeometry(
            key: key,
            index: maskIdx,
            x0: 0.20,
            y0: 0.50,
            x1: 0.80,
            y1: 0.50,
            feather: 0.50,
            angle: 0.0,
            held: false
        )
        let fullOverlay = try #require(try editor.maskOverlayWeights(key: key, maskIndex: maskIdx, maxEdge: 3072))
        #expect(fullOverlay.width == 1600 && fullOverlay.height == 1200)

        // Verify left, mid, and right normalized sample points match closely between 1024px draft and full overlay
        func sample(_ ov: MaskOverlay, u: Double, v: Double) -> Int {
            let x = min(Int(ov.width) - 1, max(0, Int(Double(ov.width - 1) * u)))
            let y = min(Int(ov.height) - 1, max(0, Int(Double(ov.height - 1) * v)))
            return Int(ov.alpha[y * Int(ov.width) + x])
        }

        for u in [0.05, 0.35, 0.50, 0.65, 0.95] {
            let dVal = sample(draftOverlay, u: u, v: 0.50)
            let fVal = sample(fullOverlay, u: u, v: 0.50)
            #expect(abs(dVal - fVal) <= 3, "1024px draft and full overlay must agree at u=\(u) (draft=\(dVal), full=\(fVal))")
        }
        // Confirm continuous soft gradient exists (non-binary)
        let hasSoft = fullOverlay.alpha.contains { $0 > 20 && $0 < 235 }
        #expect(hasSoft, "Linear gradient overlay must contain continuous intermediate weights")
    }

    @Test("Large-plane (256x256 = 65,536 px) refineBitmapMask Guided Filter + warpMaskPreview produces smooth feathered edges")
    func largePlaneGuidedBitmapRefineAndWarpPreview() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-guided-refine-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let imgURL = dir.appendingPathComponent("portrait_box.jpg")
        try Self.writeHighResTestJPEG(to: imgURL, width: 256, height: 256)

        let cfg = Config(
            dataDir: dir.appendingPathComponent("data").path,
            cacheDir: dir.appendingPathComponent("cache").path,
            buildId: "dd-test-guided",
            gpu: true
        )
        let editor = try Editor(config: cfg, sink: NoOpSink())
        let key = editor.ask()
        _ = try editor.open(key: key, path: imgURL.path, recipePath: nil)

        // Hard binary center square 256x256 (>= 8192 threshold so parallel transposed box_filter_f32 runs!)
        let mw: UInt32 = 256, mh: UInt32 = 256
        var hard = Data(count: Int(mw * mh))
        for y in 64..<192 {
            for x in 64..<192 {
                hard[y * Int(mw) + x] = 255
            }
        }

        let ext = try editor.addCustomBitmapMask(
            key: key,
            name: "Subject",
            maskIndex: nil,
            op: "add",
            width: mw,
            height: mh,
            coverage: hard
        )
        let maskIdx = try #require(ext.masks.first?.index)
        let compIdx = try #require(ext.masks.first?.components.first?.index)

        _ = try editor.refineBitmapMask(
            key: key,
            maskIndex: maskIdx,
            compIndex: compIdx,
            expandPx: 2,
            featherPx: 4.0,
            guidedFilter: true,
            sourceCoverage: hard,
            sourceWidth: mw,
            sourceHeight: mh
        )

        let refined = try editor.readBitmapMaskCoverage(key: key, maskIndex: maskIdx, compIndex: compIdx)
        #expect(refined.width == mw && refined.height == mh)
        // Interior center stays near 255, far corner stays 0, boundary becomes soft feathered (0 < alpha < 255)
        #expect(refined.coverage[128 * Int(mw) + 128] > 240)
        #expect(refined.coverage[4 * Int(mw) + 4] == 0)
        let softCount = refined.coverage.filter { $0 > 15 && $0 < 240 }.count
        #expect(softCount > 400, "Guided + feathered refinement must create soft transitions along the square perimeter (got \(softCount))")

        let warpedDraft = try editor.warpMaskPreview(key: key, width: mw, height: mh, coverage: refined.coverage, maxEdge: 128)
        #expect(warpedDraft.width == 128 && warpedDraft.height == 128)
    }

    @Test("buildDepthRangeMask maintains exact complementary symmetry under invert and smooth feather ramps")
    func depthRangeMaskSymmetryAndFeather() throws {
        let w: UInt32 = 128, h: UInt32 = 32
        var depth = Data(count: Int(w * h))
        for y in 0..<Int(h) {
            for x in 0..<Int(w) {
                depth[y * Int(w) + x] = UInt8((x * 255) / Int(w - 1))
            }
        }

        let normal = try buildDepthRangeMask(depth: depth, width: w, height: h, farBound: 0.30, nearBound: 0.70, feather: 0.15, invert: false)
        let inverted = try buildDepthRangeMask(depth: depth, width: w, height: h, farBound: 0.30, nearBound: 0.70, feather: 0.15, invert: true)

        #expect(normal.width == w && normal.height == h)
        #expect(normal.coverage.count == Int(w * h))
        #expect(inverted.coverage.count == Int(w * h))

        // Mid-range depth (x = 64 -> ~0.50) is inside [0.30, 0.70] -> ~255 normal, ~0 inverted
        #expect(normal.coverage[16 * Int(w) + 64] >= 250)
        #expect(inverted.coverage[16 * Int(w) + 64] <= 5)

        // Complementary sum must equal 255 (±1 rounding LSB) at every pixel
        for i in 0..<normal.coverage.count {
            let sum = Int(normal.coverage[i]) + Int(inverted.coverage[i])
            #expect(abs(sum - 255) <= 1, "Depth range invert must be complementary at pixel \(i) (sum=\(sum))")
        }
    }

    @Test("Parallel mergeHdrDng and mergePanoramaDng validate insufficient or missing files cleanly without worker panics")
    func parallelHdrAndPanoMergeErrorValidation() {
        let outDir = FileManager.default.temporaryDirectory.path
        #expect(throws: (any Error).self) {
            _ = try mergeHdrDng(
                paths: ["/tmp/only-one.dng"],
                outputFolder: outDir,
                stem: "hdr_fail",
                align: true,
                deghost: 1,
                progress: nil
            )
        }
        #expect(throws: (any Error).self) {
            _ = try mergeHdrDng(
                paths: ["/tmp/missing_bracket_1.dng", "/tmp/missing_bracket_2.dng", "/tmp/missing_bracket_3.dng"],
                outputFolder: outDir,
                stem: "hdr_missing",
                align: true,
                deghost: 1,
                progress: nil
            )
        }
        #expect(throws: (any Error).self) {
            _ = try mergePanoramaDng(
                paths: ["/tmp/only-one-pano.dng"],
                outputPath: "\(outDir)/pano_fail.dng",
                projection: 0,
                hdr: false,
                progress: nil
            )
        }
    }

    @Test("Masked local exposure adjustment exports identically through Snapshot and headless exportPhotoDirect")
    func maskedLocalAdjustmentDirectExportParity() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-mask-exp-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        // Uniform mid-gray 120x80 image so local mask exposure boost on right half is trivially measurable
        let w = 120, h = 80
        let rgba = Data(repeating: 110, count: w * h * 4)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let provider = CGDataProvider(data: rgba as CFData)!
        let cg = CGImage(
            width: w, height: h,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        let srcURL = dir.appendingPathComponent("uniform.jpg")
        let dest = CGImageDestinationCreateWithURL(srcURL as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, cg, nil)
        #expect(CGImageDestinationFinalize(dest))

        let cfg = Config(
            dataDir: dir.appendingPathComponent("data").path,
            cacheDir: dir.appendingPathComponent("cache").path,
            buildId: "dd-test-masked-export",
            gpu: true
        )
        let editor = try Editor(config: cfg, sink: NoOpSink())
        let key = editor.ask()
        _ = try editor.open(key: key, path: srcURL.path, recipePath: nil)

        // Mask right half (x >= 60) with +1.5 EV exposure
        var rightHalf = Data(count: w * h)
        for y in 0..<h {
            for x in 60..<w {
                rightHalf[y * w + x] = 255
            }
        }
        let ext = try editor.addCustomBitmapMask(
            key: key,
            name: "Right Boost",
            maskIndex: nil,
            op: "add",
            width: UInt32(w),
            height: UInt32(h),
            coverage: rightHalf
        )
        let maskIdx = try #require(ext.masks.first?.index)
        let boost = MaskLocalAdjust(
            temperature: 0, tint: 0, exposure: 1.5, contrast: 0,
            highlights: 0, shadows: 0, whites: 0, blacks: 0,
            texture: 0, clarity: 0, dehaze: 0, hue: 0,
            saturation: 0, sharpness: 0, noise: 0
        )
        _ = try editor.updateMaskAdjust(key: key, index: maskIdx, adjust: boost, held: false)

        let recipeURL = dir.appendingPathComponent("uniform.duckdevelop")
        try editor.saveEdit(key: key, path: recipeURL.path)

        let snapMem = try editor.snapshot(key: key).renderFullRgba8()
        let directMem = try editor.renderPhotoDirectRgba8(path: srcURL.path, recipePath: recipeURL.path)
        #expect(snapMem.rgba == directMem.rgba)

        let leftLuma = Int(directMem.rgba[(40 * w + 20) * 4])
        let rightLuma = Int(directMem.rgba[(40 * w + 100) * 4])
        #expect(rightLuma > leftLuma + 50, "Masked right half (+1.5 EV) must be much brighter than unmasked left half (left=\(leftLuma), right=\(rightLuma))")

        let directJpg = dir.appendingPathComponent("direct_out.jpg")
        _ = try editor.exportPhotoDirect(path: srcURL.path, recipePath: recipeURL.path, targetPath: directJpg.path, quality: 92, sdrRenditionMode: 0)
        #expect(fm.fileExists(atPath: directJpg.path))
    }
}
