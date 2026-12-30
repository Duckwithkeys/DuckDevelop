//
//  FilmstripThumbnailLoader.swift
//  DuckDevelopCore
//
//  Fast, blank-safe filmstrip thumbnail extraction for RAW, JPEG, and 10-bit HEIF/HIF files.
//  Guards against Apple ImageIO returning an all-zero/blank embedded thumbnail (e.g. Fujifilm
//  X-H2S 10-bit `.HIF` files under `IfAbsent: false`) by falling back to the paired RAW's
//  embedded preview or full-image thumbnail decode.
//

import CoreGraphics
import Foundation
import ImageIO

public enum FilmstripThumbnailLoader {
    /// Returns `true` when every pixel of `cgImage` has R, G, and B channels `<= 1`
    /// (covering both all-zero HEIF embedded thumbnails and JPEG YCbCr-quantized black
    /// thumbnails). Exits on the first non-black pixel in nanoseconds for normal photos.
    public static func isVisuallyBlank(_ cgImage: CGImage) -> Bool {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return true }

        let bytesPerRow = w * 4
        var buf = [UInt8](repeating: 0, count: bytesPerRow * h)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            return false
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        return buf.withUnsafeBufferPointer { ptr in
            let count = ptr.count
            var i = 0
            while i + 2 < count {
                if ptr[i] > 1 || ptr[i + 1] > 1 || ptr[i + 2] > 1 {
                    return false
                }
                i += 4
            }
            return true
        }
    }

    /// Extracts a display-ready filmstrip thumbnail for `primaryURL` (typically the paired
    /// JPEG/HEIF/HIF or standalone RAW), rejecting blank/all-zero embedded thumbnails:
    /// 1. Fast embedded preview from `primaryURL` (`IfAbsent: false`) if non-nil and non-blank.
    /// 2. If `primaryURL` returned a blank embedded thumbnail and a distinct `fallbackURL`
    ///    (e.g. paired `.RAF`) exists, fast embedded preview from `fallbackURL` if non-blank.
    /// 3. Primary-image thumbnail decode from `primaryURL` (`Always: true`).
    /// 4. Primary-image thumbnail decode from `fallbackURL` (`Always: true`) if `primaryURL` failed.
    public static func makeThumbnailCG(
        primaryURL: URL,
        fallbackURL: URL? = nil,
        maxPixel: Int
    ) -> CGImage? {
        let embeddedOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: false,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let alwaysOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]

        let primarySrc = CGImageSourceCreateWithURL(primaryURL as CFURL, nil)
        var primaryEmbeddedWasBlank = false
        if let primarySrc,
           let fast = CGImageSourceCreateThumbnailAtIndex(primarySrc, 0, embeddedOpts as CFDictionary) {
            if !isVisuallyBlank(fast) {
                return fast
            }
            primaryEmbeddedWasBlank = true
        }

        let distinctFallback = (fallbackURL != nil && fallbackURL != primaryURL) ? fallbackURL : nil
        let fallbackSrc = distinctFallback.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }

        if primaryEmbeddedWasBlank,
           let fallbackSrc,
           let fbFast = CGImageSourceCreateThumbnailAtIndex(fallbackSrc, 0, embeddedOpts as CFDictionary),
           !isVisuallyBlank(fbFast) {
            return fbFast
        }

        if let primarySrc,
           let decoded = CGImageSourceCreateThumbnailAtIndex(primarySrc, 0, alwaysOpts as CFDictionary) {
            return decoded
        }

        if let fallbackSrc {
            return CGImageSourceCreateThumbnailAtIndex(fallbackSrc, 0, alwaysOpts as CFDictionary)
        }
        return nil
    }
}
