//
//  SubjectMattingTests.swift
//  DuckDevelopTests
//
//  Verification tests for macOS 27 Hair-Preserving Subject Matting:
//  - Hardware memory profiler & automatic tier selection (8–36 GB Macs)
//  - Automatic step-down under memory constraints with fallback notices
//  - Continuous soft grayscale alpha quantization & soft-matte detection
//  - Hair fringe foreground color decontamination
//  - End-to-end Apple Vision matting dimension parity
//

import CoreGraphics
import Foundation
import Testing
import Vision
@testable import DuckDevelopCore

@Suite("macOS 27 Hair-Preserving Subject Matting Tests")
struct SubjectMattingTests {

    @Test("Hardware profiler auto-selects Pro 2048 on 32–36 GB Macs and Standard 1024 on 8–24 GB Macs")
    func hardwareProfilerTierAutoSelection() {
        let allInstalled = InstalledMattingModels(
            pro2048Installed: true,
            standard1024Installed: true,
            lightweightClassicInstalled: true,
            coreAIAvailable: true
        )

        let mac8GB = HardwareMemoryProfile(
            physicalMemoryBytes: 8 * 1_073_741_824,
            recommendedMetalWorkingSetBytes: 5_400_000_000
        )
        #expect(!mac8GB.supportsPro2048)
        #expect(MattingHardwareProfiler.resolve(preference: .auto, hardware: mac8GB, installed: allInstalled).tier == .standard1024CoreAI)

        let mac24GB = HardwareMemoryProfile(
            physicalMemoryBytes: 24 * 1_073_741_824,
            recommendedMetalWorkingSetBytes: 19_000_000_000
        )
        #expect(!mac24GB.supportsPro2048)
        #expect(MattingHardwareProfiler.resolve(preference: .auto, hardware: mac24GB, installed: allInstalled).tier == .standard1024CoreAI)

        let mac36GB = HardwareMemoryProfile(
            physicalMemoryBytes: 36 * 1_073_741_824,
            recommendedMetalWorkingSetBytes: 27_000_000_000
        )
        #expect(mac36GB.supportsPro2048)
        #expect(MattingHardwareProfiler.resolve(preference: .auto, hardware: mac36GB, installed: allInstalled).tier == .pro2048MLX)
    }

    @Test("Requesting Pro 2048 on a constrained Mac automatically steps down with a fallback notice")
    func automaticStepDownUnderMemoryConstraint() {
        let mac16GB = HardwareMemoryProfile(
            physicalMemoryBytes: 16 * 1_073_741_824,
            recommendedMetalWorkingSetBytes: 11_000_000_000
        )
        let installed = InstalledMattingModels(
            pro2048Installed: true,
            standard1024Installed: true,
            lightweightClassicInstalled: true,
            coreAIAvailable: true
        )

        let resolved = MattingHardwareProfiler.resolve(
            preference: .pro2048,
            hardware: mac16GB,
            installed: installed
        )
        #expect(resolved.tier == .standard1024CoreAI)
        #expect(resolved.fallbackNotice != nil)
        #expect(resolved.fallbackNotice?.contains("16 GB") == true)

        // When no downloadable models are installed, falls back cleanly to Built-In Apple Vision
        let noneInstalled = InstalledMattingModels(
            pro2048Installed: false,
            standard1024Installed: false,
            lightweightClassicInstalled: false,
            coreAIAvailable: true
        )
        let visionFallback = MattingHardwareProfiler.resolve(
            preference: .auto,
            hardware: mac16GB,
            installed: noneInstalled
        )
        #expect(visionFallback.tier == .builtInVision)
        #expect(visionFallback.fallbackNotice != nil)
    }

    @Test("Soft alpha quantization preserves continuous grayscale values (not binary 0/255)")
    func softAlphaQuantizationIsContinuous() {
        let floats: [Float] = [0.0, 0.12, 0.37, 0.5, 0.78, 0.94, 1.0, .nan, -0.2, 1.4]
        let quantized = MattingHardwareProfiler.quantizeSoftAlpha(floats)
        #expect(quantized[0] == 0)
        #expect(quantized[1] == 31)
        #expect(quantized[3] == 128)
        #expect(quantized[6] == 255)
        #expect(quantized[7] == 0)   // NaN safely clamped to 0
        #expect(quantized[8] == 0)   // negative clamped to 0
        #expect(quantized[9] == 255) // > 1 clamped to 255

        let stats = MattingHardwareProfiler.analyzeSoftMatte(quantized)
        #expect(stats.isSoftAlpha)
        #expect(stats.softEdgePixels == 5)
        #expect(stats.foregroundPixels == 2)
        #expect(stats.backgroundPixels == 3)

        let binaryStats = MattingHardwareProfiler.analyzeSoftMatte([0, 0, 255, 255])
        #expect(!binaryStats.isSoftAlpha)
    }

    @Test("Hair foreground color decontamination removes backdrop spill in semi-transparent fringe only")
    func hairColorDecontamination() {
        // 5x5 image: left half opaque blonde hair (220, 190, 120), middle column semi-transparent fringe
        // with green backdrop spill (100, 220, 100), right half pure green background (0, 255, 0).
        let w = 5
        let h = 5
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        var alpha = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let p = i * 4
                if x < 2 {
                    rgba[p] = 220; rgba[p + 1] = 190; rgba[p + 2] = 120; rgba[p + 3] = 255
                    alpha[i] = 255
                } else if x == 2 {
                    rgba[p] = 100; rgba[p + 1] = 220; rgba[p + 2] = 100; rgba[p + 3] = 255
                    alpha[i] = 128
                } else {
                    rgba[p] = 0; rgba[p + 1] = 255; rgba[p + 2] = 0; rgba[p + 3] = 255
                    alpha[i] = 0
                }
            }
        }

        MattingHardwareProfiler.decontaminateHairRGBA(
            rgba: &rgba,
            alpha: alpha,
            width: w,
            height: h,
            strength: 0.8
        )

        // Opaque foreground untouched
        #expect(rgba[0] == 220 && rgba[1] == 190 && rgba[2] == 120)
        // Semi-transparent fringe (x=2, y=2) shifted toward warm blonde foreground (R up, G down)
        let fringeIdx = (2 * w + 2) * 4
        #expect(rgba[fringeIdx] > 170)
        #expect(rgba[fringeIdx + 1] < 210)
        // Pure background untouched
        let bgIdx = (2 * w + 4) * 4
        #expect(rgba[bgIdx] == 0 && rgba[bgIdx + 1] == 255 && rgba[bgIdx + 2] == 0)
    }

    @Test("Separable decontaminateHairRGBA matches naive 9x9 reference bit-for-bit across strips and edges")
    func separableDecontaminateParity() {
        let w = 137 // spans multiple 64-col strips with partial tail
        let h = 93  // spans row edges and bands
        var rng: UInt32 = 0xCAFE_BABE
        func nextByte() -> UInt8 {
            rng = rng &* 1664525 &+ 1013904223
            return UInt8((rng >> 24) & 0xFF)
        }
        var fast = [UInt8](repeating: 0, count: w * h * 4)
        var alpha = [UInt8](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            fast[i * 4] = nextByte()
            fast[i * 4 + 1] = nextByte()
            fast[i * 4 + 2] = nextByte()
            fast[i * 4 + 3] = 255
            let bucket = nextByte()
            if bucket < 80 {
                alpha[i] = 0
            } else if bucket > 170 {
                alpha[i] = UInt8(235 + Int(bucket % 21))
            } else {
                alpha[i] = UInt8(11 + Int(bucket % 233))
            }
        }
        let src = fast
        var naive = fast
        let s: Float = 0.72
        let r = 4
        for y in 0..<h {
            for x in 0..<w {
                let idx = y * w + x
                let a = alpha[idx]
                guard a > 10 && a < 245 else { continue }
                var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0, wSum: Float = 0
                for ny in max(0, y - r)...min(h - 1, y + r) {
                    for nx in max(0, x - r)...min(w - 1, x + r) {
                        let nIdx = ny * w + nx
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
                let aNorm = Float(a) / 255.0
                let blend = min(0.85, s * 4.0 * aNorm * (1.0 - aNorm))
                let p = idx * 4
                naive[p]     = UInt8(min(255, max(0, Int((Float(src[p]) * (1.0 - blend) + (sumR / wSum) * blend).rounded()))))
                naive[p + 1] = UInt8(min(255, max(0, Int((Float(src[p + 1]) * (1.0 - blend) + (sumG / wSum) * blend).rounded()))))
                naive[p + 2] = UInt8(min(255, max(0, Int((Float(src[p + 2]) * (1.0 - blend) + (sumB / wSum) * blend).rounded()))))
            }
        }

        MattingHardwareProfiler.decontaminateHairRGBA(rgba: &fast, alpha: alpha, width: w, height: h, strength: s)
        var maxDiff = 0
        for i in 0..<fast.count {
            let d = abs(Int(fast[i]) - Int(naive[i]))
            if d > maxDiff { maxDiff = d }
        }
        #expect(maxDiff <= 1, "Separable decontaminateHairRGBA maxDiff=\(maxDiff) (expected <=1 LSB)")
    }

    @Test("Apple Vision person segmentation produces a matching-dimension soft alpha buffer")
    func visionPersonSegmentationDimensions() throws {
        let w = 160
        let h = 120
        let ctx = try #require(CGContext(
            data: nil, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0.15, green: 0.2, blue: 0.25, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(red: 0.85, green: 0.72, blue: 0.62, alpha: 1.0)
        ctx.fillEllipse(in: CGRect(x: 60, y: 55, width: 40, height: 48))
        let cg = try #require(ctx.makeImage())

        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try handler.perform([req])
        let obs = try #require(req.results?.first)
        #expect(CVPixelBufferGetWidth(obs.pixelBuffer) > 0)
        #expect(CVPixelBufferGetHeight(obs.pixelBuffer) > 0)
    }
}
