//
//  DuckDevelopView.swift
//  DuckDevelop
//
//  Develop-only native macOS SwiftUI + Liquid Glass workspace matching
//  DuckSort's visual language (single-level Liquid Glass toolbar + floating
//  translucent `.regularMaterial` inspector panel).
//

import DuckDevelopBinding
import SwiftUI

struct DuckDevelopView: View {
    @ObservedObject var model: DuckDevelopModel
    @State private var expandedSections: Set<String> = ["wb", "basic", "presence", "detail"]
    @State private var selectedPresetGroup: String = "All"

    var body: some View {
        ZStack(alignment: .trailing) {
            canvasArea
                .padding(.trailing, model.isInspectorOpen ? 316 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if model.isInspectorOpen {
                floatingInspector
                    .padding(.top, 56)
                    .padding(.trailing, 10)
                    .padding(.bottom, 10)
                    .zIndex(3)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .background(Color(white: 0.08))
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.18), value: model.isInspectorOpen)
        .navigationTitle("")
        .toolbar { mainToolbar }
        .overlay(alignment: .bottom) {
            if let toast = model.statusToast {
                Text(toast)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                    .padding(.bottom, 18)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.86), value: model.statusToast)
        .alert("DuckDevelop", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // MARK: - Single-Level Liquid Glass Toolbar

    @ToolbarContentBuilder
    private var mainToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                model.openPanel()
            } label: {
                Label("Open", systemImage: "folder")
            }
            .help("Open a photo (⌘O)")
        }

        if let photo = model.photo {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 8) {
                    Text(photo.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 50, maxWidth: 160, alignment: .leading)

                    sourceBadge
                        .fixedSize()
                }
                .padding(.horizontal, 4)
            }
        }

        ToolbarItem(placement: .principal) {
            HStack(spacing: 4) {
                Button {
                    model.zoomScale = max(0.5, model.zoomScale / 1.35)
                    if model.zoomScale <= 1.0 { model.panOffset = .zero }
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)

                Slider(
                    value: Binding(
                        get: { log2(Double(model.zoomScale)) },
                        set: {
                            model.zoomScale = max(0.5, min(16.0, CGFloat(pow(2.0, $0))))
                            if model.zoomScale <= 1.0 { model.panOffset = .zero }
                        }
                    ),
                    in: -1.0...4.0
                )
                .controlSize(.mini)
                .frame(width: 84)

                Button {
                    model.zoomScale = min(16.0, model.zoomScale * 1.35)
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                        if model.zoomScale > 1.05 {
                            model.zoomScale = 1.0
                            model.panOffset = .zero
                        } else {
                            model.zoomScale = 2.0
                        }
                    }
                } label: {
                    let label = abs(model.zoomScale - 1.0) < 0.02 ? "Fit" : "\(Int((model.zoomScale * 100).rounded()))%"
                    Text(label)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .fixedSize()
                        .frame(minWidth: 40)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 6)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.autoTone()
            } label: {
                if model.isBusy {
                    ProgressView().controlSize(.small).frame(width: 16, height: 16)
                } else {
                    Label("Auto Tone", systemImage: "wand.and.stars")
                }
            }
            .disabled(model.photo == nil || model.isBusy)
            .help("Auto Tone (RAWmakase)")

            Button {
                model.undo()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .disabled(!(model.history?.canUndo ?? false))
            .help("Undo (⌘Z)")

            Button {
                model.redo()
            } label: {
                Label("Redo", systemImage: "arrow.uturn.forward")
            }
            .disabled(!(model.history?.canRedo ?? false))
            .help("Redo (⇧⌘Z)")

            Button {
                model.saveSidecar()
            } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .disabled(model.photo == nil)
            .help("Save .duckdevelop recipe sidecar (⌘S)")

            Button {
                model.exportPhoto()
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .disabled(model.photo == nil || model.isBusy)
            .help("Export full-resolution edited photo (⇧⌘E)")
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                model.isInspectorOpen.toggle()
            } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .help("Show / Hide Develop Inspector")
        }
    }

    @ViewBuilder
    private var sourceBadge: some View {
        if let pair = model.sourcePair {
            if pair.hasBoth {
                HStack(spacing: 2) {
                    sourcePill(label: "RAW", color: .blue, active: pair.activeKind == .raw) {
                        model.switchSource(to: .raw)
                    }
                    sourcePill(label: "JPEG", color: .green, active: pair.activeKind == .jpeg) {
                        model.switchSource(to: .jpeg)
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.06), in: Capsule())
            } else {
                let col: Color = pair.activeKind == .raw ? .blue : (pair.activeKind == .jpeg ? .green : .gray)
                HStack(spacing: 4) {
                    Circle().fill(col).frame(width: 6, height: 6)
                    Text(pair.activeKind.rawValue)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .fixedSize()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(col.opacity(0.28), in: Capsule())
            }
        }
    }

    private func sourcePill(label: String, color: Color, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if active {
                    Circle().fill(color).frame(width: 5.5, height: 5.5)
                }
                Text(label)
                    .font(.system(size: 10, weight: active ? .bold : .medium, design: .rounded))
                    .foregroundStyle(active ? .white : .secondary)
                    .fixedSize()
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(active ? color.opacity(0.35) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Canvas

    private var canvasArea: some View {
        ZStack {
            if let img = model.renderedImage {
                GeometryReader { geo in
                    Image(nsImage: img)
                        .resizable()
                        .interpolation(model.zoomScale >= 8.0 ? .none : .high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(model.zoomScale)
                        .offset(model.panOffset)
                        .gesture(
                            DragGesture()
                                .onChanged { val in
                                    guard model.zoomScale > 1.0 else { return }
                                    model.panOffset = val.translation
                                }
                        )
                }
                .padding(.top, 56)
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.white.opacity(0.4))
                    Text("Open a RAW or JPEG to Develop")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Button("Open Photo…") {
                        model.openPanel()
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .overlay(alignment: .bottomLeading) {
            if !model.renderStatusText.isEmpty, let photo = model.photo {
                HStack(spacing: 8) {
                    if !photo.camera.isEmpty {
                        Text(photo.camera)
                    }
                    Text("\(photo.width)×\(photo.height)")
                    Text(model.renderStatusText)
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.62))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(12)
            }
        }
    }

    // MARK: - Floating Liquid Glass Develop Inspector

    private var floatingInspector: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    // Waveform / Histogram Scope
                    if model.showScopes {
                        ScopeHUDView(scope: model.scopeData, mode: $model.scopeMode)
                    }

                    // Flags, Stars & Quick Auto Bar
                    quickBarCard

                    // Camera Profile & Presets Card
                    profilesAndPresetsCard

                    // Point Tone Curve
                    if let curve = model.curve {
                        InteractiveToneCurveView(
                            curve: curve,
                            onInsert: { model.curveInsert(x: $0, y: $1) },
                            onMove: { model.curveMove(index: $0, x: $1, y: $2, held: $3) },
                            onRemove: { model.curveRemove(index: $0) },
                            onReset: { model.curveReset() }
                        )
                        .padding(10)
                        .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.8))
                    }

                    // All RAWmakase Parameter Sections
                    ForEach(DevelopControlSection.all) { section in
                        let sectionControls = section.controlIDs.compactMap { model.controls[$0] }
                        if !sectionControls.isEmpty {
                            sectionCard(section: section, controls: sectionControls)
                        }
                    }

                    // HDR & AI Denoise Toggles
                    if model.photo != nil {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Processing")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                            Toggle("HDR Output", isOn: Binding(
                                get: { model.hdrEnabled },
                                set: { model.setHDR($0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            Toggle("AI Denoise (GPU)", isOn: Binding(
                                get: { model.aiDenoiseEnabled },
                                set: { model.setAIDenoise($0) }
                            ))
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                        .padding(12)
                        .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.8))
                    }
                }
                .padding(10)
            }

            Divider().background(Color.white.opacity(0.08))

            HStack(spacing: 8) {
                Button("Reset All") {
                    model.resetAll()
                }
                .buttonStyle(.bordered)
                .disabled(model.photo == nil)

                Spacer()

                if model.history?.unsaved == true {
                    Text("Edited")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.orange)
                }

                Button("Export…") {
                    model.exportPhoto()
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.photo == nil || model.isBusy)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
        .frame(width: 298)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.32), radius: 14, y: 4)
    }

    private var quickBarCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button {
                    model.autoTone()
                } label: {
                    Label("Auto Tone", systemImage: "wand.and.stars")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(model.photo == nil || model.isBusy)

                Button {
                    model.autoWhiteBalance()
                } label: {
                    Label("Auto WB", systemImage: "thermometer.sun")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(model.photo == nil || model.isBusy)
            }

            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    ForEach(1...5, id: \.self) { star in
                        Button {
                            model.rating = (model.rating == star) ? 0 : star
                        } label: {
                            Image(systemName: star <= model.rating ? "star.fill" : "star")
                                .font(.system(size: 11))
                                .foregroundStyle(star <= model.rating ? Color.yellow : .white.opacity(0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer()
                Button {
                    model.pickFlag = (model.pickFlag == 1) ? 0 : 1
                } label: {
                    Image(systemName: model.pickFlag == 1 ? "flag.fill" : "flag")
                        .font(.system(size: 11))
                        .foregroundStyle(model.pickFlag == 1 ? Color.green : .white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Pick Flag")

                Button {
                    model.pickFlag = (model.pickFlag == -1) ? 0 : -1
                } label: {
                    Image(systemName: model.pickFlag == -1 ? "flag.slash.fill" : "flag.slash")
                        .font(.system(size: 11))
                        .foregroundStyle(model.pickFlag == -1 ? Color.red : .white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Reject Flag")
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.8))
    }

    @ViewBuilder
    private var profilesAndPresetsCard: some View {
        if !model.profiles.isEmpty || !model.presets.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if !model.profiles.isEmpty {
                    HStack {
                        Text("Profile")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Menu {
                            ForEach(model.profiles, id: \.name) { prof in
                                Button {
                                    model.selectProfile(prof.name)
                                } label: {
                                    if model.activeProfile == prof.name {
                                        Label(prof.name, systemImage: "checkmark")
                                    } else {
                                        Text(prof.name)
                                    }
                                }
                            }
                        } label: {
                            Text(model.activeProfile ?? "Default")
                                .font(.system(size: 11))
                                .lineLimit(1)
                        }
                        .controlSize(.small)
                        .frame(maxWidth: 165)
                    }
                }

                if !model.presets.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.presets, id: \.id) { preset in
                                Button {
                                    model.applyPreset(preset)
                                } label: {
                                    Text(preset.name)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.white.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(10)
            .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.8))
        }
    }

    private func sectionCard(section: DevelopControlSection, controls: [Control]) -> some View {
        let isOpen = expandedSections.contains(section.id)
        return VStack(alignment: .leading, spacing: isOpen ? 8 : 0) {
            Button {
                if isOpen {
                    expandedSections.remove(section.id)
                } else {
                    expandedSections.insert(section.id)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: section.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                    Text(section.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen {
                ForEach(controls, id: \.id) { ctrl in
                    ControlSliderRow(
                        control: ctrl,
                        onChange: { val, held in model.setControl(ctrl.id, value: val, held: held) },
                        onReset: { model.resetControl(ctrl.id) },
                        onRelease: { model.releaseGesture() }
                    )
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.8))
    }
}

private struct ControlSliderRow: View {
    let control: Control
    let onChange: (Float, Bool) -> Void
    let onReset: () -> Void
    let onRelease: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(control.label)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.84))
                    .onTapGesture(count: 2) { onReset() }
                Spacer()
                Text(control.text)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.68))
                    .monospacedDigit()
            }

            Slider(
                value: Binding(
                    get: { Double(sliderPosition(control: control, value: control.value)) },
                    set: { pos in
                        let val = sliderValue(control: control, position: Float(pos))
                        onChange(val, true)
                    }
                ),
                in: 0...1,
                onEditingChanged: { editing in
                    if !editing { onRelease() }
                }
            )
            .controlSize(.mini)
        }
    }
}
