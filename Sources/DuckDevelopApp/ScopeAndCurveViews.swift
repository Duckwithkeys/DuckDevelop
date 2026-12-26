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
    var exifSummary: String = ""
    @Binding var showShadowClipping: Bool
    @Binding var showHighlightClipping: Bool
    @AppStorage("duckdevelop.scopeDisplayModeV2") private var displayMode: Int = 0 // 0 = Histogram (default), 1 = Waveform

    private var hasShadowClip: Bool {
        (scope?.shadowClipFraction ?? 0) > 0.0005
    }

    private var hasHighlightClip: Bool {
        (scope?.highlightClipFraction ?? 0) > 0.0005
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                if displayMode == 1 {
                    waveformCanvas
                } else {
                    histogramCanvas
                }

                // Minimal in-frame mode pill + corner darkroom clipping triangles (no ugly gray square buttons!)
                VStack {
                    HStack(alignment: .top) {
                        clippingCornerButton(
                            isShadow: true,
                            isActive: showShadowClipping,
                            isClipping: hasShadowClip
                        ) {
                            showShadowClipping.toggle()
                        }

                        Spacer()

                        HStack(spacing: 2) {
                            scopeModeTab("Histogram", tag: 0)
                            scopeModeTab("Waveform", tag: 1)
                        }
                        .padding(2)
                        .background(Color.black.opacity(0.50), in: Capsule())

                        Spacer()

                        clippingCornerButton(
                            isShadow: false,
                            isActive: showHighlightClipping,
                            isClipping: hasHighlightClip
                        ) {
                            showHighlightClipping.toggle()
                        }
                    }
                    Spacer()
                }
                .padding(6)
            }
            .frame(height: 92)
            .background(Color.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.75)
            )

            if !exifSummary.isEmpty {
                Text(exifSummary)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 2)
            }
        }
        .padding(9)
        .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
        )
    }

    private func clippingCornerButton(
        isShadow: Bool,
        isActive: Bool,
        isClipping: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let activeColor = isShadow
            ? Color(red: 0.16, green: 0.62, blue: 1.0)
            : Color(red: 1.0, green: 0.24, blue: 0.24)
        return Button(action: action) {
            Circle()
                .fill(isActive ? activeColor : (isClipping ? activeColor.opacity(0.75) : Color.white.opacity(0.18)))
                .frame(width: 7, height: 7)
                .overlay(
                    Circle()
                        .strokeBorder(isActive ? Color.white : Color.clear, lineWidth: 1.2)
                )
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(
            isShadow
                ? "Toggle Shadow Clipping Overlay (J) — highlights pure black crushed pixels in blue"
                : "Toggle Highlight Clipping Overlay (J) — highlights blown white pixels in red"
        )
        .accessibilityLabel(isShadow ? "Shadow Clipping Warning" : "Highlight Clipping Warning")
        .accessibilityValue(isActive ? "On" : (isClipping ? "Clipping detected" : "Off"))
    }

    private func scopeModeTab(_ title: String, tag: Int) -> some View {
        let active = (displayMode == tag)
        return Button {
            displayMode = tag
        } label: {
            Text(title)
                .font(.system(size: 10, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .white : .white.opacity(0.55))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(active ? Color.white.opacity(0.16) : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var histogramCanvas: some View {
        Canvas { ctx, size in
            for q in 1...3 {
                let x = size.width * CGFloat(q) / 4.0
                var rule = Path()
                rule.move(to: CGPoint(x: x, y: 0))
                rule.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(rule, with: .color(.white.opacity(0.05)), lineWidth: 0.75)
            }
            guard let s = scope else { return }
            let topInset: CGFloat = 18
            let usableH = max(12, size.height - topInset)
            func draw(_ bins: [Float], color: Color, fillAlpha: Double, lineAlpha: Double) {
                guard bins.count > 1 else { return }
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                let step = size.width / CGFloat(bins.count - 1)
                for (i, v) in bins.enumerated() {
                    p.addLine(to: CGPoint(x: CGFloat(i) * step, y: size.height - CGFloat(v) * usableH))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .color(color.opacity(fillAlpha)))
                ctx.stroke(p, with: .color(color.opacity(lineAlpha)), lineWidth: 1.0)
            }
            draw(s.redHist, color: Color(red: 1.0, green: 0.32, blue: 0.32), fillAlpha: 0.18, lineAlpha: 0.72)
            draw(s.greenHist, color: Color(red: 0.30, green: 0.92, blue: 0.48), fillAlpha: 0.16, lineAlpha: 0.68)
            draw(s.blueHist, color: Color(red: 0.34, green: 0.60, blue: 1.0), fillAlpha: 0.18, lineAlpha: 0.75)
            draw(s.lumaHist, color: .white, fillAlpha: 0.12, lineAlpha: 0.62)
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityLabel("RGB and Luminance Histogram")
    }

    private var waveformCanvas: some View {
        Canvas { ctx, size in
            let topInset: CGFloat = 18
            let usableH = max(12, size.height - topInset - 4)
            for q in 1...3 {
                let y = topInset + usableH * CGFloat(q) / 4.0
                var rule = Path()
                rule.move(to: CGPoint(x: 0, y: y))
                rule.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(rule, with: .color(.white.opacity(0.05)), lineWidth: 0.75)
            }
            guard let s = scope, s.waveCols > 0, s.waveRows > 0 else { return }
            let cellW = size.width / CGFloat(s.waveCols)
            let cellH = usableH / CGFloat(s.waveRows)
            // Soft phosphor curve (gamma 1.85) so background trace fades gently into black like a real colorist scope
            ctx.blendMode = .plusLighter
            for r in 0..<s.waveRows {
                let y = size.height - 2 - CGFloat(r + 1) * cellH
                let rowOff = r * s.waveCols
                for c in 0..<s.waveCols {
                    let idx = rowOff + c
                    let rv = pow(Double(s.waveR[idx]), 1.85)
                    let gv = pow(Double(s.waveG[idx]), 1.85)
                    let bv = pow(Double(s.waveB[idx]), 1.85)
                    guard rv > 0.035 || gv > 0.035 || bv > 0.035 else { continue }
                    let rect = CGRect(x: CGFloat(c) * cellW, y: y, width: max(1.0, cellW), height: max(1.0, cellH))
                    ctx.fill(
                        Path(rect),
                        with: .color(Color(red: rv * 0.78, green: gv * 0.78, blue: bv * 0.82))
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityLabel("RGB Waveform Scope")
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
