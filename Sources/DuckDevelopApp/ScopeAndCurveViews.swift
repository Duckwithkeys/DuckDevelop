//
//  ScopeAndCurveViews.swift
//  DuckDevelop
//
//  Live RGB Waveform / Histogram scope and interactive Point Tone Curve
//  styled to match DuckSort's translucent macOS Liquid Glass language.
//

import DuckDevelopBinding
import SwiftUI

struct ScopeHUDView: View {
    let scope: ScopeData?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("HISTOGRAM")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
            histogramCanvas
        }
        .padding(10)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 0.75)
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
        .frame(height: 82)
    }
}

struct InteractiveToneCurveView: View {
    let curve: Curve
    let onInsert: (Float, Float) -> UInt32?
    let onMove: (UInt32, Float, Float, Bool) -> Void
    let onRemove: (UInt32) -> Void
    let onReset: () -> Void

    @State private var draggingIndex: UInt32? = nil

    var body: some View {
        let pad: CGFloat = 6

        VStack(spacing: 6) {
            HStack {
                Text("Point Curve")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Spacer()
                Button(action: onReset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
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
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.7)

                    Path { p in
                        p.move(to: CGPoint(x: pad, y: pad + h))
                        p.addLine(to: CGPoint(x: pad + w, y: pad))
                    }
                    .stroke(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))

                    Path { p in
                        for (i, sample) in curve.samples.enumerated() {
                            let pos = ptPos(sample)
                            if i == 0 { p.move(to: pos) } else { p.addLine(to: pos) }
                        }
                    }
                    .stroke(Color.white, lineWidth: 1.8)

                    ForEach(Array(curve.points.enumerated()), id: \.offset) { idx, pt in
                        let isActive = draggingIndex == UInt32(idx)
                        Circle()
                            .fill(isActive ? Color.accentColor : Color.white)
                            .frame(width: isActive ? 11 : 9, height: isActive ? 11 : 9)
                            .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 0.8))
                            .position(ptPos(pt))
                            .allowsHitTesting(false)
                    }
                }
                .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.08), lineWidth: 0.7))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            let nx = Float(min(max((drag.location.x - pad) / w, 0), 1))
                            let ny = Float(min(max(1.0 - (drag.location.y - pad) / h, 0), 1))
                            if draggingIndex == nil {
                                var bestIdx: Int? = nil
                                var bestDist: CGFloat = 16
                                for (idx, pt) in curve.points.enumerated() {
                                    let d = hypot(drag.startLocation.x - ptPos(pt).x, drag.startLocation.y - ptPos(pt).y)
                                    if d < bestDist {
                                        bestDist = d
                                        bestIdx = idx
                                    }
                                }
                                if let hit = bestIdx {
                                    if NSEvent.modifierFlags.contains(.option), hit > 0, hit < curve.points.count - 1 {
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
                            if let idx = draggingIndex {
                                let nx = Float(min(max((drag.location.x - pad) / w, 0), 1))
                                let ny = Float(min(max(1.0 - (drag.location.y - pad) / h, 0), 1))
                                onMove(idx, nx, ny, false)
                            }
                            draggingIndex = nil
                        }
                )
            }
            .frame(height: 152)
        }
    }
}
