//
//  EditsPanelView.swift
//  DuckDevelop
//
//  Exact RAWmakase Develop Edits panel order:
//  Profile/Presets → White Balance (color gradient tracks + Auto + Eyedropper) →
//  Tone → Presence → Tone Curve → Refine → Levels → Color Mixer (HSL) →
//  Color Grading (4 interactive wheels) → Detail → Noise Reduction → AI Denoise →
//  Lens Corrections → Distortion → Defringe → Vignetting → Transform →
//  Effects (Post-Crop Vignette + Grain) → Calibration.
//

import DuckDevelopBinding
import DuckDevelopCore
import SwiftUI

struct EditsPanelView: View {
    var model: DuckDevelopModel
    @ObservedObject private var aiModels = AIModelManager.shared

    @State private var expanded: Set<String> = [
        "wb", "tone", "presence"
    ]
    @AppStorage("duckdevelop.editsSoloMode") private var soloMode: Bool = false
    @State private var showModifiedOnly: Bool = false
    @State private var mixerTab: Int = 0 // 0=Mixer, 1=Point Color
    @State private var mixerViewMode: Int = 0 // 0=HSL, 1=Color
    @State private var hslMode: Int = 0 // 0=Hue, 1=Sat, 2=Lum, 3=All
    @State private var selectedColorChannel: UInt8 = 0
    @State private var selectedPointColorIndex: UInt32 = 0
    @State private var activeGradingWheel: Int = -1 // -1=3-Way, 0=Shadows, 1=Midtones, 2=Highlights, 3=Global
    @State private var draggingGradingLumaRegion: UInt8? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            profileAndLookCard

            // 1. White Balance
            panel("wb", title: "White Balance") {
                whiteBalanceContent
            }

            // 2. Tone
            panel("tone", title: "Tone") {
                HStack(spacing: 6) {
                    Button {
                        model.toggleAutoTone()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 11, weight: .semibold))
                            Text("Auto Tone")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(model.isAutoToneApplied ? Color.black : .primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            model.isAutoToneApplied ? DuckTheme.editedBadgeFill : DuckTheme.subtleControlFill,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                    .help(model.isAutoToneApplied ? "Turn Off Auto Tone" : "Auto Enhance Tone")

                    Button {
                        model.setHDR(!model.isHDR)
                    } label: {
                        Text("HDR")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(model.isHDR ? .black : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                model.isHDR ? Color.white : DuckTheme.subtleControlFill,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Toggle Extended Dynamic Range (HDR)")
                }

                controlRow("exposure")
                controlRow("contrast")
                controlRow("highlights")
                controlRow("shadows")
                controlRow("whites")
                controlRow("blacks")
            }

            // 3. Presence
            panel("presence", title: "Presence") {
                controlRow("texture")
                controlRow("clarity")
                controlRow("dehaze")
                controlRow("vibrance")
                controlRow("saturation")
            }

            // 4. Tone Curve
            panel("curve", title: "Tone Curve") {
                if let curve = model.curveState {
                    InteractiveToneCurveView(
                        curve: curve,
                        scope: model.scopeData,
                        hoverLuma: model.curveHoverLuma,
                        isTATActive: model.isCurveTATActive,
                        showResetButton: false,
                        onInsert: { x, y in model.insertCurvePoint(x: x, y: y) },
                        onMove: { idx, x, y, held in model.moveCurvePoint(index: idx, x: x, y: y, held: held) },
                        onRemove: { idx in model.removeCurvePoint(index: idx) },
                        onReset: { model.resetCurve() },
                        onApplyPreset: { preset in model.applyCurvePreset(preset) },
                        onToggleTAT: { model.toggleCurveTAT() }
                    )
                }
            }

            // 5. Refine
            panel("refine", title: "Refine") {
                if let ext = model.extended {
                    FloatSliderRow(
                        label: "Refine Saturation",
                        value: ext.refineCurveSat,
                        range: 0...2,
                        defaultValue: 1,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in model.setCurveSaturation(v, held: held) }
                    )
                    let names = ["Highlights", "Lights", "Darks", "Shadows"]
                    ForEach(0..<min(4, ext.parametric.count), id: \.self) { i in
                        FloatSliderRow(
                            label: names[i],
                            value: ext.parametric[i],
                            range: -1...1,
                            defaultValue: 0,
                            format: { "\(Int($0 * 100))" },
                            onChange: { v, held in model.setParametric(index: UInt8(i), value: v, held: held) }
                        )
                    }
                }
            }

            // 6. Levels
            panel("levels", title: "Levels") {
                if let ext = model.extended {
                    FloatSliderRow(
                        label: "Black Point",
                        value: ext.blackPoint,
                        range: 0...0.95,
                        defaultValue: 0,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setLevels(blackPoint: v, whitePoint: ext.whitePoint, held: held) }
                    )
                }
                controlRow("midtone")
                if let ext = model.extended {
                    FloatSliderRow(
                        label: "White Point",
                        value: ext.whitePoint,
                        range: 0.05...1.0,
                        defaultValue: 1,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setLevels(blackPoint: ext.blackPoint, whitePoint: v, held: held) }
                    )
                }
            }

            // 7. Color Mixer (HSL)
            panel("mixer", title: "Color Mixer") {
                colorMixerContent
            }

            // 8. Color Grading
            panel("grading", title: "Color Grading") {
                colorGradingContent
            }

            // 9. Detail
            panel("detail", title: "Detail") {
                controlRow("sharpening_amount")
                controlRow("sharpening_radius")
                controlRow("sharpening_detail")
                controlRow("sharpening_masking")

                Divider().opacity(0.2)

                let upscalePack = model.modelPack(id: "upscale")
                let upscaleInstalled = upscalePack?.installed ?? false
                Toggle("AI Upscale (2×)", isOn: Binding(
                    get: { model.isAIUpscale },
                    set: { model.setAIUpscale($0) }
                ))
                .controlSize(.small)
                .font(.system(size: 11, weight: .medium))
                .disabled(!upscaleInstalled || model.isHDR)

                if let pack = upscalePack, !pack.installed {
                    ModelDownloadInlineCard(pack: pack) {
                        model.downloadModelPack(id: "upscale")
                    }
                } else {
                    Text(model.isHDR
                         ? "Not available for HDR edits."
                         : "Non-destructive 2× SPAN upscaling (mutually exclusive with AI Denoise).")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            // 10. Noise Reduction
            panel("noise", title: "Noise Reduction") {
                controlRow("luminance_noise")
                controlRow("luminance_detail")
                controlRow("luminance_contrast")
                controlRow("color_noise")
                controlRow("color_noise_detail")
                controlRow("color_noise_smoothness")
            }

            // 11. AI Denoise
            panel("ai_denoise", title: "AI Denoise") {
                aiDenoiseContent
            }

            // 12. Lens Corrections
            panel("lens", title: "Lens Corrections") {
                lensCorrectionsContent
            }

            // 13. Distortion
            panel("distortion", title: "Distortion") {
                if let ext = model.extended {
                    FloatSliderRow(
                        label: "Profile Distortion",
                        value: ext.lens.distortion,
                        range: 0...2,
                        defaultValue: 1,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in model.setLensSlider("distortion", value: v, held: held) }
                    )
                    FloatSliderRow(
                        label: "Manual Distortion",
                        value: ext.lens.manualDistortion,
                        range: -1...1,
                        defaultValue: 0,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setLensSlider("manual_distortion", value: v, held: held) }
                    )
                }
            }

            // 14. Defringe
            panel("defringe", title: "Defringe") {
                if let ext = model.extended {
                    FloatSliderRow(
                        label: "Purple Amount",
                        value: ext.lens.defringePurple,
                        range: 0...1,
                        defaultValue: 0,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setLensSlider("defringe_purple", value: v, held: held) }
                    )
                    FloatSliderRow(
                        label: "Purple Low",
                        value: ext.defringePurpleLow,
                        range: 0...1,
                        defaultValue: 0.3,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setEffectExtra("defringe_purple_low", value: v, held: held) }
                    )
                    FloatSliderRow(
                        label: "Purple High",
                        value: ext.defringePurpleHigh,
                        range: 0...1,
                        defaultValue: 0.7,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setEffectExtra("defringe_purple_high", value: v, held: held) }
                    )
                    Divider().opacity(0.2)
                    FloatSliderRow(
                        label: "Green Amount",
                        value: ext.lens.defringeGreen,
                        range: 0...1,
                        defaultValue: 0,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setLensSlider("defringe_green", value: v, held: held) }
                    )
                    FloatSliderRow(
                        label: "Green Low",
                        value: ext.defringeGreenLow,
                        range: 0...1,
                        defaultValue: 0.4,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setEffectExtra("defringe_green_low", value: v, held: held) }
                    )
                    FloatSliderRow(
                        label: "Green High",
                        value: ext.defringeGreenHigh,
                        range: 0...1,
                        defaultValue: 0.6,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setEffectExtra("defringe_green_high", value: v, held: held) }
                    )
                }
            }

            // 15. Vignetting
            panel("vignetting", title: "Vignetting") {
                if let ext = model.extended {
                    FloatSliderRow(
                        label: "Profile Vignetting",
                        value: ext.lens.vignetting,
                        range: 0...2,
                        defaultValue: 1,
                        format: { "\(Int($0 * 100))%" },
                        onChange: { v, held in model.setLensSlider("vignetting", value: v, held: held) }
                    )
                    FloatSliderRow(
                        label: "Manual Amount",
                        value: ext.lens.lensVignette,
                        range: -1...1,
                        defaultValue: 0,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setLensSlider("lens_vignette", value: v, held: held) }
                    )
                    FloatSliderRow(
                        label: "Midpoint",
                        value: ext.lens.lensVignetteMidpoint,
                        range: 0...1,
                        defaultValue: 0.5,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setLensSlider("lens_vignette_midpoint", value: v, held: held) }
                    )
                }
            }

            // 16. Transform (collapsed by default)
            panel("transform", title: "Transform") {
                controlRow("transform_vertical")
                controlRow("transform_horizontal")
                controlRow("transform_rotate")
                controlRow("transform_aspect")
                controlRow("transform_scale")
                controlRow("transform_offset_x")
                controlRow("transform_offset_y")
            }

            // 16b. 3D LUT (.cube)
            panel("lut", title: "3D LUT (.cube)") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Button {
                            model.importCubeLUT()
                        } label: {
                            Label(model.activeCubeLUT == nil ? "Import .cube LUT…" : "Change LUT…", systemImage: "cube")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if model.activeCubeLUT != nil {
                            Button("Clear") {
                                model.clearCubeLUT()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        Spacer()
                        Menu {
                            Button("Export 17³ (Fast)…") { model.exportCubeLUTPanel(gridSize: 17) }
                            Button("Export 33³ (Standard)…") { model.exportCubeLUTPanel(gridSize: 33) }
                            Button("Export 65³ (High Precision)…") { model.exportCubeLUTPanel(gridSize: 65) }
                        } label: {
                            Label("Export", systemImage: "square.and.arrow.up")
                                .font(.system(size: 11, weight: .medium))
                        } primaryAction: {
                            model.exportCubeLUTPanel(gridSize: 33)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("Export current Develop grade as a .cube 3D LUT")
                    }

                    if let lut = model.activeCubeLUT {
                        Text("\(lut.title) (\(lut.dimension)³)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        FloatSliderRow(
                            label: "Intensity",
                            value: model.cubeLUTIntensity,
                            range: 0...1,
                            defaultValue: 1,
                            format: { "\(Int(($0 * 100).rounded()))%" },
                            onChange: { v, held in model.setCubeLUTIntensity(v, held: held) }
                        )
                    } else {
                        Text("Load any standard .cube 3D LUT for live GPU color grading.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // 17. Effects (Post-Crop Vignette & Grain)
            panel("effects", title: "Effects") {
                if let ext = model.extended {
                    Picker("Style", selection: Binding(
                        get: { ext.vignetteStyle },
                        set: { model.setVignetteStyle($0) }
                    )) {
                        Text("Highlight Priority").tag(UInt8(1))
                        Text("Color Priority").tag(UInt8(2))
                        Text("Paint Overlay").tag(UInt8(3))
                    }
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .font(.system(size: 11))
                }
                controlRow("vignette_amount")
                controlRow("vignette_midpoint")
                if let ext = model.extended {
                    FloatSliderRow(
                        label: "Roundness",
                        value: ext.vignetteRoundness,
                        range: -1...1,
                        defaultValue: 0,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setEffectExtra("vignette_roundness", value: v, held: held) }
                    )
                }
                controlRow("vignette_feather")
                if let ext = model.extended {
                    FloatSliderRow(
                        label: "Highlights",
                        value: ext.vignetteHighlights,
                        range: 0...1,
                        defaultValue: 0,
                        format: { "\(Int($0 * 100))" },
                        onChange: { v, held in model.setEffectExtra("vignette_highlights", value: v, held: held) }
                    )
                }
                Divider().opacity(0.3)
                controlRow("grain_amount")
                controlRow("grain_size")
                controlRow("grain_roughness")
                HStack {
                    Text("Grain Seed")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Re-roll") { model.rerollGrainSeed() }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
            }

            // 18. Calibration
            panel("calibration", title: "Calibration") {
                controlRow("shadow_tint")
                controlRow("red_primary_hue")
                controlRow("red_primary_saturation")
                controlRow("green_primary_hue")
                controlRow("green_primary_saturation")
                controlRow("blue_primary_hue")
                controlRow("blue_primary_saturation")
            }

            if showModifiedOnly && !Self.allPanelIDs.contains(where: { model.isPanelModified($0) }) {
                VStack(spacing: 6) {
                    Text("No active adjustments yet")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Button("Show All Sections") {
                        showModifiedOnly = false
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private static let allPanelIDs: [String] = [
        "wb", "tone", "presence", "curve", "refine", "levels", "mixer", "grading",
        "detail", "noise", "ai_denoise", "lens", "distortion", "defringe",
        "vignetting", "transform", "lut", "effects", "calibration"
    ]

    // MARK: - Unified Profile, Presets & View Mode Card (No Loose Floating Pills or Orphan Sliders!)

    private var profileAndLookCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(model.profiles, id: \.name) { p in
                        Button {
                            model.selectProfile(name: p.name)
                        } label: {
                            if model.activeProfile == p.name {
                                Label(p.name, systemImage: "checkmark")
                            } else {
                                Text(p.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "camera.filters")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text(model.activeProfile ?? "Color Profile")
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(DuckTheme.subtleControlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)

                Menu {
                    let grouped = Dictionary(grouping: model.presets) { preset in
                        let g = preset.group.trimmingCharacters(in: .whitespacesAndNewlines)
                        return g.isEmpty ? "General" : g
                    }
                    let sortedGroups = grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                    ForEach(sortedGroups, id: \.self) { groupName in
                        let items = (grouped[groupName] ?? []).sorted {
                            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                        }
                        Menu(groupName) {
                            ForEach(items, id: \.id) { preset in
                                Button(preset.name) { model.applyPreset(id: preset.id) }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text("Presets")
                            .font(.system(size: 11.5, weight: .medium))
                            .fixedSize()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(DuckTheme.subtleControlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)

                Menu {
                    Toggle("Solo Mode (One Section Open)", isOn: $soloMode)
                        .onChange(of: soloMode) { _, on in
                            if on, let keep = Self.allPanelIDs.first(where: { expanded.contains($0) }) {
                                expanded = [keep]
                            }
                        }
                    Toggle("Show Edited Sections Only", isOn: $showModifiedOnly)
                    Divider()
                    Button("Expand Core (WB, Tone, Presence)") {
                        showModifiedOnly = false
                        expanded = ["wb", "tone", "presence"]
                    }
                    Button("Collapse All Sections") {
                        showModifiedOnly = false
                        expanded.removeAll()
                    }
                } label: {
                    Image(systemName: showModifiedOnly ? "line.3.horizontal.decrease.circle.fill" : "slider.horizontal.2.square")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle((soloMode || showModifiedOnly) ? DuckTheme.editedBadgeFill : .secondary)
                        .frame(width: 26, height: 26)
                        .background(DuckTheme.subtleControlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Panel Layout Options (Solo Mode & Edited Filter)")
            }

            if let ext = model.extended, model.activeProfile != nil, abs(ext.profileAmount - 1.0) > 0.001 || expanded.contains("wb") {
                FloatSliderRow(
                    label: "Profile Intensity",
                    value: ext.profileAmount,
                    range: 0...2,
                    defaultValue: 1,
                    format: { "\(Int($0 * 100))%" },
                    onChange: { v, held in model.setEffectExtra("profile_amount", value: v, held: held) }
                )
            }
        }
        .padding(11)
        .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
        )
    }

    // MARK: - White Balance (Gradient Tracks + Auto + Eyedropper)

    private var whiteBalanceContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(["As Shot", "Daylight", "Cloudy", "Shade", "Tungsten", "Fluorescent", "Flash"], id: \.self) { name in
                        Button(name) { model.applyWBPreset(name) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("WB Preset")
                            .font(.system(size: 11, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)

                Button {
                    model.applyAutoWB()
                } label: {
                    Text("Auto")
                        .font(.system(size: 11, weight: .medium))
                        .fixedSize()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button {
                    model.isWBEyedropperActive.toggle()
                } label: {
                    Image(systemName: "eyedropper")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(model.isWBEyedropperActive ? .black : .primary)
                        .padding(5)
                        .background(
                            model.isWBEyedropperActive ? Color.yellow : Color.white.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                }
                .buttonStyle(.plain)
                .help("White Balance Eyedropper (W) — click any neutral grey/white area on the photo")
            }

            let tempId = model.pairedSource?.active == .jpeg ? "incremental_temperature" : "temperature"
            let tintId = model.pairedSource?.active == .jpeg ? "incremental_tint" : "tint"

            if let temp = model.controls[tempId] ?? model.controls["temperature"] {
                GradientControlSliderRow(
                    control: temp,
                    gradient: LinearGradient(
                        colors: [Color(red: 0.25, green: 0.55, blue: 1.0), Color(white: 0.85), Color(red: 1.0, green: 0.78, blue: 0.22)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    onChange: { v, held in model.setControl(id: temp.id, value: v, held: held) },
                    onReset: { model.resetControl(id: temp.id) }
                )
            }

            if let tint = model.controls[tintId] ?? model.controls["tint"] {
                GradientControlSliderRow(
                    control: tint,
                    gradient: LinearGradient(
                        colors: [Color(red: 0.25, green: 0.85, blue: 0.35), Color(white: 0.85), Color(red: 0.95, green: 0.28, blue: 0.85)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    onChange: { v, held in model.setControl(id: tint.id, value: v, held: held) },
                    onReset: { model.resetControl(id: tint.id) }
                )
            }
        }
    }

    // MARK: - Color Mixer (HSL)

    private static let hslColors: [Color] = [
        .red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink
    ]

    private var colorMixerContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Mixer Tab", selection: $mixerTab) {
                Text("Mixer").tag(0)
                Text("Point Color").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            if let ext = model.extended {
                if mixerTab == 0 {
                    Toggle("Black & White", isOn: Binding(
                        get: { ext.monochrome },
                        set: { model.setMonochrome($0) }
                    ))
                    .controlSize(.small)
                    .font(.system(size: 11, weight: .medium))

                    if ext.monochrome {
                        ForEach(0..<min(8, ext.grayMix.count), id: \.self) { idx in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Self.hslColors[idx % Self.hslColors.count])
                                    .frame(width: 8, height: 8)
                                FloatSliderRow(
                                    label: ext.hsl.indices.contains(idx) ? ext.hsl[idx].name : "Ch \(idx)",
                                    value: ext.grayMix[idx],
                                    range: -1...1,
                                    defaultValue: 0,
                                    format: { "\(Int($0 * 100))" },
                                    onChange: { v, held in model.setGrayMix(channel: UInt8(idx), value: v, held: held) }
                                )
                            }
                        }
                    } else {
                        Picker("Mixer View", selection: $mixerViewMode) {
                            Text("HSL").tag(0)
                            Text("Color").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)

                        if mixerViewMode == 0 {
                            HStack(spacing: 6) {
                                Button {
                                    model.isMixerTATActive.toggle()
                                    if model.isMixerTATActive {
                                        model.isWBEyedropperActive = false
                                        model.isPointColorPickerActive = false
                                        model.mixerTATComponent = UInt8(min(2, hslMode))
                                    }
                                } label: {
                                    Image(systemName: "arrow.up.and.down.circle")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(model.isMixerTATActive ? .white : .secondary)
                                        .frame(width: 24, height: 22)
                                        .background(
                                            model.isMixerTATActive ? Color.accentColor : Color.white.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                                .help("Targeted Adjustment: click & drag up/down on any color in the photo (hold ⌥/⇧ for fine control, Esc to exit)")

                                Picker("HSL Mode", selection: Binding(
                                    get: { hslMode },
                                    set: { val in
                                        hslMode = val
                                        if val < 3 { model.mixerTATComponent = UInt8(val) }
                                    }
                                )) {
                                    Text("Hue").tag(0)
                                    Text("Sat").tag(1)
                                    Text("Lum").tag(2)
                                    Text("All").tag(3)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .controlSize(.small)
                            }

                            if hslMode == 3 {
                                ForEach(ext.hsl, id: \.index) { ch in
                                    let idx = Int(ch.index)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(Self.hslColors[idx % Self.hslColors.count])
                                                .frame(width: 8, height: 8)
                                            Text(ch.name)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(.secondary)
                                        }
                                        FloatSliderRow(label: "Hue", value: ch.hue, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                            model.setHSL(channel: ch.index, component: 0, value: v, held: held)
                                        }
                                        FloatSliderRow(label: "Sat", value: ch.saturation, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                            model.setHSL(channel: ch.index, component: 1, value: v, held: held)
                                        }
                                        FloatSliderRow(label: "Lum", value: ch.luminance, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                            model.setHSL(channel: ch.index, component: 2, value: v, held: held)
                                        }
                                    }
                                    if idx < ext.hsl.count - 1 {
                                        Divider().opacity(0.18)
                                    }
                                }
                            } else {
                                ForEach(ext.hsl, id: \.index) { ch in
                                    let idx = Int(ch.index)
                                    let val: Float = hslMode == 0 ? ch.hue : (hslMode == 1 ? ch.saturation : ch.luminance)
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(Self.hslColors[idx % Self.hslColors.count])
                                            .frame(width: 8, height: 8)
                                        FloatSliderRow(
                                            label: ch.name,
                                            value: val,
                                            range: -1...1,
                                            defaultValue: 0,
                                            format: { "\(Int($0 * 100))" },
                                            onChange: { v, held in
                                                model.setHSL(channel: ch.index, component: UInt8(hslMode), value: v, held: held)
                                            }
                                        )
                                    }
                                }
                            }
                        } else {
                            HStack(spacing: 6) {
                                ForEach(ext.hsl, id: \.index) { ch in
                                    let idx = Int(ch.index)
                                    let isSel = selectedColorChannel == ch.index
                                    Button {
                                        selectedColorChannel = ch.index
                                    } label: {
                                        Circle()
                                            .fill(Self.hslColors[idx % Self.hslColors.count])
                                            .frame(width: isSel ? 18 : 14, height: isSel ? 18 : 14)
                                            .overlay(Circle().strokeBorder(Color.white, lineWidth: isSel ? 2 : 0))
                                    }
                                    .buttonStyle(.plain)
                                    .help(ch.name)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 2)

                            if let ch = ext.hsl.first(where: { $0.index == selectedColorChannel }) ?? ext.hsl.first {
                                Text(ch.name)
                                    .font(.system(size: 11, weight: .semibold))
                                FloatSliderRow(label: "Hue", value: ch.hue, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                    model.setHSL(channel: ch.index, component: 0, value: v, held: held)
                                }
                                FloatSliderRow(label: "Saturation", value: ch.saturation, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                    model.setHSL(channel: ch.index, component: 1, value: v, held: held)
                                }
                                FloatSliderRow(label: "Luminance", value: ch.luminance, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                    model.setHSL(channel: ch.index, component: 2, value: v, held: held)
                                }
                            }
                        }
                    }
                } else {
                    // Point Color tab
                    HStack(spacing: 6) {
                        Button {
                            model.isPointColorPickerActive.toggle()
                            if model.isPointColorPickerActive {
                                model.isWBEyedropperActive = false
                                model.isMixerTATActive = false
                            }
                        } label: {
                            Label(model.isPointColorPickerActive ? "Click Photo…" : "Sample Color", systemImage: "eyedropper")
                                .font(.system(size: 11))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(ext.pointColors.count >= 8)

                        Spacer()
                        Text("\(ext.pointColors.count)/8")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    if !ext.pointColors.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(ext.pointColors, id: \.index) { pc in
                                let isSel = selectedPointColorIndex == pc.index
                                Button {
                                    selectedPointColorIndex = pc.index
                                } label: {
                                    Circle()
                                        .fill(Color(hue: Double(pc.hue), saturation: Double(pc.saturation), brightness: max(0.25, Double(pc.value))))
                                        .frame(width: isSel ? 20 : 16, height: isSel ? 20 : 16)
                                        .overlay(Circle().strokeBorder(Color.white, lineWidth: isSel ? 2 : 0.5))
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                model.deletePointColor(index: selectedPointColorIndex)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                        }

                        if let pc = ext.pointColors.first(where: { $0.index == selectedPointColorIndex }) ?? ext.pointColors.first {
                            FloatSliderRow(label: "Hue Shift", value: pc.hueShift, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                model.updatePointColor(index: pc.index, hueShift: v, satShift: pc.satShift, lumShift: pc.lumShift, range: pc.range, variance: pc.variance, held: held)
                            }
                            FloatSliderRow(label: "Sat Shift", value: pc.satShift, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                model.updatePointColor(index: pc.index, hueShift: pc.hueShift, satShift: v, lumShift: pc.lumShift, range: pc.range, variance: pc.variance, held: held)
                            }
                            FloatSliderRow(label: "Lum Shift", value: pc.lumShift, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                model.updatePointColor(index: pc.index, hueShift: pc.hueShift, satShift: pc.satShift, lumShift: v, range: pc.range, variance: pc.variance, held: held)
                            }
                            FloatSliderRow(label: "Range", value: pc.range, range: 0...1, defaultValue: 0.5, format: { "\(Int($0 * 100))" }) { v, held in
                                model.updatePointColor(index: pc.index, hueShift: pc.hueShift, satShift: pc.satShift, lumShift: pc.lumShift, range: v, variance: pc.variance, held: held)
                            }
                            FloatSliderRow(label: "Variance", value: pc.variance, range: -1...1, defaultValue: 0, format: { "\(Int($0 * 100))" }) { v, held in
                                model.updatePointColor(index: pc.index, hueShift: pc.hueShift, satShift: pc.satShift, lumShift: pc.lumShift, range: pc.range, variance: v, held: held)
                            }
                        }
                    } else {
                        Text("Click Sample Color and pick any color on the photo to adjust it precisely.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Color Grading (3-Way + Individual Wheels + Hue/Sat/Lum + Blending & Balance)

    private var colorGradingContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Wheel", selection: $activeGradingWheel) {
                Text("3-Way").tag(-1)
                Text("Shad").tag(0)
                Text("Mid").tag(1)
                Text("High").tag(2)
                Text("Global").tag(3)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)

            if let ext = model.extended {
                if activeGradingWheel == -1 && ext.grading.count >= 3 {
                    // Pyramid layout: Midtones centered on top, Shadows & Highlights on bottom
                    VStack(spacing: 8) {
                        let mid = ext.grading[1]
                        VStack(spacing: 2) {
                            Text("Midtones")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                            ColorWheelView(
                                hue: mid.hue,
                                saturation: mid.saturation,
                                onChange: { h, s, held in
                                    model.setGradingWheel(region: mid.index, hue: h, saturation: s, luminance: mid.luminance, held: held)
                                },
                                onReset: {
                                    model.setGradingWheel(region: mid.index, hue: 0, saturation: 0, luminance: 0, held: false)
                                }
                            )
                            .frame(width: 96, height: 96)
                            PrecisionSliderTrack(
                                position: DevelopMath.normalizedPosition(value: mid.luminance, min: -1, max: 1),
                                defaultPosition: 0.5,
                                onDrag: { p, held in
                                    let lum = DevelopMath.valueFromPosition(position: p, min: -1, max: 1)
                                    model.setGradingWheel(region: mid.index, hue: mid.hue, saturation: mid.saturation, luminance: lum, held: held)
                                },
                                onReset: {
                                    model.setGradingWheel(region: mid.index, hue: mid.hue, saturation: mid.saturation, luminance: 0, held: false)
                                }
                            )
                            .frame(width: 96)
                            .help("Midtones Luminance (double-click to reset)")
                        }

                        HStack(spacing: 12) {
                            ForEach([0, 2], id: \.self) { idx in
                                let w = ext.grading[idx]
                                let label = idx == 0 ? "Shadows" : "Highlights"
                                VStack(spacing: 2) {
                                    Text(label)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    ColorWheelView(
                                        hue: w.hue,
                                        saturation: w.saturation,
                                        onChange: { h, s, held in
                                            model.setGradingWheel(region: w.index, hue: h, saturation: s, luminance: w.luminance, held: held)
                                        },
                                        onReset: {
                                            model.setGradingWheel(region: w.index, hue: 0, saturation: 0, luminance: 0, held: false)
                                        }
                                    )
                                    .frame(width: 96, height: 96)
                                    PrecisionSliderTrack(
                                        position: DevelopMath.normalizedPosition(value: w.luminance, min: -1, max: 1),
                                        defaultPosition: 0.5,
                                        onDrag: { p, held in
                                            let lum = DevelopMath.valueFromPosition(position: p, min: -1, max: 1)
                                            model.setGradingWheel(region: w.index, hue: w.hue, saturation: w.saturation, luminance: lum, held: held)
                                        },
                                        onReset: {
                                            model.setGradingWheel(region: w.index, hue: w.hue, saturation: w.saturation, luminance: 0, held: false)
                                        }
                                    )
                                    .frame(width: 96)
                                    .help("\(label) Luminance (double-click to reset)")
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                } else if ext.grading.indices.contains(activeGradingWheel) {
                    let w = ext.grading[activeGradingWheel]
                    ColorWheelView(
                        hue: w.hue,
                        saturation: w.saturation,
                        onChange: { h, s, held in
                            model.setGradingWheel(region: w.index, hue: h, saturation: s, luminance: w.luminance, held: held)
                        },
                        onReset: {
                            model.setGradingWheel(region: w.index, hue: 0, saturation: 0, luminance: 0, held: false)
                        }
                    )
                    .frame(height: 140)
                    .frame(maxWidth: .infinity)

                    FloatSliderRow(
                        label: "Hue",
                        value: w.hue,
                        range: 0...1,
                        defaultValue: 0,
                        format: { "\(Int($0 * 360))°" },
                        onChange: { h, held in
                            model.setGradingWheel(region: w.index, hue: h, saturation: w.saturation, luminance: w.luminance, held: held)
                        }
                    )
                    FloatSliderRow(
                        label: "Saturation",
                        value: w.saturation,
                        range: 0...1,
                        defaultValue: 0,
                        format: { "\(Int($0 * 100))" },
                        onChange: { s, held in
                            model.setGradingWheel(region: w.index, hue: w.hue, saturation: s, luminance: w.luminance, held: held)
                        }
                    )
                    FloatSliderRow(
                        label: "Luminance",
                        value: w.luminance,
                        range: -1...1,
                        defaultValue: 0,
                        format: { "\(Int($0 * 100))" },
                        onChange: { l, held in
                            model.setGradingWheel(region: w.index, hue: w.hue, saturation: w.saturation, luminance: l, held: held)
                        }
                    )
                }

                Divider().opacity(0.25)

                FloatSliderRow(
                    label: "Blending",
                    value: ext.gradingBlending,
                    range: 0...1,
                    defaultValue: 0.5,
                    format: { "\(Int($0 * 100))" },
                    onChange: { b, held in
                        model.setGradingBlendBalance(blending: b, balance: ext.gradingBalance, held: held)
                    }
                )
                FloatSliderRow(
                    label: "Balance",
                    value: ext.gradingBalance,
                    range: -1...1,
                    defaultValue: 0,
                    format: { "\(Int($0 * 100))" },
                    onChange: { bal, held in
                        model.setGradingBlendBalance(blending: ext.gradingBlending, balance: bal, held: held)
                    }
                )
            }
        }
    }

    // MARK: - AI Denoise

    private var aiDenoiseContent: some View {
        let isRAW = (model.pairedSource?.active == .raw && model.pairedSource?.rawURL != nil)
        return VStack(alignment: .leading, spacing: 8) {
            if !isRAW {
                Text("JPEG / HEIF AI Denoise (NIND UTNet)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                AIModelDownloadRow(pack: .jpegDenoise)
                HStack(spacing: 8) {
                    Toggle("Enable AI Denoise", isOn: Binding(
                        get: { model.jpegDenoiseEnabled },
                        set: { model.toggleJPEGDenoise($0) }
                    ))
                    .controlSize(.small)
                    .font(.system(size: 11, weight: .medium))
                    .disabled(!aiModels.isInstalled(.jpegDenoise) || model.isRunningJPEGDenoise)

                    if model.isRunningJPEGDenoise {
                        ProgressView().controlSize(.small)
                        Button("Cancel") {
                            model.cancelOnnxPostProcessing()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                if model.jpegDenoiseEnabled {
                    FloatSliderRow(
                        label: "Strength",
                        value: model.jpegDenoiseStrength,
                        range: 0...1,
                        defaultValue: 0.75,
                        format: { "\(Int(($0 * 100).rounded()))%" },
                        onChange: { v, held in model.setJPEGDenoiseStrength(v, held: held) }
                    )
                    if !model.isRunningJPEGDenoise {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                            Text("Live preview active")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Zoom 100%") {
                                model.zoomScale = 2.5
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Zoom in to inspect noise reduction clearly")
                        }
                    }
                }
            } else {
                if let pack = model.modelPack(id: "denoise") {
                    if !pack.installed {
                        ModelDownloadInlineCard(pack: pack) {
                            model.downloadModelPack(id: "denoise")
                        }
                    } else {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 11))
                            Text("AI Denoise Model Installed")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Toggle("Enable AI Denoise", isOn: Binding(
                    get: { model.isAIDenoise },
                    set: { model.setAIDenoise($0) }
                ))
                .controlSize(.small)
                .font(.system(size: 11, weight: .medium))

                if model.isAIDenoise {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text("RAW AI Denoise applies at full resolution on Export.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }

                controlRow("ai_denoise_amount")
            }
        }
    }

    // MARK: - Lens Corrections

    private var lensCorrectionsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.detectedLensName.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(model.detectedLensName)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                .padding(.vertical, 1)
            }
            Button {
                model.importLensProfilePanel()
            } label: {
                Label("Import Lens Profile…", systemImage: "plus.circle")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if let ext = model.extended {
                Toggle("Built-in Camera Lens Profile", isOn: Binding(
                    get: { ext.lens.builtin },
                    set: { model.setLensFlag("builtin", on: $0) }
                ))
                .controlSize(.small)
                .font(.system(size: 11))

                Toggle("Enable Profile Corrections (Lensfun)", isOn: Binding(
                    get: { ext.lens.profile },
                    set: { model.setLensFlag("profile", on: $0) }
                ))
                .controlSize(.small)
                .font(.system(size: 11))

                Toggle("Remove Chromatic Aberration", isOn: Binding(
                    get: { ext.lens.ca },
                    set: { model.setLensFlag("ca", on: $0) }
                ))
                .controlSize(.small)
                .font(.system(size: 11))
            }

            if let lf = model.modelPack(id: "lensfun") {
                HStack {
                    Image(systemName: lf.installed ? "checkmark.circle.fill" : "arrow.down.circle")
                        .foregroundStyle(lf.installed ? .green : .secondary)
                        .font(.system(size: 11))
                    Text(lf.installed ? "Lensfun DB Installed" : "Lensfun DB Not Installed")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !lf.installed {
                        Button("Download") { model.downloadModelPack(id: "lensfun") }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private func controlRow(_ id: String) -> some View {
        if let ctrl = model.controls[id] {
            ControlSliderRow(
                control: ctrl,
                onChange: { v, held in model.setControl(id: ctrl.id, value: v, held: held) },
                onReset: { model.resetControl(id: ctrl.id) }
            )
        }
    }

    @ViewBuilder
    private func panel<Content: View>(_ id: String, title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        let isModified = model.isPanelModified(id)
        if !showModifiedOnly || isModified {
            EditsSectionCard(
                id: id,
                title: title,
                isOpen: showModifiedOnly || expanded.contains(id),
                isEnabled: model.isPanelEnabled(id),
                isModified: isModified,
                onToggleOpen: {
                    if showModifiedOnly { return }
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if expanded.contains(id) {
                            expanded.remove(id)
                        } else if soloMode {
                            expanded = [id]
                        } else {
                            expanded.insert(id)
                        }
                    }
                },
                onToggleEnabled: { on in
                    model.setPanelEnabled(id, enabled: on)
                },
                onReset: {
                    model.resetPanel(id)
                },
                content: content
            )
        }
    }
}

private struct EditsSectionCard<Content: View>: View {
    let id: String
    let title: String
    let isOpen: Bool
    let isEnabled: Bool
    let isModified: Bool
    let onToggleOpen: () -> Void
    let onToggleEnabled: (Bool) -> Void
    let onReset: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Button(action: onToggleOpen) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isEnabled ? .primary : .tertiary)
                        if isModified {
                            Circle()
                                .fill(isEnabled ? DuckTheme.editedBadgeFill : Color.secondary)
                                .frame(width: 5.5, height: 5.5)
                                .accessibilityLabel("Modified")
                        }
                        Spacer(minLength: 4)
                    }
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Toggle("", isOn: Binding(
                    get: { isEnabled },
                    set: { onToggleEnabled($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
                .help(isEnabled ? "Bypass \(title)" : "Enable \(title)")
                .accessibilityLabel("Enable \(title)")

                Button(action: onReset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isModified ? .secondary : .tertiary)
                        .frame(width: 22, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Reset \(title)")
                .accessibilityLabel("Reset \(title)")

                Button(action: onToggleOpen) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 16, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isOpen ? "Collapse \(title)" : "Expand \(title)")
            }

            if isOpen {
                content()
                    .opacity(isEnabled ? 1.0 : 0.45)
                    .disabled(!isEnabled)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
        )
    }
}

// MARK: - Click-to-Type Inline Numeric Slider Readout

struct SliderNumericValueView: View {
    let displayText: String
    let rawNumericSeed: String
    let onCommitNumber: (Float) -> Void

    @State private var isEditing = false
    @State private var draftText = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        if isEditing {
            TextField("", text: $draftText)
                .textFieldStyle(.plain)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .frame(width: 58)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 1)
                )
                .focused($isFocused)
                .onSubmit { commit() }
                .onExitCommand { cancel() }
                .onChange(of: isFocused) { _, focused in
                    if !focused && isEditing {
                        commit()
                    }
                }
        } else {
            Button {
                draftText = rawNumericSeed
                isEditing = true
                DispatchQueue.main.async {
                    isFocused = true
                }
            } label: {
                Text(displayText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to type an exact value")
        }
    }

    private func commit() {
        defer { isEditing = false }
        if let val = SliderTypedValueParser.parseFloat(draftText) {
            onCommitNumber(val)
        }
    }

    private func cancel() {
        isEditing = false
    }

    static func numericSeed(from formatted: String, fallback: Float) -> String {
        SliderTypedValueParser.numericSeed(from: formatted, fallback: fallback)
    }
}

// MARK: - Gradient Track Slider (for White Balance Temp & Tint)

struct GradientControlSliderRow: View {
    let control: Control
    let gradient: LinearGradient
    let onChange: (Float, Bool) -> Void
    let onReset: () -> Void

    @State private var dragPos: Float?

    private var position: Float {
        dragPos ?? sliderPosition(control: control, value: control.value)
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(control.label)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.9))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onReset() }
                Spacer()
                SliderNumericValueView(
                    displayText: control.text,
                    rawNumericSeed: SliderNumericValueView.numericSeed(from: control.text, fallback: control.value),
                    onCommitNumber: { typed in
                        let clamped = min(control.max, max(control.min, typed))
                        onChange(clamped, false)
                    }
                )
            }

            PrecisionSliderTrack(
                position: position,
                defaultPosition: (control.min < 0 && control.max > 0) ? sliderPosition(control: control, value: 0) : 0,
                gradient: gradient,
                onDrag: { p, held in
                    dragPos = held ? p : nil
                    onChange(sliderValue(control: control, position: p), held)
                },
                onReset: {
                    dragPos = nil
                    onReset()
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(control.label)
            .accessibilityValue(control.text)
            .accessibilityAdjustableAction { dir in
                let step: Float = dir == .increment ? 0.05 : -0.05
                let nextP = min(1, max(0, position + step))
                onChange(sliderValue(control: control, position: nextP), false)
            }
        }
    }
}

// MARK: - Generic Float Slider Row

struct FloatSliderRow: View {
    let label: String
    let value: Float
    let range: ClosedRange<Float>
    let defaultValue: Float
    let format: (Float) -> String
    var parseTyped: ((Float) -> Float)? = nil
    let onChange: (Float, Bool) -> Void

    @State private var localVal: Float?

    var body: some View {
        let shown = localVal ?? value
        let formatted = format(shown)
        let pos = DevelopMath.normalizedPosition(value: shown, min: range.lowerBound, max: range.upperBound)
        let fillAnchorPos: Float = (range.lowerBound < 0 && range.upperBound > 0)
            ? DevelopMath.normalizedPosition(value: 0, min: range.lowerBound, max: range.upperBound)
            : 0
        VStack(spacing: 2) {
            HStack {
                Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.9))
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        localVal = nil
                        onChange(defaultValue, false)
                    }
                Spacer()
                SliderNumericValueView(
                    displayText: formatted,
                    rawNumericSeed: SliderNumericValueView.numericSeed(from: formatted, fallback: shown),
                    onCommitNumber: { typed in
                        let clamped: Float
                        if let parseTyped {
                            clamped = min(range.upperBound, max(range.lowerBound, parseTyped(typed)))
                        } else {
                            clamped = SliderTypedValueParser.mapTypedFloatSlider(typed, formatted: formatted, range: range)
                        }
                        localVal = nil
                        onChange(clamped, false)
                    }
                )
            }

            PrecisionSliderTrack(
                position: pos,
                defaultPosition: fillAnchorPos,
                onDrag: { p, held in
                    let mapped = DevelopMath.valueFromPosition(position: p, min: range.lowerBound, max: range.upperBound)
                    localVal = held ? mapped : nil
                    onChange(mapped, held)
                },
                onReset: {
                    localVal = nil
                    onChange(defaultValue, false)
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(formatted)
            .accessibilityAdjustableAction { dir in
                let step: Float = dir == .increment ? 0.05 : -0.05
                let nextP = min(1, max(0, pos + step))
                let mapped = DevelopMath.valueFromPosition(position: nextP, min: range.lowerBound, max: range.upperBound)
                onChange(mapped, false)
            }
        }
    }
}

// MARK: - Interactive Color Grading Wheel

struct ColorWheelView: View {
    let hue: Float        // 0...1
    let saturation: Float // 0...1
    let onChange: (Float, Float, Bool) -> Void
    let onReset: () -> Void

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let radius = size / 2
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let angle = CGFloat(hue) * .pi * 2
            let puck = CGPoint(
                x: center.x + cos(angle) * CGFloat(saturation) * (radius - 8),
                y: center.y + sin(angle) * CGFloat(saturation) * (radius - 8)
            )

            ZStack {
                Circle()
                    .fill(
                        AngularGradient(
                            gradient: Gradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red]),
                            center: .center
                        )
                    )
                    .overlay(
                        RadialGradient(
                            gradient: Gradient(colors: [Color(white: 0.5), .clear]),
                            center: .center,
                            startRadius: 0,
                            endRadius: radius
                        )
                    )
                    .frame(width: size, height: size)
                    .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1))

                // Center crosshair
                Circle()
                    .fill(.white.opacity(0.6))
                    .frame(width: 4, height: 4)
                    .position(center)

                // Draggable puck
                Circle()
                    .fill(Color(hue: Double(hue), saturation: Double(saturation), brightness: 1.0))
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    .shadow(radius: 2)
                    .frame(width: 14, height: 14)
                    .position(puck)
            }
            .contentShape(Circle())
            .onTapGesture(count: 2) { onReset() }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let (h, s) = polar(from: val.location, center: center, maxR: radius - 8)
                        onChange(h, s, true)
                    }
                    .onEnded { val in
                        let (h, s) = polar(from: val.location, center: center, maxR: radius - 8)
                        onChange(h, s, false)
                    }
            )
        }
    }

    private func polar(from pt: CGPoint, center: CGPoint, maxR: CGFloat) -> (Float, Float) {
        let dx = pt.x - center.x
        let dy = pt.y - center.y
        var angle = atan2(dy, dx)
        if angle < 0 { angle += .pi * 2 }
        let h = Float(angle / (.pi * 2))
        let s = Float(min(1, hypot(dx, dy) / max(1, maxR)))
        return (h, s)
    }
}

// MARK: - Inline Model Pack Download Card

struct ModelDownloadInlineCard: View {
    let pack: ModelPackStatus
    let onDownload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(.blue)
                Text("\(pack.title) Model")
                    .font(.system(size: 11, weight: .semibold))
                Spacer()
                Text("~\(pack.sizeMb) MB")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Text(pack.description)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            if pack.downloading {
                ProgressView(value: Double(pack.progress))
                    .progressViewStyle(.linear)
                Text("Downloading... \(Int(pack.progress * 100))%")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    onDownload()
                } label: {
                    Label("Download \(pack.title) Model", systemImage: "icloud.and.arrow.down")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(8)
        .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.blue.opacity(0.3), lineWidth: 1))
    }
}
