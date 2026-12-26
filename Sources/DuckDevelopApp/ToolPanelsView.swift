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
    @Bindable var model: DuckDevelopModel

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

            section("Guided Perspective") {
                Text("Draw 2–4 lines along vertical building edges or horizons to straighten perspective.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Button {
                        model.isGuidedPerspectiveActive.toggle()
                    } label: {
                        Label(
                            model.isGuidedPerspectiveActive ? "Drawing Guides (\(model.perspectiveGuides.count)/4)" : "Draw Guides",
                            systemImage: "perspective"
                        )
                        .font(.system(size: 10.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            model.isGuidedPerspectiveActive ? Color.accentColor : Color.white.opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    if !model.perspectiveGuides.isEmpty {
                        Button("Clear") { model.perspectiveGuides.removeAll() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
                HStack(spacing: 6) {
                    Button("Apply Upright") {
                        model.applyGuidedPerspective()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(model.perspectiveGuides.count < 2)
                    Spacer()
                    Button("Reset Transform") {
                        model.resetPerspectiveTransform()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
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

// MARK: - Masking Tab (Lightroom / Photomator-Style Progressive Layer Masking)

struct MaskingPanelView: View {
    @Bindable var model: DuckDevelopModel
    @ObservedObject private var aiModels = AIModelManager.shared
    @ObservedObject private var hairMatting = SubjectMattingManager.shared
    @State private var showPortraitPartsPopover = false
    @State private var showDepthRangePopover = false
    @State private var depthAddToMaskIndex: UInt32? = nil
    @State private var depthAddOp: String = "Add"
    @State private var editingPortraitTarget: DuckDevelopModel.MaskComponentKey? = nil
    @State private var portraitAddToMaskIndex: UInt32? = nil
    @State private var portraitAddOp: String = "Add"
    @State private var showSmartModelDownloads = false
    @State private var showRefineEdges = false
    @State private var expandLight = true
    @State private var expandColor = false
    @State private var expandDetail = false
    @State private var expandMaskCurve = false
    @State private var expandMaskGrading = false
    @State private var maskGradingWheel: Int = 1 // 0=Shad, 1=Mid, 2=High, 3=Global
    @State private var portraitHair = true
    @State private var portraitFaceSkin = true
    @State private var portraitBodySkin = false
    @State private var portraitClothes = false
    @State private var portraitAccessories = false

    var body: some View {
        let masks = model.extended?.masks ?? []
        let selectedMask = model.selectedMaskIndex.flatMap { idx in masks.first(where: { $0.index == idx }) }
        let selectedComp = selectedMask.flatMap { m in
            model.selectedMaskComponentIndex.flatMap { ci in m.components.first(where: { $0.index == ci }) } ?? m.components.last
        }

        VStack(alignment: .leading, spacing: 10) {
            // Active SAM Click-to-Select Banner
            if model.isObjectSelectActive {
                HStack(spacing: 6) {
                    if model.isEncodingSAM {
                        ProgressView().controlSize(.small)
                        Text("Encoding image…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "cursorarrow.click.2")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.accentColor)
                        Text("Click (+) • ⌥-click (−)")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    Spacer()
                    if !model.samPromptPoints.isEmpty {
                        Button("Undo") { model.undoLastSamPromptPoint() }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                    Button("Cancel") { model.cancelObjectSelectMask() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    Button(model.editingSamTarget != nil ? "Update" : "Done") { model.commitObjectSelectMask() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(model.samPreviewMask == nil)
                }
                .padding(8)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.4), lineWidth: 1))
            }

            if model.isGeneratingAIMask {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(model.aiMaskProgressLabel.isEmpty ? "Generating AI mask…" : model.aiMaskProgressLabel)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        if let pct = model.aiMaskProgress {
                            Text("\(Int((pct * 100).rounded()))%")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    if let pct = model.aiMaskProgress {
                        ProgressView(value: pct)
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            }

            if showSmartModelDownloads {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Smart Mask AI Models")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Done") { showSmartModelDownloads = false }
                            .buttonStyle(.plain)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    HairMattingDownloadRow(asset: .pro2048MLX)
                    HairMattingDownloadRow(asset: .standard1024CoreAI)
                    HairMattingDownloadRow(asset: .sam2CoreAI)
                    AIModelDownloadRow(pack: .birefnetSubject)
                    AIModelDownloadRow(pack: .samEncoder)
                    AIModelDownloadRow(pack: .samDecoder)
                    AIModelDownloadRow(pack: .mediapipePortrait)
                }
                .padding(8)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }

            // Subject & Hair Matting Tier Selector + Fallback Indicator
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Subject Model")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("Subject Model", selection: $model.subjectMattingTier) {
                        ForEach(SubjectMattingTierPreference.allCases) { tier in
                            Text(tier.displayName).tag(tier)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.mini)
                }
                let resolved = hairMatting.resolveTier(for: model.subjectMattingTier)
                Text("Active: \(resolved.tier.displayLabel)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                if let notice = model.subjectMattingFallbackNotice ?? resolved.fallbackNotice {
                    Text(notice)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
            .onAppear {
                hairMatting.prewarmIfAppropriate(preference: model.subjectMattingTier)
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

            // EMPTY STATE: Clean Lightroom / Photomator "Create a Mask" Hub
            if masks.isEmpty {
                section("Create a Mask") {
                    Text("AI Select")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        smartAIButton("Subject", icon: "person.fill", installed: true) {
                            model.requestBestSubjectMask(invert: false)
                        }
                        smartAIButton("Sky", icon: "cloud.sun.fill", installed: model.modelPack(id: "sky")?.installed ?? false) {
                            model.requestAIMask(kind: "sky")
                        }
                        smartAIButton("Background", icon: "person.crop.rectangle", installed: true) {
                            model.requestBestSubjectMask(invert: true)
                        }
                        smartAIButton(
                            "Object",
                            icon: "cursorarrow.click.2",
                            installed: hairMatting.isInstalled(.sam2CoreAI)
                                || (aiModels.isInstalled(.samEncoder) && aiModels.isInstalled(.samDecoder)),
                            active: model.isObjectSelectActive
                        ) {
                            triggerObjectSelect(addToMask: nil, op: "Add")
                        }
                        smartAIButton("Portrait", icon: "face.smiling", installed: aiModels.isInstalled(.mediapipePortrait)) {
                            editingPortraitTarget = nil
                            portraitAddToMaskIndex = nil
                            portraitAddOp = "Add"
                            showPortraitPartsPopover = true
                        }
                    }

                    Text("Manual & Range")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        manualMaskBtn("Brush", icon: "paintbrush.pointed") { model.addShapeMask(kind: "brush") }
                        manualMaskBtn("Linear", icon: "rectangle.lefthalf.inset.filled") { model.addShapeMask(kind: "linear") }
                        manualMaskBtn("Radial", icon: "circle.dashed") { model.addShapeMask(kind: "radial") }
                        manualMaskBtn("Color Range", icon: "eyedropper.halffull") { model.beginColorRangePick(maskIndex: UInt32.max, op: "Add") }
                        manualMaskBtn("Luminance", icon: "sun.max.fill") { model.addShapeMask(kind: "luminance") }
                        manualMaskBtn("Depth Range", icon: "square.3.layers.3d") {
                            depthAddToMaskIndex = nil
                            depthAddOp = "Add"
                            showDepthRangePopover = true
                        }
                    }
                }
                .popover(isPresented: $showPortraitPartsPopover, arrowEdge: .leading) {
                    portraitPartsPopover
                }
                .popover(isPresented: $showDepthRangePopover, arrowEdge: .leading) {
                    depthRangePopover
                }
            } else {
                // ACTIVE MASKS: Compact Photomator/Lightroom Header (+ Add Mask button + Overlay toggle)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("Masks")
                            .font(.system(size: 12, weight: .semibold))
                        Text("\(masks.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.white.opacity(0.08), in: Capsule())

                        Spacer()

                        // Compact Overlay Toggle (O)
                        Button {
                            model.showMaskOverlay.toggle()
                        } label: {
                            Image(systemName: model.showMaskOverlay ? "square.on.square.dashed" : "square.dashed")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(model.showMaskOverlay ? Color.red : .secondary)
                                .frame(width: 24, height: 22)
                                .background(
                                    model.showMaskOverlay ? Color.red.opacity(0.16) : Color.white.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 5)
                                )
                        }
                        .buttonStyle(.plain)
                        .help("Toggle Mask Overlay (O)")

                        Menu {
                            ForEach(MaskOverlayStyle.allCases) { style in
                                Button {
                                    model.maskOverlayStyle = style
                                    model.showMaskOverlay = true
                                } label: {
                                    if model.maskOverlayStyle == style {
                                        Label(style.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(style.rawValue)
                                    }
                                }
                            }
                            Divider()
                            Button("Manage AI Models…") { showSmartModelDownloads.toggle() }
                            if masks.count > 1 {
                                Divider()
                                Button("Clear All Masks", role: .destructive) { model.clearMasks() }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 24, height: 22)
                                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 5))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Overlay Style & Mask Options")

                        // Primary "+ Add Mask" Menu (Lightroom / Photomator style!)
                        Menu {
                            Section("AI Select") {
                                Button("Subject") { model.requestBestSubjectMask(invert: false) }
                                Button("Sky") { model.requestAIMask(kind: "sky") }
                                Button("Background") { model.requestBestSubjectMask(invert: true) }
                                Button("Object (Click)…") { triggerObjectSelect(addToMask: nil, op: "Add") }
                                Button("Portrait Parts…") {
                                    editingPortraitTarget = nil
                                    portraitAddToMaskIndex = nil
                                    portraitAddOp = "Add"
                                    showPortraitPartsPopover = true
                                }
                            }
                            Section("Manual") {
                                Button("Brush") { model.addShapeMask(kind: "brush") }
                                Button("Linear Gradient") { model.addShapeMask(kind: "linear") }
                                Button("Radial Gradient") { model.addShapeMask(kind: "radial") }
                            }
                            Section("Range") {
                                Button("Color Range…") { model.beginColorRangePick(maskIndex: UInt32.max, op: "Add") }
                                Button("Luminance Range") { model.addShapeMask(kind: "luminance") }
                                Button("Depth Range…") {
                                    depthAddToMaskIndex = nil
                                    depthAddOp = "Add"
                                    showDepthRangePopover = true
                                }
                            }
                        } label: {
                            Label("Add", systemImage: "plus")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.accentColor, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .popover(isPresented: $showPortraitPartsPopover, arrowEdge: .leading) {
                            portraitPartsPopover
                        }
                        .popover(isPresented: $showDepthRangePopover, arrowEdge: .leading) {
                            depthRangePopover
                        }
                    }

                    // Clean Mask Layer Stack
                    ForEach(masks, id: \.index) { m in
                        maskLayerCard(m, isSel: model.selectedMaskIndex == m.index, selectedComp: selectedComp)
                    }
                }
                .padding(10)
                .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }

            // Contextual Tool Settings (ONLY for the active component)
            if let comp = selectedComp, comp.kind == "Brush" {
                let effectiveErase = (comp.op == "Subtract") || model.maskBrushErase
                section(effectiveErase ? "Erase Brush" : "Paint Brush") {
                    Text("[ / ] resize • hold ⌥ to invert • Space-drag to pan")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    FloatSliderRow(label: "Size", value: model.maskBrushRadius, range: 0.008...0.2, defaultValue: 0.05, format: { "\(Int($0 * 500))" }, onChange: { v, _ in model.maskBrushRadius = v })
                    FloatSliderRow(label: "Feather", value: model.maskBrushFeather, range: 0...1, defaultValue: 0.5, format: { "\(Int($0 * 100))%" }, onChange: { v, _ in model.maskBrushFeather = v })
                    FloatSliderRow(label: "Flow", value: model.maskBrushFlow, range: 0.05...1.0, defaultValue: 1.0, format: { "\(Int($0 * 100))%" }, onChange: { v, _ in model.maskBrushFlow = v })
                    FloatSliderRow(label: "Density", value: model.maskBrushDensity, range: 0.05...1.0, defaultValue: 1.0, format: { "\(Int($0 * 100))%" }, onChange: { v, _ in model.maskBrushDensity = v })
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

            if let mask = selectedMask, let comp = selectedComp, comp.kind == "Radial Gradient" {
                section("Radial Gradient") {
                    FloatSliderRow(label: "Feather", value: comp.feather, range: 0...1, defaultValue: 0.5, format: { "\(Int($0 * 100))%" }) { v, held in
                        model.updateComponentGeometry(maskIndex: mask.index, compIndex: comp.index, x0: comp.x0, y0: comp.y0, x1: comp.rx, y1: comp.ry, feather: v, angle: comp.angle, held: held)
                    }
                    FloatSliderRow(label: "Angle", value: comp.angle, range: -180...180, defaultValue: 0, format: { String(format: "%.0f°", $0) }) { v, held in
                        model.updateComponentGeometry(maskIndex: mask.index, compIndex: comp.index, x0: comp.x0, y0: comp.y0, x1: comp.rx, y1: comp.ry, feather: comp.feather, angle: v, held: held)
                    }
                }
            }

            if let mask = selectedMask, let comp = selectedComp, comp.kind == "Color Range" {
                section("Color Range") {
                    FloatSliderRow(label: "Refine", value: comp.feather, range: 0.05...1.0, defaultValue: 0.35, format: { "\(Int($0 * 100))%" }) { v, held in
                        model.updateColorRangeAmount(maskIndex: mask.index, compIndex: comp.index, amount: v, held: held)
                    }
                }
            }

            if let mask = selectedMask, let comp = selectedComp, comp.kind == "Luminance Range" {
                section("Luminance Range") {
                    FloatSliderRow(label: "Low", value: comp.x0, range: 0...0.95, defaultValue: 0.5, format: { "\(Int($0 * 100))%" }) { v, held in
                        model.updateLuminanceRange(maskIndex: mask.index, compIndex: comp.index, low: v, high: max(v + 0.05, comp.x1), falloffLow: comp.y0, falloffHigh: comp.y1, held: held)
                    }
                    FloatSliderRow(label: "High", value: comp.x1, range: 0.05...1.0, defaultValue: 1.0, format: { "\(Int($0 * 100))%" }) { v, held in
                        model.updateLuminanceRange(maskIndex: mask.index, compIndex: comp.index, low: min(comp.x0, v - 0.05), high: v, falloffLow: comp.y0, falloffHigh: comp.y1, held: held)
                    }
                    FloatSliderRow(label: "Falloff Low", value: comp.y0, range: 0...0.5, defaultValue: 0.1, format: { "\(Int($0 * 100))%" }) { v, held in
                        model.updateLuminanceRange(maskIndex: mask.index, compIndex: comp.index, low: comp.x0, high: comp.x1, falloffLow: v, falloffHigh: comp.y1, held: held)
                    }
                    FloatSliderRow(label: "Falloff High", value: comp.y1, range: 0...0.5, defaultValue: 0.1, format: { "\(Int($0 * 100))%" }) { v, held in
                        model.updateLuminanceRange(maskIndex: mask.index, compIndex: comp.index, low: comp.x0, high: comp.x1, falloffLow: comp.y0, falloffHigh: v, held: held)
                    }
                }
            }

            // Collapsible Refine Edges for AI / Bitmap Masks (collapsed by default so sliders stay visible!)
            if let comp = selectedComp, comp.kind == "AI Mask" {
                collapsibleMaskSection("Refine Edges", isExpanded: $showRefineEdges) {
                    FloatSliderRow(label: "Expand / Contract", value: model.maskRefineExpandPx, range: -20...20, defaultValue: 0, format: { String(format: "%+.0f px", $0) }, onChange: { v, _ in model.maskRefineExpandPx = v })
                    FloatSliderRow(label: "Feather", value: model.maskRefineFeatherPx, range: 0...20, defaultValue: 0, format: { String(format: "%.0f px", $0) }, onChange: { v, _ in model.maskRefineFeatherPx = v })
                    Toggle("Snap to Edges (Guided Filter)", isOn: $model.maskRefineGuided)
                        .controlSize(.small)
                        .font(.system(size: 11))
                    HStack {
                        Button("Reset") { model.refineSelectedBitmapMask(resetToOriginal: true) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .disabled(model.isRefiningMask)
                        Spacer()
                        Button {
                            model.refineSelectedBitmapMask()
                        } label: {
                            if model.isRefiningMask {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("Apply")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                        .disabled(model.isRefiningMask)
                    }
                }
            }

            // Grouped Local Adjustments (Light / Color / Detail — Lightroom & Photomator style!)
            if let mask = selectedMask {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Adjust — \(mask.name)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        Spacer()
                        Button {
                            model.resetMaskAdjust(index: mask.index)
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Reset Local Adjustments")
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

                    collapsibleMaskSection("Light", isExpanded: $expandLight) {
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
                    }

                    collapsibleMaskSection("Color", isExpanded: $expandColor) {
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
                    }

                    collapsibleMaskSection("Detail", isExpanded: $expandDetail) {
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

                    collapsibleMaskSection("Tone Curve", isExpanded: $expandMaskCurve) {
                        InteractiveToneCurveView(
                            curve: mask.curve,
                            scope: model.scopeData,
                            onInsert: { x, y in model.insertMaskCurvePoint(maskIndex: mask.index, x: x, y: y) },
                            onMove: { idx, x, y, held in model.moveMaskCurvePoint(maskIndex: mask.index, index: idx, x: x, y: y, held: held) },
                            onRemove: { idx in model.removeMaskCurvePoint(maskIndex: mask.index, index: idx) },
                            onReset: { model.resetMaskCurve(maskIndex: mask.index) }
                        )
                    }

                    collapsibleMaskSection("Color Grading", isExpanded: $expandMaskGrading) {
                        if model.isHDR {
                            Text("Per-mask Color Grading is SDR-only while HDR editing is active.")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        } else if mask.grading.count >= 4 {
                            Picker("Wheel", selection: $maskGradingWheel) {
                                Text("Shad").tag(0)
                                Text("Mid").tag(1)
                                Text("High").tag(2)
                                Text("Global").tag(3)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .controlSize(.small)

                            let w = mask.grading[min(max(0, maskGradingWheel), 3)]
                            ColorWheelView(
                                hue: w.hue,
                                saturation: w.saturation,
                                onChange: { h, s, held in
                                    model.setMaskGradingWheel(maskIndex: mask.index, region: w.index, hue: h, saturation: s, luminance: w.luminance, held: held)
                                },
                                onReset: {
                                    model.setMaskGradingWheel(maskIndex: mask.index, region: w.index, hue: 0, saturation: 0, luminance: 0, held: false)
                                }
                            )
                            .frame(width: 112, height: 112)
                            .frame(maxWidth: .infinity)

                            FloatSliderRow(
                                label: "Luminance",
                                value: w.luminance,
                                range: -1...1,
                                defaultValue: 0,
                                format: { "\(Int(($0 * 100).rounded()))" },
                                onChange: { v, held in
                                    model.setMaskGradingWheel(maskIndex: mask.index, region: w.index, hue: w.hue, saturation: w.saturation, luminance: v, held: held)
                                }
                            )
                            FloatSliderRow(
                                label: "Blending",
                                value: mask.gradingBlending,
                                range: 0...1,
                                defaultValue: 0.5,
                                format: { "\(Int(($0 * 100).rounded()))%" },
                                onChange: { v, held in
                                    model.setMaskGradingBlendBalance(maskIndex: mask.index, blending: v, balance: mask.gradingBalance, held: held)
                                }
                            )
                            FloatSliderRow(
                                label: "Balance",
                                value: mask.gradingBalance,
                                range: -1...1,
                                defaultValue: 0,
                                format: { "\(Int(($0 * 100).rounded()))" },
                                onChange: { v, held in
                                    model.setMaskGradingBlendBalance(maskIndex: mask.index, blending: mask.gradingBlending, balance: v, held: held)
                                }
                            )
                        }
                    }
                }
                .padding(10)
                .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    @ViewBuilder
    private func maskLayerCard(_ m: MaskItem, isSel: Bool, selectedComp: MaskComponentItem?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: maskIcon(for: m))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isSel ? Color.accentColor : .secondary)
                    .frame(width: 18, height: 18)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))

                VStack(alignment: .leading, spacing: 1) {
                    Text(m.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(m.hidden ? .secondary : .primary)
                        .lineLimit(1)
                    if m.invert || m.hidden || m.components.count > 1 {
                        Text(maskSubtitle(for: m))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .opacity(m.hidden ? 0.55 : 1.0)

                Spacer()

                Button {
                    model.updateMaskMeta(index: m.index, hidden: !m.hidden, invert: m.invert, amount: m.amount, held: false)
                } label: {
                    Image(systemName: m.hidden ? "eye.slash" : "eye")
                        .font(.system(size: 11))
                        .foregroundStyle(m.hidden ? Color.secondary : Color.primary.opacity(0.85))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(m.hidden ? "Show Mask" : "Hide Mask")
                .accessibilityLabel(m.hidden ? "Show Mask" : "Hide Mask")

                Button {
                    model.updateMaskMeta(index: m.index, hidden: m.hidden, invert: !m.invert, amount: m.amount, held: false)
                } label: {
                    Image(systemName: "circle.lefthalf.filled")
                        .font(.system(size: 11))
                        .foregroundStyle(m.invert ? Color.accentColor : .secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Invert Mask")
                .accessibilityLabel("Invert Mask")

                Button {
                    model.removeMask(index: m.index)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete Mask")
                .accessibilityLabel("Delete Mask")
            }
            .contentShape(Rectangle())
            .onTapGesture {
                model.selectedMaskIndex = m.index
                model.selectedMaskComponentIndex = m.components.last?.index
                model.syncRefineSlidersForSelection()
                model.showMaskOverlay = true
            }

            if isSel {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(m.components, id: \.index) { comp in
                        let isCompSel = (selectedComp?.index == comp.index)
                        HStack(spacing: 6) {
                            Text(comp.op == "Subtract" ? "−" : (comp.op == "Intersect" ? "∩" : "+"))
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(comp.op == "Subtract" ? .orange : (comp.op == "Intersect" ? .purple : .green))
                                .frame(width: 12)
                            Text(comp.invert ? "\(comp.kind) • Inv" : comp.kind)
                                .font(.system(size: 10.5, weight: isCompSel ? .semibold : .regular))
                            Spacer()
                            Button {
                                model.setComponentInvert(maskIndex: m.index, compIndex: comp.index, invert: !comp.invert)
                            } label: {
                                Image(systemName: "circle.lefthalf.filled")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(comp.invert ? Color.accentColor : .secondary)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Invert Component")
                            .accessibilityLabel("Invert Component")
                            if m.components.count > 1 {
                                Button {
                                    model.removeMaskComponent(maskIndex: m.index, compIndex: comp.index)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 24, height: 24)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Remove Component")
                                .accessibilityLabel("Remove Component")
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            isCompSel ? Color.white.opacity(0.11) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            model.selectedMaskComponentIndex = comp.index
                            model.syncRefineSlidersForSelection()
                            model.showMaskOverlay = true
                        }
                    }
                }
                .padding(.top, 2)

                let selCompKey: DuckDevelopModel.MaskComponentKey? = selectedComp.map {
                    DuckDevelopModel.MaskComponentKey(maskIndex: m.index, compIndex: $0.index)
                }
                HStack(spacing: 5) {
                    componentOpMenu("+ Add", op: "Add", maskIndex: m.index)
                    componentOpMenu("− Subtract", op: "Subtract", maskIndex: m.index)

                    if let ck = selCompKey, model.samPointsByComponent[ck] != nil {
                        Button {
                            model.beginObjectSelectMask(editing: ck)
                        } label: {
                            Text("Edit Pins")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.26), in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                    } else if let ck = selCompKey, let savedParts = model.portraitPartsByComponent[ck] {
                        Button {
                            portraitHair = savedParts.hair
                            portraitFaceSkin = savedParts.faceSkin
                            portraitBodySkin = savedParts.bodySkin
                            portraitClothes = savedParts.clothes
                            portraitAccessories = savedParts.accessories
                            editingPortraitTarget = ck
                            portraitAddToMaskIndex = nil
                            showPortraitPartsPopover = true
                        } label: {
                            Text("Edit Parts")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.26), in: RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                    }

                    Menu {
                        Button("Paint Touch-Up (+ Brush)") { model.beginBrushTouchUp(maskIndex: m.index, erase: false) }
                        Button("Erase Touch-Up (− Brush)") { model.beginBrushTouchUp(maskIndex: m.index, erase: true) }
                        Divider()
                        Menu("Intersect With…") {
                            componentOpItems(op: "Intersect", maskIndex: m.index)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10.5, weight: .semibold))
                            .frame(width: 26, height: 22)
                            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Brush Touch-Up & Intersect")
                }
                .padding(.top, 2)
            }
        }
        .padding(8)
        .background(
            isSel ? Color.accentColor.opacity(0.15) : Color.white.opacity(0.045),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSel ? Color.accentColor.opacity(0.5) : Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    private func triggerObjectSelect(addToMask: UInt32?, op: String) {
        let hasObjectModel = hairMatting.isInstalled(.sam2CoreAI)
            || (aiModels.isInstalled(.samEncoder) && aiModels.isInstalled(.samDecoder))
        if hasObjectModel {
            if model.isObjectSelectActive && addToMask == nil {
                model.cancelObjectSelectMask()
            } else {
                model.beginObjectSelectMask(addToMask: addToMask, op: op)
            }
        } else {
            showSmartModelDownloads = true
        }
    }

    private func maskIcon(for mask: MaskItem) -> String {
        let lower = mask.name.lowercased()
        if lower.contains("sky") { return "cloud.sun.fill" }
        if lower.contains("object") { return "cursorarrow.click.2" }
        if lower.contains("portrait") { return "face.smiling" }
        if lower.contains("background") { return "person.crop.rectangle" }
        if lower.contains("subject") { return "person.fill" }
        if lower.contains("linear") { return "rectangle.lefthalf.inset.filled" }
        if lower.contains("radial") { return "circle.dashed" }
        if lower.contains("color") { return "eyedropper.halffull" }
        if lower.contains("luminance") { return "sun.max.fill" }
        return "paintbrush.pointed"
    }

    private func maskSubtitle(for mask: MaskItem) -> String {
        var parts: [String] = []
        if mask.components.count > 1 { parts.append("\(mask.components.count) parts") }
        if mask.invert { parts.append("Inverted") }
        if mask.hidden { parts.append("Hidden") }
        return parts.joined(separator: " • ")
    }

    @ViewBuilder
    private func collapsibleMaskSection<Content: View>(
        _ title: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                isExpanded.wrappedValue.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    Text(title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.9))
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                content()
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))
    }

    @ViewBuilder
    private func componentOpItems(op: String, maskIndex: UInt32) -> some View {
        Button("Brush") { model.addMaskComponent(maskIndex: maskIndex, op: op, kind: "brush") }
        Button("Linear Gradient") { model.addMaskComponent(maskIndex: maskIndex, op: op, kind: "linear") }
        Button("Radial Gradient") { model.addMaskComponent(maskIndex: maskIndex, op: op, kind: "radial") }
        Divider()
        Button("Color Range…") { model.beginColorRangePick(maskIndex: maskIndex, op: op) }
        Button("Luminance Range") { model.addMaskComponent(maskIndex: maskIndex, op: op, kind: "luminance") }
        Button("Depth Range…") {
            depthAddToMaskIndex = maskIndex
            depthAddOp = op
            showDepthRangePopover = true
        }
        Divider()
        Button("Subject") { model.requestBestSubjectMask(invert: false, addToMask: maskIndex, op: op) }
        Button("Background") { model.requestBestSubjectMask(invert: true, addToMask: maskIndex, op: op) }
        Button("Sky") { model.addAIMaskComponent(maskIndex: maskIndex, op: op, kind: "sky") }
        Button("Object (Click)…") { triggerObjectSelect(addToMask: maskIndex, op: op) }
        Button("Portrait Parts…") {
            editingPortraitTarget = nil
            portraitAddToMaskIndex = maskIndex
            portraitAddOp = op
            showPortraitPartsPopover = true
        }
    }

    private func componentOpMenu(_ title: String, op: String, maskIndex: UInt32) -> some View {
        Menu {
            componentOpItems(op: op, maskIndex: maskIndex)
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
    }

    private var depthRangePopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Depth Range Mask")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if model.isEstimatingDepth {
                    ProgressView().controlSize(.small)
                }
            }
            AIModelDownloadRow(pack: .depthAnythingV2)
            Text("Drag sliders or click the photo to preview the exact depth band live.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            FloatSliderRow(
                label: "Far Bound",
                value: model.depthRangeFarBound,
                range: 0...0.95,
                defaultValue: 0.0,
                format: { "\(Int(($0 * 100).rounded()))%" },
                onChange: { v, _ in
                    model.depthRangeFarBound = v
                    if model.depthRangeNearBound < v + 0.05 { model.depthRangeNearBound = min(1.0, v + 0.05) }
                    model.updateDepthRangePreview()
                }
            )
            FloatSliderRow(
                label: "Near Bound",
                value: model.depthRangeNearBound,
                range: 0.05...1.0,
                defaultValue: 0.55,
                format: { "\(Int(($0 * 100).rounded()))%" },
                onChange: { v, _ in
                    model.depthRangeNearBound = v
                    if model.depthRangeFarBound > v - 0.05 { model.depthRangeFarBound = max(0.0, v - 0.05) }
                    model.updateDepthRangePreview()
                }
            )
            FloatSliderRow(
                label: "Feather",
                value: model.depthRangeFeather,
                range: 0.01...0.4,
                defaultValue: 0.12,
                format: { "\(Int(($0 * 100).rounded()))%" },
                onChange: { v, _ in
                    model.depthRangeFeather = v
                    model.updateDepthRangePreview()
                }
            )
            Toggle("Invert Depth Band", isOn: Binding(
                get: { model.depthRangeInvert },
                set: {
                    model.depthRangeInvert = $0
                    model.updateDepthRangePreview()
                }
            ))
            .controlSize(.small)
            .font(.system(size: 11))

            HStack {
                Button("Cancel") {
                    showDepthRangePopover = false
                    model.endDepthRangePreview()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                Button(depthAddToMaskIndex != nil ? "\(depthAddOp) Depth Mask" : "Create Depth Mask") {
                    let targetMask = depthAddToMaskIndex
                    let targetOp = depthAddOp
                    depthAddToMaskIndex = nil
                    depthAddOp = "Add"
                    showDepthRangePopover = false
                    model.endDepthRangePreview()
                    model.createDepthRangeMask(
                        farBound: model.depthRangeFarBound,
                        nearBound: model.depthRangeNearBound,
                        feather: model.depthRangeFeather,
                        invert: model.depthRangeInvert,
                        addToMask: targetMask,
                        op: targetOp
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!aiModels.isInstalled(.depthAnythingV2) || model.isGeneratingAIMask || model.isEstimatingDepth)
            }
        }
        .padding(12)
        .frame(width: 265)
        .onAppear {
            if aiModels.isInstalled(.depthAnythingV2) {
                model.beginDepthRangePreview()
            }
        }
        .onDisappear {
            model.endDepthRangePreview()
        }
    }

    private var portraitPartsPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Portrait Part Masks")
                .font(.system(size: 12, weight: .semibold))
            AIModelDownloadRow(pack: .mediapipePortrait)
            VStack(alignment: .leading, spacing: 5) {
                Toggle("Hair", isOn: $portraitHair)
                Toggle("Face Skin", isOn: $portraitFaceSkin)
                Toggle("Body Skin", isOn: $portraitBodySkin)
                Toggle("Clothes", isOn: $portraitClothes)
                Toggle("Accessories", isOn: $portraitAccessories)
            }
            .controlSize(.small)
            .font(.system(size: 11))

            HStack {
                Spacer()
                Button(
                    editingPortraitTarget != nil
                        ? "Update Portrait Mask"
                        : (portraitAddToMaskIndex != nil ? "\(portraitAddOp) Portrait Parts" : "Create Portrait Mask")
                ) {
                    let selection = PortraitPartSelection(
                        hair: portraitHair,
                        bodySkin: portraitBodySkin,
                        faceSkin: portraitFaceSkin,
                        clothes: portraitClothes,
                        accessories: portraitAccessories
                    )
                    var names: [String] = []
                    if portraitHair { names.append("Hair") }
                    if portraitFaceSkin { names.append("Face") }
                    if portraitBodySkin { names.append("Body") }
                    if portraitClothes { names.append("Clothes") }
                    if portraitAccessories { names.append("Accessories") }
                    let title = names.isEmpty ? "Portrait" : "Portrait: \(names.joined(separator: " + "))"
                    let target = editingPortraitTarget
                    let addMaskIdx = portraitAddToMaskIndex
                    let addOp = portraitAddOp
                    editingPortraitTarget = nil
                    portraitAddToMaskIndex = nil
                    portraitAddOp = "Add"
                    showPortraitPartsPopover = false
                    model.createPortraitPartsMask(
                        selection,
                        title: title,
                        editing: target,
                        addToMask: addMaskIdx,
                        op: addOp
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(
                    !aiModels.isInstalled(.mediapipePortrait)
                    || model.isGeneratingAIMask
                    || !(portraitHair || portraitFaceSkin || portraitBodySkin || portraitClothes || portraitAccessories)
                )
            }
        }
        .padding(12)
        .frame(width: 240)
    }

    private func smartAIButton(
        _ title: String,
        icon: String,
        installed: Bool,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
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
            .background(
                active ? Color.accentColor.opacity(0.28) : Color.white.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(active ? Color.accentColor : Color.clear, lineWidth: 1)
            )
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

// MARK: - Depth Studio Tab (Clean, Simplified 3D Depth Effects)

struct DepthPanelView: View {
    @Bindable var model: DuckDevelopModel
    @ObservedObject private var aiModels = AIModelManager.shared
    @ObservedObject private var hairMatting = SubjectMattingManager.shared
    @State private var showBlurFineTune = false
    @State private var showRelightFineTune = false
    @State private var showFogFineTune = false

    var body: some View {
        let modelInstalled = aiModels.isInstalled(.depthAnythingV2)

        VStack(alignment: .leading, spacing: 12) {
            // Top Status / Download Header
            if !modelInstalled {
                section("3D Depth AI Model") {
                    Text("Download Depth Anything V2 (~50 MB) once to unlock Background Blur, 3D Light, and Atmospheric Fog.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    AIModelDownloadRow(pack: .depthAnythingV2)
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.green)
                    Text("3D Depth Ready")
                        .font(.system(size: 11, weight: .semibold))
                    if model.isEstimatingDepth {
                        ProgressView().controlSize(.small)
                    }
                    Spacer()
                    if model.depthFX.isActive {
                        Button("Reset Depth") {
                            model.resetDepthFX()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }

            // 1. Background Blur (Lens Blur)
            depthCard(
                icon: "camera.aperture",
                title: "Background Blur",
                subtitle: "Soften the background while keeping your subject sharp.",
                isOn: Binding(
                    get: { model.depthFX.blurEnabled },
                    set: { on in model.updateDepthFX({ $0.blurEnabled = on }, held: false) }
                ),
                disabled: !modelInstalled
            ) {
                Button {
                    model.isDepthFocusPickerActive.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "scope")
                            .font(.system(size: 11))
                        Text(model.isDepthFocusPickerActive ? "Click Subject on Photo…" : "Click Photo to Pick Focus")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        model.isDepthFocusPickerActive ? Color.accentColor : Color.white.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                FloatSliderRow(
                    label: "Blur",
                    value: model.depthFX.blurRadius,
                    range: 0...32,
                    defaultValue: 10,
                    format: { "\(Int(($0 / 32.0 * 100).rounded()))%" },
                    onChange: { v, held in model.updateDepthFX({ $0.blurRadius = v }, held: held) }
                )
                FloatSliderRow(
                    label: "Focus Point",
                    value: model.depthFX.focalDepth,
                    range: 0...1,
                    defaultValue: 0.75,
                    format: { $0 > 0.65 ? "Near" : ($0 < 0.35 ? "Far" : "Mid") },
                    onChange: { v, held in model.updateDepthFX({ $0.focalDepth = v }, held: held) }
                )

                fineTuneDisclosure("Fine-Tune", isExpanded: $showBlurFineTune) {
                    FloatSliderRow(
                        label: "Sharp Zone",
                        value: model.depthFX.focalRange,
                        range: 0.02...0.5,
                        defaultValue: 0.12,
                        format: { "\(Int(($0 * 100).rounded()))%" },
                        onChange: { v, held in model.updateDepthFX({ $0.focalRange = v }, held: held) }
                    )
                    FloatSliderRow(
                        label: "Bokeh Glow",
                        value: model.depthFX.bokehBoost,
                        range: 0...1,
                        defaultValue: 0.35,
                        format: { "\(Int(($0 * 100).rounded()))%" },
                        onChange: { v, held in model.updateDepthFX({ $0.bokehBoost = v }, held: held) }
                    )
                }
            }

            // 2. 3D Relight
            depthCard(
                icon: "sun.max.fill",
                title: "3D Light",
                subtitle: "Drag the golden sun pin on the photo to move the light.",
                isOn: Binding(
                    get: { model.depthFX.relightEnabled },
                    set: { on in model.updateDepthFX({ $0.relightEnabled = on }, held: false) }
                ),
                disabled: !modelInstalled
            ) {
                HStack(spacing: 5) {
                    presetPill("Warm Sun") {
                        model.updateDepthFX({
                            $0.relightIntensity = 0.85
                            $0.relightWarmth = 0.65
                            $0.relightRadius = 0.65
                            $0.lightZ = 0.95
                        }, held: false)
                    }
                    presetPill("Studio") {
                        model.updateDepthFX({
                            $0.relightIntensity = 0.65
                            $0.relightWarmth = 0.0
                            $0.relightRadius = 0.55
                            $0.lightZ = 1.05
                        }, held: false)
                    }
                    presetPill("Cool Moon") {
                        model.updateDepthFX({
                            $0.relightIntensity = 0.70
                            $0.relightWarmth = -0.65
                            $0.relightRadius = 0.65
                            $0.lightZ = 0.85
                        }, held: false)
                    }
                }

                FloatSliderRow(
                    label: "Brightness",
                    value: model.depthFX.relightIntensity,
                    range: -1...2,
                    defaultValue: 0.6,
                    format: { String(format: "%+.0f%%", $0 * 100) },
                    onChange: { v, held in model.updateDepthFX({ $0.relightIntensity = v }, held: held) }
                )
                FloatSliderRow(
                    label: "Warmth",
                    value: model.depthFX.relightWarmth,
                    range: -1...1,
                    defaultValue: 0.15,
                    format: { $0 > 0.1 ? "Warm" : ($0 < -0.1 ? "Cool" : "Neutral") },
                    onChange: { v, held in model.updateDepthFX({ $0.relightWarmth = v }, held: held) }
                )

                fineTuneDisclosure("Fine-Tune", isExpanded: $showRelightFineTune) {
                    FloatSliderRow(
                        label: "Light Depth",
                        value: model.depthFX.lightZ,
                        range: 0.1...1.5,
                        defaultValue: 0.9,
                        format: { String(format: "%.2f", $0) },
                        onChange: { v, held in model.updateDepthFX({ $0.lightZ = v }, held: held) }
                    )
                    FloatSliderRow(
                        label: "Spread",
                        value: model.depthFX.relightRadius,
                        range: 0.1...1.5,
                        defaultValue: 0.55,
                        format: { "\(Int(($0 * 100).rounded()))%" },
                        onChange: { v, held in model.updateDepthFX({ $0.relightRadius = v }, held: held) }
                    )
                    FloatSliderRow(
                        label: "Fill Shadows",
                        value: model.depthFX.relightAmbient,
                        range: -0.5...0.5,
                        defaultValue: 0,
                        format: { String(format: "%+.0f%%", $0 * 100) },
                        onChange: { v, held in model.updateDepthFX({ $0.relightAmbient = v }, held: held) }
                    )
                }
            }

            // 3. Atmospheric Fog
            depthCard(
                icon: "cloud.fog.fill",
                title: "Atmospheric Fog",
                subtitle: "Add natural distance haze behind your subject.",
                isOn: Binding(
                    get: { model.depthFX.fogEnabled },
                    set: { on in model.updateDepthFX({ $0.fogEnabled = on }, held: false) }
                ),
                disabled: !modelInstalled
            ) {
                HStack(spacing: 5) {
                    presetPill("Morning Mist") {
                        model.updateDepthFX({
                            $0.fogTintR = 0.84; $0.fogTintG = 0.90; $0.fogTintB = 0.98
                            $0.fogDensity = 0.48; $0.fogStart = 0.22; $0.fogHeightFalloff = 0.45
                        }, held: false)
                    }
                    presetPill("Soft Haze") {
                        model.updateDepthFX({
                            $0.fogTintR = 0.92; $0.fogTintG = 0.92; $0.fogTintB = 0.93
                            $0.fogDensity = 0.40; $0.fogStart = 0.20; $0.fogHeightFalloff = 0.20
                        }, held: false)
                    }
                    presetPill("Golden Hour") {
                        model.updateDepthFX({
                            $0.fogTintR = 0.98; $0.fogTintG = 0.86; $0.fogTintB = 0.68
                            $0.fogDensity = 0.45; $0.fogStart = 0.25; $0.fogHeightFalloff = 0.30
                        }, held: false)
                    }
                }

                FloatSliderRow(
                    label: "Fog Amount",
                    value: model.depthFX.fogDensity,
                    range: 0...1,
                    defaultValue: 0.45,
                    format: { "\(Int(($0 * 100).rounded()))%" },
                    onChange: { v, held in model.updateDepthFX({ $0.fogDensity = v }, held: held) }
                )
                FloatSliderRow(
                    label: "Distance",
                    value: model.depthFX.fogStart,
                    range: 0...0.9,
                    defaultValue: 0.2,
                    format: { "\(Int(($0 * 100).rounded()))%" },
                    onChange: { v, held in model.updateDepthFX({ $0.fogStart = v }, held: held) }
                )

                fineTuneDisclosure("Fine-Tune", isExpanded: $showFogFineTune) {
                    FloatSliderRow(
                        label: "Ground Hug",
                        value: model.depthFX.fogHeightFalloff,
                        range: 0...1,
                        defaultValue: 0.35,
                        format: { "\(Int(($0 * 100).rounded()))%" },
                        onChange: { v, held in model.updateDepthFX({ $0.fogHeightFalloff = v }, held: held) }
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func depthCard<Content: View>(
        icon: String,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        disabled: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? Color.accentColor : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        isOn.wrappedValue ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .disabled(disabled)
            }

            if isOn.wrappedValue {
                Divider().opacity(0.18)
                content()
            }
        }
        .padding(10)
        .background(
            isOn.wrappedValue ? Color.accentColor.opacity(0.08) : Color.white.opacity(0.04),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isOn.wrappedValue ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    private func presetPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func fineTuneDisclosure<Content: View>(
        _ title: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                isExpanded.wrappedValue.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isExpanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                    Text(title)
                        .font(.system(size: 10.5, weight: .medium))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                content()
            }
        }
        .padding(.top, 2)
    }
}

// MARK: - AI Repair, Deblur & Export Quality Tab (Clean Card UI)

struct RepairPanelView: View {
    @Bindable var model: DuckDevelopModel
    @ObservedObject private var aiModels = AIModelManager.shared
    @ObservedObject private var hairMatting = SubjectMattingManager.shared
    @State private var showCloneFineTune = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Card 1: Object Removal & Clone Stamp
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: model.repairMode == .aiRemove ? "sparkles" : "stamp")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 24, height: 24)
                        .background(Color.accentColor.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Clean Up & Clone")
                            .font(.system(size: 12, weight: .semibold))
                        Text(model.repairMode == .aiRemove
                             ? "Paint over distractions, then click Remove."
                             : "⌥-click to pick source, then paint to clone.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Picker("Repair Mode", selection: $model.repairMode) {
                    ForEach(RepairMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if model.repairMode == .aiRemove {
                    if !hairMatting.isInstalled(.bigLamaCoreAI) {
                        HairMattingDownloadRow(asset: .bigLamaCoreAI)
                    }
                    HStack(spacing: 6) {
                        Button {
                            model.repairBrushErase = false
                        } label: {
                            Label("Paint", systemImage: "paintbrush.pointed")
                                .font(.system(size: 10.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    !model.repairBrushErase ? Color.accentColor.opacity(0.26) : Color.white.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                        }
                        .buttonStyle(.plain)

                        Button {
                            model.repairBrushErase = true
                        } label: {
                            Label("Erase", systemImage: "eraser")
                                .font(.system(size: 10.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    model.repairBrushErase ? Color.orange.opacity(0.26) : Color.white.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                } else if let src = model.cloneSourcePoint {
                    HStack {
                        Image(systemName: "scope")
                            .foregroundStyle(Color.cyan)
                            .font(.system(size: 11))
                        Text("Source: \(Int(src.x * 100))%, \(Int(src.y * 100))%")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Clear") { model.cloneSourcePoint = nil }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }

                let minDim = Float(min(model.photoInfo?.width ?? 1000, model.photoInfo?.height ?? 1000))
                FloatSliderRow(
                    label: "Brush Size",
                    value: Float(model.repairBrushRadius),
                    range: 0.001...0.10,
                    defaultValue: 0.018,
                    format: { "\(max(1, Int(($0 * minDim * 2).rounded()))) px" },
                    parseTyped: { px in px / max(1, minDim * 2) },
                    onChange: { v, _ in model.repairBrushRadius = CGFloat(v) }
                )

                if model.repairMode == .clone {
                    Button {
                        showCloneFineTune.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: showCloneFineTune ? "chevron.down" : "chevron.right")
                                .font(.system(size: 8.5, weight: .bold))
                            Text("Fine-Tune (Feather & Opacity)")
                                .font(.system(size: 10.5, weight: .medium))
                            Spacer()
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    if showCloneFineTune {
                        VStack(alignment: .leading, spacing: 6) {
                            FloatSliderRow(
                                label: "Feather",
                                value: Float(model.repairFeather),
                                range: 0...1,
                                defaultValue: 0.55,
                                format: { "\(Int(($0 * 100).rounded()))%" },
                                onChange: { v, _ in model.repairFeather = CGFloat(v) }
                            )
                            FloatSliderRow(
                                label: "Opacity",
                                value: Float(model.repairOpacity),
                                range: 0.1...1.0,
                                defaultValue: 1.0,
                                format: { "\(Int(($0 * 100).rounded()))%" },
                                onChange: { v, _ in model.repairOpacity = CGFloat(v) }
                            )
                        }
                    }
                }

                HStack(spacing: 6) {
                    if model.canUndoRepair {
                        Button("Undo") { model.undoLastRepair() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.isApplyingRepair)
                    }
                    Button("Clear") { model.clearRepairStroke() }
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
                            Text(model.repairMode == .aiRemove ? "Remove" : "Apply Clone")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(
                        !model.hasRepairStrokes
                        || model.isApplyingRepair
                        || (model.repairMode == .aiRemove && !hairMatting.isInstalled(.bigLamaCoreAI) && !aiModels.isInstalled(.lamaRepair))
                        || (model.repairMode == .clone && model.cloneSourcePoint == nil)
                    )
                }
            }
            .padding(11)
            .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75))

            // Card 2: Skin Retouch (Frequency Separation Smooth Brush)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "face.smiling.inverse")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(model.isSkinRetouchActive ? Color.pink : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            model.isSkinRetouchActive ? Color.pink.opacity(0.18) : Color.white.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Skin Smooth")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Paint over skin to soften blemishes while keeping pores sharp.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("", isOn: $model.isSkinRetouchActive)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }

                if model.isSkinRetouchActive || !model.skinRetouchStrokes.isEmpty {
                    Divider().opacity(0.18)
                    if model.isSkinRetouchActive && model.skinRetouchStrokes.isEmpty {
                        Text("Paint directly over skin on the photo. Adjust Smoothness anytime after painting.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    FloatSliderRow(
                        label: "Brush Size",
                        value: model.skinBrushRadius,
                        range: 0.008...0.18,
                        defaultValue: 0.04,
                        format: { "\(Int(($0 * 100).rounded()))%" },
                        onChange: { v, _ in model.skinBrushRadius = v }
                    )
                    FloatSliderRow(
                        label: "Smoothness",
                        value: model.skinStrength,
                        range: 0.05...1.0,
                        defaultValue: 0.65,
                        format: { "\(Int(($0 * 100).rounded()))%" },
                        onChange: { v, held in
                            model.skinStrength = v
                            model.updateSkinRetouchSettings(held: held)
                        }
                    )
                    FloatSliderRow(
                        label: "Keep Pores",
                        value: model.skinTexturePreserve,
                        range: 0.0...1.0,
                        defaultValue: 0.50,
                        format: { "\(Int(($0 * 100).rounded()))%" },
                        onChange: { v, held in
                            model.skinTexturePreserve = v
                            model.updateSkinRetouchSettings(held: held)
                        }
                    )
                    if !model.skinRetouchStrokes.isEmpty {
                        HStack(spacing: 6) {
                            Toggle(isOn: $model.showSkinRetouchMask) {
                                Label("Show Area", systemImage: model.showSkinRetouchMask ? "eye.fill" : "eye")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .toggleStyle(.button)
                            .controlSize(.mini)
                            .tint(.pink)
                            .help("Highlight painted skin areas in pink")

                            Toggle(isOn: Binding(
                                get: { model.isComparingSkinRetouch },
                                set: { newVal in
                                    model.isComparingSkinRetouch = newVal
                                    model.recompositePreviewFX()
                                }
                            )) {
                                Text("Compare")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .toggleStyle(.button)
                            .controlSize(.mini)
                            .help("Toggle before/after Skin Smooth comparison")

                            Spacer()

                            Button("Undo") { model.undoSkinRetouchStroke() }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            Button("Clear") { model.clearSkinRetouchStrokes() }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                }
            }
            .padding(11)
            .background(
                model.isSkinRetouchActive ? Color.pink.opacity(0.07) : DuckTheme.cardFill,
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(model.isSkinRetouchActive ? Color.pink.opacity(0.35) : DuckTheme.cardStroke, lineWidth: 0.75)
            )

            // Card 4: Export Enhancement (Super Resolution + Debanding)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(
                            (model.exportSuperRes != .off || model.exportDeband != .off) ? Color.accentColor : .secondary
                        )
                        .frame(width: 24, height: 24)
                        .background(DuckTheme.subtleControlFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Export Enhancement")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Applied automatically when exporting.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.exportPhotoPanel()
                    } label: {
                        Text("Export…")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(DuckTheme.subtleControlFill, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Super Resolution")
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                        if let info = model.photoInfo, info.width > 0, info.height > 0 {
                            let out = DevelopMath.superResolutionSize(
                                width: Int(info.width),
                                height: Int(info.height),
                                mode: model.exportSuperRes
                            )
                            Text("\(out.width) × \(out.height)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(model.exportSuperRes == .off ? Color.secondary : Color.accentColor)
                        }
                    }
                    if !aiModels.isInstalled(.superResolution) {
                        AIModelDownloadRow(pack: .superResolution)
                    }
                    Picker("Scale", selection: $model.exportSuperRes) {
                        ForEach(SuperResolutionMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Divider().opacity(0.18)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Sky & Gradient Debanding")
                        .font(.system(size: 11, weight: .medium))
                    Picker("Deband Level", selection: $model.exportDeband) {
                        ForEach(DebandLevel.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
            .padding(11)
            .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75))
        }
    }
}

// MARK: - Interactive Time-Travel History Tab

struct HistoryPanelView: View {
    @Bindable var model: DuckDevelopModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    model.undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.canStepUndo)

                Button {
                    model.redo()
                } label: {
                    Label("Redo", systemImage: "arrow.uturn.forward")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!model.canStepRedo)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Edit Timeline")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    Text("Click any step to jump")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                if model.historyEntries.isEmpty {
                    Text("No edits yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(model.historyEntries.enumerated()).reversed(), id: \.element.id) { idx, entry in
                            let isCurrent = (idx == model.currentHistoryIndex)
                            let isFuture = (idx > model.currentHistoryIndex)
                            Button {
                                model.jumpToHistoryIndex(idx)
                            } label: {
                                HStack(spacing: 7) {
                                    Circle()
                                        .fill(isCurrent ? Color.accentColor : (isFuture ? Color.secondary.opacity(0.35) : Color.white.opacity(0.45)))
                                        .frame(width: isCurrent ? 7 : 5, height: isCurrent ? 7 : 5)
                                    Text(entry.title)
                                        .font(.system(size: 11, weight: isCurrent ? .semibold : .regular))
                                        .foregroundStyle(isFuture ? .secondary : .primary)
                                        .italic(isFuture)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(entry.timestamp, style: .time)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                                .background(
                                    isCurrent ? Color.accentColor.opacity(0.20) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(10)
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.06), lineWidth: 1))

            Button(role: .destructive) {
                model.resetAll()
            } label: {
                Label("Reset All Edits (Undoable)", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }
}

private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 8) {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
        content()
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    .overlay(
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
    )
}

private extension Float {
    func clamped(to range: ClosedRange<Float>) -> Float {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

// MARK: - Open-Source Licenses & Model Attribution Sheet

struct OpenSourceLicensesSheet: View {
    @Environment(\.dismiss) private var dismiss

    private struct CreditItem: Identifiable {
        let id = UUID()
        let name: String
        let license: String
        let role: String
    }

    private let items: [CreditItem] = [
        CreditItem(name: "RAWmakase Engine", license: "Apache-2.0 / MIT", role: "Non-destructive RAW demosaicing, GPU tone/color pipeline, and masking engine"),
        CreditItem(name: "ONNX Runtime (ort)", license: "MIT / Apache-2.0", role: "Local Apple Silicon Core ML & CPU neural inference runtime"),
        CreditItem(name: "SPAN (Swift Parameter-free Attention Network)", license: "Apache-2.0", role: "2× / 4× Super Resolution upscaling"),
        CreditItem(name: "LaMa (Large Mask Inpainting)", license: "Apache-2.0", role: "On-device AI object & blemish removal"),
        CreditItem(name: "NIND UTNet", license: "MIT", role: "Natural Image Noise Dataset JPEG/HEIF denoiser"),
        CreditItem(name: "BiRefNet Lite", license: "MIT", role: "High-precision subject & background matting"),
        CreditItem(name: "Segment Anything (SAM ViT-B)", license: "Apache-2.0", role: "Interactive click-to-select object segmentation"),
        CreditItem(name: "MediaPipe Selfie Multiclass", license: "Apache-2.0", role: "Portrait part segmentation (hair, skin, clothes, accessories)"),
        CreditItem(name: "Depth Anything V2 Small", license: "Apache-2.0", role: "Monocular 3D depth estimation for Depth Masks, Lens Blur, 3D Light, and Fog"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Open-Source Licenses")
                        .font(.system(size: 15, weight: .semibold))
                    Text("DuckDevelop is built with permissively licensed open-source libraries and AI models.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(DuckTheme.rawBadgeFill)
                    .controlSize(.small)
                    .keyboardShortcut(.defaultAction)
            }

            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 0.75)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.name)
                                    .font(.system(size: 12, weight: .semibold))
                                Spacer()
                                Text(item.license)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(DuckTheme.subtleControlFill, in: Capsule())
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.role)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
                        )
                    }
                }
            }
        }
        .padding(18)
        .frame(width: 480, height: 460)
        .background(DuckTheme.inspectorBackground)
    }
}
