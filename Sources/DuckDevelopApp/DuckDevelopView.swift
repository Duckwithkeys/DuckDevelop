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
    @State private var scrollMonitor: Any?
    @State private var hoveredStar: Int? = nil

    var body: some View {
        HStack(spacing: 0) {
            // Left: Photo Canvas + Floating Liquid Glass Top Toolbar + Filmstrip
            ZStack {
                Color(red: 0.145, green: 0.145, blue: 0.152)
                    .ignoresSafeArea()

                photoCanvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 56)

                // Floating Liquid Glass Top Toolbar (stops cleanly at the sidebar divider!)
                VStack {
                    liquidGlassToolbar
                        .padding(.leading, 82) // room for macOS traffic lights
                        .padding(.trailing, 16)
                        .padding(.top, 8)
                    Spacer()
                }
                .ignoresSafeArea(edges: .top)

                // Floating Liquid Glass Filmstrip (centered inside canvas pane)
                if model.filmstrip.count > 1 {
                    VStack {
                        Spacer()
                        filmstripBar
                            .padding(.horizontal, 14)
                            .padding(.bottom, 12)
                    }
                }

                // Transient Status Toast (below floating toolbar)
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
                        .duckGlassCapsule()
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                        .padding(.top, 56)
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Right: Full-Height Continuous Liquid Glass Sidebar (goes all the way to y = 0!)
            if model.showInspector && model.pairedSource != nil {
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 1)
                        .ignoresSafeArea()

                    inspectorPanel
                        .frame(width: 340)
                        .frame(maxHeight: .infinity)
                        .ignoresSafeArea()
                }
                .transition(.move(edge: .trailing))
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.88), value: model.showInspector)
        .ignoresSafeArea(edges: .top)
        .frame(minWidth: 1120, minHeight: 700)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.return) {
            if model.activeTab == .crop {
                model.commitCropAndReturn()
                return .handled
            }
            return .ignored
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "\\")) { _ in
            if model.pairedSource != nil {
                model.cycleBeforeAfter()
                return .handled
            }
            return .ignored
        }
        .onExitCommand {
            if model.isWBEyedropperActive {
                model.isWBEyedropperActive = false
            } else if model.isPointColorPickerActive {
                model.isPointColorPickerActive = false
            } else if model.isColorRangePickerActive {
                model.isColorRangePickerActive = false
            } else if model.isMixerTATActive {
                model.isMixerTATActive = false
            } else if model.activeTab == .crop {
                model.cancelCropAndReturn()
            }
        }
        .sheet(isPresented: $model.showExportSheet) {
            ExportOptionsSheet(model: model)
        }
        .sheet(isPresented: $model.showMergeSheet) {
            MergeSheetView(model: model)
        }
        .sheet(isPresented: $model.showExtensionsSheet) {
            ExtensionsSheetView()
        }
        .onAppear {
            guard scrollMonitor == nil else { return }
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                guard model.pairedSource != nil, model.zoomScale > 1.01 else { return event }
                guard let win = event.window else { return event }
                // Let the floating inspector panel scroll normally!
                let inspectorWidth: CGFloat = model.showInspector ? 360 : 0
                if event.locationInWindow.x >= win.contentLayoutRect.width - inspectorWidth {
                    return event
                }
                // Let the bottom filmstrip scroll normally when open
                if model.filmstrip.count > 1 && event.locationInWindow.y <= 96 {
                    return event
                }
                let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1.0 : 12.0
                model.panOffset = CGSize(
                    width: model.panOffset.width + event.scrollingDeltaX * scale,
                    height: model.panOffset.height + event.scrollingDeltaY * scale
                )
                return nil
            }
        }
        .onDisappear {
            if let monitor = scrollMonitor {
                NSEvent.removeMonitor(monitor)
                scrollMonitor = nil
            }
        }
    }

    // MARK: - Floating Liquid Glass Toolbar (Stops Cleanly at Sidebar Divider!)

    private var liquidGlassToolbar: some View {
        HStack(spacing: 10) {
            // Leading Capsule: Open, Done, Filename, RAW/JPEG, Flags & Stars
            HStack(spacing: 8) {
                Button { model.openPhotoPanel() } label: {
                    Image(systemName: "folder.badge.plus")
                        .font(.system(size: 14.5, weight: .medium))
                }
                .buttonStyle(ToolbarHoverButtonStyle())
                .help("Open Photos or Folder (⌘O)")

                if model.pairedSource != nil {
                    Button { model.closeAllPhotos() } label: {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 14.5, weight: .medium))
                    }
                    .buttonStyle(ToolbarHoverButtonStyle())
                    .help("Save edits, close all photos, and return to start")

                    if let src = model.pairedSource {
                        Text(src.baseName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 150, alignment: .leading)

                        if src.hasBoth {
                            HStack(spacing: 2) {
                                sourcePill("RAW", isActive: src.active == .raw, color: .blue) {
                                    model.switchSourceKind(.raw)
                                }
                                sourcePill(src.renderedLabel, isActive: src.active == .jpeg, color: .green) {
                                    model.switchSourceKind(.jpeg)
                                }
                            }
                            .padding(2)
                            .background(.black.opacity(0.28), in: Capsule())
                        } else if src.rawURL != nil {
                            Text("RAW")
                                .font(.system(size: 9, weight: .bold))
                                .fixedSize()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.28), in: Capsule())
                                .foregroundStyle(Color.blue)
                        } else if src.jpegURL != nil {
                            Text(src.renderedLabel)
                                .font(.system(size: 9, weight: .bold))
                                .fixedSize()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.28), in: Capsule())
                                .foregroundStyle(Color.green)
                        }
                    }

                    flagsAndStarsBar
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 38)
            .duckGlassCapsule(interactive: true)

            Spacer(minLength: 8)

            // Center Capsule: Logarithmic Zoom + Fit
            if model.pairedSource != nil {
                HStack(spacing: 8) {
                    Image(systemName: "minus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { log2(Double(model.zoomScale)) },
                            set: { model.zoomScale = CGFloat(pow(2.0, $0)) }
                        ),
                        in: -1...4
                    )
                    .frame(width: 96)
                    .controlSize(.small)
                    Image(systemName: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            model.zoomScale = 1.0
                            model.panOffset = .zero
                        }
                    } label: {
                        Text(abs(model.zoomScale - 1.0) <= 0.02 ? "Fit" : "\(Int((model.zoomScale * 100).rounded()))%")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .frame(height: 38)
                .duckGlassCapsule()
            }

            Spacer(minLength: 8)

            // Trailing Capsule: Inspector Tabs, Before/After, More Menu & Export
            if model.pairedSource != nil {
                HStack(spacing: 13) {
                    ForEach(DevelopInspectorTab.allCases) { tab in
                        let isSelected = model.activeTab == tab && model.showInspector
                        Button {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                                if model.activeTab == tab && model.showInspector {
                                    model.showInspector = false
                                } else {
                                    model.showInspector = true
                                    model.enterTab(tab)
                                }
                            }
                        } label: {
                            Image(systemName: tab.icon)
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        }
                        .buttonStyle(ToolbarHoverButtonStyle(isSelected: isSelected))
                        .help(tab.rawValue)
                    }

                    Menu {
                        Button("Toggle Before / After (\\)") { model.cycleBeforeAfter() }
                        Divider()
                        Button("Copy After → Before") { model.beforeAfterTransfer(mode: 1) }
                        Button("Copy Before → After") { model.beforeAfterTransfer(mode: 0) }
                        Button("Swap Before & After") { model.beforeAfterTransfer(mode: 2) }
                        Divider()
                        Button("Reset Before to Original") { model.resetBeforeToOriginal() }
                    } label: {
                        Image(systemName: model.beforeAfterMode == .split ? "square.split.2x1.fill" : "square.split.2x1")
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundStyle(model.beforeAfterMode != .off ? Color.accentColor : .primary)
                    } primaryAction: {
                        model.cycleBeforeAfter()
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Before / After (\\) — \(model.beforeAfterMode.rawValue)")

                    Menu {
                        Button("Undo (⌘Z)") { model.undo() }
                            .disabled(model.pairedSource == nil)
                        Button("Redo (⇧⌘Z)") { model.redo() }
                            .disabled(model.pairedSource == nil)
                        Divider()
                        Button("Merge to HDR…") {
                            model.mergeMode = 0
                            model.showMergeSheet = true
                        }
                        .disabled(model.filmstrip.compactMap(\.source.rawURL).count < 2)
                        Button("Merge to Panorama…") {
                            model.mergeMode = 1
                            model.showMergeSheet = true
                        }
                        .disabled(model.filmstrip.compactMap(\.source.rawURL).count < 2)
                        Button("Plugins…") {
                            model.showExtensionsSheet = true
                        }
                        Divider()
                        Button("Save Recipe (⌘S)") { model.saveRecipe() }
                        Button("Revert to Original", role: .destructive) { model.resetAll() }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 14.5, weight: .medium))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("More Actions")

                    Button { model.exportPhotoPanel() } label: {
                        Text("Export")
                            .font(.system(size: 12, weight: .semibold))
                            .fixedSize()
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.accentColor, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isExporting)
                    .help("Export Developed Photo (⇧⌘E)")
                }
                .padding(.horizontal, 14)
                .frame(height: 38)
                .duckGlassCapsule(interactive: true)
            }
        }
    }

    // Keep unused nativeToolbar removed — replaced by floating Liquid Glass toolbar above.
    @ToolbarContentBuilder
    private var nativeToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button {
                model.openPhotoPanel()
            } label: {
                Label("Open", systemImage: "folder.badge.plus")
            }
            .help("Open Photos or Folder (⌘O)")

            if model.pairedSource != nil {
                Button {
                    model.closeAllPhotos()
                } label: {
                    Label("Done", systemImage: "checkmark.circle")
                }
                .help("Save edits, close all photos, and return to start")
            }

            if let src = model.pairedSource {
                HStack(spacing: 6) {
                    Text(src.baseName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 160, alignment: .leading)

                    if src.hasBoth {
                        HStack(spacing: 2) {
                            sourcePill("RAW", isActive: src.active == .raw, color: .blue) {
                                model.switchSourceKind(.raw)
                            }
                            sourcePill(src.renderedLabel, isActive: src.active == .jpeg, color: .green) {
                                model.switchSourceKind(.jpeg)
                            }
                        }
                        .padding(2)
                        .background(.black.opacity(0.25), in: Capsule())
                    } else if src.rawURL != nil {
                        Text("RAW")
                            .font(.system(size: 9, weight: .bold))
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.28), in: Capsule())
                            .foregroundStyle(Color.blue)
                    } else if src.jpegURL != nil {
                        Text(src.renderedLabel)
                            .font(.system(size: 9, weight: .bold))
                            .fixedSize()
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.28), in: Capsule())
                            .foregroundStyle(Color.green)
                    }
                }
                .padding(.horizontal, 4)

                flagsAndStarsBar
                    .padding(.horizontal, 4)
            }
        }

        ToolbarItem(placement: .principal) {
            if model.pairedSource != nil {
                HStack(spacing: 5) {
                    Image(systemName: "minus")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: Binding(
                            get: { log2(Double(model.zoomScale)) },
                            set: { model.zoomScale = CGFloat(pow(2.0, $0)) }
                        ),
                        in: -1...4
                    )
                    .frame(width: 84)
                    .controlSize(.mini)
                    Image(systemName: "plus")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) {
                            model.zoomScale = 1.0
                            model.panOffset = .zero
                        }
                    } label: {
                        Text(abs(model.zoomScale - 1.0) <= 0.02 ? "Fit" : "\(Int((model.zoomScale * 100).rounded()))%")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .duckGlassCapsule()
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if model.pairedSource != nil {
                ForEach(DevelopInspectorTab.allCases) { tab in
                    let isSelected = model.activeTab == tab && model.showInspector
                    Button {
                        if model.activeTab == tab && model.showInspector {
                            withAnimation(.easeInOut(duration: 0.16)) { model.showInspector = false }
                        } else {
                            model.showInspector = true
                            model.enterTab(tab)
                        }
                    } label: {
                        Image(systemName: tab.icon)
                            .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    }
                    .help(tab.rawValue)
                }

                Menu {
                    Button("Toggle Before / After (\\)") { model.cycleBeforeAfter() }
                    Divider()
                    Button("Copy After → Before") { model.beforeAfterTransfer(mode: 1) }
                    Button("Copy Before → After") { model.beforeAfterTransfer(mode: 0) }
                    Button("Swap Before & After") { model.beforeAfterTransfer(mode: 2) }
                    Divider()
                    Button("Reset Before to Original") { model.resetBeforeToOriginal() }
                } label: {
                    Image(systemName: model.beforeAfterMode == .split ? "square.split.2x1.fill" : "square.split.2x1")
                        .foregroundStyle(model.beforeAfterMode != .off ? Color.accentColor : .primary)
                } primaryAction: {
                    model.cycleBeforeAfter()
                }
                .help("Before / After (\\) — \(model.beforeAfterMode.rawValue)")

                Menu {
                    Button("Undo (⌘Z)") { model.undo() }
                        .disabled(model.pairedSource == nil)
                    Button("Redo (⇧⌘Z)") { model.redo() }
                        .disabled(model.pairedSource == nil)
                    Divider()
                    Button("Merge to HDR…") {
                        model.mergeMode = 0
                        model.showMergeSheet = true
                    }
                    .disabled(model.filmstrip.compactMap(\.source.rawURL).count < 2)
                    Button("Merge to Panorama…") {
                        model.mergeMode = 1
                        model.showMergeSheet = true
                    }
                    .disabled(model.filmstrip.compactMap(\.source.rawURL).count < 2)
                    Button("Plugins…") {
                        model.showExtensionsSheet = true
                    }
                    Divider()
                    Button("Save Recipe (⌘S)") { model.saveRecipe() }
                    Button("Revert to Original", role: .destructive) { model.resetAll() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .help("More Actions")

                Button { model.exportPhotoPanel() } label: {
                    Text("Export")
                        .font(.system(size: 11, weight: .semibold))
                        .fixedSize()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.accentColor, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(model.isExporting)
                .help("Export Developed Photo (⇧⌘E)")
            }
        }
    }

    private var flagsAndStarsBar: some View {
        HStack(spacing: 4) {
            // Exact match to DuckSort: Pick = flag.fill (red), Reject = flag.slash.fill (amber/warning)
            Button { model.setFlag(.picked) } label: {
                Image(systemName: model.flag == .picked ? "flag.fill" : "flag")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(model.flag == .picked ? Color.red : .secondary)
            }
            .buttonStyle(FlagHoverButtonStyle(isActive: model.flag == .picked, activeColor: .red))
            .help("Pick Flag")

            Button { model.setFlag(.rejected) } label: {
                Image(systemName: model.flag == .rejected ? "flag.slash.fill" : "flag.slash")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(model.flag == .rejected ? Color.orange : .secondary)
            }
            .buttonStyle(FlagHoverButtonStyle(isActive: model.flag == .rejected, activeColor: .orange))
            .help("Reject Flag")

            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { star in
                    let effective = hoveredStar ?? model.rating
                    let isFilled = star <= effective
                    let isPreview = hoveredStar != nil && star <= (hoveredStar ?? 0)
                    Button { model.setRating(star) } label: {
                        Image(systemName: isFilled ? "star.fill" : "star")
                            .font(.system(size: 11.5))
                            .foregroundStyle(
                                isPreview
                                    ? Color.yellow.opacity(0.95)
                                    : (star <= model.rating ? Color.yellow : .secondary.opacity(0.6))
                            )
                            .scaleEffect(isPreview ? 1.12 : 1.0)
                            .animation(.easeOut(duration: 0.10), value: hoveredStar)
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredStar = hovering ? star : (hoveredStar == star ? nil : hoveredStar)
                    }
                    .help("Rate \(star) star\(star == 1 ? "" : "s")")
                }
            }
            .padding(.leading, 4)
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
            let availWidth = max(1, geo.size.width)
            let bottomInset: CGFloat = model.filmstrip.count > 1 ? 96 : 16
            let availRect = CGRect(x: 0, y: 8, width: availWidth, height: max(1, geo.size.height - bottomInset))

            ZStack {
                if let img = model.previewImage {
                    let imgRect = fittedRect(for: img.size, inside: availRect, zoom: model.zoomScale, pan: model.panOffset)
                    let canPan = model.zoomScale > 1.01
                        && !model.isWBEyedropperActive
                        && !model.isPointColorPickerActive
                        && !model.isColorRangePickerActive
                        && !model.isMixerTATActive
                        && !(model.showInspector && (model.activeTab == .crop || model.activeTab == .masks))

                    Group {
                        if let buf = model.previewBuffer {
                            MetalPreviewView(buffer: buf, nearestNeighbor: model.zoomScale >= 4)
                                .allowsHitTesting(false)
                        } else {
                            Image(nsImage: img)
                                .resizable()
                                .interpolation(model.zoomScale >= 4 ? .none : .high)
                                .allowsHitTesting(false)
                        }
                    }
                    .frame(width: imgRect.width, height: imgRect.height)
                    .position(x: imgRect.midX, y: imgRect.midY)

                    // Transparent SwiftUI gesture layer ABOVE MTKView (only intercepts when panning is allowed, never blocks Crop or Masks!)
                    if canPan {
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: availRect.width, height: availRect.height)
                            .position(x: availRect.midX, y: availRect.midY)
                            .onTapGesture(count: 2) {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    model.zoomScale = 1.0
                                    model.panOffset = .zero
                                }
                            }
                            .gesture(
                                DragGesture(minimumDistance: 2)
                                    .onChanged { val in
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
                                        let next = min(16.0, max(0.5, base * val))
                                        model.zoomScale = next
                                        if next <= 1.01 { model.panOffset = .zero }
                                    }
                                    .onEnded { _ in
                                        pinchStartZoom = nil
                                    }
                            )
                    } else if !(model.showInspector && (model.activeTab == .crop || model.activeTab == .masks)) {
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: availRect.width, height: availRect.height)
                            .position(x: availRect.midX, y: availRect.midY)
                            .onTapGesture(count: 2) {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    model.zoomScale = abs(model.zoomScale - 1.0) > 0.05 ? 1.0 : 2.5
                                    model.panOffset = .zero
                                }
                            }
                            .simultaneousGesture(
                                MagnificationGesture()
                                    .onChanged { val in
                                        if pinchStartZoom == nil { pinchStartZoom = model.zoomScale }
                                        let base = pinchStartZoom ?? 1.0
                                        let next = min(16.0, max(0.5, base * val))
                                        model.zoomScale = next
                                        if next <= 1.01 { model.panOffset = .zero }
                                    }
                                    .onEnded { _ in
                                        pinchStartZoom = nil
                                    }
                            )
                    }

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

                    // Before / After overlay (Full Before or Split Compare divider)
                    if model.beforeAfterMode == .before, let before = model.beforeImage {
                        Image(nsImage: before)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: imgRect.width, height: imgRect.height)
                            .position(x: imgRect.midX, y: imgRect.midY)
                            .allowsHitTesting(false)
                            .overlay(alignment: .topLeading) {
                                Text("Before")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(Color.black.opacity(0.68), in: Capsule())
                                    .position(x: imgRect.minX + 36, y: imgRect.minY + 22)
                                    .allowsHitTesting(false)
                            }
                    } else if model.beforeAfterMode == .split, let before = model.beforeImage {
                        let splitX = imgRect.minX + imgRect.width * model.beforeAfterSplit
                        Image(nsImage: before)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: imgRect.width, height: imgRect.height)
                            .position(x: imgRect.midX, y: imgRect.midY)
                            .mask(alignment: .leading) {
                                Rectangle()
                                    .frame(width: max(0, imgRect.width * model.beforeAfterSplit), height: imgRect.height)
                                    .position(x: imgRect.minX + (imgRect.width * model.beforeAfterSplit) / 2, y: imgRect.midY)
                            }
                            .allowsHitTesting(false)

                        // Draggable split divider line & handle
                        ZStack {
                            Rectangle()
                                .fill(Color.white.opacity(0.92))
                                .frame(width: 2, height: imgRect.height)
                            Circle()
                                .fill(Color.black.opacity(0.75))
                                .frame(width: 28, height: 28)
                                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                .overlay(
                                    Image(systemName: "arrow.left.and.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                )
                        }
                        .position(x: splitX, y: imgRect.midY)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    let f = (val.location.x - imgRect.minX) / max(1, imgRect.width)
                                    model.beforeAfterSplit = min(0.98, max(0.02, f))
                                }
                        )

                        Text("Before")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.68), in: Capsule())
                            .position(x: imgRect.minX + 34, y: imgRect.minY + 20)
                            .allowsHitTesting(false)

                        Text("After")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.68), in: Capsule())
                            .position(x: imgRect.maxX - 30, y: imgRect.minY + 20)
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
            HStack(spacing: 10) {
                Button {
                    model.openFolderPanel()
                } label: {
                    Label("Open Folder…", systemImage: "folder.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    model.openPhotoPanel()
                } label: {
                    Label("Open Photos…", systemImage: "photo.on.rectangle")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Floating Inspector (No Duplicate Header Above It!)

    private var inspectorPanel: some View {
        VStack(spacing: 0) {
            // Pinned Inspector Section Header (exact match to DuckSort continuous sidebar)
            HStack(spacing: 6) {
                Image(systemName: model.activeTab.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(model.activeTab.rawValue.uppercased())
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.6)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.25)

            // Scrollable Tab Content (strictly clipped inside the sidebar)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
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
                .padding(14)
            }
            .clipped()

            Divider().opacity(0.25)

            // Bottom Reset bar
            HStack(spacing: 8) {
                Button {
                    model.resetAll()
                } label: {
                    Text("Reset All Edits")
                        .font(.system(size: 11, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(.white.opacity(0.09), lineWidth: 0.6)
                        )
                }
                .buttonStyle(.plain)
                .help("Reset All Edits")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(.regularMaterial)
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
                                ZStack {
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

                                    let hasEdit = (item.source.recipeSidecarURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
                                        || (isCurrent && (model.history?.unsaved ?? false))
                                    if hasEdit {
                                        Circle()
                                            .fill(Color(red: 1.0, green: 0.72, blue: 0.22))
                                            .frame(width: 16, height: 16)
                                            .overlay(
                                                Image(systemName: "wand.and.stars")
                                                    .font(.system(size: 8.5, weight: .bold))
                                                    .foregroundStyle(.white)
                                            )
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                                            .padding(3)
                                    }

                                    if item.source.rawURL != nil {
                                        Text("RAW")
                                            .font(.system(size: 7, weight: .bold))
                                            .padding(.horizontal, 3)
                                            .padding(.vertical, 1)
                                            .background(Color.blue.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                                            .padding(3)
                                    } else if item.source.jpegURL != nil {
                                        Text(item.source.renderedLabel)
                                            .font(.system(size: 7, weight: .bold))
                                            .padding(.horizontal, 3)
                                            .padding(.vertical, 1)
                                            .background(Color.green.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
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
        .duckGlassPanel(cornerRadius: 16)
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
                            .padding(14)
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
                .padding(14)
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

// MARK: - DuckSort-style Hover & Press Highlight Button Styles

struct ToolbarHoverButtonStyle: ButtonStyle {
    var isSelected: Bool = false
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 28, height: 28)
            .background(
                Circle().fill(
                    configuration.isPressed
                        ? Color.white.opacity(0.22)
                        : (isHovered ? Color.white.opacity(0.13) : (isSelected ? Color.accentColor.opacity(0.16) : Color.clear))
                )
            )
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.10), value: isHovered)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

struct FlagHoverButtonStyle: ButtonStyle {
    let isActive: Bool
    let activeColor: Color
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 24, height: 24)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(
                    configuration.isPressed
                        ? Color.white.opacity(0.22)
                        : (isHovered ? activeColor.opacity(0.18) : (isActive ? Color.white.opacity(0.14) : Color.white.opacity(0.06)))
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(isHovered ? activeColor.opacity(0.55) : Color.white.opacity(0.10), lineWidth: 0.8)
            )
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.10), value: isHovered)
            .onHover { isHovered = $0 }
    }
}
