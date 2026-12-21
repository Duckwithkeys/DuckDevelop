//
//  DevelopMath.swift
//  DuckDevelopCore
//
//  Pure, testable math & domain helpers shared by DuckDevelopApp and DuckDevelopTests.
//

import Foundation

public enum DevelopMath {
    public static let hslChannelNames = [
        "Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"
    ]

    /// Maps an sRGB color (0...1) to the nearest of the 8 HSL mixer channels (0=Red .. 7=Magenta).
    public static func hslChannelForRGB(r: Float, g: Float, b: Float) -> UInt8 {
        let rc = min(1, max(0, r))
        let gc = min(1, max(0, g))
        let bc = min(1, max(0, b))
        let mx = max(rc, max(gc, bc))
        let mn = min(rc, min(gc, bc))
        let d = mx - mn
        guard d > 0.01 else { return 0 }
        var hue: Float
        if mx == rc {
            hue = ((gc - bc) / d).truncatingRemainder(dividingBy: 6)
        } else if mx == gc {
            hue = (bc - rc) / d + 2
        } else {
            hue = (rc - gc) / d + 4
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        switch hue {
        case 0..<18, 340...360: return 0 // Red
        case 18..<45: return 1           // Orange
        case 45..<75: return 2           // Yellow
        case 75..<155: return 3          // Green
        case 155..<200: return 4         // Aqua
        case 200..<255: return 5         // Blue
        case 255..<295: return 6         // Purple
        default: return 7                // Magenta
        }
    }

    /// Computes a quantized TAT adjustment value in `-1...1` stepped to whole percentage points.
    public static func tatSteppedValue(start: Float, translationY: Double, fine: Bool) -> Float {
        let sensitivity = fine ? 640.0 : 320.0
        let delta = Float(-translationY / sensitivity)
        let clamped = min(1, max(-1, start + delta))
        return Float((clamped * 100).rounded()) / 100.0
    }

    /// Clamps a tone curve point to unit square `[0, 1] × [0, 1]`.
    public static func clampCurvePoint(x: Float, y: Float) -> (x: Float, y: Float) {
        (min(1, max(0, x)), min(1, max(0, y)))
    }

    /// Enforces a minimum 0.05 span for Luminance Range masks.
    public static func clampLuminanceRange(low: Float, high: Float) -> (low: Float, high: Float) {
        let l = min(0.95, max(0, low))
        let h = min(1, max(l + 0.05, high))
        return (l, h)
    }

    /// Linearly normalizes a value into slider position `0...1`.
    public static func normalizedPosition(value: Float, min minVal: Float, max maxVal: Float) -> Float {
        guard maxVal > minVal else { return 0 }
        return min(1, max(0, (value - minVal) / (maxVal - minVal)))
    }

    /// Maps a normalized slider position `0...1` back into `min...max`.
    public static func valueFromPosition(position: Float, min minVal: Float, max maxVal: Float) -> Float {
        let p = min(1, max(0, position))
        return minVal + p * (maxVal - minVal)
    }

    /// Returns the expected `.duckdevelop` sidecar URL for any photo URL.
    public static func sidecarURL(for photoURL: URL) -> URL {
        photoURL.deletingPathExtension().appendingPathExtension("duckdevelop")
    }
}

/// Before / After preview mode for comparing edited vs unedited frames.
public enum BeforeAfterMode: String, CaseIterable, Sendable {
    case off = "Off"
    case before = "Before"
    case split = "Split"

    public func next() -> BeforeAfterMode {
        switch self {
        case .off: return .before
        case .before: return .split
        case .split: return .off
        }
    }
}

// MARK: - AI Workflow Types & Pure Math

public enum SuperResolutionMode: String, CaseIterable, Identifiable, Sendable {
    case off = "Off"
    case x2 = "2×"
    case x4 = "4×"

    public var id: String { rawValue }
    public var scale: Int {
        switch self {
        case .off: return 1
        case .x2: return 2
        case .x4: return 4
        }
    }
}

public enum DebandLevel: String, CaseIterable, Identifiable, Sendable {
    case off = "Off"
    case low = "Low"
    case medium = "Medium"
    case high = "High"

    public var id: String { rawValue }

    /// Edge-preserving threshold in normalized `0...1` luminance space.
    public var threshold: Float {
        switch self {
        case .off: return 0
        case .low: return 0.016
        case .medium: return 0.028
        case .high: return 0.044
        }
    }

    /// Subtle ordered dither amplitude in normalized `0...1` space.
    public var ditherAmount: Float {
        switch self {
        case .off: return 0
        case .low: return 1.0 / 510.0
        case .medium: return 1.5 / 255.0
        case .high: return 2.5 / 255.0
        }
    }
}

public enum RepairMode: String, CaseIterable, Identifiable, Sendable {
    case aiRemove = "AI Remove (LaMa)"
    case clone = "Clone Stamp"

    public var id: String { rawValue }
}

public extension DevelopMath {
    /// Output pixel dimensions after applying a Super Resolution mode.
    static func superResolutionSize(width: Int, height: Int, mode: SuperResolutionMode) -> (width: Int, height: Int) {
        let s = max(1, mode.scale)
        return (max(0, width * s), max(0, height * s))
    }

    /// Splits `[0, length)` into overlapping tiles of up to `tileSize` with `overlap` margin.
    static func tileRanges(length: Int, tileSize: Int = 512, overlap: Int = 32) -> [Range<Int>] {
        guard length > 0 else { return [] }
        let size = max(16, tileSize)
        let ov = min(max(0, overlap), size / 4)
        if length <= size { return [0..<length] }
        let step = size - ov
        var ranges: [Range<Int>] = []
        var start = 0
        while start < length {
            let end = min(length, start + size)
            ranges.append(start..<end)
            if end == length { break }
            start += step
        }
        return ranges
    }

    /// Computes a clamped square context crop around a mask bounding box for LaMa inpainting.
    static func repairCropBox(
        maskMinX: Int, maskMinY: Int, maskMaxX: Int, maskMaxY: Int,
        imageWidth: Int, imageHeight: Int,
        targetSize: Int = 512, padding: Int = 96
    ) -> (x: Int, y: Int, width: Int, height: Int) {
        guard imageWidth > 0, imageHeight > 0 else { return (0, 0, 0, 0) }
        let cx = (maskMinX + maskMaxX) / 2
        let cy = (maskMinY + maskMaxY) / 2
        let neededW = (maskMaxX - maskMinX) + padding * 2
        let neededH = (maskMaxY - maskMinY) + padding * 2
        let side = min(max(imageWidth, imageHeight), max(targetSize, max(neededW, neededH)))
        let w = min(imageWidth, side)
        let h = min(imageHeight, side)
        let x = min(max(0, cx - w / 2), imageWidth - w)
        let y = min(max(0, cy - h / 2), imageHeight - h)
        return (x, y, w, h)
    }

    /// Normalized 4×4 Bayer ordered-dither threshold in `[-0.5, 0.5]`.
    static func bayer4x4(x: Int, y: Int) -> Float {
        let matrix: [Float] = [
             0,  8,  2, 10,
            12,  4, 14,  6,
             3, 11,  1,  9,
            15,  7, 13,  5
        ]
        let idx = ((y & 3) << 2) | (x & 3)
        return (matrix[idx] + 0.5) / 16.0 - 0.5
    }

    /// Computes a safe max-edge pixel size for previewing oversized (>150 MP) raster photos
    /// so they stay comfortably under RAWmakase's 150 MP decode cap and Metal's 16,384 px texture limit.
    static func oversizeProxyMaxEdge(
        width: Int,
        height: Int,
        maxPixels: Int = 120_000_000,
        maxEdge: Int = 12_000
    ) -> Int {
        guard width > 0, height > 0 else { return maxEdge }
        let origMax = Double(max(width, height))
        let totalPx = Double(width) * Double(height)
        let pixelScale = sqrt(Double(maxPixels) / max(1.0, totalPx))
        let edgeScale = Double(maxEdge) / max(1.0, origMax)
        let scale = min(1.0, min(pixelScale, edgeScale))
        return max(2048, Int((origMax * scale).rounded(.down)))
    }
}
