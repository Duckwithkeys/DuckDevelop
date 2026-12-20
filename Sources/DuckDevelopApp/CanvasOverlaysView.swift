//
//  CanvasOverlaysView.swift
//  DuckDevelop
//
//  Interactive on-photo overlays for:
//  - Crop box with smooth 1:1 corner/edge/pan dragging (no momentum!) +
//    Rule of Thirds, Golden Spiral, Golden Ratio, Triangle, Center, Grid & None
//  - White Balance Eyedropper click sampling
//  - Spot Removal (Heal & Clone) click-to-place & draggable source/dest pins
//  - Red-Eye / Pet-Eye click-to-place pupil ellipses
//  - Live Mask Overlay (translucent ruby tint for AI Subject/Background/Sky,
//    draggable Linear/Radial gradient handles, and interactive Brush painting)
//

import AppKit
import DuckDevelopBinding
import SwiftUI

struct CanvasInteractiveOverlay: View {
    @ObservedObject var model: DuckDevelopModel
    let imageRect: CGRect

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

            // 2. Interactive Crop Box & Guides
            if model.activeTab == .crop, let crop = model.extended?.crop {
                CropBoxOverlay(
                    crop: crop,
                    overlayType: model.cropOverlay,
                    imageRect: imageRect,
                    onChange: { l, t, r, b, held in
                        model.setCrop(left: l, top: t, right: r, bottom: b, held: held)
                    }
                )
            }

            // 3. Spot Removal (Heal / Clone)
            if model.activeTab == .spots {
                SpotRemovalCanvasOverlay(model: model, imageRect: imageRect)
            }

            // 4. Red-Eye / Pet-Eye
            if model.activeTab == .redEye {
                RedEyeCanvasOverlay(model: model, imageRect: imageRect)
            }

            // 5. Masking Overlay (AI Ruby Mask + Linear/Radial Handles + Brush Painting)
            if model.activeTab == .masks {
                MaskCanvasOverlay(model: model, imageRect: imageRect)
            }
        }
    }
}

// MARK: - Interactive Crop Box (1:1 Drag, Zero Momentum)

struct CropBoxOverlay: View {
    let crop: CropState
    let overlayType: CropOverlayType
    let imageRect: CGRect
    let onChange: (Float, Float, Float, Float, Bool) -> Void

    @State private var dragStart: (l: Float, t: Float, r: Float, b: Float)?
    @State private var draft: (l: Float, t: Float, r: Float, b: Float)?

    private var active: (l: Float, t: Float, r: Float, b: Float) {
        draft ?? (crop.left, crop.top, crop.right, crop.bottom)
    }

    var body: some View {
        let cur = active
        let box = CGRect(
            x: imageRect.minX + CGFloat(cur.l) * imageRect.width,
            y: imageRect.minY + CGFloat(cur.t) * imageRect.height,
            width: max(8, CGFloat(cur.r - cur.l) * imageRect.width),
            height: max(8, CGFloat(cur.b - cur.t) * imageRect.height)
        )

        ZStack {
            // Dim outside crop
            Path { path in
                path.addRect(imageRect)
                path.addRect(box)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            // Drag inside crop box to move whole crop window
            Rectangle()
                .fill(Color.black.opacity(0.001))
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { val in
                            let s = captureStart()
                            let w = s.r - s.l
                            let h = s.b - s.t
                            let dx = Float(val.translation.width / max(1, imageRect.width))
                            let dy = Float(val.translation.height / max(1, imageRect.height))
                            let nl = (s.l + dx).clamped(to: 0...(1 - w))
                            let nt = (s.t + dy).clamped(to: 0...(1 - h))
                            commit(nl, nt, nl + w, nt + h, ended: false)
                        }
                        .onEnded { val in
                            let s = captureStart()
                            let w = s.r - s.l
                            let h = s.b - s.t
                            let dx = Float(val.translation.width / max(1, imageRect.width))
                            let dy = Float(val.translation.height / max(1, imageRect.height))
                            let nl = (s.l + dx).clamped(to: 0...(1 - w))
                            let nt = (s.t + dy).clamped(to: 0...(1 - h))
                            commit(nl, nt, nl + w, nt + h, ended: true)
                        }
                )

            // Composition guide inside crop box
            CropGuidePath(rect: box, type: overlayType)
                .stroke(Color.white.opacity(0.62), lineWidth: 0.9)
                .allowsHitTesting(false)

            // Crisp border
            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1.5)
                .frame(width: box.width, height: box.height)
                .position(x: box.midX, y: box.midY)
                .allowsHitTesting(false)

            // 4 Corner handles
            handle(at: CGPoint(x: box.minX, y: box.minY), isCorner: true) { s, dx, dy, ended in
                commit((s.l + dx).clamped(to: 0...(s.r - 0.06)), (s.t + dy).clamped(to: 0...(s.b - 0.06)), s.r, s.b, ended: ended)
            }
            handle(at: CGPoint(x: box.maxX, y: box.minY), isCorner: true) { s, dx, dy, ended in
                commit(s.l, (s.t + dy).clamped(to: 0...(s.b - 0.06)), (s.r + dx).clamped(to: (s.l + 0.06)...1), s.b, ended: ended)
            }
            handle(at: CGPoint(x: box.minX, y: box.maxY), isCorner: true) { s, dx, dy, ended in
                commit((s.l + dx).clamped(to: 0...(s.r - 0.06)), s.t, s.r, (s.b + dy).clamped(to: (s.t + 0.06)...1), ended: ended)
            }
            handle(at: CGPoint(x: box.maxX, y: box.maxY), isCorner: true) { s, dx, dy, ended in
                commit(s.l, s.t, (s.r + dx).clamped(to: (s.l + 0.06)...1), (s.b + dy).clamped(to: (s.t + 0.06)...1), ended: ended)
            }

            // 4 Edge handles
            handle(at: CGPoint(x: box.midX, y: box.minY), isCorner: false) { s, _, dy, ended in
                commit(s.l, (s.t + dy).clamped(to: 0...(s.b - 0.06)), s.r, s.b, ended: ended)
            }
            handle(at: CGPoint(x: box.midX, y: box.maxY), isCorner: false) { s, _, dy, ended in
                commit(s.l, s.t, s.r, (s.b + dy).clamped(to: (s.t + 0.06)...1), ended: ended)
            }
            handle(at: CGPoint(x: box.minX, y: box.midY), isCorner: false) { s, dx, _, ended in
                commit((s.l + dx).clamped(to: 0...(s.r - 0.06)), s.t, s.r, s.b, ended: ended)
            }
            handle(at: CGPoint(x: box.maxX, y: box.midY), isCorner: false) { s, dx, _, ended in
                commit(s.l, s.t, (s.r + dx).clamped(to: (s.l + 0.06)...1), s.b, ended: ended)
            }
        }
    }

    private func captureStart() -> (l: Float, t: Float, r: Float, b: Float) {
        if let s = dragStart { return s }
        let s = (crop.left, crop.top, crop.right, crop.bottom)
        dragStart = s
        return s
    }

    private func commit(_ l: Float, _ t: Float, _ r: Float, _ b: Float, ended: Bool) {
        if ended {
            dragStart = nil
            draft = nil
            onChange(l, t, r, b, false)
        } else {
            draft = (l, t, r, b)
            onChange(l, t, r, b, true)
        }
    }

    private func handle(
        at point: CGPoint,
        isCorner: Bool,
        onDrag: @escaping ((l: Float, t: Float, r: Float, b: Float), Float, Float, Bool) -> Void
    ) -> some View {
        Circle()
            .fill(Color.white)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.65), lineWidth: 1.5))
            .frame(width: isCorner ? 14 : 10, height: isCorner ? 14 : 10)
            .contentShape(Rectangle().size(width: 24, height: 24))
            .position(point)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let s = captureStart()
                        let dx = Float(val.translation.width / max(1, imageRect.width))
                        let dy = Float(val.translation.height / max(1, imageRect.height))
                        onDrag(s, dx, dy, false)
                    }
                    .onEnded { val in
                        let s = captureStart()
                        let dx = Float(val.translation.width / max(1, imageRect.width))
                        let dy = Float(val.translation.height / max(1, imageRect.height))
                        onDrag(s, dx, dy, true)
                    }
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
            // Classic Fibonacci spiral + golden rectangle subdivisions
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
                    // Subdivision line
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

// MARK: - Spot Removal Canvas Overlay

struct SpotRemovalCanvasOverlay: View {
    @ObservedObject var model: DuckDevelopModel
    let imageRect: CGRect

    var body: some View {
        let spots = model.extended?.spots ?? []
        let longEdge = max(imageRect.width, imageRect.height)

        ZStack {
            // Reliable macOS hit-testing surface inside imageRect
            Color.black.opacity(0.001)
                .frame(width: imageRect.width, height: imageRect.height)
                .position(x: imageRect.midX, y: imageRect.midY)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { val in
                            // Click (minimal movement) adds a new Heal/Clone spot
                            if hypot(val.translation.width, val.translation.height) < 8 {
                                let nx = Float(val.location.x / max(1, imageRect.width)).clamped(to: 0...1)
                                let ny = Float(val.location.y / max(1, imageRect.height)).clamped(to: 0...1)
                                model.addSpot(at: nx, cy: ny)
                            }
                        }
                )

            ForEach(spots, id: \.index) { spot in
                let dst = CGPoint(
                    x: imageRect.minX + CGFloat(spot.cx) * imageRect.width,
                    y: imageRect.minY + CGFloat(spot.cy) * imageRect.height
                )
                let src = CGPoint(
                    x: imageRect.minX + CGFloat(spot.sx) * imageRect.width,
                    y: imageRect.minY + CGFloat(spot.sy) * imageRect.height
                )
                let d = max(18, CGFloat(spot.radius) * longEdge * 2)
                let isSel = model.selectedSpotIndex == spot.index

                Path { p in
                    p.move(to: src); p.addLine(to: dst)
                }
                .stroke(Color.white.opacity(isSel ? 0.9 : 0.45), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                .allowsHitTesting(false)

                // Source circle (draggable)
                Circle()
                    .fill(Color.yellow.opacity(0.12))
                    .overlay(Circle().strokeBorder(Color.yellow.opacity(isSel ? 1.0 : 0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])))
                    .frame(width: d, height: d)
                    .position(src)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { val in
                                var s = spot
                                s.sx = Float((val.location.x - imageRect.minX) / max(1, imageRect.width)).clamped(to: 0...1)
                                s.sy = Float((val.location.y - imageRect.minY) / max(1, imageRect.height)).clamped(to: 0...1)
                                model.selectedSpotIndex = spot.index
                                model.updateSpot(s, held: true)
                            }
                            .onEnded { val in
                                var s = spot
                                s.sx = Float((val.location.x - imageRect.minX) / max(1, imageRect.width)).clamped(to: 0...1)
                                s.sy = Float((val.location.y - imageRect.minY) / max(1, imageRect.height)).clamped(to: 0...1)
                                model.updateSpot(s, held: false)
                            }
                    )

                // Destination circle (draggable)
                Circle()
                    .fill(Color.white.opacity(0.08))
                    .overlay(Circle().strokeBorder(isSel ? Color.accentColor : Color.white, lineWidth: 2))
                    .frame(width: d, height: d)
                    .position(dst)
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { val in
                                var s = spot
                                s.cx = Float((val.location.x - imageRect.minX) / max(1, imageRect.width)).clamped(to: 0...1)
                                s.cy = Float((val.location.y - imageRect.minY) / max(1, imageRect.height)).clamped(to: 0...1)
                                model.selectedSpotIndex = spot.index
                                model.updateSpot(s, held: true)
                            }
                            .onEnded { val in
                                var s = spot
                                s.cx = Float((val.location.x - imageRect.minX) / max(1, imageRect.width)).clamped(to: 0...1)
                                s.cy = Float((val.location.y - imageRect.minY) / max(1, imageRect.height)).clamped(to: 0...1)
                                model.updateSpot(s, held: false)
                            }
                    )
            }
        }
    }
}

// MARK: - Red-Eye Canvas Overlay

struct RedEyeCanvasOverlay: View {
    @ObservedObject var model: DuckDevelopModel
    let imageRect: CGRect

    var body: some View {
        let eyes = model.extended?.redEyes ?? []
        let longEdge = max(imageRect.width, imageRect.height)

        ZStack {
            Color.black.opacity(0.001)
                .frame(width: imageRect.width, height: imageRect.height)
                .position(x: imageRect.midX, y: imageRect.midY)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { val in
                            let nx = Float(val.location.x / max(1, imageRect.width)).clamped(to: 0...1)
                            let ny = Float(val.location.y / max(1, imageRect.height)).clamped(to: 0...1)
                            model.addRedEye(cx: nx, cy: ny)
                        }
                )

            ForEach(eyes, id: \.index) { eye in
                let pt = CGPoint(
                    x: imageRect.minX + CGFloat(eye.cx) * imageRect.width,
                    y: imageRect.minY + CGFloat(eye.cy) * imageRect.height
                )
                let w = max(16, CGFloat(eye.rx) * longEdge * 2)
                let h = max(16, CGFloat(eye.ry) * longEdge * 2)
                Ellipse()
                    .fill(Color.red.opacity(0.15))
                    .overlay(Ellipse().strokeBorder(Color.red, lineWidth: 2))
                    .frame(width: w, height: h)
                    .position(pt)
            }
        }
    }
}

// MARK: - Live Mask Overlay (Ruby Tint + Gradient Handles + Interactive Brush)

struct MaskCanvasOverlay: View {
    @ObservedObject var model: DuckDevelopModel
    let imageRect: CGRect

    @State private var activeStroke: [CGPoint] = []

    var body: some View {
        let masks = model.extended?.masks ?? []
        let selected = model.selectedMaskIndex.flatMap { idx in masks.first(where: { $0.index == idx }) }

        ZStack {
            if let mask = selected, !mask.hidden {
                // 1. Ruby-red mask visualization when Show Mask Overlay is ON
                if model.showMaskOverlay {
                    maskVisualOverlay(for: mask)
                        .frame(width: imageRect.width, height: imageRect.height)
                        .position(x: imageRect.midX, y: imageRect.midY)
                        .allowsHitTesting(false)
                }

                // 2. Interactive handles for Linear Gradient
                if mask.kind == "Linear Gradient" {
                    let p0 = CGPoint(x: imageRect.minX + CGFloat(mask.x0) * imageRect.width,
                                     y: imageRect.minY + CGFloat(mask.y0) * imageRect.height)
                    let p1 = CGPoint(x: imageRect.minX + CGFloat(mask.x1) * imageRect.width,
                                     y: imageRect.minY + CGFloat(mask.y1) * imageRect.height)
                    Path { p in p.move(to: p0); p.addLine(to: p1) }
                        .stroke(Color.white, lineWidth: 1.5)
                        .allowsHitTesting(false)

                    maskPin(at: p0, color: .red) { nx, ny, ended in
                        model.updateMaskGeometry(index: mask.index, x0: nx, y0: ny, x1: mask.x1, y1: mask.y1, feather: mask.feather, held: !ended)
                    }
                    maskPin(at: p1, color: .white) { nx, ny, ended in
                        model.updateMaskGeometry(index: mask.index, x0: mask.x0, y0: mask.y0, x1: nx, y1: ny, feather: mask.feather, held: !ended)
                    }
                }

                // 3. Interactive handles for Radial Gradient
                if mask.kind == "Radial Gradient" {
                    let center = CGPoint(x: imageRect.minX + CGFloat(mask.x0) * imageRect.width,
                                         y: imageRect.minY + CGFloat(mask.y0) * imageRect.height)
                    let rx = max(12, CGFloat(abs(mask.x1 - mask.x0)) * imageRect.width)
                    let ry = max(12, CGFloat(abs(mask.y1 - mask.y0)) * imageRect.height)
                    Ellipse()
                        .strokeBorder(Color.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        .frame(width: rx * 2, height: ry * 2)
                        .position(center)
                        .allowsHitTesting(false)

                    maskPin(at: center, color: .red) { nx, ny, ended in
                        let dx = mask.x1 - mask.x0
                        let dy = mask.y1 - mask.y0
                        model.updateMaskGeometry(index: mask.index, x0: nx, y0: ny, x1: nx + dx, y1: ny + dy, feather: mask.feather, held: !ended)
                    }
                    maskPin(at: CGPoint(x: center.x + rx, y: center.y + ry), color: .white) { nx, ny, ended in
                        model.updateMaskGeometry(index: mask.index, x0: mask.x0, y0: mask.y0, x1: nx, y1: ny, feather: mask.feather, held: !ended)
                    }
                }

                // 4. Interactive Brush painting directly on the photo
                if mask.kind == "Brush" {
                    Color.black.opacity(0.001)
                        .frame(width: imageRect.width, height: imageRect.height)
                        .position(x: imageRect.midX, y: imageRect.midY)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    activeStroke.append(val.location)
                                }
                                .onEnded { _ in
                                    var flat: [Float] = []
                                    flat.reserveCapacity(activeStroke.count * 2)
                                    for pt in activeStroke {
                                        flat.append(Float(pt.x / max(1, imageRect.width)).clamped(to: 0...1))
                                        flat.append(Float(pt.y / max(1, imageRect.height)).clamped(to: 0...1))
                                    }
                                    activeStroke.removeAll()
                                    if !flat.isEmpty {
                                        model.addMaskBrushStroke(index: mask.index, pointsXY: flat)
                                    }
                                }
                        )

                    if !activeStroke.isEmpty {
                        Path { p in
                            for (i, pt) in activeStroke.enumerated() {
                                let absPt = CGPoint(x: imageRect.minX + pt.x, y: imageRect.minY + pt.y)
                                if i == 0 { p.move(to: absPt) } else { p.addLine(to: absPt) }
                            }
                        }
                        .stroke(
                            Color.red.opacity(0.45),
                            style: StrokeStyle(
                                lineWidth: max(10, CGFloat(model.maskBrushRadius) * max(imageRect.width, imageRect.height) * 2),
                                lineCap: .round,
                                lineJoin: .round
                            )
                        )
                        .allowsHitTesting(false)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func maskVisualOverlay(for mask: MaskItem) -> some View {
        if mask.kind == "AI Mask",
           let img = Self.makeRubyMaskImage(alpha: mask.previewAlpha, width: Int(mask.previewW), height: Int(mask.previewH), invert: mask.invert) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
        } else if mask.kind == "Linear Gradient" {
            LinearGradient(
                colors: mask.invert ? [.clear, Color.red.opacity(0.42)] : [Color.red.opacity(0.42), .clear],
                startPoint: UnitPoint(x: CGFloat(mask.x0), y: CGFloat(mask.y0)),
                endPoint: UnitPoint(x: CGFloat(mask.x1), y: CGFloat(mask.y1))
            )
        } else if mask.kind == "Radial Gradient" {
            let rx = max(0.05, CGFloat(abs(mask.x1 - mask.x0)))
            RadialGradient(
                colors: mask.invert ? [.clear, Color.red.opacity(0.42)] : [Color.red.opacity(0.42), .clear],
                center: UnitPoint(x: CGFloat(mask.x0), y: CGFloat(mask.y0)),
                startRadius: 0,
                endRadius: rx * max(imageRect.width, imageRect.height)
            )
        }
    }

    private func maskPin(at point: CGPoint, color: Color, onDrag: @escaping (Float, Float, Bool) -> Void) -> some View {
        Circle()
            .fill(color)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.7), lineWidth: 1.5))
            .frame(width: 14, height: 14)
            .position(point)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let nx = Float((val.location.x - imageRect.minX) / max(1, imageRect.width)).clamped(to: 0...1)
                        let ny = Float((val.location.y - imageRect.minY) / max(1, imageRect.height)).clamped(to: 0...1)
                        onDrag(nx, ny, false)
                    }
                    .onEnded { val in
                        let nx = Float((val.location.x - imageRect.minX) / max(1, imageRect.width)).clamped(to: 0...1)
                        let ny = Float((val.location.y - imageRect.minY) / max(1, imageRect.height)).clamped(to: 0...1)
                        onDrag(nx, ny, true)
                    }
            )
    }

    private static func makeRubyMaskImage(alpha: Data, width: Int, height: Int, invert: Bool) -> NSImage? {
        guard width > 0, height > 0, alpha.count >= width * height else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        alpha.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<(width * height) {
                let rawA = invert ? (255 &- ptr[i]) : ptr[i]
                let a = UInt8((Int(rawA) * 125) / 255)
                rgba[i * 4] = a          // premultiplied red
                rgba[i * 4 + 1] = a / 6  // subtle tint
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
