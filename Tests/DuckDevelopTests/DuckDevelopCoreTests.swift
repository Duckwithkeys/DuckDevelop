//
//  DuckDevelopCoreTests.swift
//  DuckDevelopTests
//
//  Procedural unit tests for DuckDevelopCore math, ranges, curves, TAT stepping, and sidecars.
//

import Foundation
import Testing
@testable import DuckDevelopCore

@Suite("DuckDevelopCore Procedural Tests")
struct DuckDevelopCoreTests {
    @Test("HSL channel classification maps primary and secondary colors")
    func hslClassification() {
        #expect(DevelopMath.hslChannelForRGB(r: 1, g: 0, b: 0) == 0)     // Red
        #expect(DevelopMath.hslChannelForRGB(r: 1, g: 0.5, b: 0) == 1)   // Orange
        #expect(DevelopMath.hslChannelForRGB(r: 1, g: 1, b: 0) == 2)     // Yellow
        #expect(DevelopMath.hslChannelForRGB(r: 0, g: 1, b: 0) == 3)     // Green
        #expect(DevelopMath.hslChannelForRGB(r: 0, g: 1, b: 1) == 4)     // Aqua
        #expect(DevelopMath.hslChannelForRGB(r: 0, g: 0, b: 1) == 5)     // Blue
        #expect(DevelopMath.hslChannelForRGB(r: 0.6, g: 0, b: 1) == 6)   // Purple
        #expect(DevelopMath.hslChannelForRGB(r: 1, g: 0, b: 0.7) == 7)   // Magenta
        #expect(DevelopMath.hslChannelForRGB(r: 0.5, g: 0.5, b: 0.5) == 0) // Neutral fallback
    }

    @Test("TAT drag stepping quantizes to whole percentages and supports fine mode")
    func tatStepping() {
        let normal = DevelopMath.tatSteppedValue(start: 0, translationY: -160, fine: false)
        let fine = DevelopMath.tatSteppedValue(start: 0, translationY: -160, fine: true)
        #expect(normal == 0.5)
        #expect(fine == 0.25)
        #expect(DevelopMath.tatSteppedValue(start: 0.9, translationY: -200, fine: false) == 1.0)
        #expect(DevelopMath.tatSteppedValue(start: -0.9, translationY: 200, fine: false) == -1.0)
    }

    @Test("Luminance range always keeps a minimum 0.05 span")
    func luminanceRangeClamping() {
        let r1 = DevelopMath.clampLuminanceRange(low: 0.8, high: 0.81)
        #expect(abs(r1.low - 0.8) < 1e-5)
        #expect(abs(r1.high - 0.85) < 1e-5)
        let r2 = DevelopMath.clampLuminanceRange(low: 1.5, high: 0.1)
        #expect(abs(r2.low - 0.95) < 1e-5)
        #expect(abs(r2.high - 1.0) < 1e-5)
    }

    @Test("Curve point and slider position round-trips hold across bounds")
    func curveAndSliderRoundTrip() {
        let clamped = DevelopMath.clampCurvePoint(x: -0.2, y: 1.4)
        #expect(clamped.x == 0 && clamped.y == 1)

        for v in stride(from: -4.0 as Float, through: 4.0, by: 0.5) {
            let pos = DevelopMath.normalizedPosition(value: v, min: -4, max: 4)
            let back = DevelopMath.valueFromPosition(position: pos, min: -4, max: 4)
            #expect(abs(back - v) < 1e-5)
        }
    }

    @Test("Sidecar URL always swaps extension to .duckdevelop")
    func sidecarNaming() {
        let raf = URL(fileURLWithPath: "/Volumes/2TB/Winter Fair/DSCF5275.RAF")
        let sidecar = DevelopMath.sidecarURL(for: raf)
        #expect(sidecar.path == "/Volumes/2TB/Winter Fair/DSCF5275.duckdevelop")
    }

    @Test("Before/After mode cycles cleanly Off -> Before -> Split -> Off")
    func beforeAfterCycle() {
        #expect(BeforeAfterMode.off.next() == .before)
        #expect(BeforeAfterMode.before.next() == .split)
        #expect(BeforeAfterMode.split.next() == .off)
    }

    @Test("Super Resolution dimensions scale cleanly for Off, 2x, and 4x")
    func superResDimensions() {
        #expect(DevelopMath.superResolutionSize(width: 6240, height: 4160, mode: .off) == (6240, 4160))
        #expect(DevelopMath.superResolutionSize(width: 6240, height: 4160, mode: .x2) == (12480, 8320))
        #expect(DevelopMath.superResolutionSize(width: 6240, height: 4160, mode: .x4) == (24960, 16640))
    }

    @Test("Tiled ranges fully cover image bounds with overlap")
    func tileRangeCoverage() {
        let tiles = DevelopMath.tileRanges(length: 1200, tileSize: 512, overlap: 32)
        #expect(tiles.first?.lowerBound == 0)
        #expect(tiles.last?.upperBound == 1200)
        for i in 1..<tiles.count {
            #expect(tiles[i].lowerBound < tiles[i - 1].upperBound)
        }
        #expect(DevelopMath.tileRanges(length: 300, tileSize: 512, overlap: 32) == [0..<300])
    }

    @Test("LaMa repair context crop stays clamped inside image bounds")
    func repairCropClamping() {
        let box = DevelopMath.repairCropBox(
            maskMinX: 10, maskMinY: 12, maskMaxX: 60, maskMaxY: 70,
            imageWidth: 1000, imageHeight: 800, targetSize: 512, padding: 96
        )
        #expect(box.x >= 0 && box.y >= 0)
        #expect(box.x + box.width <= 1000)
        #expect(box.y + box.height <= 800)
        #expect(box.width == 512 && box.height == 512)
    }

    @Test("Deband thresholds increase monotonically and Bayer 4x4 stays centered")
    func debandMath() {
        #expect(DebandLevel.off.threshold < DebandLevel.low.threshold)
        #expect(DebandLevel.low.threshold < DebandLevel.medium.threshold)
        #expect(DebandLevel.medium.threshold < DebandLevel.high.threshold)
        var sum: Float = 0
        for y in 0..<4 {
            for x in 0..<4 {
                let v = DevelopMath.bayer4x4(x: x, y: y)
                #expect(v >= -0.5 && v <= 0.5)
                sum += v
            }
        }
        #expect(abs(sum) < 1e-4)
    }

    @Test("Oversize proxy max edge keeps huge 4x Super-Res images under 120 MP and 12000 px")
    func oversizeProxySizing() {
        // 4x Super-Res of a 26 MP Fujifilm RAF (24960 x 16640 = 415 MP)
        let edge4x = DevelopMath.oversizeProxyMaxEdge(width: 24960, height: 16640)
        #expect(edge4x <= 12_000)
        #expect(edge4x >= 2048)
        let scale4x = Double(edge4x) / 24960.0
        let px4x = (24960.0 * scale4x) * (16640.0 * scale4x)
        #expect(px4x <= 120_000_000.0)

        // Wide panorama (40000 x 6000 = 240 MP)
        let edgePano = DevelopMath.oversizeProxyMaxEdge(width: 40000, height: 6000)
        #expect(edgePano == 12_000)

        // Normal 26 MP image stays unscaled
        let edgeNormal = DevelopMath.oversizeProxyMaxEdge(width: 6240, height: 4160)
        #expect(edgeNormal == 6240)
    }
}
