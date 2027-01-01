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

    private var hasShadowClip: Bool {
        (scope?.shadowClipFraction ?? 0) > 0.0005
    }

    private var hasHighlightClip: Bool {
        (scope?.highlightClipFraction ?? 0) > 0.0005
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // Explicit Shadows & Highlights clipping reveal header (Histogram only — Waveform removed)
            HStack(spacing: 8) {
                clippingRevealButton(
                    title: "Shadows",
                    symbol: "circle.lefthalf.filled.righthalf.striped.horizontal.inverse",
                    iconLeading: true,
                    isShadow: true,
                    isActive: showShadowClipping,
                    isClipping: hasShadowClip
                ) {
                    showShadowClipping.toggle()
                }

                Spacer(minLength: 4)

                clippingRevealButton(
                    title: "Highlights",
                    symbol: "circle.lefthalf.striped.horizontal",
                    iconLeading: false,
                    isShadow: false,
                    isActive: showHighlightClipping,
                    isClipping: hasHighlightClip
                ) {
                    showHighlightClipping.toggle()
                }
            }

            histogramCanvas
                .frame(height: 82)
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

    private func clippingRevealButton(
        title: String,
        symbol: String,
        iconLeading: Bool,
        isShadow: Bool,
        isActive: Bool,
        isClipping: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let activeColor = isShadow
            ? Color(red: 0.12, green: 0.50, blue: 0.98)
            : Color(red: 0.92, green: 0.22, blue: 0.24)
        return Button(action: action) {
            HStack(spacing: 4.5) {
                if iconLeading {
                    Image(systemName: symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isActive ? .white : (isClipping ? activeColor : .secondary))
                }
                Text(title)
                    .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? .white : .primary.opacity(0.86))
                    .lineLimit(1)
                if !iconLeading {
                    Image(systemName: symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isActive ? .white : (isClipping ? activeColor : .secondary))
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                isActive ? activeColor : Color.white.opacity(0.07),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isActive ? Color.white.opacity(0.32) : (isClipping ? activeColor.opacity(0.55) : Color.white.opacity(0.09)),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(
            isShadow
                ? "Reveal Shadow Clipping on Photo (J) — highlights crushed black pixels in blue"
                : "Reveal Highlight Clipping on Photo (J) — highlights blown white pixels in red"
        )
        .accessibilityLabel(isShadow ? "Reveal Shadow Clipping" : "Reveal Highlight Clipping")
        .accessibilityValue(isActive ? "On" : (isClipping ? "Clipping detected, Off" : "Off"))
        .accessibilityAddTraits(isActive ? .isSelected : [])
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
            let topInset: CGFloat = 8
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
}

struct InteractiveToneCurveView: View {
    let curve: Curve
    var scope: ScopeData? = nil
    var hoverLuma: Float? = nil
    var isTATActive: Bool = false
    var showResetButton: Bool = true
    let onInsert: (Float, Float) -> UInt32?
    let onMove: (UInt32, Float, Float, Bool) -> Void
    let onRemove: (UInt32) -> Void
    let onReset: () -> Void
    var onApplyPreset: ((ToneCurvePreset) -> Void)? = nil
    var onToggleTAT: (() -> Void)? = nil

    @State private var draggingIndex: UInt32? = nil
    @State private var didRemoveOnDown = false
    @State private var hoveredNormPos: CGPoint? = nil
    @State private var hoveredPointIndex: Int? = nil
    @State private var lastClickTime: Date = .distantPast
    @State private var lastClickIndex: Int? = nil
    @State private var dragStartPoint: CurvePoint? = nil

    private var activePoint: CurvePoint? {
        guard let idx = draggingIndex.map(Int.init), curve.points.indices.contains(idx) else { return nil }
        return curve.points[idx]
    }

    /// Detects whether the current curve matches a built-in preset (so the picker displays
    /// `"Linear"`, `"Medium Contrast"`, etc. when matching, or `"Custom"` when hand-edited).
    private var matchedPresetName: String {
        for preset in ToneCurvePreset.allCases {
            let pts = preset.points
            guard pts.count == curve.points.count else { continue }
            var allClose = true
            for (a, b) in zip(pts, curve.points) {
                if abs(a.x - b.x) > 0.015 || abs(a.y - b.y) > 0.015 {
                    allClose = false
                    break
                }
            }
            if allClose { return preset.rawValue }
        }
        return "Custom"
    }

    private func tonalZoneName(for x: Float) -> String {
        if x < 0.25 { return "Blacks" }
        if x < 0.50 { return "Shadows" }
        if x < 0.75 { return "Midtones" }
        return "Highlights"
    }

    private func tonalZoneColumn(for x: Float) -> Int {
        min(3, max(0, Int((x * 4.0).rounded(.down))))
    }

    var body: some View {
        let pad: CGFloat = 12
        let activeZoneX: Float? = activePoint?.x ?? hoverLuma ?? hoveredNormPos.map { Float($0.x) }

        VStack(spacing: 7) {
            // Header: clean labeled Preset pop-up menu (like Lightroom/Photomator) + On-Image TAT + optional Reset
            HStack(spacing: 6) {
                if let onApplyPreset {
                    Menu {
                        ForEach(ToneCurvePreset.allCases) { preset in
                            Button {
                                onApplyPreset(preset)
                            } label: {
                                HStack {
                                    Text(preset.rawValue)
                                    if matchedPresetName == preset.rawValue {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.68))
                            Text(matchedPresetName)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .stroke(Color.white.opacity(0.11), lineWidth: 0.75)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .help("Choose a Tone Curve preset (Linear, Medium Contrast, Matte, etc.)")
                } else {
                    Text("Point Curve")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.90))
                    Spacer()
                }

                if let onToggleTAT {
                    Button(action: onToggleTAT) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.and.down.circle")
                                .font(.system(size: 11, weight: .semibold))
                            if isTATActive {
                                Text("Pick")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                        }
                        .foregroundStyle(isTATActive ? .black : .white.opacity(0.82))
                        .padding(.horizontal, isTATActive ? 8 : 6)
                        .frame(height: 24)
                        .background(
                            isTATActive ? Color.yellow : Color.white.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .stroke(isTATActive ? Color.yellow.opacity(0.6) : Color.white.opacity(0.11), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("On-Image Curve Picker — drag up/down directly on the photo to adjust that tone")
                }

                if showResetButton {
                    Button(action: onReset) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .frame(width: 24, height: 24)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .stroke(Color.white.opacity(0.11), lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Reset Tone Curve (Double-click or ⌥-click a point to delete)")
                }
            }

            GeometryReader { geo in
                let w = max(geo.size.width - pad * 2, 1)
                let h = max(geo.size.height - pad * 2, 1)
                let ptPos: (CurvePoint) -> CGPoint = { pt in
                    CGPoint(x: pad + CGFloat(pt.x) * w, y: pad + CGFloat(1 - pt.y) * h)
                }

                ZStack {
                    // Subtle darkroom graph well
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.045), Color.black.opacity(0.36)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    // Highlighted tonal zone column on hover / drag so you immediately see which range you're editing
                    if let zoneX = activeZoneX {
                        let col = tonalZoneColumn(for: zoneX)
                        let colW = w / 4.0
                        Rectangle()
                            .fill(Color.white.opacity(activePoint != nil ? 0.055 : 0.032))
                            .frame(width: colW, height: h)
                            .position(x: pad + (CGFloat(col) + 0.5) * colW, y: pad + h * 0.5)
                            .allowsHitTesting(false)
                    }

                    // Live photo Histogram backdrop isolated in a child View so 120Hz hover moves
                    // don't redraw the 4-channel histogram Canvas.
                    if let s = scope {
                        CurveHistogramBackdropView(scope: s, pad: pad, w: w, h: h)
                            .allowsHitTesting(false)
                    }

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
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.75)

                    // Input (bottom) and Output (left) dark-to-bright tonal axis strips
                    LinearGradient(
                        colors: [Color.black, Color(white: 0.45), Color.white],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: w, height: 2.5)
                    .clipShape(Capsule())
                    .opacity(0.45)
                    .position(x: pad + w * 0.5, y: pad + h + 5.5)
                    .allowsHitTesting(false)

                    LinearGradient(
                        colors: [Color.white, Color(white: 0.45), Color.black],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(width: 2.5, height: h)
                    .clipShape(Capsule())
                    .opacity(0.45)
                    .position(x: pad - 5.5, y: pad + h * 0.5)
                    .allowsHitTesting(false)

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
                                colors: [Color.white.opacity(0.10), Color.white.opacity(0.01)],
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
                        .stroke(Color.accentColor.opacity(0.55), style: StrokeStyle(lineWidth: 0.9, dash: [3, 3]))
                    }

                    // Smooth main curve stroke (dark under-stroke replaces expensive offscreen .shadow)
                    let curvePath = Path { p in
                        for (i, sample) in curve.samples.enumerated() {
                            let pos = ptPos(sample)
                            if i == 0 { p.move(to: pos) } else { p.addLine(to: pos) }
                        }
                    }
                    curvePath
                        .stroke(
                            Color.black.opacity(0.45),
                            style: StrokeStyle(lineWidth: 3.4, lineCap: .round, lineJoin: .round)
                        )
                    curvePath
                        .stroke(
                            Color.white,
                            style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                        )

                    // Live TAT hover luminance indicator along the curve (from hovering over the photo)
                    if let luma = hoverLuma {
                        let sampleTuples = curve.samples.map { (x: $0.x, y: $0.y) }
                        let evalY = CurveTATMath.evaluateCurveY(at: luma, samples: sampleTuples)
                        let pos = ptPos(CurvePoint(x: luma, y: evalY))
                        Path { p in
                            p.move(to: CGPoint(x: pos.x, y: pad))
                            p.addLine(to: CGPoint(x: pos.x, y: pad + h))
                        }
                        .stroke(Color.yellow.opacity(0.45), style: StrokeStyle(lineWidth: 0.9, dash: [3, 3]))
                        .allowsHitTesting(false)

                        Circle()
                            .fill(Color.yellow)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                            .position(pos)
                            .allowsHitTesting(false)
                    } else if draggingIndex == nil, hoveredPointIndex == nil, let hPos = hoveredNormPos {
                        // Ghost preview dot on the curve when hovering over the graph
                        let hx = Float(hPos.x)
                        let sampleTuples = curve.samples.map { (x: $0.x, y: $0.y) }
                        let evalY = CurveTATMath.evaluateCurveY(at: hx, samples: sampleTuples)
                        let pos = ptPos(CurvePoint(x: hx, y: evalY))
                        Circle()
                            .fill(Color.white.opacity(0.35))
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color.white.opacity(0.75), lineWidth: 1))
                            .position(pos)
                            .allowsHitTesting(false)
                    }

                    // Responsive grab handles with hover & active feedback
                    let keyedCurvePoints: [(id: String, idx: Int, pt: CurvePoint)] = {
                        var seen: [UInt64: Int] = [:]
                        return curve.points.enumerated().map { idx, pt in
                            let key = (UInt64(pt.x.bitPattern) << 32) | UInt64(pt.y.bitPattern)
                            let dup = seen[key, default: 0]
                            seen[key] = dup + 1
                            return (id: "\(key)-\(dup)", idx: idx, pt: pt)
                        }
                    }()
                    ForEach(keyedCurvePoints, id: \.id) { item in
                        let idx = item.idx
                        let pt = item.pt
                        let isActive = draggingIndex == UInt32(idx)
                        let isHovered = hoveredPointIndex == idx && draggingIndex == nil
                        let sz: CGFloat = isActive ? 14 : (isHovered ? 13 : 10.5)
                        Circle()
                            .fill(isActive ? Color.accentColor : Color.white)
                            .frame(width: sz, height: sz)
                            .overlay(
                                Circle()
                                    .stroke(isActive ? Color.white : Color.black.opacity(0.6), lineWidth: isActive ? 2.0 : 1.0)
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
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        let nx = min(max((loc.x - pad) / w, 0), 1)
                        let ny = min(max(1.0 - (loc.y - pad) / h, 0), 1)
                        hoveredNormPos = CGPoint(x: nx, y: ny)
                        var hit: Int? = nil
                        var bestD: CGFloat = 16
                        for (idx, pt) in curve.points.enumerated() {
                            let d = hypot(loc.x - ptPos(pt).x, loc.y - ptPos(pt).y)
                            if d < bestD { bestD = d; hit = idx }
                        }
                        hoveredPointIndex = hit
                    case .ended:
                        hoveredNormPos = nil
                        hoveredPointIndex = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            guard !didRemoveOnDown else { return }
                            let rawNx = Float(min(max((drag.location.x - pad) / w, 0), 1))
                            let rawNy = Float(min(max(1.0 - (drag.location.y - pad) / h, 0), 1))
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
                                    let now = Date()
                                    let isDoubleClick = (lastClickIndex == hit) && (now.timeIntervalSince(lastClickTime) < 0.32)
                                    lastClickTime = now
                                    lastClickIndex = hit
                                    if (NSEvent.modifierFlags.contains(.option) || isDoubleClick),
                                       hit > 0, hit < curve.points.count - 1 {
                                        didRemoveOnDown = true
                                        lastClickIndex = nil
                                        onRemove(UInt32(hit))
                                        return
                                    }
                                    draggingIndex = UInt32(hit)
                                    dragStartPoint = curve.points[hit]
                                } else {
                                    lastClickIndex = nil
                                    draggingIndex = onInsert(rawNx, rawNy)
                                    dragStartPoint = CurvePoint(x: rawNx, y: rawNy)
                                }
                            }
                            if let idx = draggingIndex {
                                // Hold Shift for fine 0.25x precision dragging
                                let fine = NSEvent.modifierFlags.contains(.shift)
                                let nx: Float
                                let ny: Float
                                if fine, let start = dragStartPoint {
                                    let startX = Float(min(max((drag.startLocation.x - pad) / w, 0), 1))
                                    let startY = Float(min(max(1.0 - (drag.startLocation.y - pad) / h, 0), 1))
                                    nx = min(1, max(0, start.x + (rawNx - startX) * 0.25))
                                    ny = min(1, max(0, start.y + (rawNy - startY) * 0.25))
                                } else {
                                    nx = rawNx
                                    ny = rawNy
                                }
                                onMove(idx, nx, ny, true)
                            }
                        }
                        .onEnded { drag in
                            if !didRemoveOnDown, let idx = draggingIndex {
                                let rawNx = Float(min(max((drag.location.x - pad) / w, 0), 1))
                                let rawNy = Float(min(max(1.0 - (drag.location.y - pad) / h, 0), 1))
                                let fine = NSEvent.modifierFlags.contains(.shift)
                                let nx: Float
                                let ny: Float
                                if fine, let start = dragStartPoint {
                                    let startX = Float(min(max((drag.startLocation.x - pad) / w, 0), 1))
                                    let startY = Float(min(max(1.0 - (drag.startLocation.y - pad) / h, 0), 1))
                                    nx = min(1, max(0, start.x + (rawNx - startX) * 0.25))
                                    ny = min(1, max(0, start.y + (rawNy - startY) * 0.25))
                                } else {
                                    nx = rawNx
                                    ny = rawNy
                                }
                                onMove(idx, nx, ny, false)
                            }
                            draggingIndex = nil
                            dragStartPoint = nil
                            didRemoveOnDown = false
                        }
                )
            }
            .frame(height: 220)

            // Footer: Live Zone + In→Out readout when dragging/hovering, or clean 4-column tonal labels (never truncated!)
            if let pt = activePoint {
                let inPct = Int((pt.x * 100).rounded())
                let outPct = Int((pt.y * 100).rounded())
                let delta = outPct - inPct
                HStack(spacing: 6) {
                    Text(tonalZoneName(for: pt.x))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text("In \(inPct)% → Out \(outPct)%")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.92))
                    if delta != 0 {
                        Text(delta > 0 ? "+\(delta)%" : "\(delta)%")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("⇧ Fine")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary.opacity(0.8))
                }
                .padding(.horizontal, 2)
            } else if let hPos = hoveredNormPos {
                let hx = Float(hPos.x)
                let sampleTuples = curve.samples.map { (x: $0.x, y: $0.y) }
                let evalY = CurveTATMath.evaluateCurveY(at: hx, samples: sampleTuples)
                HStack(spacing: 6) {
                    Text(tonalZoneName(for: hx))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    Text("In \(Int((hx * 100).rounded()))% → Out \(Int((evalY * 100).rounded()))%")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(hoveredPointIndex != nil ? "2× click to delete" : "Click to add point")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary.opacity(0.8))
                }
                .padding(.horizontal, 2)
            } else {
                HStack(spacing: 0) {
                    ForEach(["Blacks", "Shadows", "Midtones", "Highlights"], id: \.self) { label in
                        Text(label)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary.opacity(0.85))
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, pad - 4)
            }
        }
    }
}

private struct CurveHistogramBackdropView: View {
    let scope: ScopeData
    let pad: CGFloat
    let w: CGFloat
    let h: CGFloat

    var body: some View {
        Canvas { ctx, _ in
            let usableH = max(12, h * 0.88)
            func drawHist(_ bins: [Float], color: Color, fillAlpha: Double, lineAlpha: Double) {
                guard bins.count > 1 else { return }
                var p = Path()
                p.move(to: CGPoint(x: pad, y: pad + h))
                let step = w / CGFloat(bins.count - 1)
                for (i, v) in bins.enumerated() {
                    let vx = pad + CGFloat(i) * step
                    let vy = pad + h - CGFloat(v) * usableH
                    p.addLine(to: CGPoint(x: vx, y: vy))
                }
                p.addLine(to: CGPoint(x: pad + w, y: pad + h))
                p.closeSubpath()
                ctx.fill(p, with: .color(color.opacity(fillAlpha)))
                if lineAlpha > 0 {
                    ctx.stroke(p, with: .color(color.opacity(lineAlpha)), lineWidth: 0.75)
                }
            }
            drawHist(scope.redHist, color: Color(red: 1.0, green: 0.34, blue: 0.34), fillAlpha: 0.09, lineAlpha: 0)
            drawHist(scope.greenHist, color: Color(red: 0.32, green: 0.90, blue: 0.48), fillAlpha: 0.08, lineAlpha: 0)
            drawHist(scope.blueHist, color: Color(red: 0.36, green: 0.62, blue: 1.0), fillAlpha: 0.09, lineAlpha: 0)
            drawHist(scope.lumaHist, color: .white, fillAlpha: 0.14, lineAlpha: 0.22)
        }
    }
}
