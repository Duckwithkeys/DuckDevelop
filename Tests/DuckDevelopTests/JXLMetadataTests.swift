//
//  JXLMetadataTests.swift
//  DuckDevelopTests
//
//  Verifies that post-pass JXL exports wrapped with JXLContainer preserve EXIF
//  (Make, Model, dimensions) and XMP metadata and decode cleanly via macOS ImageIO.
//

import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import DuckDevelopBinding
@testable import DuckDevelopCore

@Suite("JXL post-pass metadata preservation")
struct JXLMetadataTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuckDevelopJXL-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Wrapped JXL preserves EXIF Make/Model and XMP and decodes via ImageIO")
    func wrappedJXLPreservesExifAndXmp() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let width = 16
        let height = 12
        var rgba = Data(count: width * height * 4)
        rgba.withUnsafeMutableBytes { buf in
            let ptr = buf.bindMemory(to: UInt8.self)
            for y in 0..<height {
                for x in 0..<width {
                    let i = (y * width + x) * 4
                    ptr[i] = UInt8((x * 16) & 0xFF)
                    ptr[i + 1] = UInt8((y * 20) & 0xFF)
                    ptr[i + 2] = 128
                    ptr[i + 3] = 255
                }
            }
        }

        let rawJXL = dir.appendingPathComponent("raw.jxl")
        try encodeRgba8Jxl(
            rgba: rgba,
            width: UInt32(width),
            height: UInt32(height),
            path: rawJXL.path,
            quality: 90
        )
        let codestream = try Data(contentsOf: rawJXL)

        let props: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "FUJIFILM",
                kCGImagePropertyTIFFModel: "X-T5",
            ] as [CFString: Any],
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifPixelXDimension: width,
                kCGImagePropertyExifPixelYDimension: height,
                kCGImagePropertyExifFNumber: 2.8,
            ] as [CFString: Any],
        ]
        let sampleXMP = Data("""
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="4"/>
         </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """.utf8)

        let serialized = JXLContainer.serializeMetadata(properties: props)
        let exifBytes = try #require(serialized.exif)
        let wrapped = JXLContainer.wrap(codestream: codestream, exif: exifBytes, xmp: sampleXMP)
        #expect(wrapped.starts(with: JXLContainer.signatureBox))

        let outJXL = dir.appendingPathComponent("with-meta.jxl")
        try wrapped.write(to: outJXL)

        let src = try #require(CGImageSourceCreateWithURL(outJXL as CFURL, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        #expect(decoded.width == width)
        #expect(decoded.height == height)

        let readProps = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
        let tiff = try #require(readProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        #expect(tiff[kCGImagePropertyTIFFMake] as? String == "FUJIFILM")
        #expect(tiff[kCGImagePropertyTIFFModel] as? String == "X-T5")

        let readMeta = try #require(CGImageSourceCopyMetadataAtIndex(src, 0, nil))
        let rating = CGImageMetadataCopyStringValueWithPath(readMeta, nil, "xmp:Rating" as CFString) as String?
        #expect(rating == "4")
    }

    @Test("JXLContainer leaves codestream unchanged when no metadata is provided")
    func wrapNoMetadataIsNoOp() {
        let fakeCodestream = Data([0xFF, 0x0A, 0x01, 0x02, 0x03])
        #expect(JXLContainer.wrap(codestream: fakeCodestream, exif: nil, xmp: nil) == fakeCodestream)
        #expect(JXLContainer.wrap(codestream: fakeCodestream, exif: Data(), xmp: Data()) == fakeCodestream)
    }
}
