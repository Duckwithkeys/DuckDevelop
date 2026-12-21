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
}
