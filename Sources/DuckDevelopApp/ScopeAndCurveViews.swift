//
//  ScopeAndCurveViews.swift
//  DuckDevelop
//
//  Live RGB Waveform / Histogram scope and interactive Point Tone Curve
//  styled to match DuckSort's translucent macOS Liquid Glass language.
//

import DuckDevelopBinding
import DuckDevelopCore
import SwiftUI

struct ScopeHUDView: View {
    let scope: ScopeData?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("HISTOGRAM")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            histogramCanvas
        }
        .padding(12)
        .background(Color.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(0.08), lineWidth: 0.75)
        )
    }

    private var histogramCanvas: some View {
        Canvas { ctx, size in
            guard let s = scope else { return }
            func draw(_ bins: [Float], color: Color) {
                guard bins.count > 1 else { return }
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                let step = size.width / CGFloat(bins.count - 1)
                for (i, v) in bins.enumerated() {
                    p.addLine(to: CGPoint(x: CGFloat(i) * step, y: size.height - CGFloat(v) * size.height * 0.92))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .color(color.opacity(0.24)))
                ctx.stroke(p, with: .color(color.opacity(0.85)), lineWidth: 0.9)
            }
            draw(s.redHist, color: .red)
            draw(s.greenHist, color: .green)
            draw(s.blueHist, color: .blue)
            draw(s.lumaHist, color: .white.opacity(0.5))
        }
        .frame(height: 88)
    }
}

struct InteractiveToneCurveView: View {
    let curve: Curve
    var hoverLuma: Float? = nil
    var isTATActive: Bool = false
    let onInsert: (Float, Float) -> UInt32?
    let onMove: (UInt32, Float, Float, Bool) -> Void
    let onRemove: (UInt32) -> Void
    let onReset: () -> Void
    var onApplyPreset: ((ToneCurvePreset) -> Void)? = nil
    var onToggleTAT: (() -> Void)? = nil

    @State private var draggingIndex: UInt32? = nil
    @State private var didRemoveOnDown = false

    private var activePoint: CurvePoint? {
        guard let idx = draggingIndex.map(Int.init), curve.points.indices.contains(idx) else { return nil }
        return curve.points[idx]
    }

    var body: some View {
        let pad: CGFloat = 12

        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text("Point Curve")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.90))
                Spacer()
                if let onToggleTAT {
                    Button(action: onToggleTAT) {
                        Image(systemName: "arrow.up.and.down.circle")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isTATActive ? .black : .white.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .background(
                                isTATActive ? Color.yellow : Color.white.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Targeted Adjustment Tool — drag up/down directly on the photo to adjust that tone on the curve")
                }
                if let onApplyPreset {
                    Menu {
                        ForEach(ToneCurvePreset.allCases) { preset in
                            Button(preset.rawValue) {
                                onApplyPreset(preset)
                            }
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.below.square.filled.and.square")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 22, height: 22)
                    .help("Tone Curve Presets")
                }
                Button(action: onReset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Reset Tone Curve (Option-click an interior point to delete)")
            }

            GeometryReader { geo in
                let w = max(geo.size.width - pad * 2, 1)
                let h = max(geo.size.height - pad * 2, 1)
                let ptPos: (CurvePoint) -> CGPoint = { pt in
                    CGPoint(x: pad + CGFloat(pt.x) * w, y: pad + CGFloat(1 - pt.y) * h)
                }

                ZStack {
                    // Subtle vertical tonal background gradient
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.055), Color.black.opacity(0.32)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    // Crisp 4×4 Lightroom-style grid
                    Path { p in
                        for i in 0...4 {
                            let fx = pad + w * CGFloat(i) / 4
                            let fy = pad + h * CGFloat(i) / 4
                            p.move(to: CGPoint(x: fx, y: pad))
                            p.addLine(to: CGPoint(x: fx, y: pad + h))
                            p.move(to: CGPoint(x: pad, y: fy))
                            p.addLine(to: CGPoint(x: pad + w, y: fy))
                        }
                    }
                    .stroke(Color.white.opacity(0.11), lineWidth: 0.75)

                    // Reference diagonal line
                    Path { p in
                        p.move(to: CGPoint(x: pad, y: pad + h))
                        p.addLine(to: CGPoint(x: pad + w, y: pad))
                    }
                    .stroke(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 0.9, dash: [4, 4]))

                    // Subtle gradient area fill under the curve
                    if let first = curve.samples.first, let last = curve.samples.last {
                        Path { p in
                            p.move(to: CGPoint(x: ptPos(first).x, y: pad + h))
                            for sample in curve.samples {
                                p.addLine(to: ptPos(sample))
                            }
                            p.addLine(to: CGPoint(x: ptPos(last).x, y: pad + h))
                            p.closeSubpath()
                        }
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.13), Color.white.opacity(0.01)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }

                    // Crosshair guide while dragging a control point
                    if let pt = activePoint {
                        let pos = ptPos(pt)
                        Path { p in
                            p.move(to: CGPoint(x: pos.x, y: pad))
                            p.addLine(to: CGPoint(x: pos.x, y: pad + h))
                            p.move(to: CGPoint(x: pad, y: pos.y))
                            p.addLine(to: CGPoint(x: pad + w, y: pos.y))
                        }
                        .stroke(Color.accentColor.opacity(0.45), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                    }

                    // Smooth main curve stroke
                    Path { p in
                        for (i, sample) in curve.samples.enumerated() {
                            let pos = ptPos(sample)
                            if i == 0 { p.move(to: pos) } else { p.addLine(to: pos) }
                        }
                    }
                    .stroke(
                        Color.white,
                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                    )
                    .shadow(color: .black.opacity(0.45), radius: 2, y: 1)

                    // Live TAT hover luminance indicator along the curve
                    if let luma = hoverLuma {
                        let sampleTuples = curve.samples.map { (x: $0.x, y: $0.y) }
                        let evalY = CurveTATMath.evaluateCurveY(at: luma, samples: sampleTuples)
                        let pos = ptPos(CurvePoint(x: luma, y: evalY))
                        Path { p in
                            p.move(to: CGPoint(x: pos.x, y: pad))
                            p.addLine(to: CGPoint(x: pos.x, y: pad + h))
                        }
                        .stroke(Color.yellow.opacity(0.4), style: StrokeStyle(lineWidth: 0.9, dash: [3, 3]))
                        .allowsHitTesting(false)

                        Circle()
                            .fill(Color.yellow)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                            .position(pos)
                            .allowsHitTesting(false)
                    }

                    // Larger Lightroom-style grab handles with active ring & shadow
                    ForEach(Array(curve.points.enumerated()), id: \.offset) { idx, pt in
                        let isActive = draggingIndex == UInt32(idx)
                        Circle()
                            .fill(isActive ? Color.accentColor : Color.white)
                            .frame(width: isActive ? 14 : 11, height: isActive ? 14 : 11)
                            .overlay(
                                Circle()
                                    .stroke(isActive ? Color.white : Color.black.opacity(0.55), lineWidth: isActive ? 2.0 : 1.0)
                            )
                            .shadow(color: .black.opacity(0.55), radius: isActive ? 4 : 2, y: 1)
                            .position(ptPos(pt))
                            .allowsHitTesting(false)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.white.opacity(0.11), lineWidth: 0.8)
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            guard !didRemoveOnDown else { return }
                            let nx = Float(min(max((drag.location.x - pad) / w, 0), 1))
                            let ny = Float(min(max(1.0 - (drag.location.y - pad) / h, 0), 1))
                            if draggingIndex == nil {
                                var bestIdx: Int? = nil
                                var bestDist: CGFloat = 18
                                for (idx, pt) in curve.points.enumerated() {
                                    let d = hypot(drag.startLocation.x - ptPos(pt).x, drag.startLocation.y - ptPos(pt).y)
                                    if d < bestDist {
                                        bestDist = d
                                        bestIdx = idx
                                    }
                                }
                                if let hit = bestIdx {
                                    if NSEvent.modifierFlags.contains(.option), hit > 0, hit < curve.points.count - 1 {
                                        didRemoveOnDown = true
                                        onRemove(UInt32(hit))
                                        return
                                    }
                                    draggingIndex = UInt32(hit)
                                } else {
                                    draggingIndex = onInsert(nx, ny)
                                }
                            }
                            if let idx = draggingIndex {
                                onMove(idx, nx, ny, true)
                            }
                        }
                        .onEnded { drag in
                            if !didRemoveOnDown, let idx = draggingIndex {
                                let nx = Float(min(max((drag.location.x - pad) / w, 0), 1))
                                let ny = Float(min(max(1.0 - (drag.location.y - pad) / h, 0), 1))
                                onMove(idx, nx, ny, false)
                            }
                            draggingIndex = nil
                            didRemoveOnDown = false
                        }
                )
            }
            .frame(height: 224)

            // Live coordinate readout (or tonal legend & hint when idle)
            HStack(spacing: 6) {
                if let pt = activePoint {
                    Text("Input \(Int((pt.x * 100).rounded()))%  •  Output \(Int((pt.y * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.92))
                    Spacer()
                } else {
                    Text("Blacks • Shadows • Midtones • Highlights • Whites")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text("⌥-click to delete")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary.opacity(0.8))
                }
            }
            .padding(.horizontal, 2)
        }
    }
}
