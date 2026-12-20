//
//  DuckDevelopView.swift
//  DuckDevelop
//
//  Native macOS SwiftUI + Liquid Glass Develop-only workspace:
//  - Single-level Liquid Glass top toolbar (Open, Filename + RAW/JPEG pill, Flags & Stars,
//    Logarithmic Zoom, Undo/Redo, Save, Export, Inspector toggle)
//  - Interactive Metal-rendered photo canvas with Crop, WB Eyedropper, Spot & Red-Eye overlays
//  - Floating rounded .regularMaterial inspector with RAWmakase Develop tab strip:
//    Edits | Crop | Spots | Red-Eye | Masks | History
//

import DuckDevelopBinding
import SwiftUI

struct DuckDevelopView: View {
    @ObservedObject var model: DuckDevelopModel

    @State private var pinchStartZoom: CGFloat?
    @State private var panStartOffset: CGSize?

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            // Main Canvas + Interactive Overlays
            photoCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating Top Liquid Glass Toolbar
            VStack {
                topToolbar
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                Spacer()
            }

            // Floating Inspector Panel (positioned cleanly below toolbar)
            if model.showInspector && model.pairedSource != nil {
                HStack {
                    Spacer()
                    inspectorPanel
                        .frame(width: 316)
                        .padding(.top, 56)
                        .padding(.trailing, 10)
                        .padding(.bottom, model.filmstrip.count > 1 ? 92 : 10)
                }
            }

            // Bottom Liquid Glass Filmstrip (when multiple photos are loaded)
            if model.filmstrip.count > 1 {
                VStack {
                    Spacer()
                    filmstripBar
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                }
            }

            // Transient Status Toast (top-center below toolbar — never covers filmstrip!)
            if let msg = model.statusBanner {
                VStack {
                    HStack(spacing: 8) {
                        Text(msg)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(2)
                        Button {
                            model.statusBanner = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                    .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                    .padding(.top, 58)
                    Spacer()
                }
            }
        }
        .frame(minWidth: 1020, minHeight: 680)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.return) {
            if model.activeTab == .crop {
                model.commitCropAndReturn()
                return .handled
            }
            return .ignored
        }
        .onExitCommand {
            if model.isWBEyedropperActive {
                model.isWBEyedropperActive = false
            } else if model.activeTab == .crop {
                model.cancelCropAndReturn()
            }
        }
        .sheet(isPresented: $model.showExportSheet) {
            ExportOptionsSheet(model: model)
        }
    }

    // MARK: - Single-Level Liquid Glass Toolbar

    private var topToolbar: some View {
        HStack(spacing: 10) {
            // Left: Open + Filename + RAW/JPEG pill
            HStack(spacing: 8) {
                Button {
                    model.openPhotoPanel()
                } label: {
                    Label("Open", systemImage: "folder.badge.plus")
                        .font(.system(size: 12, weight: .medium))
                        .fixedSize()
                }
                .buttonStyle(.plain)

                if let src = model.pairedSource {
                    Divider().frame(height: 16)
                    Text(src.baseName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if src.hasBoth {
                        HStack(spacing: 2) {
                            sourcePill("RAW", isActive: src.active == .raw, color: .blue) {
                                model.switchSourceKind(.raw)
                            }
                            sourcePill("JPEG", isActive: src.active == .jpeg, color: .green) {
                                model.switchSourceKind(.jpeg)
                            }
                        }
                        .padding(2)
                        .background(.black.opacity(0.25), in: Capsule())
                    } else {
                        let isRaw = src.rawURL != nil
                        Text(isRaw ? "RAW" : "JPEG")
                            .font(.system(size: 10, weight: .bold))
                            .fixedSize()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background((isRaw ? Color.blue : Color.green).opacity(0.28), in: Capsule())
                            .foregroundStyle(isRaw ? Color.blue : Color.green)
                    }

                    // Flags & Stars
                    Divider().frame(height: 16)
                    flagsAndStarsBar
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))

            Spacer(minLength: 8)

            // Center: Zoom Control
            if model.pairedSource != nil {
                HStack(spacing: 6) {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { log2(Double(model.zoomScale)) },
                            set: { model.zoomScale = CGFloat(pow(2.0, $0)) }
                        ),
                        in: 0...4
                    )
                    .frame(width: 96)
                    .controlSize(.mini)
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            model.zoomScale = 1.0
                            model.panOffset = .zero
                        }
                    } label: {
                        Text(model.zoomScale <= 1.02 ? "Fit" : "\(Int(model.zoomScale * 100))%")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            }

            Spacer(minLength: 8)

            // Right: Undo/Redo, Save, Export, Inspector Toggle
            HStack(spacing: 8) {
                Button { model.undo() } label: {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .disabled(!(model.history?.canUndo ?? false))
                .help("Undo (⌘Z)")

                Button { model.redo() } label: {
                    Image(systemName: "arrow.uturn.forward").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .disabled(!(model.history?.canRedo ?? false))
                .help("Redo (⇧⌘Z)")

                Button { model.resetAll() } label: {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .disabled(model.pairedSource == nil)
                .help("Reset All Edits")

                Divider().frame(height: 16)

                Button { model.saveRecipe() } label: {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .disabled(model.pairedSource == nil)
                .help("Save Recipe Sidecar (⌘S)")

                Button { model.exportPhotoPanel() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                        Text("Export").fixedSize()
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.accentColor, in: Capsule())
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(model.pairedSource == nil || model.isExporting)
                .help("Export Full-Resolution Image (⇧⌘E)")

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        model.showInspector.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 13))
                        .foregroundStyle(model.showInspector ? Color.accentColor : .primary)
                }
                .buttonStyle(.plain)
                .help("Toggle Develop Inspector")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 1))
        }
    }

    private var flagsAndStarsBar: some View {
        HStack(spacing: 4) {
            Button { model.setFlag(.picked) } label: {
                Image(systemName: model.flag == .picked ? "flag.fill" : "flag")
                    .font(.system(size: 11))
                    .foregroundStyle(model.flag == .picked ? .green : .secondary)
            }
            .buttonStyle(.plain)
            .help("Pick Flag")

            Button { model.setFlag(.rejected) } label: {
                Image(systemName: model.flag == .rejected ? "xmark.circle.fill" : "xmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(model.flag == .rejected ? .red : .secondary)
            }
            .buttonStyle(.plain)
            .help("Reject Flag")

            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { star in
                    Button { model.setRating(star) } label: {
                        Image(systemName: star <= model.rating ? "star.fill" : "star")
                            .font(.system(size: 10))
                            .foregroundStyle(star <= model.rating ? .yellow : .secondary.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 2)
        }
    }

    private func sourcePill(_ title: String, isActive: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .fixedSize()
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(isActive ? color : .clear, in: Capsule())
                .foregroundStyle(isActive ? .white : .secondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Interactive Metal Photo Canvas

    private var photoCanvas: some View {
        GeometryReader { geo in
            let availWidth = max(1, geo.size.width - (model.showInspector && model.pairedSource != nil ? 336 : 0))
            let bottomInset: CGFloat = model.filmstrip.count > 1 ? 148 : 68
            let availRect = CGRect(x: 0, y: 56, width: availWidth, height: max(1, geo.size.height - bottomInset))

            ZStack {
                if let img = model.previewImage {
                    let imgRect = fittedRect(for: img.size, inside: availRect, zoom: model.zoomScale, pan: model.panOffset)
                    let canPan = model.zoomScale > 1.01
                        && !model.isWBEyedropperActive
                        && model.activeTab != .crop
                        && model.activeTab != .masks

                    Image(nsImage: img)
                        .resizable()
                        .interpolation(model.zoomScale >= 4 ? .none : .high)
                        .frame(width: imgRect.width, height: imgRect.height)
                        .position(x: imgRect.midX, y: imgRect.midY)
                        .onTapGesture(count: 2) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                if model.zoomScale > 1.05 {
                                    model.zoomScale = 1.0
                                    model.panOffset = .zero
                                } else {
                                    model.zoomScale = 3.0
                                }
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 2)
                                .onChanged { val in
                                    guard canPan else { return }
                                    if panStartOffset == nil { panStartOffset = model.panOffset }
                                    let base = panStartOffset ?? .zero
                                    model.panOffset = CGSize(
                                        width: base.width + val.translation.width,
                                        height: base.height + val.translation.height
                                    )
                                }
                                .onEnded { _ in
                                    panStartOffset = nil
                                }
                        )
                        .simultaneousGesture(
                            MagnificationGesture()
                                .onChanged { val in
                                    if pinchStartZoom == nil { pinchStartZoom = model.zoomScale }
                                    let base = pinchStartZoom ?? 1.0
                                    let next = min(16.0, max(1.0, base * val))
                                    model.zoomScale = next
                                    if next <= 1.01 { model.panOffset = .zero }
                                }
                                .onEnded { _ in
                                    pinchStartZoom = nil
                                }
                        )

                    // Razor-sharp 100% native-pixel Metal tile overlay when zoomed in!
                    if model.zoomScale > 1.05,
                       let regImg = model.regionImage,
                       let norm = model.regionRectNormalized {
                        let regW = norm.width * imgRect.width
                        let regH = norm.height * imgRect.height
                        let regMidX = imgRect.minX + norm.midX * imgRect.width
                        let regMidY = imgRect.minY + norm.midY * imgRect.height
                        Image(nsImage: regImg)
                            .resizable()
                            .interpolation(model.zoomScale >= 6 ? .none : .high)
                            .frame(width: regW, height: regH)
                            .position(x: regMidX, y: regMidY)
                            .allowsHitTesting(false)
                    }

                    CanvasInteractiveOverlay(model: model, imageRect: imgRect)
                        .onChange(of: model.zoomScale) { _, _ in
                            model.updateViewportRegion(availRect: availRect, imgRect: imgRect)
                        }
                        .onChange(of: model.panOffset) { _, _ in
                            model.updateViewportRegion(availRect: availRect, imgRect: imgRect)
                        }
                } else if model.isLoading {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.large)
                        Text("Decoding RAW with Metal...")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    emptyWelcomeView
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func fittedRect(for imageSize: NSSize, inside bounds: CGRect, zoom: CGFloat, pan: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let pad: CGFloat = 16
        let maxW = max(1, bounds.width - pad * 2)
        let maxH = max(1, bounds.height - pad * 2)
        let scale = min(maxW / imageSize.width, maxH / imageSize.height) * zoom
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: bounds.midX - w / 2 + pan.width,
            y: bounds.midY - h / 2 + pan.height,
            width: w,
            height: h
        )
    }

    private var emptyWelcomeView: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.aperture")
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(.secondary)
            Text("DuckDevelop")
                .font(.system(size: 22, weight: .semibold))
            Text("Open a RAW (.RAF, .DNG, .ARW, .CR3) or JPEG photo to develop with RAWmakase's Metal engine.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button {
                model.openPhotoPanel()
            } label: {
                Label("Open Photo…", systemImage: "folder")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Floating Inspector with Develop Tabs

    private var inspectorPanel: some View {
        VStack(spacing: 0) {
            // Top Develop Tab Strip (Edits | Crop | Spots | Red-Eye | Masks | History)
            HStack(spacing: 4) {
                ForEach(DevelopInspectorTab.allCases) { tab in
                    Button {
                        model.enterTab(tab)
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13, weight: .medium))
                            Text(tab.rawValue)
                                .font(.system(size: 9, weight: .medium))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            model.activeTab == tab ? Color.accentColor.opacity(0.24) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .foregroundStyle(model.activeTab == tab ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(tab.rawValue)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 6)

            Divider().opacity(0.3)

            // Scrollable Tab Content
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.showScopeHUD {
                        ScopeHUDView(scope: model.scopeData)
                    }

                    switch model.activeTab {
                    case .edits:
                        EditsPanelView(model: model)
                    case .crop:
                        CropPanelView(model: model)
                    case .masks:
                        MaskingPanelView(model: model)
                    case .history:
                        HistoryPanelView(model: model)
                    }
                }
                .padding(10)
            }
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.32), radius: 16, y: 6)
    }

    // MARK: - Bottom Liquid Glass Filmstrip

    private var filmstripBar: some View {
        HStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(model.filmstrip.enumerated()), id: \.element.id) { idx, item in
                            let isCurrent = idx == model.currentFilmstripIndex
                            Button {
                                model.selectFilmstripIndex(idx)
                            } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    if let thumb = item.thumbnail {
                                        Image(nsImage: thumb)
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                            .frame(width: 58, height: 58)
                                            .clipped()
                                    } else {
                                        Rectangle()
                                            .fill(Color.white.opacity(0.08))
                                            .frame(width: 58, height: 58)
                                            .overlay(ProgressView().controlSize(.mini))
                                    }
                                    if item.source.rawURL != nil {
                                        Text("RAW")
                                            .font(.system(size: 7, weight: .bold))
                                            .padding(.horizontal, 3)
                                            .padding(.vertical, 1)
                                            .background(Color.blue.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
                                            .foregroundStyle(.white)
                                            .padding(3)
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(isCurrent ? Color.accentColor : Color.white.opacity(0.15), lineWidth: isCurrent ? 2.5 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .id(item.id)
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .onChange(of: model.currentFilmstripIndex) { _, newIdx in
                    if newIdx >= 0, newIdx < model.filmstrip.count {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            proxy.scrollTo(model.filmstrip[newIdx].id, anchor: .center)
                        }
                    }
                }
            }

            Text("\(model.currentFilmstripIndex + 1) / \(model.filmstrip.count)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize()
                .padding(.trailing, 6)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(height: 76)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
    }
}

// MARK: - Multi-Format Export Sheet

struct ExportOptionsSheet: View {
    @ObservedObject var model: DuckDevelopModel
    @Environment(\.dismiss) private var dismiss

    private func subtitle(for fmt: ExportFormat) -> String {
        switch fmt {
        case .jpeg: return "Universal • Small file"
        case .tiff: return "Lossless 16-bit • Print"
        case .png: return "Lossless 8-bit • Web"
        case .jxl: return "Next-gen • High efficiency"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "square.and.arrow.up.circle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export Developed Photo")
                        .font(.headline)
                    Text(model.pairedSource?.baseName ?? "Untitled")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("FORMAT")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(ExportFormat.allCases) { fmt in
                        let selected = model.exportFormat == fmt
                        Button {
                            model.exportFormat = fmt
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(fmt.rawValue)
                                        .font(.system(size: 12, weight: .semibold))
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text(subtitle(for: fmt))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                selected ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.12), lineWidth: selected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if model.exportFormat == .jpeg || model.exportFormat == .jxl {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("QUALITY")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(model.exportQuality))%")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    }
                    Slider(value: $model.exportQuality, in: 50...100, step: 1)
                }
                .padding(10)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Divider().opacity(0.3)

            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Spacer()

                if model.filmstrip.count > 1 {
                    Button("Export All (\(model.filmstrip.count))…") {
                        let fmt = model.exportFormat
                        let q = UInt8(model.exportQuality)
                        dismiss()
                        model.exportAllFilmstrip(format: fmt, quality: q)
                    }
                    .buttonStyle(.bordered)
                }

                Button("Export Current…") {
                    let fmt = model.exportFormat
                    let q = UInt8(model.exportQuality)
                    dismiss()
                    model.exportCurrent(format: fmt, quality: q)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}

// MARK: - Core Parameter Slider Row (reused by EditsPanelView)

struct ControlSliderRow: View {
    let control: Control
    let onChange: (Float, Bool) -> Void
    let onReset: () -> Void

    @State private var dragPos: Float?

    var body: some View {
        let pos = dragPos ?? sliderPosition(control: control, value: control.value)
        VStack(spacing: 2) {
            HStack {
                Text(control.label)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.9))
                Spacer()
                Text(control.text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { onReset() }

            Slider(
                value: Binding(
                    get: { Double(pos) },
                    set: { v in
                        let f = Float(v)
                        dragPos = f
                        onChange(sliderValue(control: control, position: f), true)
                    }
                ),
                in: 0...1,
                onEditingChanged: { editing in
                    if !editing {
                        let finalPos = dragPos ?? pos
                        dragPos = nil
                        onChange(sliderValue(control: control, position: finalPos), false)
                    }
                }
            )
            .controlSize(.mini)
        }
    }
}
