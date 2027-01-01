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
import DuckDevelopCore
import SwiftUI
import UniformTypeIdentifiers

struct DuckDevelopView: View {
    @Bindable var model: DuckDevelopModel

    @State private var panStartOffset: CGSize?
    @State private var isActivelyPanning = false
    @State private var isDropTargeted = false
    @State private var scrollMonitor: Any?
    @State private var keyMonitor: Any?
    @State private var keyUpMonitor: Any?
    @State private var magnifyMonitor: Any?
    @State private var canvasSizeBox = CanvasSizeBox()
    @State private var hostWindowBox = WeakWindowBox()
    @State private var hoveredStar: Int? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var panelAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.88)
    }

    var body: some View {
        ZStack {
            // Single continuous color-neutral darkroom surface from traffic lights to bottom edge (zero top-bar seam!)
            DuckTheme.canvasBackground
                .ignoresSafeArea()

            HStack(spacing: 0) {
                GeometryReader { canvasGeo in
                    ZStack {
                        photoCanvas
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            .contextMenu {
                                if let url = model.pairedSource?.activeURL {
                                    Button {
                                        model.copyAdjustments()
                                    } label: {
                                        Label("Copy Adjustments", systemImage: "doc.on.doc")
                                    }
                                    Button {
                                        model.pasteAdjustments()
                                    } label: {
                                        Label("Paste Adjustments", systemImage: "doc.on.clipboard")
                                    }
                                    .disabled(!model.hasCopiedAdjustments)
                                    Divider()
                                    Button {
                                        model.revealInDuckSort(url: url)
                                    } label: {
                                        Label("Reveal in DuckSort", systemImage: "square.grid.2x2")
                                    }
                                    Button {
                                        model.revealInFinder(url: url)
                                    } label: {
                                        Label("Reveal in Finder", systemImage: "folder")
                                    }
                                }
                            }

                        // Floating Liquid Glass Filmstrip (restored 58×58 RAW/JPEG tile bar centered inside canvas pane)
                        if model.filmstrip.count > 1 {
                            VStack {
                                Spacer()
                                if model.showFilmstrip {
                                    filmstripBar
                                        .padding(.horizontal, 14)
                                        .padding(.bottom, 12)
                                } else {
                                    Button {
                                        withAnimation(panelAnimation) {
                                            model.showFilmstrip = true
                                        }
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "photo.stack")
                                                .font(.system(size: 11, weight: .semibold))
                                            Text("\(model.currentFilmstripIndex + 1) / \(model.filmstrip.count)")
                                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                            Image(systemName: "chevron.up")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .duckGlassCapsule(interactive: true)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Show Filmstrip (F)")
                                    .accessibilityLabel("Show Filmstrip")
                                    .padding(.bottom, 10)
                                }
                            }
                        }

                        // Persistent DuckSort Export Banner (when a photo is open) + Transient Status Toast
                        VStack(spacing: 8) {
                            DuckSortExportBannerHostView(model: model)
                            StatusToastHostView(model: model)
                        }
                        .padding(.top, 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if model.showInspector && model.pairedSource != nil {
                    inspectorPanel
                        .frame(width: 336)
                        .frame(maxHeight: .infinity)
                        .padding(.trailing, 10)
                        .padding(.bottom, 10)
                        .padding(.top, 4)
                }
            }
        }
        .background(
            DarkroomWindowConfigurator { win in
                hostWindowBox.window = win
            }
        )
        .onChange(of: model.activeTab) { oldTab, newTab in
            model.handleTabTransition(from: oldTab, to: newTab)
        }
        .transaction { $0.animation = nil }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: 1260, minHeight: 740)
        .navigationTitle("")
        .toolbar {
            nativeLiquidGlassToolbar
        }
        .toolbarBackground(
            reduceTransparency ? Visibility.visible : Visibility.hidden,
            for: .windowToolbar
        )
        .overlay {
            if isDropTargeted {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(10)
                    HStack(spacing: 10) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text("Drop RAWs, JPEGs, or Folder to Develop")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .duckGlassCapsule()
                }
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedFileProviders(providers)
        }
        .onExitCommand {
            _ = cancelActiveOverlayOrTool()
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
        .sheet(isPresented: $model.showLicensesSheet) {
            OpenSourceLicensesSheet()
        }
        .onAppear {
            // Stop dragging/pinching inside the canvas from moving the entire window
            DispatchQueue.main.async {
                if let win = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.canBecomeMain }) {
                    hostWindowBox.window = win
                    win.isMovableByWindowBackground = false
                    win.titleVisibility = .hidden
                }
            }
            if magnifyMonitor == nil {
                magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { event in
                    guard model.pairedSource != nil else { return event }
                    guard let win = event.window, isWorkspaceEventWindow(win) else { return event }
                    // Ignore pinch gestures over the right inspector sidebar
                    let inspectorWidth: CGFloat = model.showInspector ? 348 : 0
                    if event.locationInWindow.x >= win.contentLayoutRect.width - inspectorWidth {
                        return event
                    }
                    // Smooth incremental zoom anchored at the cursor position
                    let next = min(16.0, max(0.5, model.zoomScale * (1.0 + event.magnification)))
                    applyZoomAroundCursor(next: next, event: event, window: win)
                    return nil
                }
            }
            guard scrollMonitor == nil else { return }
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
                guard model.pairedSource != nil else { return event }
                guard let win = event.window, isWorkspaceEventWindow(win) else { return event }
                // Let the right inspector panel scroll normally!
                let inspectorWidth: CGFloat = model.showInspector ? 348 : 0
                if event.locationInWindow.x >= win.contentLayoutRect.width - inspectorWidth {
                    return event
                }
                // Let the bottom filmstrip scroll normally when open
                if model.filmstrip.count > 1 && model.showFilmstrip && event.locationInWindow.y <= 96 {
                    return event
                }
                // Normal mouse wheel (non-precise deltas) zooms smoothly around the cursor
                if !event.hasPreciseScrollingDeltas {
                    guard abs(event.scrollingDeltaY) > 0.01 else { return nil }
                    let factor = pow(1.12, event.scrollingDeltaY)
                    let next = min(16.0, max(0.5, model.zoomScale * factor))
                    applyZoomAroundCursor(next: next, event: event, window: win)
                    return nil
                }
                // Trackpad two-finger scroll pans smoothly when zoomed in
                guard model.zoomScale > 1.01 else { return event }
                let rawPan = CGSize(
                    width: model.panOffset.width + event.scrollingDeltaX,
                    height: model.panOffset.height + event.scrollingDeltaY
                )
                model.panOffset = clampedPanOffset(rawPan, zoom: model.zoomScale, window: win)
                return nil
            }
            if keyMonitor == nil {
                keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    // Only handle shortcuts for the main photo workspace window when no sheet is open
                    guard let win = event.window, isWorkspaceEventWindow(win) else { return event }
                    // Never hijack keys while typing in a text field/editor
                    if win.firstResponder is NSText { return event }
                    // Arrow keys include .numericPad / .function flags on macOS — only ignore real shortcut modifiers
                    let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                    guard mods.isEmpty else { return event }
                    switch event.keyCode {
                    case 53: // Escape — cancel any active picker, overlay, or crop mode
                        if cancelActiveOverlayOrTool() {
                            return nil
                        }
                        return event
                    case 13: // W — Toggle White Balance Eyedropper
                        if model.pairedSource != nil {
                            let next = !model.isWBEyedropperActive
                            model.isColorRangePickerActive = false
                            model.isPointColorPickerActive = false
                            model.isMixerTATActive = false
                            model.isCurveTATActive = false
                            model.curveHoverLuma = nil
                            model.isWBEyedropperActive = next
                            return nil
                        }
                        return event
                    case 49: // Space — universal hold-to-pan across ALL tabs when zoomed in
                        if model.pairedSource != nil && model.zoomScale > 1.01 {
                            if !model.isSpacePanning {
                                model.isSpacePanning = true
                            }
                            return nil
                        }
                        return event
                    case 31: // O — Toggle Mask Overlay
                        if model.pairedSource != nil && model.activeTab == .masks {
                            model.showMaskOverlay.toggle()
                            return nil
                        }
                        return event
                    case 33: // [ — Shrink Active Brush Radius (Masks, Cleanup, Clone, Skin Smooth)
                        if model.pairedSource != nil && (model.activeTab == .masks || model.activeTab == .repair) {
                            model.adjustActiveBrushSize(grow: false)
                            return nil
                        }
                        return event
                    case 30: // ] — Grow Active Brush Radius (Masks, Cleanup, Clone, Skin Smooth)
                        if model.pairedSource != nil && (model.activeTab == .masks || model.activeTab == .repair) {
                            model.adjustActiveBrushSize(grow: true)
                            return nil
                        }
                        return event
                    case 38: // J — Toggle Shadow & Highlight Clipping Warnings
                        if model.pairedSource != nil {
                            model.toggleClippingWarnings()
                            return nil
                        }
                        return event
                    case 3: // F — Show / Hide Filmstrip
                        if model.filmstrip.count > 1 {
                            withAnimation(panelAnimation) {
                                model.showFilmstrip.toggle()
                            }
                            return nil
                        }
                        return event
                    case 36: // Return
                        if model.activeTab == .crop {
                            model.commitCropAndReturn()
                            return nil
                        }
                        return event
                    case 42: // Backslash
                        if model.pairedSource != nil {
                            model.cycleBeforeAfter()
                            return nil
                        }
                        return event
                    case 123: // Left arrow
                        if model.filmstrip.count > 1 {
                            model.selectPreviousPhoto()
                            return nil
                        }
                        return event
                    case 124: // Right arrow
                        if model.filmstrip.count > 1 {
                            model.selectNextPhoto()
                            return nil
                        }
                        return event
                    case 35: // P — Pick Flag
                        if model.pairedSource != nil {
                            model.setFlag(.picked)
                            return nil
                        }
                        return event
                    case 7: // X — Reject Flag
                        if model.pairedSource != nil {
                            model.setFlag(.rejected)
                            return nil
                        }
                        return event
                    case 32: // U — Unflag
                        if model.pairedSource != nil {
                            model.setFlag(.none)
                            return nil
                        }
                        return event
                    case 5: // G — Reveal in DuckSort
                        if model.pairedSource != nil {
                            model.revealInDuckSort()
                            return nil
                        }
                        return event
                    case 29: // 0 — Clear rating
                        if model.pairedSource != nil { model.setRating(0); return nil }
                        return event
                    case 18: // 1
                        if model.pairedSource != nil { model.setRating(1); return nil }
                        return event
                    case 19: // 2
                        if model.pairedSource != nil { model.setRating(2); return nil }
                        return event
                    case 20: // 3
                        if model.pairedSource != nil { model.setRating(3); return nil }
                        return event
                    case 21: // 4
                        if model.pairedSource != nil { model.setRating(4); return nil }
                        return event
                    case 23: // 5
                        if model.pairedSource != nil { model.setRating(5); return nil }
                        return event
                    default:
                        return event
                    }
                }
            }
            if keyUpMonitor == nil {
                keyUpMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { event in
                    guard let win = event.window, isWorkspaceEventWindow(win) else { return event }
                    if event.keyCode == 49 && model.isSpacePanning {
                        model.isSpacePanning = false
                        return nil
                    }
                    return event
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            model.isSpacePanning = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            model.isSpacePanning = false
        }
        .onDisappear {
            model.isSpacePanning = false
            if let monitor = scrollMonitor {
                NSEvent.removeMonitor(monitor)
                scrollMonitor = nil
            }
            if let monitor = keyMonitor {
                NSEvent.removeMonitor(monitor)
                keyMonitor = nil
            }
            if let monitor = keyUpMonitor {
                NSEvent.removeMonitor(monitor)
                keyUpMonitor = nil
            }
            if let monitor = magnifyMonitor {
                NSEvent.removeMonitor(monitor)
                magnifyMonitor = nil
            }
        }
    }

    private func isWorkspaceEventWindow(_ win: NSWindow) -> Bool {
        if let host = hostWindowBox.window {
            return win === host && host.attachedSheet == nil
        }
        return win.canBecomeMain && win.attachedSheet == nil
    }

    private func cancelActiveOverlayOrTool() -> Bool {
        if model.isObjectSelectActive {
            model.cancelObjectSelectMask()
            return true
        } else if model.isDepthRangePreviewActive {
            model.endDepthRangePreview()
            return true
        } else if model.isDepthFocusPickerActive {
            model.isDepthFocusPickerActive = false
            return true
        } else if model.isGuidedPerspectiveActive {
            model.isGuidedPerspectiveActive = false
            model.perspectiveGuides = []
            return true
        } else if model.isWBEyedropperActive
            || model.isPointColorPickerActive
            || model.isColorRangePickerActive
            || model.isMixerTATActive
            || model.isCurveTATActive {
            model.isWBEyedropperActive = false
            model.isPointColorPickerActive = false
            model.isColorRangePickerActive = false
            model.isMixerTATActive = false
            model.isCurveTATActive = false
            model.curveHoverLuma = nil
            return true
        } else if model.activeTab == .crop {
            model.cancelCropAndReturn()
            return true
        }
        return false
    }

    // MARK: - Calm 3-Zone macOS 27 Unified Toolbar (Inspector Tabs Now Live On The Inspector Itself!)

    @ToolbarContentBuilder
    private var nativeLiquidGlassToolbar: some ToolbarContent {
        // Zone 1 (Leading): Open, DuckSort, Done
        ToolbarItemGroup(placement: .navigation) {
            Button { model.openPhotoPanel() } label: {
                Label("Open Photos or Folder", systemImage: "folder.badge.plus")
            }
            .help("Open Photos or Folder (⌘O)")

            Button { model.revealInDuckSort() } label: {
                Label("Open in DuckSort", systemImage: "square.grid.2x2")
            }
            .help(model.pairedSource != nil ? "Open & Reveal Photo in DuckSort (G)" : "Open DuckSort")

            if model.pairedSource != nil {
                Button { model.closeAllPhotos() } label: {
                    Label("Done", systemImage: "checkmark.circle")
                }
                .help("Save edits, close all photos, and return to start")
            }
        }

        if let src = model.pairedSource {
            // Filename + Dimensions in its own balanced Liquid Glass pill
            ToolbarItem(placement: .navigation) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(src.baseName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                    if let info = model.photoInfo, info.width > 0, info.height > 0 {
                        Text("\(info.width) × \(info.height)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 12)
            }

            // Dedicated native draggable Liquid Glass RAW | JPEG Picker pill (exact DuckSort pattern)
            ToolbarItem(placement: .navigation) {
                Group {
                    if src.hasBoth {
                        Picker("Source Format", selection: Binding(
                            get: { src.active },
                            set: { model.switchSourceKind($0) }
                        )) {
                            Text("RAW").tag(PairedPhotoSource.ActiveKind.raw)
                            Text(src.renderedLabel).tag(PairedPhotoSource.ActiveKind.jpeg)
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                        .help("Switch between RAW and \(src.renderedLabel)")
                    } else if src.rawURL != nil || src.jpegURL != nil {
                        Text(src.rawURL != nil ? "RAW" : src.renderedLabel)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(src.rawURL != nil ? Color.blue : Color.green)
                            .fixedSize()
                            .padding(.horizontal, 8)
                    }
                }
            }

            ToolbarSpacer(.flexible, placement: .primaryAction)

            trailingToolbarItems
        }
    }

    @ToolbarContentBuilder
    private var trailingToolbarItems: some ToolbarContent {
        // Zone 3 (Canvas View & Rating): Before/After + Zoom in one calm viewer pill, Rating pill, Export & Inspector
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 8) {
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
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(model.beforeAfterMode != .off ? Color.accentColor : .primary)
                } primaryAction: {
                    model.cycleBeforeAfter()
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Before / After (\\) — \(model.beforeAfterMode.rawValue)")

                Divider().frame(height: 14).opacity(0.35)

                Image(systemName: "minus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                NonMovableZoomSlider(
                    value: Binding(
                        get: { log2(Double(model.zoomScale)) },
                        set: { nextLog in
                            let oldZoom = max(0.01, model.zoomScale)
                            let next = CGFloat(pow(2.0, nextLog))
                            let ratio = next / oldZoom
                            let scaledPan = CGSize(
                                width: model.panOffset.width * ratio,
                                height: model.panOffset.height * ratio
                            )
                            model.zoomScale = next
                            if let win = NSApp.keyWindow ?? NSApp.windows.first {
                                model.panOffset = clampedPanOffset(scaledPan, zoom: next, window: win)
                            } else if next <= 1.0 {
                                model.panOffset = .zero
                            }
                        }
                    ),
                    range: -1...4
                )
                .frame(width: 64, height: 22)
                .accessibilityLabel("Zoom")
                .accessibilityValue("\(Int((model.zoomScale * 100).rounded())) percent")
                Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                        model.zoomScale = 1.0
                        model.panOffset = .zero
                    }
                } label: {
                    Text(abs(model.zoomScale - 1.0) <= 0.02 ? "Fit" : "\(Int((model.zoomScale * 100).rounded()))%")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .frame(minWidth: 28, alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zoom to Fit")
            }
            .padding(.horizontal, 10)
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        ToolbarItem(placement: .primaryAction) {
            flagsAndStarsBar
                .padding(.horizontal, 6)
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        // Native Prominent Export CTA + More + Inspector Toggle
        ToolbarItem(placement: .primaryAction) {
            Button { model.exportPhotoPanel() } label: {
                Text("Export")
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(DuckTheme.rawBadgeFill)
            .disabled(model.isExporting)
            .help("Export Developed Photo (⇧⌘E)")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Undo (⌘Z)") { model.undo() }
                    .disabled(model.pairedSource == nil)
                Button("Redo (⇧⌘Z)") { model.redo() }
                    .disabled(model.pairedSource == nil)
                Divider()
                Button("Copy Adjustments (⇧⌘C)") { model.copyAdjustments() }
                    .disabled(model.pairedSource == nil)
                Button("Paste Adjustments (⇧⌘V)") { model.pasteAdjustments() }
                    .disabled(model.pairedSource == nil || !model.hasCopiedAdjustments)
                Divider()
                Toggle("Show Histogram & Scope", isOn: Binding(
                    get: { model.showScopeHUD },
                    set: { model.showScopeHUD = $0 }
                ))
                Button("Merge to HDR…") {
                    model.mergeMode = 0
                    model.showMergeSheet = true
                }
                .disabled(!model.hasMultipleRawPhotos)
                Button("Merge to Panorama…") {
                    model.mergeMode = 1
                    model.showMergeSheet = true
                }
                .disabled(!model.hasMultipleRawPhotos)
                Button("Plugins…") {
                    DuckDevelopSettingsWindowController.shared.show(model: model, initialTab: .plugins)
                }
                Button("Open-Source Licenses…") { model.showLicensesSheet = true }
                Divider()
                Button("Save Recipe (⌘S)") { model.saveRecipe() }
                Button("Revert to Original", role: .destructive) { model.resetAll() }
            } label: {
                Label("More Actions", systemImage: "ellipsis")
            }
            .menuIndicator(.hidden)
            .help("More Actions")

            Button {
                withAnimation(panelAnimation) {
                    model.showInspector.toggle()
                }
            } label: {
                Label(model.showInspector ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.right")
                    .foregroundStyle(model.showInspector ? Color.accentColor : .primary)
            }
            .help(model.showInspector ? "Hide Inspector (⌥⌘I)" : "Show Inspector (⌥⌘I)")
        }
    }

    private var flagsAndStarsBar: some View {
        HStack(spacing: 2) {
            Button { model.setFlag(.picked) } label: {
                Image(systemName: model.flag == .picked ? "flag.fill" : "flag")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(model.flag == .picked ? Color.red : .secondary)
            }
            .buttonStyle(ToolbarHoverButtonStyle(isSelected: model.flag == .picked, selectedTint: .red))
            .help("Toggle Pick Flag")
            .accessibilityLabel("Pick Flag")
            .accessibilityAddTraits(model.flag == .picked ? .isSelected : [])

            Button { model.setFlag(.rejected) } label: {
                Image(systemName: model.flag == .rejected ? "flag.slash.fill" : "flag.slash")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(model.flag == .rejected ? Color.orange : .secondary)
            }
            .buttonStyle(ToolbarHoverButtonStyle(isSelected: model.flag == .rejected, selectedTint: .orange))
            .help("Toggle Reject Flag")
            .accessibilityLabel("Reject Flag")
            .accessibilityAddTraits(model.flag == .rejected ? .isSelected : [])

            HStack(spacing: 1) {
                ForEach(1...5, id: \.self) { star in
                    let displayFilled = star <= (hoveredStar ?? model.rating)
                    Button {
                        let next = (model.rating == star) ? 0 : star
                        model.setRating(next)
                    } label: {
                        Image(systemName: displayFilled ? "star.fill" : "star")
                            .font(.system(size: 12.5))
                            .foregroundStyle(displayFilled ? Color.yellow : .secondary)
                            .frame(width: 22, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(star) \(star == 1 ? "Star" : "Stars")")
                    .accessibilityAddTraits(star == model.rating ? .isSelected : [])
                    .onHover { isHovered in
                        hoveredStar = isHovered ? star : nil
                    }
                }
            }
            .padding(.leading, 2)
            .help("Set Star Rating")
            .accessibilityElement(children: .contain)
            .accessibilityValue("\(model.rating) of 5 stars")
        }
    }

    private func handleDroppedFileProviders(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        final class URLCollector: @unchecked Sendable {
            let lock = NSLock()
            var urls: [URL] = []
            func append(_ url: URL) {
                lock.lock()
                urls.append(url)
                lock.unlock()
            }
        }
        let collector = URLCollector()
        let group = DispatchGroup()
        for provider in matching {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    collector.append(url)
                } else if let url = item as? URL {
                    collector.append(url)
                }
            }
        }
        group.notify(queue: .main) {
            if !collector.urls.isEmpty {
                model.openPhotos(urls: collector.urls)
            }
        }
        return true
    }

    // MARK: - Interactive Metal Photo Canvas

    private var photoCanvas: some View {
        GeometryReader { geo in
            let availWidth = max(1, geo.size.width)
            let bottomInset: CGFloat = (model.filmstrip.count > 1 && model.showFilmstrip) ? 96 : 16
            let availRect = CGRect(x: 0, y: 8, width: availWidth, height: max(1, geo.size.height - bottomInset))
            let _ = { canvasSizeBox.size = geo.size }()

            ZStack(alignment: .topLeading) {
                if let previewSize = model.activePreviewSize {
                    let imgRect = fittedRect(for: previewSize, inside: availRect, zoom: model.zoomScale, pan: model.panOffset)
                    let canPan = model.zoomScale > 1.01
                        && !model.isWBEyedropperActive
                        && !model.isPointColorPickerActive
                        && !model.isColorRangePickerActive
                        && !model.isMixerTATActive
                        && !model.isCurveTATActive
                        && !model.isObjectSelectActive
                        && !model.isDepthFocusPickerActive
                        && !(model.showInspector && (model.activeTab == .crop || model.activeTab == .masks || model.activeTab == .repair))

                    // Single fixed-viewport GPU canvas in an isolated child View struct so 60fps
                    // `previewBuffer`, LUT, and mask overlay updates never invalidate toolbar/filmstrip/inspector.
                    MetalCanvasLayerView(
                        model: model,
                        viewportSize: geo.size,
                        imageRect: imgRect
                    )

                    // Single persistent gesture layer above MTKView (never swaps on canPan, never blocks Crop/Masks!)
                    let allowCanvasGestures = !model.isWBEyedropperActive
                        && !model.isPointColorPickerActive
                        && !model.isColorRangePickerActive
                        && !model.isMixerTATActive
                        && !model.isCurveTATActive
                        && !model.isObjectSelectActive
                        && !model.isDepthFocusPickerActive
                        && !(model.showInspector && (model.activeTab == .crop || model.activeTab == .masks || model.activeTab == .repair))
                    if allowCanvasGestures {
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: availRect.width, height: availRect.height)
                            .position(x: availRect.midX, y: availRect.midY)
                            .duckCanvasCursor(canPan ? (isActivelyPanning ? .closedHand : .openHand) : nil)
                            .onTapGesture(count: 2) {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                    model.zoomScale = abs(model.zoomScale - 1.0) > 0.05 ? 1.0 : 2.5
                                    model.panOffset = .zero
                                }
                            }
                            .gesture(
                                DragGesture(minimumDistance: 2)
                                    .onChanged { val in
                                        guard canPan else { return }
                                        isActivelyPanning = true
                                        if panStartOffset == nil { panStartOffset = model.panOffset }
                                        let base = panStartOffset ?? .zero
                                        let rawPan = CGSize(
                                            width: base.width + val.translation.width,
                                            height: base.height + val.translation.height
                                        )
                                        model.panOffset = clampedPanOffset(rawPan, zoom: model.zoomScale, availRect: availRect)
                                    }
                                    .onEnded { _ in
                                        panStartOffset = nil
                                        isActivelyPanning = false
                                    }
                            )
                    }

                    // Before / After overlay isolated in a child View struct so `photoCanvas` never
                    // subscribes to `previewBuffer`, `beforeBuffer`, or `beforeAfterSplit`.
                    BeforeAfterOverlayView(model: model, imgRect: imgRect)

                    CanvasInteractiveOverlay(model: model, viewportSize: geo.size, imageRect: imgRect)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                        .onChange(of: model.zoomScale) { _, _ in
                            model.updateViewportRegion(availRect: availRect, imgRect: imgRect)
                        }
                        .onChange(of: model.panOffset) { _, _ in
                            model.updateViewportRegion(availRect: availRect, imgRect: imgRect)
                        }

                    // Interactive Repair / Clone painting overlay when Repair tab is active (suspended while holding Space to pan)
                    if model.showInspector && model.activeTab == .repair && !model.isSkinRetouchActive {
                        RepairPaintingOverlay(model: model, viewportSize: geo.size, imageRect: imgRect)
                            .allowsHitTesting(!model.isSpacePanning)
                    }

                    // Universal Space-drag panning overlay when zoomed in across ANY tab (Masks, Repair, Crop, Depth, Edits)
                    if model.isSpacePanning && model.zoomScale > 1.01 {
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .frame(width: availRect.width, height: availRect.height)
                            .position(x: availRect.midX, y: availRect.midY)
                            .duckCanvasCursor(isActivelyPanning ? .closedHand : .openHand)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { val in
                                        isActivelyPanning = true
                                        if panStartOffset == nil { panStartOffset = model.panOffset }
                                        let base = panStartOffset ?? .zero
                                        let rawPan = CGSize(
                                            width: base.width + val.translation.width,
                                            height: base.height + val.translation.height
                                        )
                                        model.panOffset = clampedPanOffset(rawPan, zoom: model.zoomScale, availRect: availRect)
                                    }
                                    .onEnded { _ in
                                        panStartOffset = nil
                                        isActivelyPanning = false
                                    }
                            )
                    }
                } else if model.isLoading {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.large)
                        Text("Decoding RAW with Metal...")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                } else {
                    emptyWelcomeView
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    private func applyZoomAroundCursor(next: CGFloat, event: NSEvent, window: NSWindow) {
        let oldZoom = model.zoomScale
        guard oldZoom > 0, next != oldZoom else { return }
        let contentH = window.contentLayoutRect.height
        let inspectorWidth: CGFloat = model.showInspector ? 348 : 0
        let canvasW = canvasSizeBox.size.width > 0 ? canvasSizeBox.size.width : max(1, window.contentLayoutRect.width - inspectorWidth)
        let canvasH = canvasSizeBox.size.height > 0 ? canvasSizeBox.size.height : contentH
        let bottomInset: CGFloat = (model.filmstrip.count > 1 && model.showFilmstrip) ? 96 : 16
        let availH = max(1, canvasH - bottomInset)
        let availRect = CGRect(x: 0, y: 8, width: canvasW, height: availH)
        let canvasTopY = contentH - canvasH
        let centerX = canvasW / 2
        let centerYFromTop = canvasTopY + 8 + availH / 2

        let cursorX = event.locationInWindow.x
        let cursorYFromTop = contentH - event.locationInWindow.y
        let dx = cursorX - centerX
        let dy = cursorYFromTop - centerYFromTop

        let ratio = next / oldZoom
        let oldPan = model.panOffset
        let rawPan = CGSize(
            width: dx - (dx - oldPan.width) * ratio,
            height: dy - (dy - oldPan.height) * ratio
        )
        model.zoomScale = next
        model.panOffset = clampedPanOffset(rawPan, zoom: next, availRect: availRect)
    }

    private func clampedPanOffset(_ pan: CGSize, zoom: CGFloat, window: NSWindow) -> CGSize {
        let contentH = window.contentLayoutRect.height
        let inspectorWidth: CGFloat = model.showInspector ? 348 : 0
        let canvasW = canvasSizeBox.size.width > 0 ? canvasSizeBox.size.width : max(1, window.contentLayoutRect.width - inspectorWidth)
        let canvasH = canvasSizeBox.size.height > 0 ? canvasSizeBox.size.height : contentH
        let bottomInset: CGFloat = (model.filmstrip.count > 1 && model.showFilmstrip) ? 96 : 16
        let availRect = CGRect(x: 0, y: 8, width: canvasW, height: max(1, canvasH - bottomInset))
        return clampedPanOffset(pan, zoom: zoom, availRect: availRect)
    }

    private func clampedPanOffset(_ pan: CGSize, zoom: CGFloat, availRect: CGRect) -> CGSize {
        guard zoom > 1.0, let imgSize = model.activePreviewSize, imgSize.width > 0, imgSize.height > 0 else {
            return .zero
        }
        let pad: CGFloat = 16
        let maxW = max(1, availRect.width - pad * 2)
        let maxH = max(1, availRect.height - pad * 2)
        let baseScale = min(maxW / imgSize.width, maxH / imgSize.height)
        let scaledW = imgSize.width * baseScale * zoom
        let scaledH = imgSize.height * baseScale * zoom
        // Continuously shrinks to 0 as zoom -> 1.0, so zooming back out glides smoothly to center with zero snap!
        let maxPanX = max(0, (scaledW - maxW) / 2)
        let maxPanY = max(0, (scaledH - maxH) / 2)
        return CGSize(
            width: min(maxPanX, max(-maxPanX, pan.width)),
            height: min(maxPanY, max(-maxPanY, pan.height))
        )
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
                .font(.system(size: 23, weight: .semibold))
            Text("Drop a RAW or JPEG photo, or an entire shoot folder anywhere on this window to begin.")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            DuckSortExportCardHostView(model: model)
                .padding(.vertical, 4)

            HStack(spacing: 10) {
                Button {
                    model.openPhotoPanel()
                } label: {
                    Label("Open Photos or Folder…", systemImage: "photo.on.rectangle")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    model.openFolderPanel()
                } label: {
                    Label("Open Folder…", systemImage: "folder.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: - Unified Connected Inspector Dock (Tabs + Scope + Tools + Footer in ONE Physical Surface!)

    private var inspectorPanel: some View {
        VStack(spacing: 0) {
            // Connected Inspector Tab Strip at the top of the Inspector Dock itself!
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(DevelopInspectorTab.allCases) { tab in
                        let active = (model.activeTab == tab)
                        Button {
                            model.activeTab = tab
                        } label: {
                            Image(systemName: tab.icon)
                                .font(.system(size: 13, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? .primary : .secondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(
                                    active ? Color.white.opacity(0.13) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(tab.rawValue)
                        .accessibilityLabel("\(tab.rawValue) Tab")
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(3)
                .background(Color.black.opacity(0.26), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.75)
                )

                HStack(spacing: 8) {
                    Text(model.activeTab.rawValue)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    Spacer()

                    if model.activeTab == .edits {
                        Button {
                            model.toggleAutoTone()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "wand.and.stars")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text("Auto")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(model.isAutoToneApplied ? Color.black : .primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3.5)
                            .background(
                                model.isAutoToneApplied ? DuckTheme.editedBadgeFill : Color.white.opacity(0.08),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                        .help(model.isAutoToneApplied ? "Turn Off Auto Enhance" : "Auto Enhance Tone")
                    }

                    Button {
                        model.copyAdjustments()
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 22)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("Copy Adjustments (⇧⌘C)")

                    Button {
                        model.pasteAdjustments()
                    } label: {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(model.hasCopiedAdjustments ? .primary : .tertiary)
                            .frame(width: 24, height: 22)
                            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.hasCopiedAdjustments)
                    .help("Paste Adjustments (⇧⌘V)")

                    Button {
                        model.showScopeHUD.toggle()
                    } label: {
                        Image(systemName: "chart.bar.xaxis")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(model.showScopeHUD ? .primary : .tertiary)
                            .frame(width: 24, height: 22)
                            .background(
                                model.showScopeHUD ? Color.white.opacity(0.11) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(model.showScopeHUD ? "Hide Histogram & EXIF" : "Show Histogram & EXIF")
                }
                .padding(.horizontal, 2)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 0.75)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    InspectorScopeHostView(model: model)

                    switch model.activeTab {
                    case .edits:
                        EditsPanelView(model: model)
                    case .crop:
                        CropPanelView(model: model)
                    case .masks:
                        MaskingPanelView(model: model)
                    case .depth:
                        DepthPanelView(model: model)
                    case .repair:
                        RepairPanelView(model: model)
                    case .history:
                        HistoryPanelView(model: model)
                    }
                }
                .padding(12)
            }
            .clipped()

            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 0.75)

            // Full-width Reset All Edits capsule button (restored to match familiar darkroom footer)
            HStack(spacing: 8) {
                Button {
                    model.resetAll()
                } label: {
                    Text("Reset All Edits")
                        .font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.07), in: Capsule())
                        .overlay(
                            Capsule()
                                .stroke(.white.opacity(0.10), lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
                .help("Reset All Edits (undoable with ⌘Z)")
                .accessibilityLabel("Reset All Edits")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(DuckTheme.inspectorBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.075), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.30), radius: 14, y: 4)
    }

    // MARK: - Bottom Liquid Glass Filmstrip (Restored 58×58 RAW / JPEG Badge Design)

    private var filmstripBar: some View {
        let visibleEntries: [(idx: Int, item: FilmstripItem)] = model.filteredFilmstripIndices.compactMap { idx in
            guard idx >= 0, idx < model.filmstrip.count else { return nil }
            return (idx, model.filmstrip[idx])
        }
        return HStack(spacing: 10) {
            if visibleEntries.isEmpty {
                HStack(spacing: 8) {
                    Text("No \(model.filmstripFilter.rawValue.lowercased()) photos in this folder")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Button("Show All") {
                        model.filmstripFilter = .all
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 6) {
                            ForEach(visibleEntries, id: \.item.id) { entry in
                                let idx = entry.idx
                                let item = entry.item
                                let isCurrent = idx == model.currentFilmstripIndex
                                let activeSrc = isCurrent ? (model.pairedSource ?? item.source) : item.source
                                let showingRaw = activeSrc.hasBoth
                                    ? (activeSrc.active == .raw)
                                    : (activeSrc.rawURL != nil)
                                let formatLabel = showingRaw ? "RAW" : activeSrc.renderedLabel
                                let hasEdit = model.isFilmstripItemEdited(at: idx)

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

                                        let itemRating = isCurrent ? model.rating : item.rating
                                        let itemFlag = isCurrent ? model.flag : item.flag
                                        // Top-left indicators: Star Rating + Pick/Reject Flag (matching DuckSort filmstrip)
                                        if itemRating > 0 || itemFlag != .none {
                                            HStack(spacing: 3) {
                                                if itemRating > 0 {
                                                    Image(systemName: "star.fill")
                                                        .font(.system(size: 9, weight: .bold))
                                                        .foregroundStyle(.white)
                                                        .frame(width: 14, height: 14)
                                                        .background(Color.yellow.opacity(0.92), in: Circle())
                                                }
                                                if itemFlag == .picked || itemFlag == .rejected {
                                                    Image(systemName: itemFlag == .picked ? "flag.fill" : "flag.slash.fill")
                                                        .font(.system(size: 9, weight: .bold))
                                                        .foregroundStyle(.white)
                                                        .frame(width: 14, height: 14)
                                                        .background(itemFlag == .picked ? Color.red : Color.orange, in: Circle())
                                                }
                                            }
                                            .padding(3)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                        }

                                        if hasEdit {
                                            Circle()
                                                .fill(DuckTheme.editedBadgeFill)
                                                .frame(width: 16, height: 16)
                                                .overlay(
                                                    Image(systemName: "wand.and.stars")
                                                        .font(.system(size: 9, weight: .bold))
                                                        .foregroundStyle(.black)
                                                )
                                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                                                .padding(3)
                                        }

                                        if activeSrc.rawURL != nil || activeSrc.jpegURL != nil {
                                            Text(formatLabel)
                                                .font(.system(size: 10, weight: .bold))
                                                .padding(.horizontal, 4)
                                                .padding(.vertical, 1)
                                                .background(
                                                    showingRaw ? DuckTheme.rawBadgeFill : DuckTheme.renderedBadgeFill,
                                                    in: RoundedRectangle(cornerRadius: 3)
                                                )
                                                .foregroundStyle(.white)
                                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                                                .padding(3)
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(
                                                isCurrent ? Color.accentColor : Color.white.opacity(0.15),
                                                lineWidth: isCurrent ? 2.5 : 1
                                            )
                                    )
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    if isCurrent {
                                        Button {
                                            model.copyAdjustments()
                                        } label: {
                                            Label("Copy Adjustments", systemImage: "doc.on.doc")
                                        }
                                    }
                                    Button {
                                        model.pasteAdjustments(toFilmstripIndex: idx)
                                    } label: {
                                        Label("Paste Adjustments", systemImage: "doc.on.clipboard")
                                    }
                                    .disabled(!model.hasCopiedAdjustments)
                                    Divider()
                                    if let url = item.source.activeURL {
                                        Button {
                                            model.revealInDuckSort(url: url)
                                        } label: {
                                            Label("Reveal in DuckSort", systemImage: "square.grid.2x2")
                                        }
                                        Button {
                                            model.revealInFinder(url: url)
                                        } label: {
                                            Label("Reveal in Finder", systemImage: "folder")
                                        }
                                    }
                                }
                                .accessibilityLabel("\(item.source.baseName), \(formatLabel)\(hasEdit ? ", edited" : "")")
                                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                                .id(item.id)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .onChange(of: model.currentFilmstripIndex) { _, newIdx in
                        if newIdx >= 0, newIdx < model.filmstrip.count {
                            if reduceMotion {
                                proxy.scrollTo(model.filmstrip[newIdx].id, anchor: .center)
                            } else {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    proxy.scrollTo(model.filmstrip[newIdx].id, anchor: .center)
                                }
                            }
                        }
                    }
                }
            }

            HStack(spacing: 6) {
                Menu {
                    ForEach(FilmstripFilter.allCases) { f in
                        Button {
                            model.filmstripFilter = f
                        } label: {
                            if model.filmstripFilter == f {
                                Label(f.rawValue, systemImage: "checkmark")
                            } else {
                                Text(f.rawValue)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: model.filmstripFilter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(model.filmstripFilter == .all ? Color.secondary : Color.accentColor)
                        if let badge = model.filmstripFilter.shortBadge {
                            Text(badge)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(
                            model.filmstripFilter == .all
                                ? "\(model.currentFilmstripIndex + 1) / \(model.filmstrip.count)"
                                : "\(visibleEntries.count) / \(model.filmstrip.count)"
                        )
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    }
                    .fixedSize()
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Filter Filmstrip")

                Button {
                    withAnimation(panelAnimation) {
                        model.showFilmstrip = false
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.white.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Hide Filmstrip (F)")
                .accessibilityLabel("Hide Filmstrip")
            }
            .padding(.trailing, 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(height: 76)
        .duckGlassPanel(cornerRadius: 16)
    }
}

// MARK: - Multi-Format Darkroom Export Sheet

struct ExportOptionsSheet: View {
    @Bindable var model: DuckDevelopModel
    @ObservedObject private var aiModels = AIModelManager.shared
    @Environment(\.dismiss) private var dismiss

    private func subtitle(for fmt: ExportFormat) -> String {
        switch fmt {
        case .jpeg: return "Universal • 8-bit sRGB / Display P3"
        case .heif: return "Apple HEIC • 10-bit compact & sharp"
        case .tiff: return "Lossless 16-bit • Archival & print"
        case .jxl: return "Next-gen JPEG XL • High efficiency"
        }
    }

    private func icon(for fmt: ExportFormat) -> String {
        switch fmt {
        case .jpeg: return "photo"
        case .heif: return "sparkles.rectangle.stack"
        case .tiff: return "printer.fill"
        case .jxl: return "bolt.horizontal.circle"
        }
    }

    private var usesLossyQuality: Bool {
        model.exportFormat == .jpeg || model.exportFormat == .heif || model.exportFormat == .jxl
    }

    private var sourceFormatBadge: (label: String, isRaw: Bool)? {
        guard let src = model.pairedSource else { return nil }
        if src.hasBoth {
            return src.active == .raw ? ("RAW", true) : (src.renderedLabel, false)
        } else if src.rawURL != nil {
            return ("RAW", true)
        } else if src.jpegURL != nil {
            return (src.renderedLabel, false)
        }
        return nil
    }

    private var outputDimensionSummary: (text: String, upscaled: Bool)? {
        guard let info = model.photoInfo, info.width > 0, info.height > 0 else { return nil }
        let out = DevelopMath.superResolutionSize(
            width: Int(info.width),
            height: Int(info.height),
            mode: model.exportSuperRes
        )
        let mp = Double(out.width) * Double(out.height) / 1_000_000.0
        let mpText = String(format: "%.1f MP", mp)
        if model.exportSuperRes == .off {
            return ("\(out.width) × \(out.height)  •  \(mpText)", false)
        } else {
            return ("\(info.width) × \(info.height) → \(out.width) × \(out.height)  •  \(mpText)", true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Studio Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(DuckTheme.rawBadgeFill.opacity(0.20))
                        .frame(width: 34, height: 34)
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Export Photo")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Render full-resolution Metal RAW pipeline with active masks and AI effects")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            // Live Output Summary Card
            HStack(spacing: 10) {
                if let thumb = (model.currentFilmstripIndex >= 0 && model.currentFilmstripIndex < model.filmstrip.count)
                    ? model.filmstrip[model.currentFilmstripIndex].thumbnail
                    : model.previewImage {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                        )
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("\(model.pairedSource?.baseName ?? "Untitled").\(model.exportFormat.fileExtension)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                        if let badge = sourceFormatBadge {
                            Text("from \(badge.label)")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    badge.isRaw ? DuckTheme.rawBadgeFill : DuckTheme.renderedBadgeFill,
                                    in: Capsule()
                                )
                        }
                    }

                    HStack(spacing: 6) {
                        if let dims = outputDimensionSummary {
                            Text(dims.text)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(dims.upscaled ? Color.accentColor : .secondary)
                        }
                        Text("•")
                            .foregroundStyle(.tertiary)
                        Text(usesLossyQuality ? "\(Int(model.exportQuality.rounded()))% Quality" : "16-bit Lossless")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(11)
            .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
            )

            // File Format Grid
            VStack(alignment: .leading, spacing: 7) {
                Text("File Format")
                    .font(.system(size: 12, weight: .semibold))

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(ExportFormat.allCases) { fmt in
                        let selected = model.exportFormat == fmt
                        Button {
                            model.exportFormat = fmt
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Image(systemName: icon(for: fmt))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                                    Text(fmt.rawValue)
                                        .font(.system(size: 12, weight: .semibold))
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12.5))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text(subtitle(for: fmt))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                selected ? Color.accentColor.opacity(0.16) : DuckTheme.cardFill,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        selected ? Color.accentColor.opacity(0.85) : DuckTheme.cardStroke,
                                        lineWidth: selected ? 1.25 : 0.75
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Quality Card (PrecisionSliderTrack + Click-to-Type percentage + Quick Presets)
            if usesLossyQuality {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Compression & Quality")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach([80, 92, 100], id: \.self) { preset in
                                let active = Int(model.exportQuality.rounded()) == preset
                                Button("\(preset)%") {
                                    model.exportQuality = Double(preset)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10, weight: active ? .semibold : .medium, design: .monospaced))
                                .foregroundStyle(active ? .white : .secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(
                                    active ? Color.accentColor.opacity(0.45) : DuckTheme.subtleControlFill,
                                    in: Capsule()
                                )
                            }
                        }
                    }

                    FloatSliderRow(
                        label: "Quality",
                        value: Float(model.exportQuality),
                        range: 50...100,
                        defaultValue: 92,
                        format: { "\(Int($0.rounded()))%" },
                        onChange: { v, _ in
                            model.exportQuality = Double(v.rounded())
                        }
                    )
                }
                .padding(12)
                .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
                )
            }

            // Output Enhancements (Super Resolution + Debanding in one clean Inspector-style section)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("AI Super Resolution")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text("SPAN Neural Upscaler")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Picker("Super Resolution", selection: $model.exportSuperRes) {
                        ForEach(SuperResolutionMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if model.exportSuperRes != .off && !aiModels.isInstalled(.superResolution) {
                        AIModelDownloadRow(pack: .superResolution)
                    }
                }

                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 0.75)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Sky & Gradient Debanding")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Text("Eliminates 8-bit sky banding")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Picker("Debanding", selection: $model.exportDeband) {
                        ForEach(DebandLevel.allCases) { level in
                            Text(level.rawValue).tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if model.isHDR {
                    Rectangle()
                        .fill(Color.white.opacity(0.06))
                        .frame(height: 0.75)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("HDR-to-SDR Rendition")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Text("Tone-mapping for SDR exports")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Picker("HDR-to-SDR Rendition", selection: $model.sdrRenditionMode) {
                            Text("Off").tag(0)
                            Text("Camera Raw").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }
            }
            .padding(12)
            .background(DuckTheme.cardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(DuckTheme.cardStroke, lineWidth: 0.75)
            )

            if let proxy = model.activeOversizeProxyInfo {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.yellow)
                        .padding(.top, 1)
                    Text("Opened as a \(proxy.proxyW)×\(proxy.proxyH) preview of the \(proxy.origW)×\(proxy.origH) original. Export will try the original file first and fall back to proxy resolution if it exceeds the engine's decode limit.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            Rectangle()
                .fill(Color.white.opacity(0.07))
                .frame(height: 0.75)
                .padding(.top, 2)

            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Spacer()

                if model.filmstrip.count > 1 {
                    Button("Export All (\(model.filmstrip.count))…") {
                        let fmt = model.exportFormat
                        let q = UInt8(model.exportQuality)
                        let deband = model.exportDeband
                        let superRes = model.exportSuperRes
                        dismiss()
                        model.exportAllFilmstrip(format: fmt, quality: q, deband: deband, superRes: superRes)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.exportSuperRes != .off && !aiModels.isInstalled(.superResolution))
                }

                Button("Export Photo…") {
                    let fmt = model.exportFormat
                    let q = UInt8(model.exportQuality)
                    dismiss()
                    model.exportCurrent(format: fmt, quality: q)
                }
                .buttonStyle(.borderedProminent)
                .tint(DuckTheme.rawBadgeFill)
                .keyboardShortcut(.defaultAction)
                .disabled(model.exportSuperRes != .off && !aiModels.isInstalled(.superResolution))
            }
        }
        .padding(18)
        .frame(width: 468)
        .background(DuckTheme.inspectorBackground)
    }
}

// MARK: - Core Parameter Slider Row (reused by EditsPanelView)

struct PrecisionSliderTrack: View {
    let position: Float
    let defaultPosition: Float
    var gradient: LinearGradient? = nil
    let onDrag: (Float, Bool) -> Void
    let onReset: () -> Void

    @State private var activePos: Float?
    @State private var lastDragX: CGFloat?
    @State private var isFineMode = false
    @State private var isHovered = false

    var body: some View {
        let shown = activePos.map {
            PrecisionSliderMath.applyMagneticDetent(
                position: $0,
                defaultPosition: defaultPosition,
                bypass: isFineMode
            )
        } ?? position
        let isInteracting = isHovered || activePos != nil
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let baseThumb: CGFloat = 12
            let liveThumb: CGFloat = isInteracting ? 14 : 12
            let usableW = max(1, w - baseThumb)
            let thumbCenterX = CGFloat(min(1, max(0, shown))) * usableW + baseThumb * 0.5
            let defaultX = CGFloat(min(1, max(0, defaultPosition))) * usableW + baseThumb * 0.5

            ZStack(alignment: .leading) {
                if let gradient {
                    Capsule()
                        .fill(gradient)
                        .frame(height: 4.5)
                } else {
                    Capsule()
                        .fill(isInteracting ? Color.white.opacity(0.18) : DuckTheme.sliderTrackFill)
                        .frame(height: 3.5)
                    // Color-neutral silver/white darkroom active fill (prevents blue UI color-grading bias!)
                    let anchorX: CGFloat = defaultPosition <= 0.001 ? 0 : (defaultPosition >= 0.999 ? w : defaultX)
                    let endX: CGFloat = shown >= 0.999 ? w : (shown <= 0.001 ? 0 : thumbCenterX)
                    let fillStart = min(anchorX, endX)
                    let fillWidth = abs(endX - anchorX)
                    Capsule()
                        .fill(isFineMode ? Color.accentColor : (isInteracting ? DuckTheme.sliderHoverFill : DuckTheme.sliderActiveFill))
                        .frame(width: max(0, fillWidth), height: 3.5)
                        .offset(x: fillStart)
                }

                // Subtle default-value center tick when neutral isn't at an extreme
                if defaultPosition > 0.02 && defaultPosition < 0.98 {
                    Rectangle()
                        .fill(Color.white.opacity(0.32))
                        .frame(width: 1, height: 7)
                        .offset(x: defaultX - 0.5)
                }

                Circle()
                    .fill(.white)
                    .overlay(
                        Circle()
                            .stroke(
                                isFineMode ? Color.accentColor : Color.black.opacity(0.34),
                                lineWidth: isFineMode ? 2.0 : 0.75
                            )
                    )
                    .shadow(color: .black.opacity(0.38), radius: isInteracting ? 2.5 : 1.5, y: 1)
                    .frame(width: liveThumb, height: liveThumb)
                    .offset(x: thumbCenterX - liveThumb * 0.5)
                    .animation(.easeOut(duration: 0.12), value: isInteracting)
            }
            .frame(height: 20)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .highPriorityGesture(
                TapGesture(count: 2).onEnded {
                    activePos = nil
                    lastDragX = nil
                    isFineMode = false
                    onReset()
                }
            )
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { val in
                        let fine = NSEvent.modifierFlags.contains(.shift)
                        isFineMode = fine
                        let nextPos: Float
                        if let prevX = lastDragX, let cur = activePos {
                            let dx = Double(val.location.x - prevX)
                            nextPos = PrecisionSliderMath.applyDragDelta(
                                currentPosition: cur,
                                deltaX: dx,
                                trackWidth: Double(usableW),
                                fineMode: fine
                            )
                        } else if fine {
                            // Starting a drag with Shift already held keeps the current value
                            // anchored so there is zero jump on initial press.
                            nextPos = position
                        } else {
                            nextPos = Float(min(1, max(0, (val.location.x - baseThumb * 0.5) / usableW)))
                        }
                        lastDragX = val.location.x
                        activePos = nextPos
                        let snapped = PrecisionSliderMath.applyMagneticDetent(
                            position: nextPos,
                            defaultPosition: defaultPosition,
                            bypass: fine
                        )
                        onDrag(snapped, true)
                    }
                    .onEnded { _ in
                        let rawFinal = activePos ?? position
                        let finalPos = PrecisionSliderMath.applyMagneticDetent(
                            position: rawFinal,
                            defaultPosition: defaultPosition,
                            bypass: isFineMode
                        )
                        activePos = nil
                        lastDragX = nil
                        isFineMode = false
                        onDrag(finalPos, false)
                    }
            )
        }
        .frame(height: 20)
    }
}

struct ControlSliderRow: View {
    let control: Control
    let onChange: (Float, Bool) -> Void
    let onReset: () -> Void

    @State private var dragPos: Float?

    var body: some View {
        let pos = dragPos ?? sliderPosition(control: control, value: control.value)
        let defaultPos: Float = (control.min < 0 && control.max > 0)
            ? sliderPosition(control: control, value: 0)
            : 0
        VStack(spacing: 2) {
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
                        let clamped = SliderTypedValueParser.mapTypedControl(
                            typed,
                            controlValue: control.value,
                            controlText: control.text,
                            min: control.min,
                            max: control.max
                        )
                        dragPos = nil
                        onChange(clamped, false)
                    }
                )
            }

            PrecisionSliderTrack(
                position: pos,
                defaultPosition: defaultPos,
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
                let nextP = min(1, max(0, pos + step))
                onChange(sliderValue(control: control, position: nextP), false)
            }
        }
    }
}

// MARK: - Interactive Repair / Clone Painting Overlay

private struct RepairPaintingOverlay: View {
    @Bindable var model: DuckDevelopModel
    let viewportSize: CGSize
    let imageRect: CGRect
    @State private var hoverPoint: CGPoint? = nil
    @State private var isDraggingStroke = false
    @State private var isOptionHeld = false
    @State private var flagsMonitor: Any?

    private func toNormalized(_ viewportPt: CGPoint) -> CGPoint {
        CGPoint(
            x: min(1, max(0, (viewportPt.x - imageRect.minX) / max(1, imageRect.width))),
            y: min(1, max(0, (viewportPt.y - imageRect.minY) / max(1, imageRect.height)))
        )
    }

    private func toViewport(_ normPt: CGPoint) -> CGPoint {
        CGPoint(
            x: imageRect.minX + normPt.x * imageRect.width,
            y: imageRect.minY + normPt.y * imageRect.height
        )
    }

    var body: some View {
        let minDim = min(imageRect.width, imageRect.height)
        let brushDiameter = max(2, model.repairBrushRadius * minDim * 2)
        let effectiveErase = model.repairMode == .aiRemove
            ? BrushOptionMath.effectiveErase(baseErase: model.repairBrushErase, optionHeld: isOptionHeld)
            : false
        ZStack(alignment: .topLeading) {
            // Isolated stroke canvas child view so 120Hz cursor hover (`@State hoverPoint`) never
            // re-executes the full-viewport `ctx.drawLayer` stroke replay!
            RepairStrokesCanvasView(
                strokes: model.repairStrokes,
                isAIRemove: model.repairMode == .aiRemove,
                viewportSize: viewportSize,
                imageRect: imageRect
            )

            // Live brush size cursor ring (+ Photoshop/Photomator-style live sampled texture preview for Clone Stamp!)
            if let hp = hoverPoint {
                let vp = toViewport(hp)
                ZStack {
                    if model.repairMode == .clone,
                       let src = model.cloneSourcePoint,
                       let img = model.currentPreviewNSImage() {
                        let sampleNorm: CGPoint = {
                            if isDraggingStroke,
                               let first = model.repairStrokes.first(where: { !$0.erase && !$0.points.isEmpty })?.points.first {
                                return CGPoint(
                                    x: min(1, max(0, hp.x + (src.x - first.x))),
                                    y: min(1, max(0, hp.y + (src.y - first.y)))
                                )
                            }
                            return src
                        }()
                        let sampleVP = toViewport(sampleNorm)
                        Image(nsImage: img)
                            .resizable()
                            .frame(width: imageRect.width, height: imageRect.height)
                            .offset(
                                x: (imageRect.midX - sampleVP.x),
                                y: (imageRect.midY - sampleVP.y)
                            )
                            .frame(width: brushDiameter, height: brushDiameter)
                            .clipShape(Circle())
                            .opacity(Double(model.repairOpacity) * 0.72)
                    }

                    Circle()
                        .stroke(Color.black.opacity(0.6), lineWidth: 2.5)
                        .frame(width: brushDiameter, height: brushDiameter)
                    Circle()
                        .stroke(
                            model.repairMode == .clone
                                ? Color.cyan.opacity(0.95)
                                : (effectiveErase ? Color.orange.opacity(0.95) : Color.white.opacity(0.95)),
                            lineWidth: 1.25
                        )
                        .frame(width: brushDiameter, height: brushDiameter)
                    if model.repairMode == .aiRemove {
                        Text(effectiveErase ? "−" : "+")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(effectiveErase ? Color.orange : Color.white)
                            .shadow(color: .black, radius: 2)
                    }
                }
                .position(x: vp.x, y: vp.y)
                .allowsHitTesting(false)

                if model.repairMode == .clone && model.cloneSourcePoint == nil {
                    Text("⌥-click to set source")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .position(x: vp.x, y: max(18, vp.y - brushDiameter / 2 - 16))
                        .allowsHitTesting(false)
                }
            }

            // Clone Stamp source crosshair ring (moves live with your stroke using aligned offset!)
            if model.repairMode == .clone, let src = model.cloneSourcePoint {
                let displaySrc: CGPoint = {
                    if isDraggingStroke,
                       let first = model.repairStrokes.first(where: { !$0.erase && !$0.points.isEmpty })?.points.first,
                       let cur = hoverPoint {
                        return CGPoint(
                            x: min(1, max(0, cur.x + (src.x - first.x))),
                            y: min(1, max(0, cur.y + (src.y - first.y)))
                        )
                    }
                    return src
                }()
                let sp = toViewport(displaySrc)
                ZStack {
                    Circle().stroke(Color.cyan, lineWidth: 2).frame(width: 24, height: 24)
                    Rectangle().fill(Color.cyan).frame(width: 10, height: 1.5)
                    Rectangle().fill(Color.cyan).frame(width: 1.5, height: 10)
                }
                .position(x: sp.x, y: sp.y)
                .allowsHitTesting(false)
            }

            // Single viewport-sized hit layer — NEVER expands ZStack when zoomed in!
            Color.clear
                .contentShape(Rectangle())
                .frame(width: viewportSize.width, height: viewportSize.height)
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        guard imageRect.contains(loc) else {
                            hoverPoint = nil
                            return
                        }
                        hoverPoint = toNormalized(loc)
                    case .ended:
                        hoverPoint = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { val in
                            let pt = toNormalized(val.location)
                            hoverPoint = pt
                            if model.repairMode == .clone && NSEvent.modifierFlags.contains(.option) {
                                model.cloneSourcePoint = pt
                                return
                            }
                            // In Clone mode, require a source point before painting
                            if model.repairMode == .clone && model.cloneSourcePoint == nil {
                                return
                            }
                            if !isDraggingStroke {
                                isDraggingStroke = true
                                let opt = NSEvent.modifierFlags.contains(.option)
                                isOptionHeld = opt
                                let strokeErase = model.repairMode == .aiRemove
                                    ? BrushOptionMath.effectiveErase(baseErase: model.repairBrushErase, optionHeld: opt)
                                    : false
                                model.repairStrokes.append(
                                    RepairStroke(points: [pt], erase: strokeErase, radiusFraction: model.repairBrushRadius)
                                )
                            } else if !model.repairStrokes.isEmpty {
                                let lastIdx = model.repairStrokes.count - 1
                                if let last = model.repairStrokes[lastIdx].points.last, hypot(pt.x - last.x, pt.y - last.y) < 0.0005 {
                                    return
                                }
                                model.repairStrokes[lastIdx].points.append(pt)
                            }
                        }
                        .onEnded { _ in
                            let wasDragging = isDraggingStroke
                            isDraggingStroke = false
                            // Live instant Clone Stamp preview on mouse-up!
                            if wasDragging && model.repairMode == .clone && model.cloneSourcePoint != nil && model.hasRepairStrokes {
                                model.applyRepairStroke()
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
        .frame(width: viewportSize.width, height: viewportSize.height)
        .clipped()
    }
}

// MARK: - Block macOS Titlebar Window Dragging Under Interactive Toolbar Controls

private struct NonMovableZoomSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NonMovableSlider(
            value: value,
            minValue: range.lowerBound,
            maxValue: range.upperBound,
            target: context.coordinator,
            action: #selector(Coordinator.valueChanged(_:))
        )
        slider.controlSize = .small
        slider.isContinuous = true
        slider.allowsTickMarkValuesOnly = false
        return slider
    }

    func updateNSView(_ nsView: NSSlider, context: Context) {
        context.coordinator.parent = self
        if abs(nsView.doubleValue - value) > 0.001 {
            nsView.doubleValue = value
        }
    }

    final class Coordinator: NSObject {
        var parent: NonMovableZoomSlider
        init(_ parent: NonMovableZoomSlider) { self.parent = parent }

        @MainActor
        @objc func valueChanged(_ sender: NSSlider) {
            parent.value = sender.doubleValue
        }
    }

    private final class NonMovableSlider: NSSlider {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                window?.isMovable = true
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func mouseDown(with event: NSEvent) {
            let win = self.window
            let wasMovable = win?.isMovable ?? true
            win?.isMovable = false
            defer { win?.isMovable = wasMovable }
            super.mouseDown(with: event)
        }
    }
}

private final class WeakWindowBox {
    weak var window: NSWindow?
}

// MARK: - DuckSort-style Hover & Press Highlight Button Styles

struct ToolbarHoverButtonStyle: ButtonStyle {
    var isSelected: Bool = false
    var selectedTint: Color = .accentColor
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 32, height: 28)
            .background(
                Capsule().fill(
                    configuration.isPressed
                        ? selectedTint.opacity(0.28)
                        : (isSelected ? selectedTint.opacity(0.22) : (isHovered ? Color.white.opacity(0.14) : Color.clear))
                )
            )
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }
}

private struct LiquidGlassSegmentedTabs: NSViewRepresentable {
    let tabs: [DevelopInspectorTab]
    @Binding var selection: DevelopInspectorTab

    func makeCoordinator() -> Coordinator {
        Coordinator(tabs: tabs, selection: $selection)
    }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let images: [NSImage] = tabs.map { tab in
            let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
            let img = NSImage(systemSymbolName: tab.icon, accessibilityDescription: tab.rawValue)?
                .withSymbolConfiguration(cfg) ?? NSImage()
            img.isTemplate = true
            return img
        }
        let control = NSSegmentedControl(
            images: images,
            trackingMode: .selectOne,
            target: context.coordinator,
            action: #selector(Coordinator.changed(_:))
        )
        control.segmentStyle = .automatic
        control.role = .tabs // Forces macOS 27's floating draggable Liquid Glass bubble!
        for (i, tab) in tabs.enumerated() {
            control.setToolTip(tab.rawValue, forSegment: i)
            control.setWidth(32, forSegment: i)
        }
        if let idx = tabs.firstIndex(of: selection) {
            control.selectedSegment = idx
        }
        return control
    }

    func updateNSView(_ nsView: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        if let idx = tabs.firstIndex(of: selection), nsView.selectedSegment != idx {
            nsView.selectedSegment = idx
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let tabs: [DevelopInspectorTab]
        var selection: Binding<DevelopInspectorTab>

        init(tabs: [DevelopInspectorTab], selection: Binding<DevelopInspectorTab>) {
            self.tabs = tabs
            self.selection = selection
        }

        @objc func changed(_ sender: NSSegmentedControl) {
            let idx = sender.selectedSegment
            guard idx >= 0, idx < tabs.count else { return }
            let next = tabs[idx]
            if selection.wrappedValue != next {
                selection.wrappedValue = next
            }
        }
    }
}

private final class CanvasSizeBox {
    var size: CGSize = .zero
}

/// Isolated `@Observable` boundary for the GPU Metal canvas so 60fps preview frames,
/// 3D LUT uniform ticks, and mask overlays never trigger SwiftUI diffs on the toolbar,
/// filmstrip, or inspector sidebar.
private struct MetalCanvasLayerView: View {
    var model: DuckDevelopModel
    let viewportSize: CGSize
    let imageRect: CGRect

    var body: some View {
        if let buf = model.previewBuffer {
            let activeMaskOverlay: MaskOverlayBuffer? = (
                model.showInspector
                && model.activeTab == .masks
                && model.showMaskOverlay
                && !model.isEditingMaskSlider
                && !(model.selectedMaskIndex.flatMap { idx in model.extended?.masks.first(where: { $0.index == idx })?.hidden } ?? true)
            ) ? model.maskOverlayBuffer : nil
            let gpuBeforeSplit: Float? = {
                guard model.beforeBuffer != nil else { return nil }
                switch model.beforeAfterMode {
                case .off: return nil
                case .before: return 1.01
                case .split: return Float(model.beforeAfterSplit)
                }
            }()
            MetalPreviewView(
                buffer: buf,
                viewportSize: viewportSize,
                imageRect: imageRect,
                regionBuffer: model.zoomScale > 1.2 ? model.regionBuffer : nil,
                regionNormRect: model.zoomScale > 1.2 ? model.regionRectNormalized : nil,
                nearestNeighbor: model.zoomScale >= 6,
                maskOverlay: activeMaskOverlay,
                clippingMode: model.activeClippingModeCode,
                lutConfig: model.activeMetalLUTConfig,
                beforeBuffer: model.beforeBuffer,
                beforeSplit: gpuBeforeSplit
            )
            .frame(width: viewportSize.width, height: viewportSize.height)
            .allowsHitTesting(false)
        } else if let img = model.previewImage {
            Image(nsImage: img)
                .resizable()
                .interpolation(model.zoomScale >= 6 ? .none : .high)
                .frame(width: imageRect.width, height: imageRect.height)
                .position(x: imageRect.midX, y: imageRect.midY)
                .allowsHitTesting(false)
        }
    }
}

/// Isolated `@Observable` boundary for transient status banners so status updates
/// don't invalidate the photo canvas or inspector.
private struct StatusToastHostView: View {
    var model: DuckDevelopModel

    var body: some View {
        if let msg = model.statusBanner {
            HStack(spacing: 8) {
                Text(msg)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                Button {
                    model.statusBanner = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss status message")
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 4)
            .duckGlassCapsule()
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        }
    }
}

/// Isolated `@Observable` boundary for Before/After split overlay so `photoCanvas` never
/// subscribes to `previewBuffer`, `beforeBuffer`, or `beforeAfterSplit`.
private struct BeforeAfterOverlayView: View {
    var model: DuckDevelopModel
    let imgRect: CGRect

    var body: some View {
        if model.beforeAfterMode == .before, let before = model.beforeImage {
            if model.previewBuffer == nil || model.beforeBuffer == nil {
                Image(nsImage: before)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: imgRect.width, height: imgRect.height)
                    .position(x: imgRect.midX, y: imgRect.midY)
                    .allowsHitTesting(false)
            }
            Text("Before")
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .duckGlassCapsule()
                .position(x: imgRect.minX + 38, y: imgRect.minY + 22)
                .allowsHitTesting(false)
        } else if model.beforeAfterMode == .split, let before = model.beforeImage {
            let splitX = imgRect.minX + imgRect.width * model.beforeAfterSplit
            if model.previewBuffer == nil || model.beforeBuffer == nil {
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
            }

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
            .accessibilityLabel("Before and After split divider")
            .accessibilityValue("\(Int((model.beforeAfterSplit * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    model.beforeAfterSplit = min(0.98, model.beforeAfterSplit + 0.05)
                case .decrement:
                    model.beforeAfterSplit = max(0.02, model.beforeAfterSplit - 0.05)
                @unknown default:
                    break
                }
            }

            Text("Before")
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .duckGlassCapsule()
                .position(x: imgRect.minX + 36, y: imgRect.minY + 22)
                .allowsHitTesting(false)

            Text("After")
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 3.5)
                .duckGlassCapsule()
                .position(x: imgRect.maxX - 32, y: imgRect.minY + 22)
                .allowsHitTesting(false)
        }
    }
}

/// Isolated `@Observable` boundary for the Inspector Histogram/Scope HUD so 15fps `scopeData`
/// updates never invalidate `DuckDevelopView.body`, the toolbar, or the filmstrip.
private struct InspectorScopeHostView: View {
    @Bindable var model: DuckDevelopModel

    var body: some View {
        if model.showScopeHUD {
            ScopeHUDView(
                scope: model.scopeData,
                exifSummary: model.exifSummaryLine,
                showShadowClipping: $model.showShadowClipping,
                showHighlightClipping: $model.showHighlightClipping
            )
        }
    }
}

/// Isolated stroke layer for Repair/Clone painting so 120Hz cursor hover moves don't
/// re-allocate and replay the full-viewport `ctx.drawLayer` backing store.
private struct RepairStrokesCanvasView: View {
    let strokes: [RepairStroke]
    let isAIRemove: Bool
    let viewportSize: CGSize
    let imageRect: CGRect

    var body: some View {
        let minDim = min(imageRect.width, imageRect.height)
        Canvas { ctx, _ in
            ctx.drawLayer { layer in
                let solidTint: Color = isAIRemove ? .red : .cyan
                for stroke in strokes where !stroke.points.isEmpty {
                    let diam = max(2, stroke.radiusFraction * minDim * 2)
                    let sr = diam / 2
                    let style = StrokeStyle(lineWidth: diam, lineCap: .round, lineJoin: .round)
                    layer.blendMode = stroke.erase ? .clear : .normal
                    let strokeColor: Color = stroke.erase ? .black : solidTint
                    let mapped = stroke.points.map {
                        CGPoint(
                            x: imageRect.minX + $0.x * imageRect.width,
                            y: imageRect.minY + $0.y * imageRect.height
                        )
                    }
                    if mapped.count == 1 {
                        let p = mapped[0]
                        layer.fill(
                            Path(ellipseIn: CGRect(x: p.x - sr, y: p.y - sr, width: diam, height: diam)),
                            with: .color(strokeColor)
                        )
                    } else {
                        var path = Path()
                        path.move(to: mapped[0])
                        for p in mapped.dropFirst() { path.addLine(to: p) }
                        layer.stroke(path, with: .color(strokeColor), style: style)
                    }
                }
            }
        }
        .opacity(isAIRemove ? 0.45 : 0.42)
        .frame(width: viewportSize.width, height: viewportSize.height)
        .allowsHitTesting(false)
    }
}
