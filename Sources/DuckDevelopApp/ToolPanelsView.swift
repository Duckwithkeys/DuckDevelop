//
//  ToolPanelsView.swift
//  DuckDevelop
//
//  Dedicated inspector tabs matching RAWmakase's Develop workspace:
//  - CropPanelView (Aspect Ratio, Visual Ruler, Auto-Straighten, Orientations, Overlays)
//  - SpotRemovalPanelView (Heal / Clone, Size / Feather / Opacity, Spot list)
//  - RedEyePanelView (Red-Eye / Pet-Eye, Pupil Size / Darken, Eye list)
//  - MaskingPanelView (AI Subject / Background / Sky with per-model on-demand downloads,
//    Manual Brush / Linear / Radial / Luminance masks, and full Local Adjustments)
//  - HistoryPanelView (Undo/Redo + chronological edit timeline)
//

import DuckDevelopBinding
import SwiftUI

// MARK: - Crop Tab

struct CropPanelView: View {
    @ObservedObject var model: DuckDevelopModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Aspect Ratio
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

            // Straighten Ruler & Auto-Straighten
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

            // Orientation (Rotate & Flip)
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

            // Composition Overlays
            section("Overlay Guide") {
                Picker("Overlay", selection: $model.cropOverlay) {
                    ForEach(CropOverlayType.allCases) { ov in
                        Text(ov.rawValue).tag(ov)
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
            }

            Button(role: .destructive) {
                model.resetCrop()
            } label: {
                Label("Reset Crop & Straighten", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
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
        // Fit largest centered crop box of `target` inside [0,1]x[0,1]
        let normRatio = target / origAspect
        let w: Float
        let h: Float
        if normRatio >= 1 {
            w = 1.0
            h = Float(1.0 / normRatio)
        } else {
            w = Float(normRatio)
            h = 1.0
        }
        let l = (1.0 - w) / 2.0
        let t = (1.0 - h) / 2.0
        model.setCrop(left: l, top: t, right: l + w, bottom: t + h, held: false)
    }
}

/// Interactive visual angle ruler (-45° ... +45°). Double-click resets to 0°.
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
                // Center indicator needle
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

// MARK: - Spot Removal Tab (Heal & Clone)

struct SpotRemovalPanelView: View {
    @ObservedObject var model: DuckDevelopModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section("Mode") {
                Picker("Spot Mode", selection: $model.spotModeIsClone) {
                    Text("Heal").tag(false)
                    Text("Clone").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                Text("Click anywhere on the photo to place a spot. Drag the dashed source circle to choose where to sample from.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            section("Brush Settings") {
                FloatSliderRow(
                    label: "Size",
                    value: model.spotRadius,
                    range: 0.004...0.15,
                    defaultValue: 0.022,
                    format: { "\(Int($0 * 1000))" },
                    onChange: { v, _ in model.spotRadius = v }
                )
                FloatSliderRow(
                    label: "Feather",
                    value: model.spotFeather,
                    range: 0...1,
                    defaultValue: 0.5,
                    format: { "\(Int($0 * 100))%" },
                    onChange: { v, _ in model.spotFeather = v }
                )
                FloatSliderRow(
                    label: "Opacity",
                    value: model.spotOpacity,
                    range: 0...1,
                    defaultValue: 1.0,
                    format: { "\(Int($0 * 100))%" },
                    onChange: { v, _ in model.spotOpacity = v }
                )
            }

            let spots = model.extended?.spots ?? []
            section("Spots (\(spots.count))") {
                if spots.isEmpty {
                    Text("No spots yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(spots, id: \.index) { spot in
                        HStack {
                            Image(systemName: spot.isClone ? "doc.on.doc" : "bandage")
                                .font(.system(size: 11))
                                .foregroundStyle(model.selectedSpotIndex == spot.index ? Color.accentColor : .secondary)
                            Text("\(spot.isClone ? "Clone" : "Heal") #\(spot.index + 1)")
                                .font(.system(size: 11))
                            Spacer()
                            Button {
                                model.removeSpot(index: spot.index)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 6)
                        .background(
                            model.selectedSpotIndex == spot.index ? Color.white.opacity(0.1) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                        .onTapGesture { model.selectedSpotIndex = spot.index }
                    }

                    Button(role: .destructive) {
                        model.clearSpots()
                    } label: {
                        Text("Clear All Spots")
                            .font(.system(size: 11))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Red-Eye Tab

struct RedEyePanelView: View {
    @ObservedObject var model: DuckDevelopModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section("Type") {
                Picker("Eye Type", selection: $model.redEyeIsPet) {
                    Text("Red Eye").tag(false)
                    Text("Pet Eye").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)

                Text("Click on a pupil in the photo to remove red-eye or pet-eye glare.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            section("Correction") {
                FloatSliderRow(
                    label: "Pupil Size",
                    value: model.redEyePupilSize,
                    range: 0...1,
                    defaultValue: 0.5,
                    format: { "\(Int($0 * 100))%" },
                    onChange: { v, _ in model.redEyePupilSize = v }
                )
                FloatSliderRow(
                    label: "Darken",
                    value: model.redEyeDarken,
                    range: 0...1,
                    defaultValue: 0.5,
                    format: { "\(Int($0 * 100))%" },
                    onChange: { v, _ in model.redEyeDarken = v }
                )
            }

            let eyes = model.extended?.redEyes ?? []
            section("Corrections (\(eyes.count))") {
                if eyes.isEmpty {
                    Text("No red-eye corrections yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(eyes, id: \.index) { eye in
                        HStack {
                            Image(systemName: eye.isPet ? "pawprint" : "eye")
                                .font(.system(size: 11))
                            Text("\(eye.isPet ? "Pet Eye" : "Red Eye") #\(eye.index + 1)")
                                .font(.system(size: 11))
                            Spacer()
                            Button {
                                model.removeRedEye(index: eye.index)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 3)
                    }
                    Button(role: .destructive) {
                        model.clearRedEyes()
                    } label: {
                        Text("Clear All")
                            .font(.system(size: 11))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
    }
}

// MARK: - Masking Tab (Per-Model On-Demand AI Downloads + Manual Masks + Local Adjustments)

struct MaskingPanelView: View {
    @ObservedObject var model: DuckDevelopModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section("AI Selections") {
                HStack(spacing: 6) {
                    aiButton("Subject", icon: "person.fill", kind: "subject", packId: "subject")
                    aiButton("Background", icon: "person.crop.rectangle", kind: "background", packId: "subject")
                    aiButton("Sky", icon: "cloud.sun.fill", kind: "sky", packId: "sky")
                }

                if model.isGeneratingAIMask {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Running AI segmentation...")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                // Inline per-model download prompt when user taps an AI button whose model isn't downloaded
                if let pending = model.pendingModelDownloadPrompt,
                   let pack = model.modelPack(id: pending) {
                    ModelDownloadInlineCard(pack: pack) {
                        model.downloadModelPack(id: pending)
                    }
                } else {
                    // Show active download progress if any pack is currently downloading
                    ForEach(model.modelPacks.filter { $0.downloading }, id: \.id) { pack in
                        ModelDownloadInlineCard(pack: pack) {}
                    }
                }
            }

            section("Manual Masks") {
                Toggle("Show Mask Overlay (Ruby)", isOn: $model.showMaskOverlay)
                    .controlSize(.small)
                    .font(.system(size: 11, weight: .medium))

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    manualMaskBtn("Linear", icon: "rectangle.lefthalf.inset.filled") { model.addShapeMask(kind: "linear") }
                    manualMaskBtn("Radial", icon: "circle.dashed") { model.addShapeMask(kind: "radial") }
                    manualMaskBtn("Brush", icon: "paintbrush.pointed") { model.addShapeMask(kind: "brush") }
                    manualMaskBtn("Luminance", icon: "sun.max.fill") { model.addShapeMask(kind: "luminance") }
                }

                if let idx = model.selectedMaskIndex,
                   let sel = (model.extended?.masks ?? []).first(where: { $0.index == idx }),
                   sel.kind == "Brush" {
                    FloatSliderRow(
                        label: "Brush Size",
                        value: model.maskBrushRadius,
                        range: 0.01...0.2,
                        defaultValue: 0.06,
                        format: { "\(Int($0 * 500))" },
                        onChange: { v, _ in model.maskBrushRadius = v }
                    )
                    Toggle("Erase Brush", isOn: $model.maskBrushErase)
                        .controlSize(.small)
                        .font(.system(size: 11))
                }
            }

            let masks = model.extended?.masks ?? []
            section("Masks (\(masks.count))") {
                if masks.isEmpty {
                    Text("Select Subject, Background, Sky, or add a gradient/brush mask above.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(masks, id: \.index) { m in
                        HStack(spacing: 6) {
                            Button {
                                model.updateMaskMeta(index: m.index, hidden: !m.hidden, invert: m.invert, amount: m.amount, held: false)
                            } label: {
                                Image(systemName: m.hidden ? "eye.slash" : "eye")
                                    .font(.system(size: 11))
                                    .foregroundStyle(m.hidden ? .secondary : .primary)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.name)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(m.kind)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }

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

                            Button {
                                model.removeMask(index: m.index)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(6)
                        .background(
                            model.selectedMaskIndex == m.index ? Color.accentColor.opacity(0.2) : Color.white.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .onTapGesture { model.selectedMaskIndex = m.index }
                    }
                }
            }

            if let idx = model.selectedMaskIndex,
               let mask = masks.first(where: { $0.index == idx }) {
                section("Mask Adjustments — \(mask.name)") {
                    FloatSliderRow(
                        label: "Amount",
                        value: mask.amount,
                        range: 0...2,
                        defaultValue: 1.0,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in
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
                            .font(.system(size: 8))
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
                                .font(.system(size: 9, design: .monospaced))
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

// MARK: - Shared Section Box & Helper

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
