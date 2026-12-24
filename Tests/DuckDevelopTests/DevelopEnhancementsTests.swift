//
//  DevelopEnhancementsTests.swift
//  DuckDevelopTests
//
//  Unit tests for PrecisionSliderMath, BrushOptionMath, ToneCurvePreset, and CurveTATMath.
//

import Foundation
import Testing
@testable import DuckDevelopCore

@Suite("DuckDevelop Enhancements Tests")
struct DevelopEnhancementsTests {
    @Test("Shift-drag fine mode scales delta by 0.2x without jumping and clamps cleanly")
    func precisionSliderDrag() {
        let normal = PrecisionSliderMath.applyDragDelta(
            currentPosition: 0.5,
            deltaX: 20,
            trackWidth: 200,
            fineMode: false
        )
        #expect(abs(normal - 0.6) < 1e-5)

        let fine = PrecisionSliderMath.applyDragDelta(
            currentPosition: 0.5,
            deltaX: 20,
            trackWidth: 200,
            fineMode: true
        )
        #expect(abs(fine - 0.52) < 1e-5)

        // Toggling Shift mid-drag continues smoothly from the current position
        let afterToggle = PrecisionSliderMath.applyDragDelta(
            currentPosition: normal,
            deltaX: 10,
            trackWidth: 200,
            fineMode: true
        )
        #expect(abs(afterToggle - 0.61) < 1e-5)

        // Clamping at boundaries
        #expect(PrecisionSliderMath.applyDragDelta(currentPosition: 0.98, deltaX: 100, trackWidth: 200, fineMode: false) == 1.0)
        #expect(PrecisionSliderMath.applyDragDelta(currentPosition: 0.02, deltaX: -100, trackWidth: 200, fineMode: false) == 0.0)
    }

    @Test("Option key temporarily XORs Brush and Eraser without mutating base mode")
    func brushOptionToggle() {
        #expect(BrushOptionMath.effectiveErase(baseErase: false, optionHeld: false) == false)
        #expect(BrushOptionMath.effectiveErase(baseErase: false, optionHeld: true) == true)
        #expect(BrushOptionMath.effectiveErase(baseErase: true, optionHeld: false) == true)
        #expect(BrushOptionMath.effectiveErase(baseErase: true, optionHeld: true) == false)
    }

    @Test("All tone curve presets have strictly monotonic x in [0, 1] and valid y in [0, 1]")
    func toneCurvePresetsValid() {
        for preset in ToneCurvePreset.allCases {
            let pts = preset.points
            #expect(pts.count >= 2)
            #expect(pts.first?.x == 0.0)
            #expect(pts.last?.x == 1.0)
            for i in 0..<pts.count {
                #expect((0.0...1.0).contains(pts[i].x))
                #expect((0.0...1.0).contains(pts[i].y))
                if i > 0 {
                    #expect(pts[i].x > pts[i - 1].x)
                }
            }
        }
    }

    @Test("Curve TAT samples Rec. 709 luminance and reuses nearby interior points")
    func curveTATMath() {
        // Pure black/white clamped to [0.02, 0.98]
        #expect(abs(CurveTATMath.sampleLuminance(r: 0, g: 0, b: 0) - 0.02) < 1e-5)
        #expect(abs(CurveTATMath.sampleLuminance(r: 1, g: 1, b: 1) - 0.98) < 1e-5)
        // Pure green has weight 0.7152
        #expect(abs(CurveTATMath.sampleLuminance(r: 0, g: 1, b: 0) - 0.7152) < 1e-4)

        let existing: [(x: Float, y: Float)] = [(0, 0), (0.30, 0.28), (0.70, 0.75), (1, 1)]
        // Near 0.30 -> reuses index 1
        #expect(CurveTATMath.nearestInteriorPointIndex(targetX: 0.32, existingPoints: existing) == 1)
        // Far from existing -> nil (insert new point)
        #expect(CurveTATMath.nearestInteriorPointIndex(targetX: 0.50, existingPoints: existing) == nil)
        // Never returns endpoint indices 0 or 3
        #expect(CurveTATMath.nearestInteriorPointIndex(targetX: 0.02, existingPoints: existing) == nil)
        #expect(CurveTATMath.nearestInteriorPointIndex(targetX: 0.98, existingPoints: existing) == nil)

        // Polyline evaluation
        let y = CurveTATMath.evaluateCurveY(at: 0.50, samples: [(0, 0), (0.5, 0.6), (1, 1)])
        #expect(abs(y - 0.6) < 1e-5)
    }
}
