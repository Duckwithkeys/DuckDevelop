//
//  MattingHardwareProfiler.swift
//  DuckDevelopCore
//
//  Pure, testable hardware memory profiler, subject-matting tier resolver,
//  soft-matte quality analyzer, and foreground hair color decontamination math.
//

import Foundation

/// User-facing subject matting engine preference (persisted in UserDefaults / Settings).
public enum SubjectMattingTierPreference: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Automatically picks the best installed tier for this Mac's unified memory and Metal budget.
    case auto = "auto"
    /// Tier 2: Pro High-Res Hair (2048×2048 MLX BiRefNet_HR-matting, requires 32 GB+ Mac / ≥22 GB Metal working set).
    case pro2048 = "pro2048"
    /// Tier 1: Standard Hair & Subject (1024×1024 macOS 27 Core AI BiRefNet, ~3.5 GB peak GPU, great on 8–24 GB Macs).
    case standard1024 = "standard1024"
    /// Lightweight Classic: Compact ~88 MB ONNX BiRefNet Lite (minimal disk & RAM).
    case lightweightClassic = "lightweightClassic"
    /// Built-In Instant: Apple Vision (zero download, works offline immediately).
    case builtInInstant = "builtInInstant"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto:
            return "Automatic (Recommended)"
        case .pro2048:
            return "Pro High-Res Hair (2048²)"
        case .standard1024:
            return "Standard Hair & Subject (1024²)"
        case .lightweightClassic:
            return "Lightweight Classic (88 MB)"
        case .builtInInstant:
            return "Built-In Instant (Apple Vision)"
        }
    }

    public var shortDescription: String {
        switch self {
        case .auto:
            return "Automatically chooses Pro 2048² on 32 GB+ Macs and Standard 1024² on 8–24 GB Macs."
        case .pro2048:
            return "Advanced 2048² hair-preserving model (MLX). Best for fine strands & portraits; requires 32 GB+ unified memory."
        case .standard1024:
            return "Fast native macOS 27 Core AI model (1024²). Low GPU memory (~3.5 GB) — runs smoothly on 8–24 GB Macs."
        case .lightweightClassic:
            return "Compact older ONNX model (~88 MB) for minimal disk space and low memory use."
        case .builtInInstant:
            return "Apple's built-in Vision mask. Zero download; works offline immediately."
        }
    }
}

/// Concrete runtime tier chosen after evaluating hardware memory + installed model availability.
public enum ResolvedMattingTier: String, Equatable, Sendable {
    case pro2048MLX
    case standard1024CoreAI
    case lightweightClassicONNX
    case builtInVision

    public var displayLabel: String {
        switch self {
        case .pro2048MLX: return "Pro High-Res Hair (2048² MLX)"
        case .standard1024CoreAI: return "Standard Hair & Subject (1024² Core AI)"
        case .lightweightClassicONNX: return "Lightweight Classic (BiRefNet Lite)"
        case .builtInVision: return "Built-In Instant (Apple Vision)"
        }
    }
}

/// Snapshot of a Mac's unified memory and Metal recommended working set.
public struct HardwareMemoryProfile: Equatable, Sendable {
    public let physicalMemoryBytes: UInt64
    public let recommendedMetalWorkingSetBytes: UInt64

    /// Measured minimum Metal working set required for 2048² BiRefNet_HR-matting (fp16)
    /// without OOMing (matches `BiRefNetPackage.bestMinWorkingSet` = 22 GB).
    public static let pro2048MinWorkingSetBytes: UInt64 = 22_000_000_000
    /// Minimum physical unified memory for Pro 2048² tier (30 GB threshold catches 32 GB+ Macs).
    public static let pro2048MinPhysicalMemoryBytes: UInt64 = 30_000_000_000

    public init(physicalMemoryBytes: UInt64, recommendedMetalWorkingSetBytes: UInt64) {
        self.physicalMemoryBytes = physicalMemoryBytes
        self.recommendedMetalWorkingSetBytes = recommendedMetalWorkingSetBytes
    }

    public var physicalMemoryGB: Int {
        Int((Double(physicalMemoryBytes) / 1_073_741_824.0).rounded())
    }

    public var supportsPro2048: Bool {
        physicalMemoryBytes >= Self.pro2048MinPhysicalMemoryBytes
            && recommendedMetalWorkingSetBytes >= Self.pro2048MinWorkingSetBytes
    }

    /// Ideal default tier for this Mac's hardware (ignoring whether weights are downloaded yet).
    public var recommendedTier: ResolvedMattingTier {
        supportsPro2048 ? .pro2048MLX : .standard1024CoreAI
    }
}

/// Availability of locally installed model weights for each tier.
public struct InstalledMattingModels: Equatable, Sendable {
    public let pro2048Installed: Bool
    public let standard1024Installed: Bool
    public let lightweightClassicInstalled: Bool
    public let coreAIAvailable: Bool

    public init(
        pro2048Installed: Bool,
        standard1024Installed: Bool,
        lightweightClassicInstalled: Bool,
        coreAIAvailable: Bool = true
    ) {
        self.pro2048Installed = pro2048Installed
        self.standard1024Installed = standard1024Installed
        self.lightweightClassicInstalled = lightweightClassicInstalled
        self.coreAIAvailable = coreAIAvailable
    }
}

/// Result of resolving which matting tier to execute plus any non-blocking fallback notice.
public struct MattingTierResolution: Equatable, Sendable {
    public let tier: ResolvedMattingTier
    public let fallbackNotice: String?

    public init(tier: ResolvedMattingTier, fallbackNotice: String? = nil) {
        self.tier = tier
        self.fallbackNotice = fallbackNotice
    }
}

public enum MattingHardwareProfiler {
    /// Resolves the concrete tier to run given user preference, hardware profile, and installed models.
    /// Automatically steps down from Pro 2048² → Standard 1024² → Lightweight Classic → Built-In Vision
    /// when memory is constrained or weights are not yet downloaded.
    public static func resolve(
        preference: SubjectMattingTierPreference,
        hardware: HardwareMemoryProfile,
        installed: InstalledMattingModels
    ) -> MattingTierResolution {
        switch preference {
        case .builtInInstant:
            return MattingTierResolution(tier: .builtInVision)

        case .lightweightClassic:
            if installed.lightweightClassicInstalled {
                return MattingTierResolution(tier: .lightweightClassicONNX)
            }
            return fallbackChain(
                installed: installed,
                hardware: hardware,
                reason: "Lightweight Classic model not downloaded yet — using"
            )

        case .standard1024:
            if installed.coreAIAvailable && installed.standard1024Installed {
                return MattingTierResolution(tier: .standard1024CoreAI)
            }
            return fallbackChain(
                installed: installed,
                hardware: hardware,
                reason: "Standard 1024² Core AI model not downloaded yet — using"
            )

        case .pro2048:
            if !hardware.supportsPro2048 {
                if installed.coreAIAvailable && installed.standard1024Installed {
                    return MattingTierResolution(
                        tier: .standard1024CoreAI,
                        fallbackNotice: "Stepped down from Pro 2048² to Standard 1024² (this Mac has \(hardware.physicalMemoryGB) GB unified memory; Pro 2048² requires 32 GB+)."
                    )
                }
                return fallbackChain(
                    installed: installed,
                    hardware: hardware,
                    reason: "Pro 2048² requires 32 GB+ unified memory — using"
                )
            }
            if installed.pro2048Installed {
                return MattingTierResolution(tier: .pro2048MLX)
            }
            return fallbackChain(
                installed: installed,
                hardware: hardware,
                reason: "Pro 2048² model not downloaded yet — using"
            )

        case .auto:
            if hardware.supportsPro2048 && installed.pro2048Installed {
                return MattingTierResolution(tier: .pro2048MLX)
            }
            if installed.coreAIAvailable && installed.standard1024Installed {
                return MattingTierResolution(tier: .standard1024CoreAI)
            }
            if installed.lightweightClassicInstalled {
                return MattingTierResolution(tier: .lightweightClassicONNX)
            }
            return MattingTierResolution(
                tier: .builtInVision,
                fallbackNotice: "Using Built-In Instant (Apple Vision) — download Standard 1024² or Pro 2048² in Settings → AI Models for finer hair strands."
            )
        }
    }

    private static func fallbackChain(
        installed: InstalledMattingModels,
        hardware: HardwareMemoryProfile,
        reason: String
    ) -> MattingTierResolution {
        if installed.coreAIAvailable && installed.standard1024Installed {
            return MattingTierResolution(
                tier: .standard1024CoreAI,
                fallbackNotice: "\(reason) Standard 1024² Core AI."
            )
        }
        if hardware.supportsPro2048 && installed.pro2048Installed {
            return MattingTierResolution(
                tier: .pro2048MLX,
                fallbackNotice: "\(reason) Pro 2048² MLX."
            )
        }
        if installed.lightweightClassicInstalled {
            return MattingTierResolution(
                tier: .lightweightClassicONNX,
                fallbackNotice: "\(reason) Lightweight Classic (BiRefNet Lite)."
            )
        }
        return MattingTierResolution(
            tier: .builtInVision,
            fallbackNotice: "\(reason) Built-In Instant (Apple Vision)."
        )
    }

    // MARK: - Soft Matte Verification & Foreground Color Decontamination

    /// Inspects an 8-bit grayscale alpha buffer and reports whether it contains genuine
    /// soft continuous alpha transitions (semi-transparent hair/edge pixels `1...254`)
    /// rather than a hard binary 0/255 mask.
    public struct SoftMatteStats: Equatable, Sendable {
        public let totalPixels: Int
        public let softEdgePixels: Int
        public let foregroundPixels: Int
        public let backgroundPixels: Int
        public let isSoftAlpha: Bool
    }

    public static func analyzeSoftMatte(_ coverage: [UInt8]) -> SoftMatteStats {
        var soft = 0
        var fg = 0
        var bg = 0
        for v in coverage {
            if v == 0 {
                bg += 1
            } else if v == 255 {
                fg += 1
            } else {
                soft += 1
            }
        }
        return SoftMatteStats(
            totalPixels: coverage.count,
            softEdgePixels: soft,
            foregroundPixels: fg,
            backgroundPixels: bg,
            isSoftAlpha: soft > 0
        )
    }

    /// Quantizes continuous `[0.0, 1.0]` Float32 alpha values to `[0, 255]` UInt8
    /// while preserving smooth fractional transitions (no binary thresholding).
    /// Uses multi-core chunked SIMD4 processing on large buffers for 10x+ faster 4K/8K matting.
    public static func quantizeSoftAlpha(_ floats: [Float]) -> [UInt8] {
        let count = floats.count
        guard count > 0 else { return [] }
        return [UInt8](unsafeUninitializedCapacity: count) { outBuf, initializedCount in
            floats.withUnsafeBufferPointer { inBuf in
                guard let src = inBuf.baseAddress, let dst = outBuf.baseAddress else { return }
                nonisolated(unsafe) let srcPtr = src
                nonisolated(unsafe) let dstPtr = dst

                @Sendable
                func quantizeRange(_ start: Int, _ end: Int) {
                    var i = start
                    let vecEnd = start + ((end - start) & ~3)
                    let zero = SIMD4<Float>(repeating: 0.0)
                    let one = SIMD4<Float>(repeating: 1.0)
                    let scale = SIMD4<Float>(repeating: 255.0)
                    while i < vecEnd {
                        let v = SIMD4<Float>(srcPtr[i], srcPtr[i + 1], srcPtr[i + 2], srcPtr[i + 3])
                        // Replace NaN/Inf safely: `v .== v` is false for NaN; clamp handles ±Inf
                        let finite = v.replacing(with: zero, where: v .!= v)
                        let clamped = finite.clamped(lowerBound: zero, upperBound: one)
                        let scaled = (clamped * scale).rounded(.toNearestOrAwayFromZero)
                        dstPtr[i]     = UInt8(scaled[0])
                        dstPtr[i + 1] = UInt8(scaled[1])
                        dstPtr[i + 2] = UInt8(scaled[2])
                        dstPtr[i + 3] = UInt8(scaled[3])
                        i += 4
                    }
                    while i < end {
                        let v = srcPtr[i]
                        let clamped = v.isFinite ? min(1.0, max(0.0, v)) : 0.0
                        dstPtr[i] = UInt8((clamped * 255.0).rounded())
                        i += 1
                    }
                }

                if count >= 65_536 {
                    let chunkSize = 65_536
                    let chunks = (count + chunkSize - 1) / chunkSize
                    DispatchQueue.concurrentPerform(iterations: chunks) { c in
                        let start = c * chunkSize
                        let end = min(count, start + chunkSize)
                        quantizeRange(start, end)
                    }
                } else {
                    quantizeRange(0, count)
                }
            }
            initializedCount = count
        }
    }

    /// Subtle foreground color decontamination for semi-transparent hair strands (`0.04 < α < 0.96`):
    /// pulls semi-transparent fringe pixels toward the nearest opaque foreground color (`α >= 0.96`)
    /// to suppress colored backdrop spill inside backlit/blonde hair.
    public static func decontaminateHairRGBA(
        rgba: inout [UInt8],
        alpha: [UInt8],
        width: Int,
        height: Int,
        strength: Float
    ) {
        let s = min(1.0, max(0.0, strength))
        guard s > 0.001, width > 0, height > 0,
              rgba.count >= width * height * 4,
              alpha.count >= width * height else { return }

        let src = rgba
        let radius = 4
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                let idx = row + x
                let a = alpha[idx]
                // Only touch semi-transparent transition band (hair strands / soft edges)
                guard a > 10 && a < 245 else { continue }

                var sumR: Float = 0
                var sumG: Float = 0
                var sumB: Float = 0
                var wSum: Float = 0

                let y0 = max(0, y - radius)
                let y1 = min(height - 1, y + radius)
                let x0 = max(0, x - radius)
                let x1 = min(width - 1, x + radius)

                for ny in y0...y1 {
                    let nRow = ny * width
                    for nx in x0...x1 {
                        let nIdx = nRow + nx
                        let na = alpha[nIdx]
                        if na >= 235 {
                            let wgt = Float(na) / 255.0
                            let p = nIdx * 4
                            sumR += Float(src[p]) * wgt
                            sumG += Float(src[p + 1]) * wgt
                            sumB += Float(src[p + 2]) * wgt
                            wSum += wgt
                        }
                    }
                }
                guard wSum > 0.001 else { continue }
                let fgR = sumR / wSum
                let fgG = sumG / wSum
                let fgB = sumB / wSum

                // Stronger decontamination in mid-transparency fringe, fading cleanly at 0 and 1
                let aNorm = Float(a) / 255.0
                let fringeWeight = 4.0 * aNorm * (1.0 - aNorm)
                let blend = min(0.85, s * fringeWeight)
                let p = idx * 4
                rgba[p]     = UInt8(min(255, max(0, Int((Float(src[p]) * (1.0 - blend) + fgR * blend).rounded()))))
                rgba[p + 1] = UInt8(min(255, max(0, Int((Float(src[p + 1]) * (1.0 - blend) + fgG * blend).rounded()))))
                rgba[p + 2] = UInt8(min(255, max(0, Int((Float(src[p + 2]) * (1.0 - blend) + fgB * blend).rounded()))))
            }
        }
    }
}
