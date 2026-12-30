//
//  FilmstripThumbnailLoaderTests.swift
//  DuckDevelopTests
//
//  Regression tests for blank/all-zero embedded thumbnails (such as Fujifilm X-H2S
//  10-bit .HIF files under ImageIO's IfAbsent: false path).
//

import CoreGraphics
import DuckDevelopCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@Suite("Filmstrip Thumbnail Loader Tests")
struct FilmstripThumbnailLoaderTests {

    private static func makeSolidCG(
        width: Int,
        height: Int,
        r: UInt8,
        g: UInt8,
        b: UInt8,
        a: UInt8 = 255
    ) -> CGImage {
        var px = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: px.count, by: 4) {
            px[i] = r
            px[i + 1] = g
            px[i + 2] = b
            px[i + 3] = a
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: &px,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return ctx.makeImage()!
    }

    private static func encodeJPEG(_ cg: CGImage, embedThumbnail: Bool) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        let opts: [CFString: Any] = embedThumbnail ? [kCGImageDestinationEmbedThumbnail: true] : [:]
        CGImageDestinationAddImage(dest, cg, opts as CFDictionary)
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    private static func extractAPP1(_ data: Data) -> Data? {
        var i = 2
        while i + 4 <= data.count {
            guard data[i] == 0xFF else { break }
            let marker = data[i + 1]
            if marker == 0xDA { break }
            let len = Int(data[i + 2]) << 8 | Int(data[i + 3])
            guard i + 2 + len <= data.count else { break }
            if marker == 0xE1 { return Data(data[i ..< (i + 2 + len)]) }
            i += 2 + len
        }
        return nil
    }

    /// Creates a real JPEG file whose primary image is bright green `(40, 220, 80)` while
    /// its embedded EXIF APP1 thumbnail is pure black `(0, 0, 0)` — reproducing the exact
    /// Apple ImageIO behavior seen on Fujifilm 10-bit `.HIF` files.
    private static func writeJPEGWithBlankEmbeddedThumbnail(to url: URL) throws {
        let blackWithThumb = encodeJPEG(makeSolidCG(width: 1200, height: 800, r: 0, g: 0, b: 0), embedThumbnail: true)
        let brightNoThumb = encodeJPEG(makeSolidCG(width: 1200, height: 800, r: 40, g: 220, b: 80), embedThumbnail: false)
        let app1 = try #require(extractAPP1(blackWithThumb))

        var combined = Data([0xFF, 0xD8])
        combined.append(app1)
        combined.append(brightNoThumb.dropFirst(2))
        try combined.write(to: url)
    }

    private static func maxRGBChannel(of cg: CGImage) -> (r: UInt8, g: UInt8, b: UInt8) {
        let w = cg.width
        let h = cg.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        )!
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var maxR: UInt8 = 0
        var maxG: UInt8 = 0
        var maxB: UInt8 = 0
        for i in stride(from: 0, to: buf.count, by: 4) {
            if buf[i] > maxR { maxR = buf[i] }
            if buf[i + 1] > maxG { maxG = buf[i + 1] }
            if buf[i + 2] > maxB { maxB = buf[i + 2] }
        }
        return (maxR, maxG, maxB)
    }

    @Test("isVisuallyBlank detects all-black images and preserves dim non-black night photos")
    func detectsBlankVsDimImages() {
        let allZero = Self.makeSolidCG(width: 64, height: 48, r: 0, g: 0, b: 0, a: 0)
        let opaqueBlack = Self.makeSolidCG(width: 64, height: 48, r: 0, g: 0, b: 0, a: 255)
        let quantizedBlack = Self.makeSolidCG(width: 64, height: 48, r: 1, g: 0, b: 1, a: 255)

        #expect(FilmstripThumbnailLoader.isVisuallyBlank(allZero))
        #expect(FilmstripThumbnailLoader.isVisuallyBlank(opaqueBlack))
        #expect(FilmstripThumbnailLoader.isVisuallyBlank(quantizedBlack))

        // Night/astro image: black sky with a single dim pixel (12, 12, 12)
        var px = [UInt8](repeating: 0, count: 64 * 48 * 4)
        for i in stride(from: 3, to: px.count, by: 4) { px[i] = 255 }
        let starOffset = (20 * 64 + 30) * 4
        px[starOffset] = 12
        px[starOffset + 1] = 12
        px[starOffset + 2] = 12
        let ctx = CGContext(
            data: &px,
            width: 64,
            height: 48,
            bitsPerComponent: 8,
            bytesPerRow: 64 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        let nightSky = ctx.makeImage()!
        #expect(!FilmstripThumbnailLoader.isVisuallyBlank(nightSky))
    }

    @Test("Standalone photo with blank embedded thumbnail falls back to decoding primary image")
    func standaloneBlankEmbeddedThumbnailFallsBackToPrimary() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-thumb-standalone-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("DSCF0400.jpg")
        try Self.writeJPEGWithBlankEmbeddedThumbnail(to: fileURL)

        let thumb = try #require(
            FilmstripThumbnailLoader.makeThumbnailCG(primaryURL: fileURL, fallbackURL: nil, maxPixel: 140)
        )
        let channels = Self.maxRGBChannel(of: thumb)
        #expect(channels.g > 180, "Expected decoded green primary image, got RGB=(\(channels.r),\(channels.g),\(channels.b))")
    }

    @Test("Paired photo with blank primary embedded thumbnail uses fast non-blank fallback preview")
    func pairedBlankEmbeddedThumbnailUsesFallbackPreview() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-thumb-paired-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let primaryURL = dir.appendingPathComponent("DSCF0400.hif.jpg")
        let fallbackURL = dir.appendingPathComponent("DSCF0400.raf.jpg")
        try Self.writeJPEGWithBlankEmbeddedThumbnail(to: primaryURL)
        try Self.encodeJPEG(
            Self.makeSolidCG(width: 1200, height: 800, r: 30, g: 90, b: 230),
            embedThumbnail: true
        ).write(to: fallbackURL)

        let thumb = try #require(
            FilmstripThumbnailLoader.makeThumbnailCG(primaryURL: primaryURL, fallbackURL: fallbackURL, maxPixel: 140)
        )
        let channels = Self.maxRGBChannel(of: thumb)
        #expect(channels.b > 180, "Expected fast blue fallback embedded preview, got RGB=(\(channels.r),\(channels.g),\(channels.b))")
    }

    @Test("Genuinely all-black lens-cap photo still returns a valid thumbnail")
    func genuinelyBlackPhotoStillReturnsThumbnail() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-thumb-lenscap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let blackURL = dir.appendingPathComponent("LENSCAP.jpg")
        try Self.encodeJPEG(
            Self.makeSolidCG(width: 600, height: 400, r: 0, g: 0, b: 0),
            embedThumbnail: true
        ).write(to: blackURL)

        let thumb = try #require(
            FilmstripThumbnailLoader.makeThumbnailCG(primaryURL: blackURL, fallbackURL: nil, maxPixel: 140)
        )
        #expect(thumb.width > 0 && thumb.height > 0)
    }
}
