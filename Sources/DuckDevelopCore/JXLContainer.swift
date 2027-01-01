//
//  JXLContainer.swift
//  DuckDevelopCore
//
//  Wraps a raw JPEG XL codestream (`0xFF 0x0A ...`) in an ISO/IEC 18181-2
//  container with `Exif` and `xml ` (XMP) boxes so post-pass JXL exports
//  preserve camera EXIF, GPS, TIFF, and XMP metadata.
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum JXLContainer {
    /// ISO/IEC 18181-2 JPEG XL container signature box (`00 00 00 0C 'J' 'X' 'L' ' ' 0D 0A 87 0A`).
    public static let signatureBox: [UInt8] = [
        0x00, 0x00, 0x00, 0x0C,
        0x4A, 0x58, 0x4C, 0x20,
        0x0D, 0x0A, 0x87, 0x0A,
    ]

    /// `ftyp` box declaring the `jxl ` brand.
    private static let ftypPayload: [UInt8] = [
        0x6A, 0x78, 0x6C, 0x20, // major brand: "jxl "
        0x00, 0x00, 0x00, 0x00, // minor version: 0
        0x6A, 0x78, 0x6C, 0x20, // compatible brand: "jxl "
    ]

    /// Wraps a naked JXL codestream in an ISO/IEC 18181-2 container with optional
    /// `Exif` (raw TIFF stream, without the 4-byte offset prefix) and `xml ` (UTF-8 XMP)
    /// boxes. If both `exif` and `xmp` are empty, or if `codestream` is already a JXL
    /// container, returns `codestream` unchanged.
    public static func wrap(
        codestream: Data,
        exif: Data? = nil,
        xmp: Data? = nil
    ) -> Data {
        let hasExif = (exif?.isEmpty == false)
        let hasXmp = (xmp?.isEmpty == false)
        guard hasExif || hasXmp else { return codestream }
        if codestream.starts(with: signatureBox) {
            return codestream
        }

        var out = Data()
        out.reserveCapacity(
            signatureBox.count + 20
                + (exif?.count ?? 0) + 16
                + (xmp?.count ?? 0) + 12
                + codestream.count + 16
        )
        out.append(contentsOf: signatureBox)
        appendBox(type: [0x66, 0x74, 0x79, 0x70], parts: [Data(ftypPayload)], to: &out) // "ftyp"
        if let exif, !exif.isEmpty {
            // ISO/IEC 18181-2 Exif box begins with a 4-byte big-endian offset to the TIFF header (0).
            let zeroOffset = Data([0x00, 0x00, 0x00, 0x00])
            appendBox(type: [0x45, 0x78, 0x69, 0x66], parts: [zeroOffset, exif], to: &out) // "Exif"
        }
        if let xmp, !xmp.isEmpty {
            appendBox(type: [0x78, 0x6D, 0x6C, 0x20], parts: [xmp], to: &out) // "xml "
        }
        appendBox(type: [0x6A, 0x78, 0x6C, 0x63], parts: [codestream], to: &out) // "jxlc"
        return out
    }

    private static func appendBox(type: [UInt8], parts: [Data], to out: inout Data) {
        let payloadLen = parts.reduce(0) { $0 + $1.count }
        let totalLen = 8 + payloadLen
        if totalLen <= Int(UInt32.max) {
            var sizeBE = UInt32(totalLen).bigEndian
            withUnsafeBytes(of: &sizeBE) { out.append(contentsOf: $0) }
            out.append(contentsOf: type)
        } else {
            var oneBE = UInt32(1).bigEndian
            var size64BE = UInt64(16 + payloadLen).bigEndian
            withUnsafeBytes(of: &oneBE) { out.append(contentsOf: $0) }
            out.append(contentsOf: type)
            withUnsafeBytes(of: &size64BE) { out.append(contentsOf: $0) }
        }
        for part in parts {
            out.append(part)
        }
    }

    /// Serializes an ImageIO metadata dictionary (TIFF/EXIF/GPS/IPTC) into a raw TIFF/EXIF
    /// byte stream suitable for a JXL `Exif` box, and extracts any XMP packet either from
    /// the serialized output or from `sourceURL` via `CGImageSourceCopyMetadataAtIndex`.
    public static func serializeMetadata(
        properties: [CFString: Any]?,
        sourceURL: URL? = nil
    ) -> (exif: Data?, xmp: Data?) {
        var exifData: Data? = nil
        var xmpData: Data? = nil

        if let properties, !properties.isEmpty {
            if let jpegData = encodePropertiesViaJPEG(properties) {
                let parsed = extractApp1Payloads(fromJPEG: jpegData)
                exifData = parsed.exif
                xmpData = parsed.xmp
            }
        }

        if xmpData == nil,
           let sourceURL,
           let src = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
           let cgMeta = CGImageSourceCopyMetadataAtIndex(src, 0, nil),
           let serializedXMP = CGImageMetadataCreateXMPData(cgMeta, nil) as Data?,
           !serializedXMP.isEmpty {
            xmpData = serializedXMP
        }

        return (exifData, xmpData)
    }

    /// Encodes a 1×1 sRGB image with `properties` into an in-memory JPEG so ImageIO builds
    /// a standards-compliant TIFF/EXIF APP1 segment for all TIFF, EXIF, and GPS keys.
    private static func encodePropertiesViaJPEG(_ properties: [CFString: Any]) -> Data? {
        var pixel: [UInt8] = [128, 128, 128, 255]
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cgImage = ctx.makeImage() else {
            return nil
        }

        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            outData as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }

        var opts = properties
        opts[kCGImageDestinationLossyCompressionQuality] = 0.5
        opts[kCGImagePropertyOrientation] = 1
        CGImageDestinationAddImage(dest, cgImage, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return outData as Data
    }

    /// Parses APP1 (`0xFFE1`) segments from a JPEG byte stream to extract the raw TIFF/EXIF
    /// payload (after `Exif\0\0`) and any XMP payload (after `http://ns.adobe.com/xap/1.0/\0`).
    static func extractApp1Payloads(fromJPEG data: Data) -> (exif: Data?, xmp: Data?) {
        let bytes = [UInt8](data)
        guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else {
            return (nil, nil)
        }

        let exifPrefix: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00] // "Exif\0\0"
        let xmpPrefix: [UInt8] = Array("http://ns.adobe.com/xap/1.0/\0".utf8)

        var exif: Data? = nil
        var xmp: Data? = nil
        var i = 2

        while i + 1 < bytes.count {
            if bytes[i] != 0xFF {
                i += 1
                continue
            }
            while i < bytes.count && bytes[i] == 0xFF {
                i += 1
            }
            guard i < bytes.count else { break }
            let marker = bytes[i]
            i += 1

            // Start of Scan (SOS) or End of Image (EOI): no more metadata segments follow.
            if marker == 0xDA || marker == 0xD9 {
                break
            }
            // Standalone markers without a length field (RST0..RST7, TEM).
            if (0xD0...0xD7).contains(marker) || marker == 0x01 {
                continue
            }

            guard i + 1 < bytes.count else { break }
            let segLen = (Int(bytes[i]) << 8) | Int(bytes[i + 1])
            guard segLen >= 2, i + segLen <= bytes.count else { break }

            if marker == 0xE1 {
                let payloadStart = i + 2
                let payloadEnd = i + segLen
                let payloadLen = payloadEnd - payloadStart
                if exif == nil,
                   payloadLen > exifPrefix.count,
                   bytes[payloadStart..<(payloadStart + exifPrefix.count)].elementsEqual(exifPrefix) {
                    exif = Data(bytes[(payloadStart + exifPrefix.count)..<payloadEnd])
                } else if xmp == nil,
                          payloadLen > xmpPrefix.count,
                          bytes[payloadStart..<(payloadStart + xmpPrefix.count)].elementsEqual(xmpPrefix) {
                    xmp = Data(bytes[(payloadStart + xmpPrefix.count)..<payloadEnd])
                }
            }

            i += segLen
        }

        return (exif, xmp)
    }
}
