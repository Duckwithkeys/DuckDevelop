//
//  CanvasOverlaysView.swift
//  DuckDevelop
//
//  Interactive on-photo overlays for:
//  - Crop box with 8 handles + Rule of Thirds, Golden Spiral, Golden Ratio, Triangle & Grid
//  - White Balance Eyedropper click sampling
//  - Spot Removal (Heal & Clone) destination & source circles
//  - Red-Eye / Pet-Eye pupil ellipses
//

import DuckDevelopBinding
import SwiftUI

struct CanvasInteractiveOverlay: View {
    @ObservedObject var model: DuckDevelopModel
    let imageRect: CGRect

    var body: some View {
        ZStack {
            // 1. White Balance Eyedropper
            if model.isWBEyedropperActive {
                Color.clear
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
        }
    }
}

// MARK: - Interactive Crop Box + Composition Guides

struct CropBoxOverlay: View {
    let crop: CropState
    let overlayType: CropOverlayType
    let imageRect: CGRect
    let onChange: (Float, Float, Float, Float, Bool) -> Void

    @State private var draft: (Float, Float, Float, Float)?

    private var activeCrop: (Float, Float, Float, Float) {
        draft ?? (crop.left, crop.top, crop.right, crop.bottom)
    }

    var body: some View {
        let (l, t, r, b) = activeCrop
        let box = CGRect(
            x: imageRect.minX + CGFloat(l) * imageRect.width,
            y: imageRect.minY + CGFloat(t) * imageRect.height,
            width: CGFloat(r - l) * imageRect.width,
            height: CGFloat(b - t) * imageRect.height
        )

        ZStack {
            // Dim outside crop
            Path { path in
                path.addRect(imageRect)
                path.addRect(box)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            // Composition guide inside crop box
            CropGuidePath(rect: box, type: overlayType)
                .stroke(Color.white.opacity(0.55), lineWidth: 0.85)
                .allowsHitTesting(false)

            // Border
            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1.5)
                .frame(width: max(1, box.width), height: max(1, box.height))
                .position(x: box.midX, y: box.midY)
                .allowsHitTesting(false)

            // Corner handles
            cornerHandle(at: CGPoint(x: box.minX, y: box.minY)) { dx, dy, ended in
                let nl = (l + dx).clamped(to: 0...(r - 0.08))
                let nt = (t + dy).clamped(to: 0...(b - 0.08))
                commit(nl, nt, r, b, ended: ended)
            }
            cornerHandle(at: CGPoint(x: box.maxX, y: box.minY)) { dx, dy, ended in
                let nr = (r + dx).clamped(to: (l + 0.08)...1)
                let nt = (t + dy).clamped(to: 0...(b - 0.08))
                commit(l, nt, nr, b, ended: ended)
            }
            cornerHandle(at: CGPoint(x: box.minX, y: box.maxY)) { dx, dy, ended in
                let nl = (l + dx).clamped(to: 0...(r - 0.08))
                let nb = (b + dy).clamped(to: (t + 0.08)...1)
                commit(nl, t, r, nb, ended: ended)
            }
            cornerHandle(at: CGPoint(x: box.maxX, y: box.maxY)) { dx, dy, ended in
                let nr = (r + dx).clamped(to: (l + 0.08)...1)
                let nb = (b + dy).clamped(to: (t + 0.08)...1)
                commit(l, t, nr, nb, ended: ended)
            }
        }
    }

    private func commit(_ l: Float, _ t: Float, _ r: Float, _ b: Float, ended: Bool) {
        if ended {
            draft = nil
            onChange(l, t, r, b, false)
        } else {
            draft = (l, t, r, b)
            onChange(l, t, r, b, true)
        }
    }

    private func cornerHandle(at point: CGPoint, onDrag: @escaping (Float, Float, Bool) -> Void) -> some View {
        Circle()
            .fill(Color.white)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 1.5))
            .frame(width: 14, height: 14)
            .position(point)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let dx = Float(val.translation.width / max(1, imageRect.width))
                        let dy = Float(val.translation.height / max(1, imageRect.height))
                        onDrag(dx, dy, false)
                    }
                    .onEnded { val in
                        let dx = Float(val.translation.width / max(1, imageRect.width))
                        let dy = Float(val.translation.height / max(1, imageRect.height))
                        onDrag(dx, dy, true)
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
            // Main diagonal (bottom-left to top-right) + perpendicular altitudes from other two corners
            p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            let dx = rect.width, dy = -rect.height
            let len2 = dx * dx + dy * dy
            let proj1 = ((0) * dx + (-rect.height) * dy) / len2
            let f1 = CGPoint(x: rect.minX + proj1 * dx, y: rect.maxY + proj1 * dy)
            p.move(to: CGPoint(x: rect.minX, y: rect.minY)); p.addLine(to: f1)
            let proj2 = (rect.width * dx + 0 * dy) / len2
            let f2 = CGPoint(x: rect.minX + proj2 * dx, y: rect.maxY + proj2 * dy)
            p.move(to: CGPoint(x: rect.maxX, y: rect.maxY)); p.addLine(to: f2)
        case .goldenSpiral:
            // Recursive golden rectangle subdivision + quarter-ellipse arcs
            var r = rect
            let invPhi: CGFloat = 0.6180339887
            for step in 0..<8 {
                let dir = step % 4
                let sq: CGRect
                let center: CGPoint
                let startAngle: CGFloat
                switch dir {
                case 0: // Left square
                    let s = r.width * invPhi
                    sq = CGRect(x: r.minX, y: r.minY, width: s, height: r.height)
                    r = CGRect(x: r.minX + s, y: r.minY, width: r.width - s, height: r.height)
                    center = CGPoint(x: sq.maxX, y: sq.maxY)
                    startAngle = .pi
                case 1: // Top square
                    let s = r.height * invPhi
                    sq = CGRect(x: r.minX, y: r.minY, width: r.width, height: s)
                    r = CGRect(x: r.minX, y: r.minY + s, width: r.width, height: r.height - s)
                    center = CGPoint(x: sq.minX, y: sq.maxY)
                    startAngle = -.pi / 2
                case 2: // Right square
                    let s = r.width * invPhi
                    sq = CGRect(x: r.maxX - s, y: r.minY, width: s, height: r.height)
                    r = CGRect(x: r.minX, y: r.minY, width: r.width - s, height: r.height)
                    center = CGPoint(x: sq.minX, y: sq.minY)
                    startAngle = 0
                default: // Bottom square
                    let s = r.height * invPhi
                    sq = CGRect(x: r.minX, y: r.maxY - s, width: r.width, height: s)
                    r = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - s)
                    center = CGPoint(x: sq.maxX, y: sq.minY)
                    startAngle = .pi / 2
                }
                let rx = sq.width, ry = sq.height
                let steps = 16
                for k in 0...steps {
                    let a = startAngle + (.pi / 2) * CGFloat(k) / CGFloat(steps)
                    let pt = CGPoint(x: center.x + cos(a) * rx, y: center.y + sin(a) * ry)
                    if step == 0 && k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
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
            // Tap empty image area to add a spot
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    let nx = Float((loc.x - imageRect.minX) / max(1, imageRect.width))
                    let ny = Float((loc.y - imageRect.minY) / max(1, imageRect.height))
                    guard (0...1).contains(nx), (0...1).contains(ny) else { return }
                    model.addSpot(at: nx, cy: ny)
                }

            ForEach(spots, id: \.index) { spot in
                let dst = CGPoint(
                    x: imageRect.minX + CGFloat(spot.cx) * imageRect.width,
                    y: imageRect.minY + CGFloat(spot.cy) * imageRect.height
                )
                let src = CGPoint(
                    x: imageRect.minX + CGFloat(spot.sx) * imageRect.width,
                    y: imageRect.minY + CGFloat(spot.sy) * imageRect.height
                )
                let d = max(14, CGFloat(spot.radius) * longEdge * 2)
                let isSel = model.selectedSpotIndex == spot.index

                // Connector line
                Path { p in
                    p.move(to: src); p.addLine(to: dst)
                }
                .stroke(Color.white.opacity(isSel ? 0.85 : 0.4), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .allowsHitTesting(false)

                // Source circle (draggable)
                Circle()
                    .strokeBorder(Color.yellow.opacity(isSel ? 0.95 : 0.6), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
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
                    .strokeBorder(isSel ? Color.accentColor : Color.white, lineWidth: 1.75)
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
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { loc in
                    let nx = Float((loc.x - imageRect.minX) / max(1, imageRect.width))
                    let ny = Float((loc.y - imageRect.minY) / max(1, imageRect.height))
                    guard (0...1).contains(nx), (0...1).contains(ny) else { return }
                    model.addRedEye(cx: nx, cy: ny)
                }

            ForEach(eyes, id: \.index) { eye in
                let pt = CGPoint(
                    x: imageRect.minX + CGFloat(eye.cx) * imageRect.width,
                    y: imageRect.minY + CGFloat(eye.cy) * imageRect.height
                )
                let w = max(14, CGFloat(eye.rx) * longEdge * 2)
                let h = max(14, CGFloat(eye.ry) * longEdge * 2)
                Ellipse()
                    .strokeBorder(Color.red.opacity(0.9), lineWidth: 1.75)
                    .frame(width: w, height: h)
                    .position(pt)
            }
        }
    }
}

private extension Float {
    func clamped(to range: ClosedRange<Float>) -> Float {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
