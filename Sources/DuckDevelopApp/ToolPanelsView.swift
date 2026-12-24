//
//  ToolPanelsView.swift
//  DuckDevelop
//
//  Dedicated inspector tabs matching RAWmakase's Develop workspace:
//  - CropPanelView (Aspect Ratio, Visual Ruler, Auto-Straighten, Orientations, Overlays)
//  - MaskingPanelView (Multi-mask + Add / Subtract / Intersect component tree,
//    AI Subject / Background / Sky with per-model on-demand downloads,
//    Manual Brush / Linear / Radial / Luminance masks, and full Local Adjustments)
//  - HistoryPanelView (Undo/Redo + chronological edit timeline)
//

import DuckDevelopBinding
import DuckDevelopCore
import SwiftUI

// MARK: - Crop Tab

struct CropPanelView: View {
    @ObservedObject var model: DuckDevelopModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section("Aspect Ratio") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)], spacing: 6) {
                    ForEach(CropAspectRatio.allCases) { ratio in
                        Button {
                            model.cropAspectRatio = ratio
                            applyAspectRatio(ratio)
                        } label: {
                            Text(ratio.rawValue)
                                .font(.system(size: 11, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    model.cropAspectRatio == ratio ? Color.accentColor : Color.white.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .foregroundStyle(model.cropAspectRatio == ratio ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            section("Straighten") {
                let angle = model.extended?.crop.straighten ?? 0
                HStack {
                    Text(String(format: "%.1f°", angle))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    Spacer()
                    Button {
                        model.autoStraighten()
                    } label: {
                        Label("Auto Straighten", systemImage: "level")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                StraightenRulerView(
                    angle: angle,
                    onChange: { a, held in model.setStraighten(a, held: held) }
                )
                .frame(height: 36)
            }

            section("Orientation") {
                HStack(spacing: 8) {
                    orientBtn("Rotate Left", icon: "rotate.left") { model.rotate90(clockwise: false) }
                    orientBtn("Rotate Right", icon: "rotate.right") { model.rotate90(clockwise: true) }
                    orientBtn("Flip H", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") { model.flipAxis(horizontal: true) }
                    orientBtn("Flip V", icon: "arrow.up.and.down.righttriangle.up.righttriangle.down") { model.flipAxis(horizontal: false) }
                }
                if let ext = model.extended {
                    Toggle("Constrain to Image", isOn: Binding(
                        get: { ext.crop.constrainCrop },
                        set: { model.setConstrainCrop($0) }
                    ))
                    .controlSize(.small)
                    .font(.system(size: 11))
                }
            }

            section("Overlay Guide") {
                Picker("Overlay", selection: $model.cropOverlay) {
                    ForEach(CropOverlayType.allCases) { ov in
                        Text(ov.rawValue).tag(ov)
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                Button {
                    model.commitCropAndReturn()
                } label: {
                    Label("Apply Crop", systemImage: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button(role: .destructive) {
                    model.resetCrop()
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func orientBtn(_ help: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func applyAspectRatio(_ aspect: CropAspectRatio) {
        guard let info = model.photoInfo, info.height > 0 else { return }
        let origAspect = CGFloat(info.width) / CGFloat(info.height)
        guard let target = aspect.ratio(originalAspect: origAspect) else { return }
        let normRatio = target / origAspect
        let w: Float = normRatio >= 1 ? 1.0 : Float(normRatio)
        let h: Float = normRatio >= 1 ? Float(1.0 / normRatio) : 1.0
        let l = (1.0 - w) / 2.0
        let t = (1.0 - h) / 2.0
        model.draftCrop = (l: l, t: t, r: l + w, b: t + h)
        model.setCrop(left: l, top: t, right: l + w, bottom: t + h, held: false)
    }
}

struct StraightenRulerView: View {
    let angle: Float
    let onChange: (Float, Bool) -> Void
    @State private var startAngle: Float?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let center = w / 2
            let pxPerDeg: CGFloat = 5.5

            Canvas { ctx, size in
                for deg in -45...45 {
                    let x = center + CGFloat(Float(deg) - angle) * pxPerDeg
                    guard x >= 0 && x <= size.width else { continue }
                    let isMajor = deg % 5 == 0
                    let tickH: CGFloat = isMajor ? 16 : 9
                    var p = Path()
                    p.move(to: CGPoint(x: x, y: h - tickH))
                    p.addLine(to: CGPoint(x: x, y: h - 2))
                    ctx.stroke(p, with: .color(deg == 0 ? .yellow : .white.opacity(isMajor ? 0.65 : 0.3)), lineWidth: deg == 0 ? 1.5 : 1)
                }
                var needle = Path()
                needle.move(to: CGPoint(x: center, y: 2))
                needle.addLine(to: CGPoint(x: center, y: h - 2))
                ctx.stroke(needle, with: .color(.accentColor), lineWidth: 2)
            }
            .background(.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.12), lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { onChange(0, false) }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        if startAngle == nil { startAngle = angle }
                        let delta = Float(-val.translation.width / pxPerDeg)
                        let next = ((startAngle ?? 0) + delta).clamped(to: -45...45)
                        onChange(next, true)
                    }
                    .onEnded { val in
                        let delta = Float(-val.translation.width / pxPerDeg)
                        let next = ((startAngle ?? 0) + delta).clamped(to: -45...45)
                        startAngle = nil
                        onChange(next, false)
                    }
            )
        }
    }
}

// MARK: - Masking Tab (RAWmakase / Lightroom Multi-Component Masking)

struct MaskingPanelView: View {
    @ObservedObject var model: DuckDevelopModel

    var body: some View {
        let masks = model.extended?.masks ?? []
        let selectedMask = model.selectedMaskIndex.flatMap { idx in masks.first(where: { $0.index == idx }) }
        let selectedComp = selectedMask.flatMap { m in
            model.selectedMaskComponentIndex.flatMap { ci in m.components.first(where: { $0.index == ci }) } ?? m.components.last
        }

        VStack(alignment: .leading, spacing: 12) {
            section("Create New Mask") {
                HStack(spacing: 6) {
                    aiButton("Subject", icon: "person.fill", kind: "subject", packId: "subject")
                    aiButton("Background", icon: "person.crop.rectangle", kind: "background", packId: "subject")
                    aiButton("Sky", icon: "cloud.sun.fill", kind: "sky", packId: "sky")
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    manualMaskBtn("Brush", icon: "paintbrush.pointed") { model.addShapeMask(kind: "brush") }
                    manualMaskBtn("Linear", icon: "rectangle.lefthalf.inset.filled") { model.addShapeMask(kind: "linear") }
                    manualMaskBtn("Radial", icon: "circle.dashed") { model.addShapeMask(kind: "radial") }
                    manualMaskBtn("Luminance", icon: "sun.max.fill") { model.addShapeMask(kind: "luminance") }
                }

                if model.isGeneratingAIMask {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Running AI segmentation...")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                if let pending = model.pendingModelDownloadPrompt,
                   let pack = model.modelPack(id: pending) {
                    ModelDownloadInlineCard(pack: pack) {
                        model.downloadModelPack(id: pending)
                    }
                } else {
                    ForEach(model.modelPacks.filter { $0.downloading }, id: \.id) { pack in
                        ModelDownloadInlineCard(pack: pack) {}
                    }
                }
            }

            // Mask Stack + Multi-Component Add / Subtract / Intersect
            section("Masks (\(masks.count))") {
                HStack(spacing: 6) {
                    Toggle("Overlay (O)", isOn: $model.showMaskOverlay)
                        .controlSize(.small)
                        .font(.system(size: 11, weight: .medium))
                    Spacer()
                    Picker("Overlay Style", selection: $model.maskOverlayStyle) {
                        ForEach(MaskOverlayStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(width: 96)
                }

                if masks.isEmpty {
                    Text("Create a Subject, Sky, Brush, or Gradient mask above. You can stack multiple masks and Add or Subtract components inside each.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(masks, id: \.index) { m in
                        let isSel = model.selectedMaskIndex == m.index
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Button {
                                    model.updateMaskMeta(index: m.index, hidden: !m.hidden, invert: m.invert, amount: m.amount, held: false)
                                } label: {
                                    Image(systemName: m.hidden ? "eye.slash" : "eye")
                                        .font(.system(size: 11))
                                        .foregroundStyle(m.hidden ? .secondary : .primary)
                                }
                                .buttonStyle(.plain)
                                .help(m.hidden ? "Show Mask" : "Hide Mask")
                                .accessibilityLabel(m.hidden ? "Show mask \(m.name)" : "Hide mask \(m.name)")

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(m.name)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(m.hidden ? .secondary : .primary)
                                    Text("\(m.components.count) component\(m.components.count == 1 ? "" : "s")\(m.invert ? " • Inverted" : "")\(m.hidden ? " • Hidden" : "")")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                .opacity(m.hidden ? 0.55 : 1.0)

                                Spacer()

                                Button {
                                    model.updateMaskMeta(index: m.index, hidden: m.hidden, invert: !m.invert, amount: m.amount, held: false)
                                } label: {
                                    Image(systemName: "circle.lefthalf.filled")
                                        .font(.system(size: 11))
                                        .foregroundStyle(m.invert ? Color.accentColor : .secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Invert Mask")
                                .accessibilityLabel("Invert mask \(m.name)")
                                .accessibilityAddTraits(m.invert ? .isSelected : [])

                                Button {
                                    model.removeMask(index: m.index)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Delete mask \(m.name)")
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                model.selectedMaskIndex = m.index
                                model.selectedMaskComponentIndex = m.components.last?.index
                                model.showMaskOverlay = true
                            }

                            // Nested Components + Add / Subtract / Intersect Bar for Selected Mask
                            if isSel {
                                ForEach(m.components, id: \.index) { comp in
                                    let isCompSel = (selectedComp?.index == comp.index)
                                    HStack(spacing: 6) {
                                        Text(comp.op == "Subtract" ? "−" : (comp.op == "Intersect" ? "∩" : "+"))
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(comp.op == "Subtract" ? .orange : (comp.op == "Intersect" ? .purple : .green))
                                            .frame(width: 12)
                                        Text(comp.invert ? "\(comp.kind) • Inv" : comp.kind)
                                            .font(.system(size: 10, weight: isCompSel ? .semibold : .regular))
                                        Spacer()
                                        Button {
                                            model.setComponentInvert(maskIndex: m.index, compIndex: comp.index, invert: !comp.invert)
                                        } label: {
                                            Image(systemName: "circle.lefthalf.filled")
                                                .font(.system(size: 10))
                                                .foregroundStyle(comp.invert ? Color.accentColor : .secondary)
                                                .frame(width: 20, height: 20)
                                                .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        .help("Invert Component")
                                        .accessibilityLabel("Invert \(comp.kind) component")
                                        if m.components.count > 1 {
                                            Button {
                                                model.removeMaskComponent(maskIndex: m.index, compIndex: comp.index)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(.secondary)
                                                    .frame(width: 20, height: 20)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("Remove component")
                                        }
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(
                                        isCompSel ? Color.white.opacity(0.12) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 5)
                                    )
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        model.selectedMaskComponentIndex = comp.index
                                        model.showMaskOverlay = true
                                    }
                                }

                                // Add / Subtract / Intersect Menus
                                HStack(spacing: 5) {
                                    componentOpMenu("+ Add", op: "Add", maskIndex: m.index)
                                    componentOpMenu("− Subtract", op: "Subtract", maskIndex: m.index)
                                    componentOpMenu("∩ Intersect", op: "Intersect", maskIndex: m.index)
                                }
                                .padding(.top, 2)
                            }
                        }
                        .padding(7)
                        .background(
                            isSel ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(isSel ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
                        )
                    }

                    if masks.count > 1 {
                        Button(role: .destructive) {
                            model.clearMasks()
                        } label: {
                            Label("Clear All Masks", systemImage: "trash")
                                .font(.system(size: 10, weight: .medium))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            // Brush settings when active component is a Brush
            if let comp = selectedComp, comp.kind == "Brush" {
                let effectiveErase = (comp.op == "Subtract") || model.maskBrushErase
                section(effectiveErase ? "Erase / Subtract Brush" : "Add Brush") {
                    Text("Move pointer over photo to preview brush ([ / ] to resize, hold ⌥ to invert Brush/Eraser, Space-drag to pan when zoomed).")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    FloatSliderRow(
                        label: "Size",
                        value: model.maskBrushRadius,
                        range: 0.008...0.2,
                        defaultValue: 0.05,
                        format: { "\(Int($0 * 500))" },
                        onChange: { v, _ in model.maskBrushRadius = v }
                    )
                    FloatSliderRow(
                        label: "Feather",
                        value: model.maskBrushFeather,
                        range: 0...1,
                        defaultValue: 0.5,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, _ in model.maskBrushFeather = v }
                    )
                    FloatSliderRow(
                        label: "Flow",
                        value: model.maskBrushFlow,
                        range: 0.05...1.0,
                        defaultValue: 1.0,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, _ in model.maskBrushFlow = v }
                    )
                    FloatSliderRow(
                        label: "Density",
                        value: model.maskBrushDensity,
                        range: 0.05...1.0,
                        defaultValue: 1.0,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, _ in model.maskBrushDensity = v }
                    )
                    HStack(spacing: 12) {
                        Toggle("Auto-Mask", isOn: $model.maskBrushAutoMask)
                            .controlSize(.small)
                            .font(.system(size: 11))
                        Toggle("Erase", isOn: $model.maskBrushErase)
                            .controlSize(.small)
                            .font(.system(size: 11))
                    }
                }
            }

            // Radial Gradient settings
            if let mask = selectedMask, let comp = selectedComp, comp.kind == "Radial Gradient" {
                section("Radial Gradient") {
                    FloatSliderRow(
                        label: "Feather",
                        value: comp.feather,
                        range: 0...1,
                        defaultValue: 0.5,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in
                            model.updateComponentGeometry(
                                maskIndex: mask.index,
                                compIndex: comp.index,
                                x0: comp.x0, y0: comp.y0,
                                x1: comp.rx, y1: comp.ry,
                                feather: v,
                                angle: comp.angle,
                                held: held
                            )
                        }
                    )
                    FloatSliderRow(
                        label: "Angle",
                        value: comp.angle,
                        range: -180...180,
                        defaultValue: 0,
                        format: { String(format: "%.0f°", $0) },
                        onChange: { v, held in
                            model.updateComponentGeometry(
                                maskIndex: mask.index,
                                compIndex: comp.index,
                                x0: comp.x0, y0: comp.y0,
                                x1: comp.rx, y1: comp.ry,
                                feather: comp.feather,
                                angle: v,
                                held: held
                            )
                        }
                    )
                }
            }

            // Color Range settings
            if let mask = selectedMask, let comp = selectedComp, comp.kind == "Color Range" {
                section("Color Range") {
                    FloatSliderRow(
                        label: "Refine",
                        value: comp.feather,
                        range: 0.05...1.0,
                        defaultValue: 0.35,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in
                            model.updateColorRangeAmount(maskIndex: mask.index, compIndex: comp.index, amount: v, held: held)
                        }
                    )
                }
            }

            // Luminance Range settings
            if let mask = selectedMask, let comp = selectedComp, comp.kind == "Luminance Range" {
                section("Luminance Range") {
                    FloatSliderRow(
                        label: "Low",
                        value: comp.x0,
                        range: 0...0.95,
                        defaultValue: 0.5,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in
                            model.updateLuminanceRange(
                                maskIndex: mask.index,
                                compIndex: comp.index,
                                low: v,
                                high: max(v + 0.05, comp.x1),
                                falloffLow: comp.y0,
                                falloffHigh: comp.y1,
                                held: held
                            )
                        }
                    )
                    FloatSliderRow(
                        label: "High",
                        value: comp.x1,
                        range: 0.05...1.0,
                        defaultValue: 1.0,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in
                            model.updateLuminanceRange(
                                maskIndex: mask.index,
                                compIndex: comp.index,
                                low: min(comp.x0, v - 0.05),
                                high: v,
                                falloffLow: comp.y0,
                                falloffHigh: comp.y1,
                                held: held
                            )
                        }
                    )
                    FloatSliderRow(
                        label: "Falloff Low",
                        value: comp.y0,
                        range: 0...0.5,
                        defaultValue: 0.1,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in
                            model.updateLuminanceRange(
                                maskIndex: mask.index,
                                compIndex: comp.index,
                                low: comp.x0,
                                high: comp.x1,
                                falloffLow: v,
                                falloffHigh: comp.y1,
                                held: held
                            )
                        }
                    )
                    FloatSliderRow(
                        label: "Falloff High",
                        value: comp.y1,
                        range: 0...0.5,
                        defaultValue: 0.1,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in
                            model.updateLuminanceRange(
                                maskIndex: mask.index,
                                compIndex: comp.index,
                                low: comp.x0,
                                high: comp.x1,
                                falloffLow: comp.y0,
                                falloffHigh: v,
                                held: held
                            )
                        }
                    )
                }
            }

            // Local Adjustments (auto-hides overlay while actively dragging, re-shows on release!)
            if let mask = selectedMask {
                section("Local Adjustments — \(mask.name)") {
                    HStack {
                        Spacer()
                        Button {
                            model.resetMaskAdjust(index: mask.index)
                        } label: {
                            Label("Reset Local Adjustments", systemImage: "arrow.counterclockwise")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    FloatSliderRow(
                        label: "Amount",
                        value: mask.amount,
                        range: 0...2,
                        defaultValue: 1.0,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in
                            model.isEditingMaskSlider = held
                            model.updateMaskMeta(index: mask.index, hidden: mask.hidden, invert: mask.invert, amount: v, held: held)
                        }
                    )
                    maskSlider("Exposure", value: mask.adjust.exposure, range: -4...4, fmt: { String(format: "%+.2f", $0) }) { v, held in
                        var a = mask.adjust; a.exposure = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Contrast", value: mask.adjust.contrast, range: -1...1) { v, held in
                        var a = mask.adjust; a.contrast = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Highlights", value: mask.adjust.highlights, range: -1...1) { v, held in
                        var a = mask.adjust; a.highlights = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Shadows", value: mask.adjust.shadows, range: -1...1) { v, held in
                        var a = mask.adjust; a.shadows = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Whites", value: mask.adjust.whites, range: -1...1) { v, held in
                        var a = mask.adjust; a.whites = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Blacks", value: mask.adjust.blacks, range: -1...1) { v, held in
                        var a = mask.adjust; a.blacks = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Temperature", value: mask.adjust.temperature, range: -1...1) { v, held in
                        var a = mask.adjust; a.temperature = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Tint", value: mask.adjust.tint, range: -1...1) { v, held in
                        var a = mask.adjust; a.tint = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Hue", value: mask.adjust.hue, range: -180...180, fmt: { String(format: "%.0f°", $0) }) { v, held in
                        var a = mask.adjust; a.hue = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Saturation", value: mask.adjust.saturation, range: -1...1) { v, held in
                        var a = mask.adjust; a.saturation = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Texture", value: mask.adjust.texture, range: -1...1) { v, held in
                        var a = mask.adjust; a.texture = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Clarity", value: mask.adjust.clarity, range: -1...1) { v, held in
                        var a = mask.adjust; a.clarity = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Dehaze", value: mask.adjust.dehaze, range: -1...1) { v, held in
                        var a = mask.adjust; a.dehaze = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Sharpness", value: mask.adjust.sharpness, range: -1...1) { v, held in
                        var a = mask.adjust; a.sharpness = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                    maskSlider("Noise", value: mask.adjust.noise, range: -1...1) { v, held in
                        var a = mask.adjust; a.noise = v; model.updateMaskAdjust(index: mask.index, adjust: a, held: held)
                    }
                }
            }
        }
    }

    private func componentOpMenu(_ title: String, op: String, maskIndex: UInt32) -> some View {
        Menu {
            Button("Brush") { model.addMaskComponent(maskIndex: maskIndex, op: op, kind: "brush") }
            Button("Linear Gradient") { model.addMaskComponent(maskIndex: maskIndex, op: op, kind: "linear") }
            Button("Radial Gradient") { model.addMaskComponent(maskIndex: maskIndex, op: op, kind: "radial") }
            Divider()
            Button("Color Range…") { model.beginColorRangePick(maskIndex: maskIndex, op: op) }
            Button("Luminance Range") { model.addMaskComponent(maskIndex: maskIndex, op: op, kind: "luminance") }
            Divider()
            Button("AI Subject") { model.addAIMaskComponent(maskIndex: maskIndex, op: op, kind: "subject") }
            Button("AI Background") { model.addAIMaskComponent(maskIndex: maskIndex, op: op, kind: "background") }
            Button("AI Sky") { model.addAIMaskComponent(maskIndex: maskIndex, op: op, kind: "sky") }
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }

    private func aiButton(_ title: String, icon: String, kind: String, packId: String) -> some View {
        let installed = model.modelPack(id: packId)?.installed ?? false
        return Button {
            model.requestAIMask(kind: kind)
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 14))
                    if !installed {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.blue)
                            .offset(x: 6, y: -4)
                    }
                }
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(model.isGeneratingAIMask)
    }

    private func manualMaskBtn(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func maskSlider(
        _ label: String,
        value: Float,
        range: ClosedRange<Float>,
        fmt: @escaping (Float) -> String = { "\(Int($0 * 100))" },
        onChange: @escaping (Float, Bool) -> Void
    ) -> some View {
        FloatSliderRow(label: label, value: value, range: range, defaultValue: 0, format: fmt, onChange: onChange)
    }
}

// MARK: - AI Repair & Clone Tab

struct RepairPanelView: View {
    @ObservedObject var model: DuckDevelopModel
    @ObservedObject private var aiModels = AIModelManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section("Repair Tool") {
                Picker("Repair Mode", selection: $model.repairMode) {
                    ForEach(RepairMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if model.repairMode == .aiRemove {
                    AIModelDownloadRow(pack: .lamaRepair)
                    Picker("Brush Action", selection: $model.repairBrushErase) {
                        Text("Brush").tag(false)
                        Text("Eraser").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text("Paint over any object, wire, or blemish (hold ⌥ to temporarily invert Brush/Eraser), then click Apply AI Remove.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else {
                    Text("⌥-click on the photo to set the source point (blue ring), then paint over the spot to clone.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    if let src = model.cloneSourcePoint {
                        HStack {
                            Image(systemName: "scope")
                                .foregroundStyle(Color.cyan)
                                .font(.system(size: 11))
                            Text("Source: \(Int(src.x * 100))%, \(Int(src.y * 100))%")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Clear") {
                                model.cloneSourcePoint = nil
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Brush Size").font(.system(size: 11))
                        Spacer()
                        let minDim = Double(min(model.photoInfo?.width ?? 1000, model.photoInfo?.height ?? 1000))
                        let px = max(1, Int((Double(model.repairBrushRadius) * minDim * 2).rounded()))
                        Text("\(px) px")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $model.repairBrushRadius, in: 0.001...0.10)
                        .controlSize(.small)
                }

                if model.repairMode == .clone {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Feather").font(.system(size: 11))
                            Spacer()
                            Text("\(Int((model.repairFeather * 100).rounded()))%")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $model.repairFeather, in: 0...1)
                            .controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Opacity").font(.system(size: 11))
                            Spacer()
                            Text("\(Int((model.repairOpacity * 100).rounded()))%")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $model.repairOpacity, in: 0.1...1)
                            .controlSize(.small)
                    }
                }

                HStack(spacing: 8) {
                    if model.canUndoRepair {
                        Button("Undo") {
                            model.undoLastRepair()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isApplyingRepair)
                    }

                    Button("Clear") {
                        model.clearRepairStroke()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.hasRepairStrokes || model.isApplyingRepair)

                    Spacer()

                    Button {
                        model.applyRepairStroke()
                    } label: {
                        if model.isApplyingRepair {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(model.repairMode == .aiRemove ? "Apply AI Remove" : "Apply Clone")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(
                        !model.hasRepairStrokes
                        || model.isApplyingRepair
                        || (model.repairMode == .aiRemove && !aiModels.isInstalled(.lamaRepair))
                        || (model.repairMode == .clone && model.cloneSourcePoint == nil)
                    )
                }
            }

            section("Super Resolution (Export)") {
                AIModelDownloadRow(pack: .superResolution)
                Picker("Scale", selection: $model.exportSuperRes) {
                    ForEach(SuperResolutionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if let info = model.photoInfo, info.width > 0, info.height > 0 {
                    let out = DevelopMath.superResolutionSize(
                        width: Int(info.width),
                        height: Int(info.height),
                        mode: model.exportSuperRes
                    )
                    Text(model.exportSuperRes == .off
                         ? "Original: \(info.width) × \(info.height)"
                         : "Export size: \(info.width) × \(info.height) → \(out.width) × \(out.height)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(model.exportSuperRes == .off ? Color.secondary : Color.accentColor)
                }
            }

            section("Debanding (Export)") {
                Picker("Deband Level", selection: $model.exportDeband) {
                    ForEach(DebandLevel.allCases) { level in
                        Text(level.rawValue).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("Zero-download edge-preserving smooth + 4×4 Bayer dither for sky & backdrop gradients.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - History Tab

struct HistoryPanelView: View {
    @ObservedObject var model: DuckDevelopModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    model.undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!(model.history?.canUndo ?? false))

                Button {
                    model.redo()
                } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!(model.history?.canRedo ?? false))
            }

            section("Edit Timeline") {
                if model.historyEntries.isEmpty {
                    Text("No history yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.historyEntries.reversed()) { entry in
                        HStack {
                            Circle()
                                .fill(Color.accentColor.opacity(0.75))
                                .frame(width: 5, height: 5)
                            Text(entry.title)
                                .font(.system(size: 11))
                                .lineLimit(1)
                            Spacer()
                            Text(entry.timestamp, style: .time)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            Button(role: .destructive) {
                model.resetAll()
            } label: {
                Label("Reset All Edits", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}

private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 7) {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
        content()
    }
    .padding(10)
    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
}

private extension Float {
    func clamped(to range: ClosedRange<Float>) -> Float {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
