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

struct DuckDevelopView: View {
    @ObservedObject var model: DuckDevelopModel

    @State private var panStartOffset: CGSize?
    @State private var scrollMonitor: Any?
    @State private var keyMonitor: Any?
    @State private var keyUpMonitor: Any?
    @State private var magnifyMonitor: Any?
    @State private var canvasSizeBox = CanvasSizeBox()
    @State private var isFullScreen = false
    @State private var hoveredStar: Int? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var panelAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.88)
    }

    var body: some View {
        // Main Content: Photo Canvas + Optional Right Inspector Sidebar
        // underneath macOS 27's unified Liquid Glass toolbar with one seamless solid top bar color all the way across.
        HStack(spacing: 0) {
            ZStack {
                DuckTheme.canvasBackground

                photoCanvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .contextMenu {
                        if let url = model.pairedSource?.activeURL {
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

                // Floating Liquid Glass Filmstrip (centered inside canvas pane)
                if model.filmstrip.count > 1 {
                    VStack {
                        Spacer()
                        filmstripBar
                            .padding(.horizontal, 14)
                            .padding(.bottom, 12)
                    }
                }

                // Transient Status Toast
                if let msg = model.statusBanner {
                    VStack {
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
                        .padding(.top, 14)
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if model.showInspector && model.pairedSource != nil {
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(width: 1)

                    inspectorPanel
                        .frame(width: 340)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .transaction { $0.animation = nil }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: 1120, minHeight: 700)
        .navigationTitle("")
        .toolbar {
            nativeLiquidGlassToolbar
        }
        .toolbarBackground(Color(nsColor: .windowBackgroundColor), for: .windowToolbar)
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { _ in
            isFullScreen = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            isFullScreen = false
        }
        .onExitCommand {
            if model.isObjectSelectActive {
                model.cancelObjectSelectMask()
            } else if model.isDepthRangePreviewActive {
                model.endDepthRangePreview()
            } else if model.isDepthFocusPickerActive {
                model.isDepthFocusPickerActive = false
            } else if model.isGuidedPerspectiveActive {
                model.isGuidedPerspectiveActive = false
                model.perspectiveGuides = []
            } else if model.isWBEyedropperActive {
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
        .sheet(isPresented: $model.showLicensesSheet) {
            OpenSourceLicensesSheet()
        }
        .onAppear {
            // Stop dragging/pinching inside the canvas from moving the entire window
            DispatchQueue.main.async {
                if let win = NSApp.keyWindow ?? NSApp.windows.first {
                    win.isMovableByWindowBackground = false
                    win.titleVisibility = .hidden
                }
            }
            if magnifyMonitor == nil {
                magnifyMonitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { event in
                    guard model.pairedSource != nil else { return event }
                    guard let win = event.window else { return event }
                    // Ignore pinch gestures over the right inspector sidebar
                    let inspectorWidth: CGFloat = model.showInspector ? 341 : 0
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
                guard let win = event.window else { return event }
                // Let the right inspector panel scroll normally!
                let inspectorWidth: CGFloat = model.showInspector ? 341 : 0
                if event.locationInWindow.x >= win.contentLayoutRect.width - inspectorWidth {
                    return event
                }
                // Let the bottom filmstrip scroll normally when open
                if model.filmstrip.count > 1 && event.locationInWindow.y <= 96 {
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
                    // Never hijack arrow keys while typing in a text field/editor
                    if event.window?.firstResponder is NSText { return event }
                    // Arrow keys include .numericPad / .function flags on macOS — only ignore real shortcut modifiers
                    let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                    guard mods.isEmpty else { return event }
                    switch event.keyCode {
                    case 53: // Escape — cancel active pickers
                        if model.isColorRangePickerActive
                            || model.isWBEyedropperActive
                            || model.isPointColorPickerActive
                            || model.isMixerTATActive
                            || model.isCurveTATActive {
                            model.isColorRangePickerActive = false
                            model.isWBEyedropperActive = false
                            model.isPointColorPickerActive = false
                            model.isMixerTATActive = false
                            model.isCurveTATActive = false
                            model.curveHoverLuma = nil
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
                    case 49: // Space — hold to pan on Masks tab when zoomed in
                        if model.pairedSource != nil
                            && model.showInspector
                            && model.activeTab == .masks
                            && model.zoomScale > 1.01 {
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
                    case 33: // [ — Shrink Mask Brush Radius
                        if model.pairedSource != nil && model.activeTab == .masks {
                            model.maskBrushRadius = max(0.008, model.maskBrushRadius * 0.85)
                            return nil
                        }
                        return event
                    case 30: // ] — Grow Mask Brush Radius
                        if model.pairedSource != nil && model.activeTab == .masks {
                            model.maskBrushRadius = min(0.2, model.maskBrushRadius / 0.85)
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
                    if event.keyCode == 49 && model.isSpacePanning {
                        model.isSpacePanning = false
                        return nil
                    }
                    return event
                }
            }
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

    // MARK: - Native macOS 26/27 Liquid Glass Toolbar (Exact DuckSort Architecture)

    @ToolbarContentBuilder
    private var nativeLiquidGlassToolbar: some ToolbarContent {
        // Leading Group: Open, DuckSort, Done, Before/After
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

                Menu {
                    Button("Toggle Before / After (\\)") { model.cycleBeforeAfter() }
                    Divider()
                    Button("Copy After → Before") { model.beforeAfterTransfer(mode: 1) }
                    Button("Copy Before → After") { model.beforeAfterTransfer(mode: 0) }
                    Button("Swap Before & After") { model.beforeAfterTransfer(mode: 2) }
                    Divider()
                    Button("Reset Before to Original") { model.resetBeforeToOriginal() }
                } label: {
                    Label("Before / After", systemImage: model.beforeAfterMode == .split ? "square.split.2x1.fill" : "square.split.2x1")
                        .foregroundStyle(model.beforeAfterMode != .off ? Color.accentColor : .primary)
                } primaryAction: {
                    model.cycleBeforeAfter()
                }
                .help("Before / After (\\) — \(model.beforeAfterMode.rawValue)")
            }
        }

        if let src = model.pairedSource {
            // Filename + Dimensions (balanced padding so text sits comfortably inside the Liquid Glass capsule)
            ToolbarItem(placement: .navigation) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(src.baseName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                    if let info = model.photoInfo, info.width > 0, info.height > 0 {
                        Text("\(info.width) × \(info.height)")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 12)
            }

            // Real native draggable Liquid Glass RAW | JPEG Picker (exact DuckSort pattern)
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

            // Zoom Slider in native Liquid Glass pill
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 4) {
                    Image(systemName: "minus")
                        .font(.system(size: 10, weight: .semibold))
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
                    .frame(width: 68, height: 22)
                    .accessibilityLabel("Zoom")
                    .accessibilityValue("\(Int((model.zoomScale * 100).rounded())) percent")
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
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
                .padding(.leading, 12)
                .padding(.trailing, 8)
            }

            // Separate Zoom and Flags & Stars into two clean, uncrowded Liquid Glass pills
            ToolbarSpacer(.fixed, placement: .navigation)

            // Flags & Stars in native Liquid Glass pill (on the left side with photo controls)
            ToolbarItem(placement: .navigation) {
                flagsAndStarsBar
                    .padding(.horizontal, 6)
            }

            // Push right-side editing tools all the way to the right edge
            ToolbarSpacer(.flexible, placement: .primaryAction)

            trailingToolbarItems
        }
    }

    @ToolbarContentBuilder
    private var trailingToolbarItems: some ToolbarContent {
        // Standalone Auto Enhance Liquid Glass toggle button (separated from the tab switcher)
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.toggleAutoTone()
                if model.isAutoToneApplied && !model.showInspector {
                    withAnimation(panelAnimation) {
                        model.showInspector = true
                        model.enterTab(.edits)
                    }
                }
            } label: {
                Label("Auto Enhance", systemImage: "wand.and.stars")
                    .foregroundStyle(model.isAutoToneApplied ? DuckTheme.editedBadgeFill : .primary)
            }
            .help(model.isAutoToneApplied ? "Turn Off Auto Enhance" : "Auto Enhance Tone")
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        // Real native macOS 27 NSSegmentedControl with control.role = .tabs
        // (enables macOS 27's floating draggable Liquid Glass bubble across all 6 tabs!)
        ToolbarItem(placement: .primaryAction) {
            LiquidGlassSegmentedTabs(
                tabs: DevelopInspectorTab.allCases,
                selection: $model.activeTab
            )
            .fixedSize()
            .onChange(of: model.activeTab) { oldTab, newTab in
                model.handleTabTransition(from: oldTab, to: newTab)
            }
        }

        ToolbarSpacer(.fixed, placement: .primaryAction)

        // Native Prominent Liquid Glass Export CTA
        ToolbarItem(placement: .primaryAction) {
            Button { model.exportPhotoPanel() } label: {
                Text("Export")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.borderedProminent)
            .tint(DuckTheme.rawBadgeFill)
            .disabled(model.isExporting)
            .help("Export Developed Photo (⇧⌘E)")
        }

        // More Actions (···) in front of Show/Hide Sidebar at the very trailing end
        ToolbarItemGroup(placement: .primaryAction) {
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
                Button("Plugins…") { model.showExtensionsSheet = true }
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
            .help(model.showInspector ? "Hide Inspector" : "Show Inspector")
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

    private func duckSortStyleSourceSegment(_ title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(isActive ? Color.white.opacity(0.18) : Color.clear, in: Capsule())
                .foregroundStyle(isActive ? Color.white : Color.white.opacity(0.75))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: - Interactive Metal Photo Canvas

    private var photoCanvas: some View {
        GeometryReader { geo in
            let availWidth = max(1, geo.size.width)
            let bottomInset: CGFloat = model.filmstrip.count > 1 ? 96 : 16
            let availRect = CGRect(x: 0, y: 8, width: availWidth, height: max(1, geo.size.height - bottomInset))
            let _ = { canvasSizeBox.size = geo.size }()

            ZStack(alignment: .topLeading) {
                if let img = model.previewImage {
                    let imgRect = fittedRect(for: img.size, inside: availRect, zoom: model.zoomScale, pan: model.panOffset)
                    let canPan = model.zoomScale > 1.01
                        && !model.isWBEyedropperActive
                        && !model.isPointColorPickerActive
                        && !model.isColorRangePickerActive
                        && !model.isMixerTATActive
                        && !model.isCurveTATActive
                        && !model.isObjectSelectActive
                        && !model.isDepthFocusPickerActive
                        && !(model.showInspector && (model.activeTab == .crop || model.activeTab == .masks || model.activeTab == .repair))

                    // Single fixed-viewport GPU canvas: renders BOTH the base texture AND the 1:1
                    // native-pixel zoom tile in ONE Metal pass, synchronized with Core Animation so
                    // zoom, pan, Repair strokes, Masks, and Crop overlays never drift or jolt.
                    if let buf = model.previewBuffer {
                        MetalPreviewView(
                            buffer: buf,
                            viewportSize: geo.size,
                            imageRect: imgRect,
                            regionBuffer: model.zoomScale > 1.2 ? model.regionBuffer : nil,
                            regionNormRect: model.zoomScale > 1.2 ? model.regionRectNormalized : nil,
                            nearestNeighbor: model.zoomScale >= 6
                        )
                        .frame(width: geo.size.width, height: geo.size.height)
                        .allowsHitTesting(false)
                    } else {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(model.zoomScale >= 6 ? .none : .high)
                            .frame(width: imgRect.width, height: imgRect.height)
                            .position(x: imgRect.midX, y: imgRect.midY)
                            .allowsHitTesting(false)
                    }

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
                                    }
                            )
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

                    CanvasInteractiveOverlay(model: model, viewportSize: geo.size, imageRect: imgRect)
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                        .onChange(of: model.zoomScale) { _, _ in
                            model.updateViewportRegion(availRect: availRect, imgRect: imgRect)
                        }
                        .onChange(of: model.panOffset) { _, _ in
                            model.updateViewportRegion(availRect: availRect, imgRect: imgRect)
                        }

                    // Space-drag panning overlay when zoomed in on Masks tab
                    if model.showInspector && model.activeTab == .masks && model.isSpacePanning && model.zoomScale > 1.01 {
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .frame(width: availRect.width, height: availRect.height)
                            .position(x: availRect.midX, y: availRect.midY)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { val in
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
                                    }
                            )
                    }

                    // Interactive Repair / Clone painting overlay when Repair tab is active (and neither Liquify nor Skin Retouch is active)
                    // Strictly viewport-sized (geo.size) so hover, drag, cursor ring, and strokes share ONE exact coordinate space at any zoom!
                    if model.showInspector && model.activeTab == .repair && !model.isSkinRetouchActive {
                        RepairPaintingOverlay(model: model, viewportSize: geo.size, imageRect: imgRect)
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
        let inspectorWidth: CGFloat = model.showInspector ? 341 : 0
        let canvasW = canvasSizeBox.size.width > 0 ? canvasSizeBox.size.width : max(1, window.contentLayoutRect.width - inspectorWidth)
        let canvasH = canvasSizeBox.size.height > 0 ? canvasSizeBox.size.height : contentH
        let bottomInset: CGFloat = model.filmstrip.count > 1 ? 96 : 16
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
        let inspectorWidth: CGFloat = model.showInspector ? 341 : 0
        let canvasW = canvasSizeBox.size.width > 0 ? canvasSizeBox.size.width : max(1, window.contentLayoutRect.width - inspectorWidth)
        let canvasH = canvasSizeBox.size.height > 0 ? canvasSizeBox.size.height : contentH
        let bottomInset: CGFloat = model.filmstrip.count > 1 ? 96 : 16
        let availRect = CGRect(x: 0, y: 8, width: canvasW, height: max(1, canvasH - bottomInset))
        return clampedPanOffset(pan, zoom: zoom, availRect: availRect)
    }

    private func clampedPanOffset(_ pan: CGSize, zoom: CGFloat, availRect: CGRect) -> CGSize {
        guard zoom > 1.0, let img = model.previewImage, img.size.width > 0, img.size.height > 0 else {
            return .zero
        }
        let pad: CGFloat = 16
        let maxW = max(1, availRect.width - pad * 2)
        let maxH = max(1, availRect.height - pad * 2)
        let baseScale = min(maxW / img.size.width, maxH / img.size.height)
        let scaledW = img.size.width * baseScale * zoom
        let scaledH = img.size.height * baseScale * zoom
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
            // Scrollable Tab Content (active tab is already highlighted in the toolbar above)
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
                    case .depth:
                        DepthPanelView(model: model)
                    case .repair:
                        RepairPanelView(model: model)
                    case .history:
                        HistoryPanelView(model: model)
                    }
                }
                .padding(14)
            }
            .clipped()

            Divider()

            // Bottom Reset All Edits button (undo-safe via ⌘Z)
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
        .background(Color(nsColor: .underPageBackgroundColor))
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

                                    let fxSidecarExists = item.source.activeURL.map {
                                        FileManager.default.fileExists(atPath: DevelopFXSidecar.sidecarURL(for: $0).path)
                                    } ?? false
                                    let hasEdit = (item.source.recipeSidecarURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false)
                                        || fxSidecarExists
                                        || (isCurrent && ((model.history?.unsaved ?? false) || model.hasActivePostStageFX))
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

                                    if item.source.rawURL != nil {
                                        Text("RAW")
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(DuckTheme.rawBadgeFill, in: RoundedRectangle(cornerRadius: 3))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                                            .padding(3)
                                    } else if item.source.jpegURL != nil {
                                        Text(item.source.renderedLabel)
                                            .font(.system(size: 10, weight: .bold))
                                            .padding(.horizontal, 4)
                                            .padding(.vertical, 1)
                                            .background(DuckTheme.renderedBadgeFill, in: RoundedRectangle(cornerRadius: 3))
                                            .foregroundStyle(.white)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                                            .padding(3)
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(isCurrent ? Color.accentColor : Color.white.opacity(0.15), lineWidth: isCurrent ? 2.5 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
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
                            .accessibilityLabel("\(item.source.baseName), \(item.source.rawURL != nil ? "RAW" : item.source.renderedLabel)\((item.source.recipeSidecarURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false) || (isCurrent && (model.history?.unsaved ?? false)) ? ", edited" : "")")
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
    @ObservedObject private var aiModels = AIModelManager.shared
    @Environment(\.dismiss) private var dismiss

    private func subtitle(for fmt: ExportFormat) -> String {
        switch fmt {
        case .jpeg: return "Universal • Small file"
        case .heif: return "Apple HEIC • Compact & sharp"
        case .tiff: return "Lossless 16-bit • Print"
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
                    Slider(value: $model.exportQuality, in: 50...100)
                }
                .padding(14)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // AI Super Resolution (Real-ESRGAN x4, on-demand Core ML download)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("SUPER RESOLUTION")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let info = model.photoInfo, info.width > 0, info.height > 0 {
                        let out = DevelopMath.superResolutionSize(
                            width: Int(info.width),
                            height: Int(info.height),
                            mode: model.exportSuperRes
                        )
                        let mp = Int((Double(out.width) * Double(out.height) / 1_000_000.0).rounded())
                        Text(model.exportSuperRes == .off
                             ? "\(info.width) × \(info.height)"
                             : "\(info.width) × \(info.height) → \(out.width) × \(out.height) (\(mp) MP)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(model.exportSuperRes == .off ? Color.secondary : Color.accentColor)
                    }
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
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Native Debanding (zero download)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("DEBANDING")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Native • Zero Download")
                        .font(.system(size: 10))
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
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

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
                .disabled(model.exportSuperRes != .off && !aiModels.isInstalled(.superResolution))
            }
        }
        .padding(20)
        .frame(width: 440)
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

    var body: some View {
        let shown = activePos ?? position
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let thumbDiameter: CGFloat = 12
            let usableW = max(1, w - thumbDiameter)
            let thumbX = CGFloat(min(1, max(0, shown))) * usableW
            let defaultX = CGFloat(min(1, max(0, defaultPosition))) * usableW + thumbDiameter * 0.5

            ZStack(alignment: .leading) {
                if let gradient {
                    Capsule()
                        .fill(gradient)
                        .frame(height: 5)
                } else {
                    Capsule()
                        .fill(Color.primary.opacity(0.14))
                        .frame(height: 4)
                    // Active fill from default tick to thumb (flush to track edge when unipolar!)
                    let thumbCenter = thumbX + thumbDiameter * 0.5
                    let anchorX: CGFloat = defaultPosition <= 0.001 ? 0 : (defaultPosition >= 0.999 ? w : defaultX)
                    let endX: CGFloat = shown >= 0.999 ? w : (shown <= 0.001 ? 0 : thumbCenter)
                    let fillStart = min(anchorX, endX)
                    let fillWidth = abs(endX - anchorX)
                    Capsule()
                        .fill(Color.accentColor.opacity(0.85))
                        .frame(width: max(0, fillWidth), height: 4)
                        .offset(x: fillStart)
                }

                // Subtle default-value center tick when neutral isn't at an extreme
                if defaultPosition > 0.02 && defaultPosition < 0.98 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.35))
                        .frame(width: 1, height: 7)
                        .offset(x: defaultX - 0.5)
                }

                Circle()
                    .fill(.white)
                    .overlay(
                        Circle()
                            .stroke(
                                isFineMode ? Color.accentColor : Color.black.opacity(0.28),
                                lineWidth: isFineMode ? 2.0 : 0.75
                            )
                    )
                    .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .offset(x: thumbX)
            }
            .frame(height: 16)
            .contentShape(Rectangle())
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
                            nextPos = Float(min(1, max(0, (val.location.x - thumbDiameter * 0.5) / usableW)))
                        }
                        lastDragX = val.location.x
                        activePos = nextPos
                        onDrag(nextPos, true)
                    }
                    .onEnded { _ in
                        let finalPos = activePos ?? position
                        activePos = nil
                        lastDragX = nil
                        isFineMode = false
                        onDrag(finalPos, false)
                    }
            )
        }
        .frame(height: 16)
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
                Spacer()
                Text(control.text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { onReset() }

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
        }
    }
}

// MARK: - Interactive Repair / Clone Painting Overlay

private struct RepairPaintingOverlay: View {
    @ObservedObject var model: DuckDevelopModel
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
            // Smooth continuous rounded strokes in viewport space (flat single-opacity mask + true .clear erasing!)
            Canvas { ctx, _ in
                ctx.drawLayer { layer in
                    let solidTint: Color = model.repairMode == .aiRemove ? .red : .cyan
                    for stroke in model.repairStrokes where !stroke.points.isEmpty {
                        let diam = max(2, stroke.radiusFraction * minDim * 2)
                        let sr = diam / 2
                        let style = StrokeStyle(lineWidth: diam, lineCap: .round, lineJoin: .round)
                        layer.blendMode = stroke.erase ? .clear : .normal
                        let strokeColor: Color = stroke.erase ? .black : solidTint
                        let mapped = stroke.points.map(toViewport)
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
            .opacity(model.repairMode == .aiRemove ? 0.45 : 0.42)
            .frame(width: viewportSize.width, height: viewportSize.height)
            .allowsHitTesting(false)

            // Live brush size cursor ring (+ Photoshop/Photomator-style live sampled texture preview for Clone Stamp!)
            if let hp = hoverPoint {
                let vp = toViewport(hp)
                ZStack {
                    if model.repairMode == .clone,
                       let src = model.cloneSourcePoint,
                       let img = model.previewImage {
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
        private var hoverTrackingArea: NSTrackingArea?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let existing = hoverTrackingArea {
                removeTrackingArea(existing)
            }
            let area = NSTrackingArea(
                rect: bounds.insetBy(dx: -8, dy: -6),
                options: [.mouseEnteredAndExited, .activeAlways],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            hoverTrackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            window?.isMovable = false
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            window?.isMovable = true
        }

        override func mouseDown(with event: NSEvent) {
            let win = self.window
            win?.isMovable = false
            super.mouseDown(with: event)
            // Restore movability once drag ends (if cursor already left slider)
            let pt = convert(win?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
            if !bounds.insetBy(dx: -8, dy: -6).contains(pt) {
                win?.isMovable = true
            }
        }
    }
}

private struct NoWindowDragBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NonMovableView()
        view.wantsLayer = false
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class NonMovableView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
    }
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

private final class ToolbarMenuActionTarget: NSObject {
    let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func invoke() { handler() }
}

private final class FlippedMenuAnchorView: NSView {
    override var isFlipped: Bool { true }
}

private struct MenuAnchorRepresentable: NSViewRepresentable {
    let onView: (NSView) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = FlippedMenuAnchorView()
        DispatchQueue.main.async { onView(v) }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct ToolbarMoreActionsButton: View {
    @ObservedObject var model: DuckDevelopModel
    @State private var isOpen = false
    @State private var anchorView: NSView?

    var body: some View {
        Button {
            isOpen = true
            DispatchQueue.main.async {
                showMenu()
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isOpen ? Color.accentColor : .primary)
        }
        .buttonStyle(ToolbarHoverButtonStyle(isSelected: isOpen))
        .background(MenuAnchorRepresentable { anchorView = $0 })
        .help("More Actions")
        .accessibilityLabel("More Actions")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private func makeItem(
        _ title: String,
        enabled: Bool = true,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> NSMenuItem {
        let target = ToolbarMenuActionTarget(action)
        let item = NSMenuItem(title: title, action: #selector(ToolbarMenuActionTarget.invoke), keyEquivalent: "")
        item.target = target
        item.representedObject = target
        item.isEnabled = enabled
        if destructive {
            item.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.foregroundColor: NSColor.systemRed]
            )
        }
        return item
    }

    private func showMenu() {
        defer { isOpen = false }
        guard let anchor = anchorView else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false

        let hasPhoto = model.pairedSource != nil
        let canMerge = model.filmstrip.compactMap(\.source.rawURL).count >= 2

        menu.addItem(makeItem("Undo (⌘Z)", enabled: hasPhoto) { model.undo() })
        menu.addItem(makeItem("Redo (⇧⌘Z)", enabled: hasPhoto) { model.redo() })
        menu.addItem(.separator())
        menu.addItem(makeItem("Merge to HDR…", enabled: canMerge) {
            model.mergeMode = 0
            model.showMergeSheet = true
        })
        menu.addItem(makeItem("Merge to Panorama…", enabled: canMerge) {
            model.mergeMode = 1
            model.showMergeSheet = true
        })
        menu.addItem(makeItem("Plugins…") { model.showExtensionsSheet = true })
        menu.addItem(makeItem("Open-Source Licenses…") { model.showLicensesSheet = true })
        menu.addItem(.separator())
        menu.addItem(makeItem("Save Recipe (⌘S)") { model.saveRecipe() })
        menu.addItem(makeItem("Revert to Original", destructive: true) { model.resetAll() })

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.bounds.height + 6), in: anchor)
    }
}

struct DuckSortFlagButtonStyle: ButtonStyle {
    let isActive: Bool
    let activeColor: Color
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? activeColor : (isHovered ? Color.accentColor : Color.secondary))
            .frame(width: 28, height: 28)
            .background(Color.white.opacity(configuration.isPressed ? 0.16 : 0.07), in: Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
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
