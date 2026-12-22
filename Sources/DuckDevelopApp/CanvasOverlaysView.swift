//
//  CanvasOverlaysView.swift
//  DuckDevelop
//
//  Interactive on-photo overlays for:
//  - Rock-solid uncropped Crop box + Rule of Thirds, Golden Spiral, Golden Ratio, Triangle, Center, Grid
//  - White Balance Eyedropper click sampling
//  - RAWmakase-style Multi-Component Masking:
//    * Exact composited ruby-red overlay (AI Subject/Sky + Add/Subtract/Intersect Brush & Gradients)
//    * Auto-hides ruby overlay while adjusting sliders
//    * Live circular Brush cursor tracking the pointer with inner core + outer feather ring & +/− sign
//    * Draggable Linear & Radial gradient handles
//

import AppKit
import DuckDevelopBinding
import SwiftUI

struct CanvasInteractiveOverlay: View {
    @ObservedObject var model: DuckDevelopModel
    let imageRect: CGRect
    @State private var tatChannel: UInt8?
    @State private var tatStartValue: Float = 0
    @State private var tatLiveValue: Float = 0
    @State private var tatAnchor: CGPoint?
    @State private var tatSampledColor: Color = .white
    @State private var tatDidChange = false

    var body: some View {
        ZStack {
            // 1. White Balance Eyedropper
            if model.isWBEyedropperActive {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { loc in
                        let nx = (loc.x - imageRect.minX) / max(1, imageRect.width)
                        let ny = (loc.y - imageRect.minY) / max(1, imageRect.height)
                        guard (0...1).contains(nx), (0...1).contains(ny) else { return }
                        model.pickWBAtNormalizedPoint(nx, ny)
                    }
                    .overlay(alignment: .top) {
                        Label("Click any neutral grey or white area to set White Balance (Esc to cancel)", systemImage: "eyedropper")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.top, 64)
                    }
            }

            // 1b. Point Color Eyedropper
            if model.isPointColorPickerActive {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { loc in
                        let nx = (loc.x - imageRect.minX) / max(1, imageRect.width)
                        let ny = (loc.y - imageRect.minY) / max(1, imageRect.height)
                        guard (0...1).contains(nx), (0...1).contains(ny) else { return }
                        model.addPointColorAtNormalizedPoint(nx, ny)
                    }
                    .overlay(alignment: .top) {
                        Label("Click any color on the photo to add a Point Color swatch", systemImage: "eyedropper")
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.top, 64)
                    }
            }

            // 1b2. Color Range Mask Eyedropper
            if model.isColorRangePickerActive {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .onTapGesture { loc in
                        let nx = (loc.x - imageRect.minX) / max(1, imageRect.width)
                        let ny = (loc.y - imageRect.minY) / max(1, imageRect.height)
                        guard (0...1).contains(nx), (0...1).contains(ny) else { return }
                        model.addColorRangeMaskAtNormalizedPoint(nx, ny)
                    }
                    .overlay(alignment: .top) {
                        Label("Click any color to sample a Color Range mask (Esc to cancel)", systemImage: "eyedropper.halffull")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.7), in: Capsule())
                            .padding(.top, 64)
                    }
            }

            // 1c. Color Mixer Targeted Adjustment Tool (lightweight drag up/down on any color)
            if model.isMixerTATActive {
                let names = ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta"]
                let compName = model.mixerTATComponent == 0 ? "Hue" : (model.mixerTATComponent == 1 ? "Saturation" : "Luminance")
                ZStack {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    if tatChannel == nil {
                                        let nx = (val.startLocation.x - imageRect.minX) / max(1, imageRect.width)
                                        let ny = (val.startLocation.y - imageRect.minY) / max(1, imageRect.height)
                                        guard (0...1).contains(nx), (0...1).contains(ny),
                                              let rgb = model.sampleRGBAtNormalizedPoint(nx, ny) else { return }
                                        let ch = DuckDevelopModel.hslChannelForRGB(r: rgb.r, g: rgb.g, b: rgb.b)
                                        tatChannel = ch
                                        tatAnchor = val.startLocation
                                        tatSampledColor = Color(red: Double(rgb.r), green: Double(rgb.g), blue: Double(rgb.b))
                                        tatDidChange = false
                                        if let item = model.extended?.hsl.first(where: { $0.index == ch }) {
                                            tatStartValue = model.mixerTATComponent == 0 ? item.hue : (model.mixerTATComponent == 1 ? item.saturation : item.luminance)
                                        } else {
                                            tatStartValue = 0
                                        }
                                        tatLiveValue = tatStartValue
                                    }
                                    guard let ch = tatChannel else { return }
                                    // Smooth sensitivity: 320pt = full range; hold ⌥/⇧ for fine control
                                    let fine = NSEvent.modifierFlags.contains(.option) || NSEvent.modifierFlags.contains(.shift)
                                    let sensitivity: Double = fine ? 640.0 : 320.0
                                    let delta = Float(-val.translation.height / sensitivity)
                                    let next = min(1, max(-1, tatStartValue + delta))
                                    // Step by whole percentage points to avoid flooding SwiftUI & Rust
                                    let nextPct = Int((next * 100).rounded())
                                    let livePct = Int((tatLiveValue * 100).rounded())
                                    guard nextPct != livePct else { return }
                                    tatLiveValue = Float(nextPct) / 100.0
                                    tatDidChange = true
                                    model.setHSL(channel: ch, component: model.mixerTATComponent, value: tatLiveValue, held: true)
                                }
                                .onEnded { _ in
                                    if let ch = tatChannel, tatDidChange {
                                        model.setHSL(channel: ch, component: model.mixerTATComponent, value: tatLiveValue, held: false)
                                    }
                                    tatChannel = nil
                                    tatAnchor = nil
                                    tatDidChange = false
                                }
                        )

                    // Minimal lightweight drag gauge & value pill (no heavy blur/shadow)
                    if let ch = tatChannel, let anchor = tatAnchor {
                        let signed = Int((tatLiveValue * 100).rounded())
                        let valueText = signed > 0 ? "+\(signed)" : "\(signed)"
                        let pillX = min(max(anchor.x + 84, imageRect.minX + 76), imageRect.maxX - 76)

                        Capsule()
                            .fill(Color.black.opacity(0.55))
                            .frame(width: 4, height: 76)
                            .position(anchor)
                            .allowsHitTesting(false)

                        Circle()
                            .fill(tatSampledColor)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                            .position(x: anchor.x, y: anchor.y - CGFloat(tatLiveValue) * 38)
                            .allowsHitTesting(false)

                        HStack(spacing: 5) {
                            Circle()
                                .fill(tatSampledColor)
                                .frame(width: 8, height: 8)
                            Text("\(names[Int(ch)]) \(compName)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                            Text(valueText)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .position(x: pillX, y: anchor.y)
                        .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .top) {
                    let text = tatChannel.map { ch -> String in
                        let s = Int((tatLiveValue * 100).rounded())
                        return "\(names[Int(ch)]) \(compName): \(s > 0 ? "+\(s)" : "\(s)")"
                    } ?? "Drag up/down on any color to adjust \(compName)  •  Esc to exit"
                    Label(text, systemImage: "arrow.up.and.down.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.68), in: Capsule())
                        .padding(.top, 64)
                }
            }

            // 2. Interactive Crop Box & Guides (photo stays uncropped & rock-solid underneath!)
            if model.showInspector && model.activeTab == .crop {
                let box = model.draftCrop ?? (
                    l: model.extended?.crop.left ?? 0,
                    t: model.extended?.crop.top ?? 0,
                    r: model.extended?.crop.right ?? 1,
                    b: model.extended?.crop.bottom ?? 1
                )
                let lockedNormRatio: Float? = {
                    guard let info = model.photoInfo, info.width > 0, info.height > 0 else { return nil }
                    let origAspect = CGFloat(info.width) / CGFloat(info.height)
                    return model.cropAspectRatio.ratio(originalAspect: origAspect).map { Float($0 / origAspect) }
                }()
                CropBoxOverlay(
                    boxTuple: box,
                    overlayType: model.cropOverlay,
                    lockedNormRatio: lockedNormRatio,
                    imageRect: imageRect,
                    onUpdate: { l, t, r, b in
                        model.draftCrop = (l: l, t: t, r: r, b: b)
                    },
                    onCommit: { model.commitCropAndReturn() }
                )
            }

            // 3. Masking Overlay (Composited Ruby Overlay + Live Brush Cursor + Gradient Handles)
            if model.showInspector && model.activeTab == .masks {
                MaskCanvasOverlay(model: model, imageRect: imageRect)
            }
        }
    }
}

// MARK: - Interactive Crop Box (1:1 Drag, Rock-Solid Photo Underneath)

struct CropBoxOverlay: View {
    let boxTuple: (l: Float, t: Float, r: Float, b: Float)
    let overlayType: CropOverlayType
    let lockedNormRatio: Float?
    let imageRect: CGRect
    let onUpdate: (Float, Float, Float, Float) -> Void
    let onCommit: () -> Void

    @State private var dragStart: (l: Float, t: Float, r: Float, b: Float)?

    var body: some View {
        let cur = boxTuple
        let box = CGRect(
            x: imageRect.minX + CGFloat(cur.l) * imageRect.width,
            y: imageRect.minY + CGFloat(cur.t) * imageRect.height,
            width: max(8, CGFloat(cur.r - cur.l) * imageRect.width),
            height: max(8, CGFloat(cur.b - cur.t) * imageRect.height)
        )

        ZStack {
            Path { path in
                path.addRect(imageRect)
                path.addRect(box)
            }
            .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            // Drag anywhere inside crop box to move the entire crop frame smoothly
            Rectangle()
                .fill(Color.black.opacity(0.001))
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { val in
                            let s = captureStart()
                            let w = s.r - s.l
                            let h = s.b - s.t
                            let dx = Float(val.translation.width / max(1, imageRect.width))
                            let dy = Float(val.translation.height / max(1, imageRect.height))
                            let nl = (s.l + dx).clamped(to: 0...(1 - w))
                            let nt = (s.t + dy).clamped(to: 0...(1 - h))
                            onUpdate(nl, nt, nl + w, nt + h)
                        }
                        .onEnded { _ in dragStart = nil }
                )

            CropGuidePath(rect: box, type: overlayType)
                .stroke(Color.white.opacity(0.65), lineWidth: 0.9)
                .allowsHitTesting(false)

            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1.5)
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
                .allowsHitTesting(false)

            handle(at: CGPoint(x: box.minX, y: box.minY), isCorner: true) { s, dx, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate((s.l + dx).clamped(to: 0...(s.r - 0.06)), (s.t + dy).clamped(to: 0...(s.b - 0.06)), s.r, s.b)
                    return
                }
                let minH = max(0.06, 0.06 / k)
                let maxH = max(minH, min(s.b, s.r / k))
                let rawH = max(s.b - (s.t + dy), (s.r - (s.l + dx)) / k)
                let h = rawH.clamped(to: minH...maxH)
                let w = h * k
                onUpdate(s.r - w, s.b - h, s.r, s.b)
            }
            handle(at: CGPoint(x: box.maxX, y: box.minY), isCorner: true) { s, dx, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, (s.t + dy).clamped(to: 0...(s.b - 0.06)), (s.r + dx).clamped(to: (s.l + 0.06)...1), s.b)
                    return
                }
                let minH = max(0.06, 0.06 / k)
                let maxH = max(minH, min(s.b, (1 - s.l) / k))
                let rawH = max(s.b - (s.t + dy), ((s.r + dx) - s.l) / k)
                let h = rawH.clamped(to: minH...maxH)
                let w = h * k
                onUpdate(s.l, s.b - h, s.l + w, s.b)
            }
            handle(at: CGPoint(x: box.minX, y: box.maxY), isCorner: true) { s, dx, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate((s.l + dx).clamped(to: 0...(s.r - 0.06)), s.t, s.r, (s.b + dy).clamped(to: (s.t + 0.06)...1))
                    return
                }
                let minH = max(0.06, 0.06 / k)
                let maxH = max(minH, min(1 - s.t, s.r / k))
                let rawH = max((s.b + dy) - s.t, (s.r - (s.l + dx)) / k)
                let h = rawH.clamped(to: minH...maxH)
                let w = h * k
                onUpdate(s.r - w, s.t, s.r, s.t + h)
            }
            handle(at: CGPoint(x: box.maxX, y: box.maxY), isCorner: true) { s, dx, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, s.t, (s.r + dx).clamped(to: (s.l + 0.06)...1), (s.b + dy).clamped(to: (s.t + 0.06)...1))
                    return
                }
                let minH = max(0.06, 0.06 / k)
                let maxH = max(minH, min(1 - s.t, (1 - s.l) / k))
                let rawH = max((s.b + dy) - s.t, ((s.r + dx) - s.l) / k)
                let h = rawH.clamped(to: minH...maxH)
                let w = h * k
                onUpdate(s.l, s.t, s.l + w, s.t + h)
            }

            handle(at: CGPoint(x: box.midX, y: box.minY), isCorner: false) { s, _, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, (s.t + dy).clamped(to: 0...(s.b - 0.06)), s.r, s.b)
                    return
                }
                let midX = (s.l + s.r) * 0.5
                let minH = max(0.06, 0.06 / k)
                let maxH = max(minH, min(s.b, min(midX, 1 - midX) * 2 / k))
                let h = (s.b - (s.t + dy)).clamped(to: minH...maxH)
                let w = h * k
                onUpdate(midX - w * 0.5, s.b - h, midX + w * 0.5, s.b)
            }
            handle(at: CGPoint(x: box.midX, y: box.maxY), isCorner: false) { s, _, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, s.t, s.r, (s.b + dy).clamped(to: (s.t + 0.06)...1))
                    return
                }
                let midX = (s.l + s.r) * 0.5
                let minH = max(0.06, 0.06 / k)
                let maxH = max(minH, min(1 - s.t, min(midX, 1 - midX) * 2 / k))
                let h = ((s.b + dy) - s.t).clamped(to: minH...maxH)
                let w = h * k
                onUpdate(midX - w * 0.5, s.t, midX + w * 0.5, s.t + h)
            }
            handle(at: CGPoint(x: box.minX, y: box.midY), isCorner: false) { s, dx, _ in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate((s.l + dx).clamped(to: 0...(s.r - 0.06)), s.t, s.r, s.b)
                    return
                }
                let midY = (s.t + s.b) * 0.5
                let minW = max(0.06, 0.06 * k)
                let maxW = max(minW, min(s.r, min(midY, 1 - midY) * 2 * k))
                let w = (s.r - (s.l + dx)).clamped(to: minW...maxW)
                let h = w / k
                onUpdate(s.r - w, midY - h * 0.5, s.r, midY + h * 0.5)
            }
            handle(at: CGPoint(x: box.maxX, y: box.midY), isCorner: false) { s, dx, _ in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, s.t, (s.r + dx).clamped(to: (s.l + 0.06)...1), s.b)
                    return
                }
                let midY = (s.t + s.b) * 0.5
                let minW = max(0.06, 0.06 * k)
                let maxW = max(minW, min(1 - s.l, min(midY, 1 - midY) * 2 * k))
                let w = ((s.r + dx) - s.l).clamped(to: minW...maxW)
                let h = w / k
                onUpdate(s.l, midY - h * 0.5, s.l + w, midY + h * 0.5)
            }
        }
    }

    private func captureStart() -> (l: Float, t: Float, r: Float, b: Float) {
        if let s = dragStart { return s }
        dragStart = boxTuple
        return boxTuple
    }

    private func handle(
        at point: CGPoint,
        isCorner: Bool,
        onDrag: @escaping ((l: Float, t: Float, r: Float, b: Float), Float, Float) -> Void
    ) -> some View {
        RoundedRectangle(cornerRadius: isCorner ? 3 : 2)
            .fill(Color.white)
            .overlay(RoundedRectangle(cornerRadius: isCorner ? 3 : 2).strokeBorder(Color.black.opacity(0.65), lineWidth: 1.2))
            .frame(width: isCorner ? 14 : 18, height: isCorner ? 14 : 6)
            .contentShape(Rectangle().size(width: 28, height: 28))
            .position(point)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let s = captureStart()
                        let dx = Float(val.translation.width / max(1, imageRect.width))
                        let dy = Float(val.translation.height / max(1, imageRect.height))
                        onDrag(s, dx, dy)
                    }
                    .onEnded { _ in dragStart = nil }
            )
    }
}

struct CropGuidePath: Shape {
    let rect: CGRect
    let type: CropOverlayType

    func path(in _: CGRect) -> Path {
        var p = Path()
        guard rect.width > 4, rect.height > 4 else { return p }
        switch type {
        case .none:
            break
        case .center:
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        case .ruleOfThirds:
            for i in 1...2 {
                let x = rect.minX + rect.width * CGFloat(i) / 3
                let y = rect.minY + rect.height * CGFloat(i) / 3
                p.move(to: CGPoint(x: x, y: rect.minY)); p.addLine(to: CGPoint(x: x, y: rect.maxY))
                p.move(to: CGPoint(x: rect.minX, y: y)); p.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        case .goldenRatio:
            let phi: CGFloat = 0.381966
            for f in [phi, 1 - phi] {
                let x = rect.minX + rect.width * f
                let y = rect.minY + rect.height * f
                p.move(to: CGPoint(x: x, y: rect.minY)); p.addLine(to: CGPoint(x: x, y: rect.maxY))
                p.move(to: CGPoint(x: rect.minX, y: y)); p.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        case .triangles:
            p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            let dx = rect.width, dy = -rect.height
            let len2 = dx * dx + dy * dy
            let proj1 = ((-rect.height) * dy) / len2
            let f1 = CGPoint(x: rect.minX + proj1 * dx, y: rect.maxY + proj1 * dy)
            p.move(to: CGPoint(x: rect.minX, y: rect.minY)); p.addLine(to: f1)
            let proj2 = (rect.width * dx) / len2
            let f2 = CGPoint(x: rect.minX + proj2 * dx, y: rect.maxY + proj2 * dy)
            p.move(to: CGPoint(x: rect.maxX, y: rect.maxY)); p.addLine(to: f2)
        case .goldenSpiral:
            var r = rect
            let invPhi: CGFloat = 0.6180339887
            for step in 0..<8 {
                let dir = step % 4
                let sq: CGRect
                let center: CGPoint
                let startAngle: CGFloat
                switch dir {
                case 0:
                    let s = r.width * invPhi
                    sq = CGRect(x: r.minX, y: r.minY, width: s, height: r.height)
                    p.move(to: CGPoint(x: sq.maxX, y: sq.minY)); p.addLine(to: CGPoint(x: sq.maxX, y: sq.maxY))
                    r = CGRect(x: r.minX + s, y: r.minY, width: r.width - s, height: r.height)
                    center = CGPoint(x: sq.maxX, y: sq.maxY)
                    startAngle = .pi
                case 1:
                    let s = r.height * invPhi
                    sq = CGRect(x: r.minX, y: r.minY, width: r.width, height: s)
                    p.move(to: CGPoint(x: sq.minX, y: sq.maxY)); p.addLine(to: CGPoint(x: sq.maxX, y: sq.maxY))
                    r = CGRect(x: r.minX, y: r.minY + s, width: r.width, height: r.height - s)
                    center = CGPoint(x: sq.minX, y: sq.maxY)
                    startAngle = -.pi / 2
                case 2:
                    let s = r.width * invPhi
                    sq = CGRect(x: r.maxX - s, y: r.minY, width: s, height: r.height)
                    p.move(to: CGPoint(x: sq.minX, y: sq.minY)); p.addLine(to: CGPoint(x: sq.minX, y: sq.maxY))
                    r = CGRect(x: r.minX, y: r.minY, width: r.width - s, height: r.height)
                    center = CGPoint(x: sq.minX, y: sq.minY)
                    startAngle = 0
                default:
                    let s = r.height * invPhi
                    sq = CGRect(x: r.minX, y: r.maxY - s, width: r.width, height: s)
                    p.move(to: CGPoint(x: sq.minX, y: sq.minY)); p.addLine(to: CGPoint(x: sq.maxX, y: sq.minY))
                    r = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - s)
                    center = CGPoint(x: sq.maxX, y: sq.minY)
                    startAngle = .pi / 2
                }
                let rx = sq.width, ry = sq.height
                let steps = 24
                for k in 0...steps {
                    let a = startAngle + (.pi / 2) * CGFloat(k) / CGFloat(steps)
                    let pt = CGPoint(x: center.x + cos(a) * rx, y: center.y + sin(a) * ry)
                    if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
            }
        case .grid:
            for i in 1...5 {
                let x = rect.minX + rect.width * CGFloat(i) / 6
                let y = rect.minY + rect.height * CGFloat(i) / 6
                p.move(to: CGPoint(x: x, y: rect.minY)); p.addLine(to: CGPoint(x: x, y: rect.maxY))
                p.move(to: CGPoint(x: rect.minX, y: y)); p.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
        }
        return p
    }
}

// MARK: - RAWmakase-Style Multi-Component Mask Canvas Overlay

struct MaskCanvasOverlay: View {
    @ObservedObject var model: DuckDevelopModel
    let imageRect: CGRect

    @State private var activeStroke: [CGPoint] = []
    @State private var hoverPoint: CGPoint?

    var body: some View {
        let masks = model.extended?.masks ?? []
        let selected = model.selectedMaskIndex.flatMap { idx in masks.first(where: { $0.index == idx }) }
        let selectedComp = selected.flatMap { m in
            model.selectedMaskComponentIndex.flatMap { ci in m.components.first(where: { $0.index == ci }) } ?? m.components.last
        }

        ZStack {
            if let mask = selected, !mask.hidden {
                // 1. Exact Composited Ruby-Red Mask Overlay (auto-hides when editing sliders!)
                if model.showMaskOverlay && !model.isEditingMaskSlider,
                   let img = Self.makeRubyMaskImage(alpha: mask.previewAlpha, width: Int(mask.previewW), height: Int(mask.previewH)) {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: imageRect.width, height: imageRect.height)
                        .position(x: imageRect.midX, y: imageRect.midY)
                        .allowsHitTesting(false)
                }

                // Crop mapping: RAWmakase masks live in full-frame [0, 1]² space,
                // while `imageRect` displays the active crop [cl..cr, ct..cb].
                let cl = model.extended?.crop.left ?? 0
                let ct = model.extended?.crop.top ?? 0
                let cw = max(0.01, (model.extended?.crop.right ?? 1) - cl)
                let ch = max(0.01, (model.extended?.crop.bottom ?? 1) - ct)

                // 2. Interactive Handles for Selected Linear Gradient Component
                if let comp = selectedComp, comp.kind == "Linear Gradient" {
                    let p0 = CGPoint(x: imageRect.minX + CGFloat((comp.x0 - cl) / cw) * imageRect.width,
                                     y: imageRect.minY + CGFloat((comp.y0 - ct) / ch) * imageRect.height)
                    let p1 = CGPoint(x: imageRect.minX + CGFloat((comp.x1 - cl) / cw) * imageRect.width,
                                     y: imageRect.minY + CGFloat((comp.y1 - ct) / ch) * imageRect.height)
                    Path { p in p.move(to: p0); p.addLine(to: p1) }
                        .stroke(Color.white, lineWidth: 1.5)
                        .allowsHitTesting(false)

                    maskPin(at: p0, color: comp.op == "Subtract" ? .orange : .red) { nx, ny, ended in
                        model.updateComponentGeometry(maskIndex: mask.index, compIndex: comp.index, x0: nx, y0: ny, x1: comp.x1, y1: comp.y1, feather: comp.feather, held: !ended)
                    }
                    maskPin(at: p1, color: .white) { nx, ny, ended in
                        model.updateComponentGeometry(maskIndex: mask.index, compIndex: comp.index, x0: comp.x0, y0: comp.y0, x1: nx, y1: ny, feather: comp.feather, held: !ended)
                    }
                }

                // 3. Interactive Handles for Selected Radial Gradient Component
                if let comp = selectedComp, comp.kind == "Radial Gradient" {
                    let center = CGPoint(x: imageRect.minX + CGFloat((comp.x0 - cl) / cw) * imageRect.width,
                                         y: imageRect.minY + CGFloat((comp.y0 - ct) / ch) * imageRect.height)
                    let rx = max(12, CGFloat(abs(comp.x1 - comp.x0) / cw) * imageRect.width)
                    let ry = max(12, CGFloat(abs(comp.y1 - comp.y0) / ch) * imageRect.height)
                    Ellipse()
                        .strokeBorder(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .frame(width: rx * 2, height: ry * 2)
                        .position(center)
                        .allowsHitTesting(false)

                    maskPin(at: center, color: comp.op == "Subtract" ? .orange : .red) { nx, ny, ended in
                        let dx = comp.x1 - comp.x0
                        let dy = comp.y1 - comp.y0
                        model.updateComponentGeometry(maskIndex: mask.index, compIndex: comp.index, x0: nx, y0: ny, x1: nx + dx, y1: ny + dy, feather: comp.feather, held: !ended)
                    }
                    maskPin(at: CGPoint(x: center.x + rx, y: center.y + ry), color: .white) { nx, ny, ended in
                        model.updateComponentGeometry(maskIndex: mask.index, compIndex: comp.index, x0: comp.x0, y0: comp.y0, x1: nx, y1: ny, feather: comp.feather, held: !ended)
                    }
                }

                // 4. Interactive Brush Painting + Live Circular Pointer Cursor!
                if let comp = selectedComp, comp.kind == "Brush" {
                    let isSubtract = (comp.op == "Subtract")
                    let longEdge = max(imageRect.width, imageRect.height)
                    let outerDiam = max(12, CGFloat(model.maskBrushRadius) * longEdge * 2)
                    let innerDiam = max(4, outerDiam * CGFloat(1.0 - model.maskBrushFeather * 0.85))

                    Color.black.opacity(0.001)
                        .frame(width: imageRect.width, height: imageRect.height)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let loc):
                                hoverPoint = CGPoint(x: imageRect.minX + loc.x, y: imageRect.minY + loc.y)
                            case .ended:
                                hoverPoint = nil
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    hoverPoint = CGPoint(x: imageRect.minX + val.location.x, y: imageRect.minY + val.location.y)
                                    activeStroke.append(val.location)
                                }
                                .onEnded { _ in
                                    var flat: [Float] = []
                                    flat.reserveCapacity(activeStroke.count * 2)
                                    for pt in activeStroke {
                                        let sx = Float(pt.x / max(1, imageRect.width)).clamped(to: 0...1)
                                        let sy = Float(pt.y / max(1, imageRect.height)).clamped(to: 0...1)
                                        flat.append((cl + sx * cw).clamped(to: 0...1))
                                        flat.append((ct + sy * ch).clamped(to: 0...1))
                                    }
                                    activeStroke.removeAll()
                                    if !flat.isEmpty {
                                        model.addMaskBrushStroke(index: mask.index, pointsXY: flat)
                                    }
                                }
                        )
                        .position(x: imageRect.midX, y: imageRect.midY)

                    // Live in-flight stroke preview
                    if !activeStroke.isEmpty {
                        Path { p in
                            for (i, pt) in activeStroke.enumerated() {
                                let absPt = CGPoint(x: imageRect.minX + pt.x, y: imageRect.minY + pt.y)
                                if i == 0 { p.move(to: absPt) } else { p.addLine(to: absPt) }
                            }
                        }
                        .stroke(
                            isSubtract ? Color.cyan.opacity(0.45) : Color.red.opacity(0.48),
                            style: StrokeStyle(lineWidth: outerDiam, lineCap: .round, lineJoin: .round)
                        )
                        .allowsHitTesting(false)
                    }

                    // Live circular brush cursor following the pointer!
                    if let cursor = hoverPoint {
                        ZStack {
                            Circle()
                                .strokeBorder(
                                    (isSubtract ? Color.orange : Color.white).opacity(0.85),
                                    style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                                )
                                .frame(width: outerDiam, height: outerDiam)
                            Circle()
                                .strokeBorder(isSubtract ? Color.orange : Color.white, lineWidth: 1.5)
                                .frame(width: innerDiam, height: innerDiam)
                            Text(isSubtract ? "−" : "+")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(isSubtract ? Color.orange : Color.white)
                                .shadow(color: .black, radius: 2)
                        }
                        .position(cursor)
                        .allowsHitTesting(false)
                    }
                }
            }
        }
    }

    private func maskPin(at point: CGPoint, color: Color, onDrag: @escaping (Float, Float, Bool) -> Void) -> some View {
        let cl = model.extended?.crop.left ?? 0
        let ct = model.extended?.crop.top ?? 0
        let cw = max(0.01, (model.extended?.crop.right ?? 1) - cl)
        let ch = max(0.01, (model.extended?.crop.bottom ?? 1) - ct)
        return Circle()
            .fill(color)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.7), lineWidth: 1.5))
            .frame(width: 14, height: 14)
            .position(point)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let sx = Float((val.location.x - imageRect.minX) / max(1, imageRect.width)).clamped(to: 0...1)
                        let sy = Float((val.location.y - imageRect.minY) / max(1, imageRect.height)).clamped(to: 0...1)
                        onDrag((cl + sx * cw).clamped(to: 0...1), (ct + sy * ch).clamped(to: 0...1), false)
                    }
                    .onEnded { val in
                        let sx = Float((val.location.x - imageRect.minX) / max(1, imageRect.width)).clamped(to: 0...1)
                        let sy = Float((val.location.y - imageRect.minY) / max(1, imageRect.height)).clamped(to: 0...1)
                        onDrag((cl + sx * cw).clamped(to: 0...1), (ct + sy * ch).clamped(to: 0...1), true)
                    }
            )
    }

    private static func makeRubyMaskImage(alpha: Data, width: Int, height: Int) -> NSImage? {
        guard width > 0, height > 0, alpha.count >= width * height else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        alpha.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<(width * height) {
                let rawA = ptr[i]
                let a = UInt8((Int(rawA) * 125) / 255)
                rgba[i * 4] = a
                rgba[i * 4 + 1] = a / 6
                rgba[i * 4 + 2] = a / 6
                rgba[i * 4 + 3] = a
            }
        }
        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }
}

private extension Float {
    func clamped(to range: ClosedRange<Float>) -> Float {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
