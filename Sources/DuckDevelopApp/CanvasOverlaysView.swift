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
import DuckDevelopCore
import SwiftUI

struct CanvasInteractiveOverlay: View {
    var model: DuckDevelopModel
    var viewportSize: CGSize = .zero
    let imageRect: CGRect
    @State private var tatChannel: UInt8?
    @State private var tatStartValue: Float = 0
    @State private var tatLiveValue: Float = 0
    @State private var tatAnchor: CGPoint?
    @State private var tatSampledColor: Color = .white
    @State private var tatDidChange = false
    @State private var curveTATPointIndex: UInt32?
    @State private var curveTATX: Float = 0.5
    @State private var curveTATStartY: Float = 0.5
    @State private var curveTATLiveY: Float = 0.5
    @State private var curveTATAnchor: CGPoint?
    @State private var curveTATDidChange = false
    @State private var draftGuideStart: CGPoint?
    @State private var draftGuideEnd: CGPoint?
    @State private var retouchBrushPoints: [CGPoint] = []
    @State private var retouchHoverPt: CGPoint?

    var body: some View {
        let pickerActive = model.isWBEyedropperActive
            || model.isPointColorPickerActive
            || model.isColorRangePickerActive
            || model.isMixerTATActive
            || model.isCurveTATActive
            || model.isObjectSelectActive
            || model.isDepthFocusPickerActive
            || model.isDepthRangePreviewActive
            || (model.showInspector && model.activeTab == .crop && model.isGuidedPerspectiveActive)
            || (model.showInspector && model.activeTab == .repair && (model.isSkinRetouchActive || (model.showSkinRetouchMask && !model.skinRetouchStrokes.isEmpty)))

        ZStack(alignment: .topLeading) {
            // 1. Interactive Crop Box & Guides (photo stays uncropped & rock-solid underneath!)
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
                .allowsHitTesting(!pickerActive && !model.isSpacePanning)
            }

            // 2. Masking Overlay (On-Demand Mask Overlay + Live Brush Cursor + Exact Gradient Handles)
            if model.showInspector && model.activeTab == .masks {
                MaskCanvasOverlay(model: model, viewportSize: viewportSize, imageRect: imageRect)
                    .allowsHitTesting(!pickerActive && !model.isSpacePanning)
            }

            // 3. White Balance Eyedropper (above Crop & Masks so clicks are never intercepted!)
            if model.isWBEyedropperActive {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .duckCanvasCursor(.crosshair)
                    .onTapGesture { loc in
                        let nx = (loc.x - imageRect.minX) / max(1, imageRect.width)
                        let ny = (loc.y - imageRect.minY) / max(1, imageRect.height)
                        guard (0...1).contains(nx), (0...1).contains(ny) else { return }
                        model.pickWBAtNormalizedPoint(nx, ny)
                    }
                    .overlay(alignment: .top) {
                        CanvasToolHUD {
                            Label("Click any neutral grey or white area to set White Balance  •  Esc to cancel", systemImage: "eyedropper")
                        }
                    }
            }

            // 3b. Point Color Eyedropper
            if model.isPointColorPickerActive {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .duckCanvasCursor(.crosshair)
                    .onTapGesture { loc in
                        let nx = (loc.x - imageRect.minX) / max(1, imageRect.width)
                        let ny = (loc.y - imageRect.minY) / max(1, imageRect.height)
                        guard (0...1).contains(nx), (0...1).contains(ny) else { return }
                        model.addPointColorAtNormalizedPoint(nx, ny)
                    }
                    .overlay(alignment: .top) {
                        CanvasToolHUD {
                            Label("Click any color on the photo to add a Point Color swatch  •  Esc to cancel", systemImage: "eyedropper")
                        }
                    }
            }

            // 3c. Color Range Mask Eyedropper (above MaskCanvasOverlay so Brush never steals the click!)
            if model.isColorRangePickerActive {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .duckCanvasCursor(.crosshair)
                    .onTapGesture { loc in
                        let nx = (loc.x - imageRect.minX) / max(1, imageRect.width)
                        let ny = (loc.y - imageRect.minY) / max(1, imageRect.height)
                        guard (0...1).contains(nx), (0...1).contains(ny) else { return }
                        model.addColorRangeMaskAtNormalizedPoint(nx, ny)
                    }
                    .overlay(alignment: .top) {
                        CanvasToolHUD {
                            Label("Click any color to sample a Color Range mask  •  Esc to cancel", systemImage: "eyedropper.halffull")
                        }
                    }
            }

            // 3d. Color Mixer Targeted Adjustment Tool (lightweight drag up/down on any color)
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
                .duckCanvasCursor(.resizeUpDown)
                .overlay(alignment: .top) {
                    let text = tatChannel.map { ch -> String in
                        let s = Int((tatLiveValue * 100).rounded())
                        return "\(names[Int(ch)]) \(compName): \(s > 0 ? "+\(s)" : "\(s)")"
                    } ?? "Drag up/down on any color to adjust \(compName)  •  Esc to exit"
                    CanvasToolHUD {
                        Label(text, systemImage: "arrow.up.and.down.circle")
                    }
                }
            }

            // 3e. Point Curve Targeted Adjustment Tool (drag up/down on any tone to bend the Tone Curve)
            if model.isCurveTATActive {
                ZStack {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let loc):
                                let nx = (loc.x - imageRect.minX) / max(1, imageRect.width)
                                let ny = (loc.y - imageRect.minY) / max(1, imageRect.height)
                                guard (0...1).contains(nx), (0...1).contains(ny),
                                      let rgb = model.sampleRGBAtNormalizedPoint(nx, ny) else {
                                    model.curveHoverLuma = nil
                                    return
                                }
                                let luma = CurveTATMath.sampleLuminance(r: rgb.r, g: rgb.g, b: rgb.b)
                                if let prev = model.curveHoverLuma, abs(prev - luma) < 0.01 { return }
                                model.curveHoverLuma = luma
                            case .ended:
                                if curveTATPointIndex == nil {
                                    model.curveHoverLuma = nil
                                }
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    if curveTATPointIndex == nil {
                                        let nx = (val.startLocation.x - imageRect.minX) / max(1, imageRect.width)
                                        let ny = (val.startLocation.y - imageRect.minY) / max(1, imageRect.height)
                                        guard (0...1).contains(nx), (0...1).contains(ny),
                                              let rgb = model.sampleRGBAtNormalizedPoint(nx, ny),
                                              let curve = model.curveState else { return }
                                        let luma = CurveTATMath.sampleLuminance(r: rgb.r, g: rgb.g, b: rgb.b)
                                        let pts = curve.points.map { (x: $0.x, y: $0.y) }
                                        let samples = curve.samples.map { (x: $0.x, y: $0.y) }
                                        if let existingIdx = CurveTATMath.nearestInteriorPointIndex(targetX: luma, existingPoints: pts) {
                                            curveTATPointIndex = UInt32(existingIdx)
                                            curveTATX = curve.points[existingIdx].x
                                            curveTATStartY = curve.points[existingIdx].y
                                        } else {
                                            let initY = CurveTATMath.evaluateCurveY(at: luma, samples: samples)
                                            guard let inserted = model.insertCurvePoint(x: luma, y: initY) else { return }
                                            curveTATPointIndex = inserted
                                            curveTATX = luma
                                            curveTATStartY = initY
                                        }
                                        curveTATLiveY = curveTATStartY
                                        curveTATAnchor = val.startLocation
                                        curveTATDidChange = false
                                        model.curveHoverLuma = curveTATX
                                    }
                                    guard let idx = curveTATPointIndex else { return }
                                    let fine = NSEvent.modifierFlags.contains(.shift) || NSEvent.modifierFlags.contains(.option)
                                    let sensitivity: Double = fine ? 640.0 : 320.0
                                    let nextY = min(1, max(0, curveTATStartY + Float(-val.translation.height / sensitivity)))
                                    let nextPct = Int((nextY * 100).rounded())
                                    let livePct = Int((curveTATLiveY * 100).rounded())
                                    guard nextPct != livePct else { return }
                                    curveTATLiveY = Float(nextPct) / 100.0
                                    curveTATDidChange = true
                                    model.moveCurvePoint(index: idx, x: curveTATX, y: curveTATLiveY, held: true)
                                }
                                .onEnded { _ in
                                    if let idx = curveTATPointIndex, curveTATDidChange {
                                        model.moveCurvePoint(index: idx, x: curveTATX, y: curveTATLiveY, held: false)
                                    }
                                    curveTATPointIndex = nil
                                    curveTATAnchor = nil
                                    curveTATDidChange = false
                                }
                        )

                    if curveTATPointIndex != nil, let anchor = curveTATAnchor {
                        let inPct = Int((curveTATX * 100).rounded())
                        let outPct = Int((curveTATLiveY * 100).rounded())
                        let pillX = min(max(anchor.x + 84, imageRect.minX + 76), imageRect.maxX - 76)
                        HStack(spacing: 5) {
                            Text("Curve")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("\(inPct)% → \(outPct)%")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color.yellow)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .position(x: pillX, y: anchor.y)
                        .allowsHitTesting(false)
                    }
                }
                .duckCanvasCursor(.resizeUpDown)
                .overlay(alignment: .top) {
                    let text: String = {
                        if curveTATPointIndex != nil {
                            return "Tone Curve: \(Int((curveTATX * 100).rounded()))% → \(Int((curveTATLiveY * 100).rounded()))%"
                        }
                        return "Drag up/down on any tone to adjust the Point Curve  •  Esc to exit"
                    }()
                    CanvasToolHUD {
                        Label(text, systemImage: "arrow.up.and.down.circle")
                    }
                }
            }

            // 3f. Interactive Click-to-Select Object (SAM ViT-B)
            // Preview is already warped through RAWmakase's exact lens/crop/straighten/transform pipeline!
            if model.isObjectSelectActive {
                ZStack(alignment: .topLeading) {
                    if let preview = model.samPreviewImage {
                        Image(nsImage: preview)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: imageRect.width, height: imageRect.height)
                            .position(x: imageRect.midX, y: imageRect.midY)
                            .allowsHitTesting(false)
                    }

                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { loc in
                            let u = (loc.x - imageRect.minX) / max(1, imageRect.width)
                            let v = (loc.y - imageRect.minY) / max(1, imageRect.height)
                            guard (0...1).contains(u), (0...1).contains(v) else { return }
                            let isExclude = NSEvent.modifierFlags.contains(.option)
                            model.addSamPromptPoint(viewU: u, viewV: v, positive: !isExclude)
                        }

                    // Render + (green) and - (red) prompt pins (click any pin to remove it!)
                    ForEach(Array(model.samPromptPoints.enumerated()), id: \.offset) { idx, pt in
                        let viewPt = model.maskImageToView(x: pt.x, y: pt.y)
                        let px = imageRect.minX + CGFloat(viewPt.x) * imageRect.width
                        let py = imageRect.minY + CGFloat(viewPt.y) * imageRect.height
                        Button {
                            model.removeSamPromptPoint(at: idx)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(pt.positive ? Color.green : Color.red)
                                    .frame(width: 18, height: 18)
                                    .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                Text(pt.positive ? "+" : "−")
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Click to remove this point")
                        .position(x: px, y: py)
                    }
                }
                .overlay(alignment: .top) {
                    CanvasToolHUD {
                        if model.isEncodingSAM {
                            ProgressView().controlSize(.small)
                            Text(model.aiMaskProgressLabel.isEmpty ? "Encoding image…" : model.aiMaskProgressLabel)
                            if let pct = model.aiMaskProgress {
                                ProgressView(value: pct)
                                    .progressViewStyle(.linear)
                                    .frame(width: 76)
                                Text("\(Int((pct * 100).rounded()))%")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color.accentColor)
                            }
                        } else {
                            Image(systemName: "cursorarrow.click.2")
                            Text("Click (+)  •  ⌥-click (−)  •  Click pin to remove  •  Esc")
                        }
                        if !model.samPromptPoints.isEmpty {
                            Button("Undo Pin") {
                                model.undoLastSamPromptPoint()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Button(model.editingSamTarget != nil ? "Update Mask" : "Create Mask") {
                            model.commitObjectSelectMask()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(model.samPreviewMask == nil)
                        Button("Cancel") {
                            model.cancelObjectSelectMask()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            // 3g. Depth Range Mask Live Ruby Preview (warped through RAWmakase's exact lens/crop/transform pipeline!)
            if model.isGeneratingAIMask && !model.isObjectSelectActive {
                VStack(spacing: 0) {
                    CanvasToolHUD {
                        ProgressView().controlSize(.small)
                        Text(model.aiMaskProgressLabel.isEmpty ? "Generating AI mask…" : model.aiMaskProgressLabel)
                        if let pct = model.aiMaskProgress {
                            ProgressView(value: pct)
                                .progressViewStyle(.linear)
                                .frame(width: 110)
                            Text("\(Int((pct * 100).rounded()))%")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
            }

            if model.isDepthRangePreviewActive {
                ZStack(alignment: .topLeading) {
                    if let preview = model.depthRangePreviewImage {
                        Image(nsImage: preview)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: imageRect.width, height: imageRect.height)
                            .position(x: imageRect.midX, y: imageRect.midY)
                            .allowsHitTesting(false)
                    }

                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .duckCanvasCursor(.crosshair)
                        .onTapGesture { loc in
                            let u = (loc.x - imageRect.minX) / max(1, imageRect.width)
                            let v = (loc.y - imageRect.minY) / max(1, imageRect.height)
                            guard (0...1).contains(u), (0...1).contains(v) else { return }
                            model.pickDepthRangeCenterAt(viewU: u, viewV: v)
                        }
                }
                .overlay(alignment: .top) {
                    CanvasToolHUD {
                        Label("Live Depth Range Preview  •  Click photo to center depth band", systemImage: "square.3.layers.3d")
                    }
                }
            }

            // 3h. Depth Lens Blur Focus Picker
            if model.isDepthFocusPickerActive {
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .duckCanvasCursor(.crosshair)
                    .onTapGesture { loc in
                        let nx = (loc.x - imageRect.minX) / max(1, imageRect.width)
                        let ny = (loc.y - imageRect.minY) / max(1, imageRect.height)
                        guard (0...1).contains(nx), (0...1).contains(ny) else { return }
                        model.pickDepthFocusAtNormalizedPoint(nx, ny)
                    }
                    .overlay(alignment: .top) {
                        CanvasToolHUD {
                            Label("Click anywhere on the photo to set Lens Blur focus depth  •  Esc to cancel", systemImage: "scope")
                        }
                    }
            }

            // 3i. Interactive Draggable 3D Relight Sun Pin (when 3D Light is enabled in Depth tab)
            if model.showInspector && model.activeTab == .depth && model.depthFX.relightEnabled && !pickerActive {
                let px = imageRect.minX + CGFloat(model.depthFX.lightX) * imageRect.width
                let py = imageRect.minY + CGFloat(model.depthFX.lightY) * imageRect.height
                ZStack {
                    Circle()
                        .fill(Color.yellow.opacity(0.28))
                        .frame(width: 34, height: 34)
                    Circle()
                        .fill(Color.yellow)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.black)
                }
                .shadow(color: .black.opacity(0.55), radius: 4)
                .position(x: px, y: py)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let nx = Float(min(1, max(0, (val.location.x - imageRect.minX) / max(1, imageRect.width))))
                            let ny = Float(min(1, max(0, (val.location.y - imageRect.minY) / max(1, imageRect.height))))
                            model.updateDepthFX({ $0.lightX = nx; $0.lightY = ny }, held: true)
                        }
                        .onEnded { val in
                            let nx = Float(min(1, max(0, (val.location.x - imageRect.minX) / max(1, imageRect.width))))
                            let ny = Float(min(1, max(0, (val.location.y - imageRect.minY) / max(1, imageRect.height))))
                            model.updateDepthFX({ $0.lightX = nx; $0.lightY = ny }, held: false)
                        }
                )
            }

            // 3j. Guided Perspective Guide Lines Overlay (Crop tab)
            if model.showInspector && model.activeTab == .crop && model.isGuidedPerspectiveActive {
                ZStack(alignment: .topLeading) {
                    Canvas { ctx, _ in
                        func drawGuide(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, isVert: Bool, dashed: Bool) {
                            let p0 = CGPoint(x: imageRect.minX + x0 * imageRect.width, y: imageRect.minY + y0 * imageRect.height)
                            let p1 = CGPoint(x: imageRect.minX + x1 * imageRect.width, y: imageRect.minY + y1 * imageRect.height)
                            var path = Path()
                            path.move(to: p0)
                            path.addLine(to: p1)
                            let color: Color = isVert ? .cyan : .yellow
                            ctx.stroke(path, with: .color(.black.opacity(0.6)), lineWidth: 4)
                            ctx.stroke(
                                path,
                                with: .color(color),
                                style: StrokeStyle(lineWidth: 2, dash: dashed ? [6, 4] : [])
                            )
                            for pt in [p0, p1] {
                                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)), with: .color(color))
                                ctx.stroke(Path(ellipseIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)), with: .color(.white), lineWidth: 1.5)
                            }
                        }
                        for g in model.perspectiveGuides {
                            drawGuide(CGFloat(g.x0), CGFloat(g.y0), CGFloat(g.x1), CGFloat(g.y1), isVert: g.isVertical, dashed: false)
                        }
                        if let s = draftGuideStart, let e = draftGuideEnd {
                            let isVert = abs(e.y - s.y) >= abs(e.x - s.x)
                            drawGuide(s.x, s.y, e.x, e.y, isVert: isVert, dashed: true)
                        }
                    }
                    .frame(width: viewportSize.width, height: viewportSize.height)
                    .allowsHitTesting(false)

                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 4)
                                .onChanged { val in
                                    guard model.perspectiveGuides.count < 4 else { return }
                                    let sx = min(1, max(0, (val.startLocation.x - imageRect.minX) / max(1, imageRect.width)))
                                    let sy = min(1, max(0, (val.startLocation.y - imageRect.minY) / max(1, imageRect.height)))
                                    let ex = min(1, max(0, (val.location.x - imageRect.minX) / max(1, imageRect.width)))
                                    let ey = min(1, max(0, (val.location.y - imageRect.minY) / max(1, imageRect.height)))
                                    draftGuideStart = CGPoint(x: sx, y: sy)
                                    draftGuideEnd = CGPoint(x: ex, y: ey)
                                }
                                .onEnded { _ in
                                    if let s = draftGuideStart, let e = draftGuideEnd, model.perspectiveGuides.count < 4 {
                                        let g = PerspectiveGuideLine(x0: Float(s.x), y0: Float(s.y), x1: Float(e.x), y1: Float(e.y))
                                        if g.length > 0.03 {
                                            model.perspectiveGuides.append(g)
                                        }
                                    }
                                    draftGuideStart = nil
                                    draftGuideEnd = nil
                                }
                        )
                }
                .overlay(alignment: .top) {
                    CanvasToolHUD {
                        Image(systemName: "perspective")
                        Text("Drag 2–4 lines along vertical or horizontal edges (\(model.perspectiveGuides.count)/4)")
                        Button("Apply") { model.applyGuidedPerspective() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(model.perspectiveGuides.count < 2)
                        Button("Cancel") {
                            model.isGuidedPerspectiveActive = false
                            model.perspectiveGuides = []
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            // 3k. Interactive Skin Smooth Brush & Area Overlay (Repair tab)
            if model.showInspector && model.activeTab == .repair && (model.isSkinRetouchActive || (model.showSkinRetouchMask && !model.skinRetouchStrokes.isEmpty)) {
                let radFrac = CGFloat(model.skinBrushRadius)
                let minDim = min(imageRect.width, imageRect.height)
                let diam = max(8, radFrac * minDim * 2)
                ZStack(alignment: .topLeading) {
                    // Uniform translucent pink overlay for existing strokes (when Show Area is on) + live stroke while painting
                    if (model.showSkinRetouchMask && !model.isComparingSkinRetouch && !model.skinRetouchStrokes.isEmpty)
                        || !retouchBrushPoints.isEmpty {
                        Canvas { ctx, _ in
                            if model.showSkinRetouchMask && !model.isComparingSkinRetouch {
                                for stroke in model.skinRetouchStrokes {
                                    let count = stroke.pointsXY.count / 2
                                    guard count > 0 else { continue }
                                    let strokeDiam = max(6, CGFloat(stroke.radius) * minDim * 2)
                                    var path = Path()
                                    for i in 0..<count {
                                        let px = imageRect.minX + CGFloat(stroke.pointsXY[i * 2]) * imageRect.width
                                        let py = imageRect.minY + CGFloat(stroke.pointsXY[i * 2 + 1]) * imageRect.height
                                        let pt = CGPoint(x: px, y: py)
                                        if i == 0 {
                                            path.move(to: pt)
                                            if count == 1 { path.addLine(to: CGPoint(x: px + 0.5, y: py)) }
                                        } else {
                                            path.addLine(to: pt)
                                        }
                                    }
                                    ctx.stroke(
                                        path,
                                        with: .color(.pink),
                                        style: StrokeStyle(lineWidth: strokeDiam, lineCap: .round, lineJoin: .round)
                                    )
                                }
                            }
                            if !retouchBrushPoints.isEmpty {
                                var livePath = Path()
                                for (i, uv) in retouchBrushPoints.enumerated() {
                                    let pt = CGPoint(
                                        x: imageRect.minX + uv.x * imageRect.width,
                                        y: imageRect.minY + uv.y * imageRect.height
                                    )
                                    if i == 0 {
                                        livePath.move(to: pt)
                                        if retouchBrushPoints.count == 1 {
                                            livePath.addLine(to: CGPoint(x: pt.x + 0.5, y: pt.y))
                                        }
                                    } else {
                                        livePath.addLine(to: pt)
                                    }
                                }
                                ctx.stroke(
                                    livePath,
                                    with: .color(.pink),
                                    style: StrokeStyle(lineWidth: diam, lineCap: .round, lineJoin: .round)
                                )
                            }
                        }
                        .opacity(0.32)
                        .allowsHitTesting(false)
                    }

                    if model.isSkinRetouchActive && !model.isSpacePanning {
                        if let hp = retouchHoverPt {
                            Circle()
                                .stroke(Color.black.opacity(0.55), lineWidth: 2.5)
                                .frame(width: diam, height: diam)
                                .position(hp)
                                .allowsHitTesting(false)
                            Circle()
                                .stroke(Color.pink, lineWidth: 1.5)
                                .frame(width: diam, height: diam)
                                .position(hp)
                                .allowsHitTesting(false)
                        }

                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let loc):
                                    retouchHoverPt = imageRect.contains(loc) ? loc : nil
                                case .ended:
                                    retouchHoverPt = nil
                                }
                            }
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { val in
                                        retouchHoverPt = val.location
                                        let nx = min(1, max(0, (val.location.x - imageRect.minX) / max(1, imageRect.width)))
                                        let ny = min(1, max(0, (val.location.y - imageRect.minY) / max(1, imageRect.height)))
                                        let pt = CGPoint(x: nx, y: ny)
                                        if let last = retouchBrushPoints.last, hypot(pt.x - last.x, pt.y - last.y) < 0.004 {
                                            return
                                        }
                                        retouchBrushPoints.append(pt)
                                    }
                                    .onEnded { _ in
                                        let flat = retouchBrushPoints.flatMap { [Float($0.x), Float($0.y)] }
                                        retouchBrushPoints.removeAll()
                                        model.addSkinRetouchStroke(pointsXY: flat)
                                    }
                            )
                    }
                }
            }
        }
        .frame(
            width: viewportSize.width > 0 ? viewportSize.width : nil,
            height: viewportSize.height > 0 ? viewportSize.height : nil,
            alignment: .topLeading
        )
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

            handle(at: CGPoint(x: box.minX, y: box.minY), kind: .corner) { s, dx, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate((s.l + dx).clamped(to: 0...(s.r - 0.06)), (s.t + dy).clamped(to: 0...(s.b - 0.06)), s.r, s.b)
                    return
                }
                let availMaxH = min(s.b, s.r / k)
                guard availMaxH > 1e-4 else { return }
                let minH = min(availMaxH, max(0.06, 0.06 / k))
                let rawH = max(s.b - (s.t + dy), (s.r - (s.l + dx)) / k)
                let h = rawH.clamped(to: minH...availMaxH)
                let w = h * k
                onUpdate((s.r - w).clamped(to: 0...1), (s.b - h).clamped(to: 0...1), s.r, s.b)
            }
            handle(at: CGPoint(x: box.maxX, y: box.minY), kind: .corner) { s, dx, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, (s.t + dy).clamped(to: 0...(s.b - 0.06)), (s.r + dx).clamped(to: (s.l + 0.06)...1), s.b)
                    return
                }
                let availMaxH = min(s.b, (1 - s.l) / k)
                guard availMaxH > 1e-4 else { return }
                let minH = min(availMaxH, max(0.06, 0.06 / k))
                let rawH = max(s.b - (s.t + dy), ((s.r + dx) - s.l) / k)
                let h = rawH.clamped(to: minH...availMaxH)
                let w = h * k
                onUpdate(s.l, (s.b - h).clamped(to: 0...1), (s.l + w).clamped(to: 0...1), s.b)
            }
            handle(at: CGPoint(x: box.minX, y: box.maxY), kind: .corner) { s, dx, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate((s.l + dx).clamped(to: 0...(s.r - 0.06)), s.t, s.r, (s.b + dy).clamped(to: (s.t + 0.06)...1))
                    return
                }
                let availMaxH = min(1 - s.t, s.r / k)
                guard availMaxH > 1e-4 else { return }
                let minH = min(availMaxH, max(0.06, 0.06 / k))
                let rawH = max((s.b + dy) - s.t, (s.r - (s.l + dx)) / k)
                let h = rawH.clamped(to: minH...availMaxH)
                let w = h * k
                onUpdate((s.r - w).clamped(to: 0...1), s.t, s.r, (s.t + h).clamped(to: 0...1))
            }
            handle(at: CGPoint(x: box.maxX, y: box.maxY), kind: .corner) { s, dx, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, s.t, (s.r + dx).clamped(to: (s.l + 0.06)...1), (s.b + dy).clamped(to: (s.t + 0.06)...1))
                    return
                }
                let availMaxH = min(1 - s.t, (1 - s.l) / k)
                guard availMaxH > 1e-4 else { return }
                let minH = min(availMaxH, max(0.06, 0.06 / k))
                let rawH = max((s.b + dy) - s.t, ((s.r + dx) - s.l) / k)
                let h = rawH.clamped(to: minH...availMaxH)
                let w = h * k
                onUpdate(s.l, s.t, (s.l + w).clamped(to: 0...1), (s.t + h).clamped(to: 0...1))
            }

            handle(at: CGPoint(x: box.midX, y: box.minY), kind: .horizontalEdge) { s, _, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, (s.t + dy).clamped(to: 0...(s.b - 0.06)), s.r, s.b)
                    return
                }
                let midX = (s.l + s.r) * 0.5
                let availMaxH = min(s.b, min(midX, 1 - midX) * 2 / k)
                guard availMaxH > 1e-4 else { return }
                let minH = min(availMaxH, max(0.06, 0.06 / k))
                let h = (s.b - (s.t + dy)).clamped(to: minH...availMaxH)
                let w = h * k
                onUpdate((midX - w * 0.5).clamped(to: 0...1), (s.b - h).clamped(to: 0...1), (midX + w * 0.5).clamped(to: 0...1), s.b)
            }
            handle(at: CGPoint(x: box.midX, y: box.maxY), kind: .horizontalEdge) { s, _, dy in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, s.t, s.r, (s.b + dy).clamped(to: (s.t + 0.06)...1))
                    return
                }
                let midX = (s.l + s.r) * 0.5
                let availMaxH = min(1 - s.t, min(midX, 1 - midX) * 2 / k)
                guard availMaxH > 1e-4 else { return }
                let minH = min(availMaxH, max(0.06, 0.06 / k))
                let h = ((s.b + dy) - s.t).clamped(to: minH...availMaxH)
                let w = h * k
                onUpdate((midX - w * 0.5).clamped(to: 0...1), s.t, (midX + w * 0.5).clamped(to: 0...1), (s.t + h).clamped(to: 0...1))
            }
            handle(at: CGPoint(x: box.minX, y: box.midY), kind: .verticalEdge) { s, dx, _ in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate((s.l + dx).clamped(to: 0...(s.r - 0.06)), s.t, s.r, s.b)
                    return
                }
                let midY = (s.t + s.b) * 0.5
                let availMaxW = min(s.r, min(midY, 1 - midY) * 2 * k)
                guard availMaxW > 1e-4 else { return }
                let minW = min(availMaxW, max(0.06, 0.06 * k))
                let w = (s.r - (s.l + dx)).clamped(to: minW...availMaxW)
                let h = w / k
                onUpdate((s.r - w).clamped(to: 0...1), (midY - h * 0.5).clamped(to: 0...1), s.r, (midY + h * 0.5).clamped(to: 0...1))
            }
            handle(at: CGPoint(x: box.maxX, y: box.midY), kind: .verticalEdge) { s, dx, _ in
                guard let k = lockedNormRatio, k > 0 else {
                    onUpdate(s.l, s.t, (s.r + dx).clamped(to: (s.l + 0.06)...1), s.b)
                    return
                }
                let midY = (s.t + s.b) * 0.5
                let availMaxW = min(1 - s.l, min(midY, 1 - midY) * 2 * k)
                guard availMaxW > 1e-4 else { return }
                let minW = min(availMaxW, max(0.06, 0.06 * k))
                let w = ((s.r + dx) - s.l).clamped(to: minW...availMaxW)
                let h = w / k
                onUpdate(s.l, (midY - h * 0.5).clamped(to: 0...1), (s.l + w).clamped(to: 0...1), (midY + h * 0.5).clamped(to: 0...1))
            }
        }
    }

    private enum HandleKind {
        case corner
        case horizontalEdge
        case verticalEdge
    }

    private func captureStart() -> (l: Float, t: Float, r: Float, b: Float) {
        if let s = dragStart { return s }
        dragStart = boxTuple
        return boxTuple
    }

    private func handle(
        at point: CGPoint,
        kind: HandleKind,
        onDrag: @escaping ((l: Float, t: Float, r: Float, b: Float), Float, Float) -> Void
    ) -> some View {
        let isCorner = (kind == .corner)
        let visualW: CGFloat = kind == .corner ? 14 : (kind == .horizontalEdge ? 18 : 6)
        let visualH: CGFloat = kind == .corner ? 14 : (kind == .horizontalEdge ? 6 : 18)
        return RoundedRectangle(cornerRadius: isCorner ? 3 : 2)
            .fill(Color.white)
            .overlay(RoundedRectangle(cornerRadius: isCorner ? 3 : 2).strokeBorder(Color.black.opacity(0.65), lineWidth: 1.2))
            .frame(width: visualW, height: visualH)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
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
    var model: DuckDevelopModel
    var viewportSize: CGSize = .zero
    let imageRect: CGRect

    /// Active brush stroke stored in view-normalized `[0, 1]²` coordinates so zoom/pan cannot corrupt it.
    @State private var activeStrokeUV: [CGPoint] = []
    @State private var activeStrokeErase: Bool?
    @State private var lastStrokeScreenPt: CGPoint?
    @State private var hoverPoint: CGPoint?
    @State private var isOptionHeld = false
    @State private var flagsMonitor: Any?

    private func imageToScreen(_ x: Float, _ y: Float) -> CGPoint {
        let vp = model.maskImageToView(x: x, y: y)
        return CGPoint(
            x: imageRect.minX + CGFloat(vp.x) * imageRect.width,
            y: imageRect.minY + CGFloat(vp.y) * imageRect.height
        )
    }

    private func screenToViewUV(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: (pt.x - imageRect.minX) / max(1, imageRect.width),
            y: (pt.y - imageRect.minY) / max(1, imageRect.height)
        )
    }

    private func screenToImage(_ pt: CGPoint) -> MaskPoint {
        let uv = screenToViewUV(pt)
        return model.maskViewToImage(u: Float(uv.x), v: Float(uv.y))
    }

    private func viewUVToScreen(_ uv: CGPoint) -> CGPoint {
        CGPoint(
            x: imageRect.minX + uv.x * imageRect.width,
            y: imageRect.minY + uv.y * imageRect.height
        )
    }

    /// Maps an array of `(ix, iy)` image-space points to screen-space points using ONE batched
    /// Rust FFI + `ViewMapping` call instead of 150 separate synchronous mutex round-trips per frame.
    private func batchImagePointsToScreen(_ imagePoints: [Float]) -> [CGPoint] {
        guard imagePoints.count >= 2 else { return [] }
        let mapped = model.maskImagePointsToView(imagePoints)
        let count = mapped.count / 2
        var pts: [CGPoint] = []
        pts.reserveCapacity(count)
        for i in 0..<count {
            let u = CGFloat(mapped[i * 2])
            let v = CGFloat(mapped[i * 2 + 1])
            pts.append(CGPoint(
                x: imageRect.minX + u * imageRect.width,
                y: imageRect.minY + v * imageRect.height
            ))
        }
        return pts
    }

    private func closedPath(from points: ArraySlice<CGPoint>) -> Path {
        var path = Path()
        if let first = points.first {
            path.move(to: first)
            for pt in points.dropFirst() {
                path.addLine(to: pt)
            }
            path.closeSubpath()
        }
        return path
    }

    private func appendRadialEllipseImagePoints(
        into buffer: inout [Float],
        cx: Float, cy: Float,
        rx: Float, ry: Float,
        cosA: Float, sinA: Float,
        sx: Float, sy: Float,
        steps: Int = 72
    ) {
        let stepAngle = (2.0 * Float.pi) / Float(steps)
        let invSx = 1.0 / sx
        let invSy = 1.0 / sy
        for i in 0..<steps {
            let theta = Float(i) * stepAngle
            let lx = cos(theta) * rx
            let ly = sin(theta) * ry
            let dxLE = cosA * lx - sinA * ly
            let dyLE = sinA * lx + cosA * ly
            buffer.append(cx + dxLE * invSx)
            buffer.append(cy + dyLE * invSy)
        }
    }

    private func brushPreviewColor(isSubtract: Bool) -> Color {
        let opacity = 0.36 * Double(max(0.15, model.maskBrushFlow * model.maskBrushDensity))
        if isSubtract || model.maskBrushErase {
            return Color.orange.opacity(opacity)
        }
        switch model.maskOverlayStyle {
        case .ruby:
            return Color(red: 235.0 / 255.0, green: 38.0 / 255.0, blue: 48.0 / 255.0).opacity(opacity)
        case .green:
            return Color(red: 38.0 / 255.0, green: 214.0 / 255.0, blue: 96.0 / 255.0).opacity(opacity)
        case .white:
            return Color.white.opacity(opacity * 1.15)
        case .bw:
            return Color.white.opacity(0.65 * Double(max(0.2, model.maskBrushFlow * model.maskBrushDensity)))
        }
    }

    var body: some View {
        let masks = model.extended?.masks ?? []
        let selected = model.selectedMaskIndex.flatMap { idx in masks.first(where: { $0.index == idx }) }
        let selectedComp = selected.flatMap { m in
            model.selectedMaskComponentIndex.flatMap { ci in m.components.first(where: { $0.index == ci }) } ?? m.components.last
        }

        ZStack(alignment: .topLeading) {
            if let mask = selected, !mask.hidden {
                // 1. On-Demand Composited Mask Overlay:
                //    On the primary Metal path (`model.previewBuffer != nil`), `MetalPreviewView` composites
                //    the 1-channel `r8Unorm` mask directly in its GPU fragment shader with zero CPU cost;
                //    we only draw the `NSImage` fallback here when CPU Repair preview is active.
                if model.previewBuffer == nil,
                   model.showMaskOverlay && !model.isEditingMaskSlider,
                   let img = model.maskOverlayImage {
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: imageRect.width, height: imageRect.height)
                        .position(x: imageRect.midX, y: imageRect.midY)
                        .allowsHitTesting(false)
                }

                // 2. Interactive Handles for Selected Linear Gradient Component (Exact ViewMapping, batched)
                if let comp = selectedComp, comp.kind == "Linear Gradient" {
                    let linPts = batchImagePointsToScreen([comp.x0, comp.y0, comp.x1, comp.y1])
                    let p0 = linPts.count > 0 ? linPts[0] : imageToScreen(comp.x0, comp.y0)
                    let p1 = linPts.count > 1 ? linPts[1] : imageToScreen(comp.x1, comp.y1)
                    Path { p in p.move(to: p0); p.addLine(to: p1) }
                        .stroke(Color.white, lineWidth: 1.5)
                        .allowsHitTesting(false)

                    maskPin(at: p0, color: comp.op == "Subtract" ? .orange : .red) { nx, ny, ended in
                        model.updateComponentGeometry(
                            maskIndex: mask.index,
                            compIndex: comp.index,
                            x0: nx, y0: ny,
                            x1: comp.x1, y1: comp.y1,
                            feather: comp.feather,
                            angle: comp.angle,
                            held: !ended
                        )
                    }
                    maskPin(at: p1, color: .white) { nx, ny, ended in
                        model.updateComponentGeometry(
                            maskIndex: mask.index,
                            compIndex: comp.index,
                            x0: comp.x0, y0: comp.y0,
                            x1: nx, y1: ny,
                            feather: comp.feather,
                            angle: comp.angle,
                            held: !ended
                        )
                    }
                }

                // 3. Interactive Handles for Selected Radial Gradient Component (Exact LongEdge + Angle + Batched ViewMapping)
                if let comp = selectedComp, comp.kind == "Radial Gradient" {
                    let aspect = max(0.01, model.maskImageAspect())
                    let sx: Float = aspect >= 1 ? 1.0 : aspect
                    let sy: Float = aspect >= 1 ? (1.0 / aspect) : 1.0
                    let rad = comp.angle * .pi / 180.0
                    let cosA = cos(rad)
                    let sinA = sin(rad)
                    let cx = comp.x0
                    let cy = comp.y0
                    let rx = max(0.005, comp.rx)
                    let ry = max(0.005, comp.ry)
                    let hasInner = comp.feather > 0.02
                    let steps = 72

                    // Pack outer ellipse (72) + optional inner feather ring (72) + 5 handles into ONE FFI call!
                    let screenPts: [CGPoint] = {
                        var batchXY: [Float] = []
                        batchXY.reserveCapacity((steps * (hasInner ? 2 : 1) + 5) * 2)
                        appendRadialEllipseImagePoints(into: &batchXY, cx: cx, cy: cy, rx: rx, ry: ry, cosA: cosA, sinA: sinA, sx: sx, sy: sy, steps: steps)
                        if hasInner {
                            let innerScale = max(0.01, 1.0 - comp.feather)
                            appendRadialEllipseImagePoints(into: &batchXY, cx: cx, cy: cy, rx: rx * innerScale, ry: ry * innerScale, cosA: cosA, sinA: sinA, sx: sx, sy: sy, steps: steps)
                        }
                        batchXY.append(contentsOf: [
                            cx, cy,
                            cx + cosA * rx / sx, cy + sinA * rx / sy,
                            cx - cosA * rx / sx, cy - sinA * rx / sy,
                            cx - sinA * ry / sx, cy + cosA * ry / sy,
                            cx + sinA * ry / sx, cy - cosA * ry / sy,
                        ])
                        return batchImagePointsToScreen(batchXY)
                    }()
                    let pinOffset = steps * (hasInner ? 2 : 1)

                    // Outer dashed ellipse sitting 100% flush on the rendered mask
                    if screenPts.count >= steps {
                        closedPath(from: screenPts[0..<steps])
                            .stroke(Color.white.opacity(0.92), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                            .allowsHitTesting(false)
                    }

                    // Subtle inner feather ring
                    if hasInner, screenPts.count >= steps * 2 {
                        closedPath(from: screenPts[steps..<(steps * 2)])
                            .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.0, dash: [2, 3]))
                            .allowsHitTesting(false)
                    }

                    let centerPt = screenPts.count > pinOffset ? screenPts[pinOffset] : imageToScreen(cx, cy)
                    let posRxPt = screenPts.count > pinOffset + 1 ? screenPts[pinOffset + 1] : imageToScreen(cx + cosA * rx / sx, cy + sinA * rx / sy)
                    let negRxPt = screenPts.count > pinOffset + 2 ? screenPts[pinOffset + 2] : imageToScreen(cx - cosA * rx / sx, cy - sinA * rx / sy)
                    let posRyPt = screenPts.count > pinOffset + 3 ? screenPts[pinOffset + 3] : imageToScreen(cx - sinA * ry / sx, cy + cosA * ry / sy)
                    let negRyPt = screenPts.count > pinOffset + 4 ? screenPts[pinOffset + 4] : imageToScreen(cx + sinA * ry / sx, cy - cosA * ry / sy)

                    // Center pin moves the entire radial mask (rx, ry stay constant!)
                    maskPin(at: centerPt, color: comp.op == "Subtract" ? .orange : Color(red: 0.92, green: 0.15, blue: 0.19)) { nx, ny, ended in
                        model.updateComponentGeometry(
                            maskIndex: mask.index,
                            compIndex: comp.index,
                            x0: nx, y0: ny,
                            x1: rx, y1: ry,
                            feather: comp.feather,
                            angle: comp.angle,
                            held: !ended
                        )
                    }

                    // +rx and -rx edge handles
                    let onDragRx: (Float, Float, Bool) -> Void = { nx, ny, ended in
                        let dxLE = (nx - cx) * sx
                        let dyLE = (ny - cy) * sy
                        let newRx = min(4.0, max(0.01, abs(dxLE * cosA + dyLE * sinA)))
                        model.updateComponentGeometry(
                            maskIndex: mask.index,
                            compIndex: comp.index,
                            x0: cx, y0: cy,
                            x1: newRx, y1: ry,
                            feather: comp.feather,
                            angle: comp.angle,
                            held: !ended
                        )
                    }
                    maskPin(at: posRxPt, color: .white, onDrag: onDragRx)
                    maskPin(at: negRxPt, color: .white, onDrag: onDragRx)

                    // +ry and -ry edge handles
                    let onDragRy: (Float, Float, Bool) -> Void = { nx, ny, ended in
                        let dxLE = (nx - cx) * sx
                        let dyLE = (ny - cy) * sy
                        let newRy = min(4.0, max(0.01, abs(-dxLE * sinA + dyLE * cosA)))
                        model.updateComponentGeometry(
                            maskIndex: mask.index,
                            compIndex: comp.index,
                            x0: cx, y0: cy,
                            x1: rx, y1: newRy,
                            feather: comp.feather,
                            angle: comp.angle,
                            held: !ended
                        )
                    }
                    maskPin(at: posRyPt, color: .white, onDrag: onDragRy)
                    maskPin(at: negRyPt, color: .white, onDrag: onDragRy)
                }

                // 4. Interactive Brush Painting + Live Circular Pointer Cursor (Viewport-Sized!)
                if let comp = selectedComp, comp.kind == "Brush" {
                    let effectiveErase = BrushOptionMath.effectiveErase(
                        baseErase: model.maskBrushErase,
                        optionHeld: isOptionHeld
                    )
                    let isSubtract = (comp.op == "Subtract") != effectiveErase
                    let strokeSubtract = activeStrokeErase.map { (comp.op == "Subtract") != $0 } ?? isSubtract
                    let refImgPt: MaskPoint = {
                        if let hp = hoverPoint {
                            return screenToImage(hp)
                        }
                        return model.maskViewToImage(u: 0.5, v: 0.5)
                    }()
                    let vr = model.maskViewRadius(x: refImgPt.x, y: refImgPt.y, radius: model.maskBrushRadius)
                    let outerW = max(4, CGFloat(vr.x) * imageRect.width * 2)
                    let outerH = max(4, CGFloat(vr.y) * imageRect.height * 2)
                    let outerDiam = (outerW + outerH) * 0.5
                    let featherFactor = CGFloat(max(0.05, 1.0 - model.maskBrushFeather * 0.95))
                    let innerW = max(2, outerW * featherFactor)
                    let innerH = max(2, outerH * featherFactor)

                    // Live in-flight stroke preview (clipped to imageRect, filled circle for single-click dabs!)
                    if !activeStrokeUV.isEmpty {
                        let tint = brushPreviewColor(isSubtract: strokeSubtract)
                        Canvas { ctx, _ in
                            ctx.clip(to: Path(imageRect))
                            let mapped = activeStrokeUV.map(viewUVToScreen)
                            if mapped.count == 1 {
                                let p = mapped[0]
                                let rect = CGRect(
                                    x: p.x - outerW * 0.5,
                                    y: p.y - outerH * 0.5,
                                    width: outerW,
                                    height: outerH
                                )
                                ctx.fill(Path(ellipseIn: rect), with: .color(tint))
                            } else {
                                var path = Path()
                                path.move(to: mapped[0])
                                for p in mapped.dropFirst() {
                                    path.addLine(to: p)
                                }
                                ctx.stroke(
                                    path,
                                    with: .color(tint),
                                    style: StrokeStyle(lineWidth: outerDiam, lineCap: .round, lineJoin: .round)
                                )
                            }
                        }
                        .frame(width: viewportSize.width, height: viewportSize.height)
                        .allowsHitTesting(false)
                    }

                    // Live circular/elliptical brush cursor following the pointer!
                    if let cursor = hoverPoint {
                        ZStack {
                            Ellipse()
                                .strokeBorder(
                                    (isSubtract ? Color.orange : Color.white).opacity(0.88),
                                    style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])
                                )
                                .frame(width: outerW, height: outerH)
                            Ellipse()
                                .strokeBorder(isSubtract ? Color.orange : Color.white, lineWidth: 1.5)
                                .frame(width: innerW, height: innerH)
                            Text(isSubtract ? "−" : "+")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(isSubtract ? Color.orange : Color.white)
                                .shadow(color: .black, radius: 2)
                        }
                        .position(cursor)
                        .allowsHitTesting(false)
                    }

                    // Viewport-sized hit & hover layer (never expands ZStack when zoomed in!)
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: viewportSize.width, height: viewportSize.height)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let loc):
                                hoverPoint = imageRect.contains(loc) ? loc : nil
                            case .ended:
                                hoverPoint = nil
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    let loc = val.location
                                    hoverPoint = loc
                                    if activeStrokeErase == nil {
                                        let opt = NSEvent.modifierFlags.contains(.option)
                                        isOptionHeld = opt
                                        activeStrokeErase = BrushOptionMath.effectiveErase(
                                            baseErase: model.maskBrushErase,
                                            optionHeld: opt
                                        )
                                    }
                                    if let last = lastStrokeScreenPt,
                                       hypot(loc.x - last.x, loc.y - last.y) < 2.0 {
                                        return
                                    }
                                    lastStrokeScreenPt = loc
                                    activeStrokeUV.append(screenToViewUV(loc))
                                }
                                .onEnded { val in
                                    let strokeErase = activeStrokeErase ?? BrushOptionMath.effectiveErase(
                                        baseErase: model.maskBrushErase,
                                        optionHeld: NSEvent.modifierFlags.contains(.option)
                                    )
                                    if activeStrokeUV.isEmpty {
                                        activeStrokeUV.append(screenToViewUV(val.location))
                                    }
                                    var flatUV: [Float] = []
                                    flatUV.reserveCapacity(activeStrokeUV.count * 2)
                                    for uv in activeStrokeUV {
                                        flatUV.append(Float(uv.x))
                                        flatUV.append(Float(uv.y))
                                    }
                                    activeStrokeUV.removeAll()
                                    activeStrokeErase = nil
                                    lastStrokeScreenPt = nil
                                    if !flatUV.isEmpty {
                                        let flatImg = model.maskViewPointsToImage(flatUV)
                                        model.addMaskBrushStroke(
                                            index: mask.index,
                                            compIndex: comp.index,
                                            pointsXY: flatImg,
                                            eraseOverride: strokeErase
                                        )
                                    }
                                }
                        )
                        .onAppear {
                            isOptionHeld = NSEvent.modifierFlags.contains(.option)
                            if flagsMonitor == nil {
                                flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
                                    let opt = event.modifierFlags.contains(.option)
                                    if isOptionHeld != opt {
                                        isOptionHeld = opt
                                    }
                                    return event
                                }
                            }
                        }
                        .onDisappear {
                            if let monitor = flagsMonitor {
                                NSEvent.removeMonitor(monitor)
                                flagsMonitor = nil
                            }
                            isOptionHeld = false
                        }
                }
            }
        }
        .frame(
            width: viewportSize.width > 0 ? viewportSize.width : nil,
            height: viewportSize.height > 0 ? viewportSize.height : nil,
            alignment: .topLeading
        )
    }

    private func maskPin(at point: CGPoint, color: Color, onDrag: @escaping (Float, Float, Bool) -> Void) -> some View {
        ZStack {
            Circle()
                .fill(color)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.75), lineWidth: 1.5))
                .frame(width: 14, height: 14)
        }
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .position(point)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { val in
                    let pt = screenToImage(val.location)
                    onDrag(pt.x, pt.y, false)
                }
                .onEnded { val in
                    let pt = screenToImage(val.location)
                    onDrag(pt.x, pt.y, true)
                }
        )
    }
}

private extension Float {
    func clamped(to range: ClosedRange<Float>) -> Float {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
