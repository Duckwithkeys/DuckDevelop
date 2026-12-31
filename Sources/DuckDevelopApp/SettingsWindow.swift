//
//  SettingsWindow.swift
//  DuckDevelop
//
//  Native macOS Settings window matching DuckSort's NSToolbar (.preference style)
//  and grouped Form / Section / LabeledContent panes.
//

import AppKit
import DuckDevelopCore
import SwiftUI

// MARK: - Tab Enum

enum DuckDevelopSettingsTab: String, CaseIterable, Identifiable {
    case general   = "General"
    case export    = "Export"
    case aiModels  = "AI Models"
    case shortcuts = "Shortcuts"
    case plugins   = "Plugins"
    case updates   = "Updates"
    case about     = "About"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .general:   return "gearshape"
        case .export:    return "square.and.arrow.up"
        case .aiModels:  return "sparkles"
        case .shortcuts: return "keyboard"
        case .plugins:   return "puzzlepiece.extension"
        case .updates:   return "arrow.down.circle"
        case .about:     return "info.circle"
        }
    }

    var toolbarIdentifier: NSToolbarItem.Identifier {
        NSToolbarItem.Identifier(rawValue)
    }
}

// MARK: - Navigation Model & Window Controller

@MainActor
final class DuckDevelopSettingsNavigationModel: ObservableObject {
    @Published var selectedTab: DuckDevelopSettingsTab

    init(selectedTab: DuckDevelopSettingsTab = .general) {
        self.selectedTab = selectedTab
    }
}

@MainActor
final class DuckDevelopSettingsWindowController: NSObject, NSToolbarDelegate, NSWindowDelegate {
    static let shared = DuckDevelopSettingsWindowController()

    private var windowController: NSWindowController?
    private var navigationModel: DuckDevelopSettingsNavigationModel?

    func show(model: DuckDevelopModel, initialTab: DuckDevelopSettingsTab = .general) {
        if let wc = windowController, let win = wc.window {
            navigationModel?.selectedTab = initialTab
            win.toolbar?.selectedItemIdentifier = initialTab.toolbarIdentifier
            win.title = initialTab.rawValue
            wc.showWindow(nil)
            NSApp.activate()
            return
        }

        let navModel = DuckDevelopSettingsNavigationModel(selectedTab: initialTab)
        self.navigationModel = navModel

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = initialTab.rawValue
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.toolbarStyle = .preference
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 760, height: 520)
        window.backgroundColor = .windowBackgroundColor

        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("DuckDevelopSettingsToolbar"))
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = initialTab.toolbarIdentifier
        window.toolbar = toolbar

        let rootView = DuckDevelopSettingsRootView(model: model, navigationModel: navModel)
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: 860, height: 620)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
        window.delegate = self
        window.center()

        let wc = NSWindowController(window: window)
        self.windowController = wc
        wc.showWindow(nil)
        NSApp.activate()
    }

    // MARK: - NSToolbarDelegate

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        DuckDevelopSettingsTab.allCases.map(\.toolbarIdentifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        DuckDevelopSettingsTab.allCases.map(\.toolbarIdentifier)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        DuckDevelopSettingsTab.allCases.map(\.toolbarIdentifier)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = DuckDevelopSettingsTab.allCases.first(where: { $0.toolbarIdentifier == itemIdentifier }) else {
            return nil
        }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.rawValue
        item.paletteLabel = tab.rawValue
        item.toolTip = tab.rawValue
        item.image = NSImage(systemSymbolName: tab.systemImage, accessibilityDescription: tab.rawValue)
        item.target = self
        item.action = #selector(selectTabItem(_:))
        return item
    }

    @objc private func selectTabItem(_ sender: NSToolbarItem) {
        guard let tab = DuckDevelopSettingsTab.allCases.first(where: { $0.toolbarIdentifier == sender.itemIdentifier }) else {
            return
        }
        navigationModel?.selectedTab = tab
        windowController?.window?.title = tab.rawValue
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        windowController = nil
        navigationModel = nil
    }
}

// MARK: - Root Settings View

private struct DuckDevelopSettingsRootView: View {
    @Bindable var model: DuckDevelopModel
    @ObservedObject var navigationModel: DuckDevelopSettingsNavigationModel

    var body: some View {
        Group {
            switch navigationModel.selectedTab {
            case .general:
                SettingsGeneralPane(model: model)
            case .export:
                SettingsExportPane(model: model)
            case .aiModels:
                SettingsAIModelsPane(model: model)
            case .shortcuts:
                SettingsShortcutsPane()
            case .plugins:
                SettingsPluginsPane()
            case .updates:
                SettingsUpdatesPane()
            case .about:
                SettingsAboutPane()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: 760, idealWidth: 860, minHeight: 520, idealHeight: 620)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - General Pane

private struct SettingsGeneralPane: View {
    @Bindable var model: DuckDevelopModel
    @AppStorage("duckdevelop.defaultShowScopeHUD") private var defaultShowScopeHUD = true
    @AppStorage("duckdevelop.editsSoloMode") private var editsSoloMode = false

    var body: some View {
        Form {
            Section {
                Toggle("Show Histogram & EXIF Scope HUD by default", isOn: $defaultShowScopeHUD)
                    .onChange(of: defaultShowScopeHUD) { _, newValue in
                        model.showScopeHUD = newValue
                    }

                Toggle("Solo Mode in Edits panel (expand one section at a time)", isOn: $editsSoloMode)

                LabeledContent("Default Crop Ratio") {
                    Text("Original")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Workspace")
            } footer: {
                Text("Crop ratio always resets to Original when opening a new photo so previous crops never carry over accidentally.")
            }

            Section {
                LabeledContent("Sidecar Files") {
                    Label("Only created when edited", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }

                LabeledContent("XMP & Reveal Sync") {
                    Text("Live with DuckSort")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("DuckSort Integration")
            } footer: {
                Text("Flags (P / X / U) and star ratings (0–5) sync immediately to DuckSort via XMP sidecars. Press G or ⇧⌘R to reveal the current photo in DuckSort.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Export Pane

private struct SettingsExportPane: View {
    @Bindable var model: DuckDevelopModel
    @ObservedObject private var aiModels = AIModelManager.shared

    var body: some View {
        Form {
            Section {
                Picker("Default Format", selection: $model.exportFormat) {
                    ForEach(ExportFormat.allCases) { fmt in
                        Text(fmt.rawValue).tag(fmt)
                    }
                }
                .pickerStyle(.menu)

                if model.exportFormat == .jpeg || model.exportFormat == .heif || model.exportFormat == .jxl {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Quality")
                            Spacer()
                            HStack(spacing: 4) {
                                ForEach([80, 92, 100], id: \.self) { preset in
                                    let active = Int(model.exportQuality.rounded()) == preset
                                    Button("\(preset)%") {
                                        model.exportQuality = Double(preset)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .tint(active ? .accentColor : nil)
                                }
                            }
                            SliderNumericValueView(
                                displayText: "\(Int(model.exportQuality.rounded()))%",
                                rawNumericSeed: "\(Int(model.exportQuality.rounded()))",
                                onCommitNumber: { typed in
                                    model.exportQuality = Double(min(100, max(50, typed)).rounded())
                                }
                            )
                            .frame(width: 56, alignment: .trailing)
                        }

                        PrecisionSliderTrack(
                            position: DevelopMath.normalizedPosition(value: Float(model.exportQuality), min: 50, max: 100),
                            defaultPosition: 0,
                            onDrag: { p, _ in
                                let mapped = DevelopMath.valueFromPosition(position: p, min: 50, max: 100)
                                model.exportQuality = Double(mapped.rounded())
                            },
                            onReset: {
                                model.exportQuality = 92
                            }
                        )
                    }
                } else {
                    LabeledContent("Bit Depth") {
                        Text("16-bit Lossless")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Format & Quality")
            } footer: {
                Text("Supported export formats are JPEG, HEIF (.heic), TIFF (16-bit), and JPEG XL. Click the percentage to type an exact value or double-click the slider to reset to 92%.")
            }

            Section {
                Picker("AI Super Resolution", selection: $model.exportSuperRes) {
                    ForEach(SuperResolutionMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if model.exportSuperRes != .off && !aiModels.isInstalled(.superResolution) {
                    AIModelDownloadRow(pack: .superResolution)
                }

                Picker("Sky & Gradient Debanding", selection: $model.exportDeband) {
                    ForEach(DebandLevel.allCases) { level in
                        Text(level.rawValue).tag(level)
                    }
                }
                .pickerStyle(.segmented)

                Picker("HDR-to-SDR Rendition", selection: $model.sdrRenditionMode) {
                    Text("Off").tag(0)
                    Text("Camera Raw").tag(1)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Export Enhancements")
            } footer: {
                Text("Super Resolution upscales exported photos 2× or 4× on Apple Silicon; Debanding eliminates 8-bit sky and gradient banding with zero model download; Camera Raw SDR rendition tone-maps HDR edits for SDR exports.")
            }

            Section {
                LabeledContent("Metadata") {
                    Label("EXIF, XMP & IPTC preserved", systemImage: "checkmark.shield.fill")
                        .foregroundStyle(.green)
                }
            } header: {
                Text("Metadata")
            } footer: {
                Text("Camera info, ratings, flags, keywords, and copyright fields are retained on export.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - AI Models Pane

private struct SettingsAIModelsPane: View {
    @Bindable var model: DuckDevelopModel
    @ObservedObject private var manager = AIModelManager.shared
    @ObservedObject private var hairMatting = SubjectMattingManager.shared

    var body: some View {
        let hw = SubjectMattingManager.currentHardwareProfile()
        Form {
            Section {
                LabeledContent("This Mac") {
                    Text("\(hw.physicalMemoryGB) GB Unified Memory • Recommended: \(hw.recommendedTier.displayLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("Preferred Subject & Hair Model", selection: $model.subjectMattingTier) {
                    ForEach(SubjectMattingTierPreference.allCases) { tier in
                        Text(tier.displayName).tag(tier)
                    }
                }
                .pickerStyle(.menu)

                Text(model.subjectMattingTier.shortDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(HairMattingModelAsset.allCases) { asset in
                    let installed = hairMatting.isInstalled(asset)
                    let downloading = hairMatting.isDownloading(asset)

                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent {
                            HStack(spacing: 8) {
                                if downloading {
                                    ProgressView()
                                        .controlSize(.small)
                                } else if installed {
                                    Label("Installed", systemImage: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                    Button("Remove", role: .destructive) {
                                        hairMatting.remove(asset)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                } else {
                                    Button("Download") {
                                        hairMatting.download(asset)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(asset.displayName)
                                    Text(asset.badgeText)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1)
                                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                                        .foregroundStyle(Color.accentColor)
                                }
                                Text(asset.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if downloading, let progress = hairMatting.downloadProgress[asset] {
                            ProgressView(value: progress)
                        }
                        if let status = hairMatting.downloadStatus[asset] {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(status.hasPrefix("Failed") ? .red : .secondary)
                        }
                    }
                }

                LabeledContent("Memory Cache") {
                    Button("Unload Models Now") {
                        hairMatting.unloadAllModelsNow()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } header: {
                Text("Subject & Hair Matting (macOS 27 Native)")
            } footer: {
                Text("Pro 2048² (MLX) delivers the finest hair strands on 32 GB+ Macs and automatically steps down to Standard 1024² (Core AI) when memory is tight. Models unload automatically after 45 seconds idle.")
            }

            Section {
                ForEach(AIModelPack.allCases) { pack in
                    let installed = manager.isInstalled(pack)
                    let downloading = manager.isDownloading(pack)

                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent {
                            HStack(spacing: 8) {
                                if downloading {
                                    ProgressView()
                                        .controlSize(.small)
                                } else if installed {
                                    Label("Installed", systemImage: "checkmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.green)
                                    Button("Remove", role: .destructive) {
                                        manager.remove(pack)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                } else {
                                    Button("Download") {
                                        manager.download(pack)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pack.displayName)
                                Text("\(pack.sizeLabel) • \(pack.licenseLabel)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if downloading, let progress = manager.downloadProgress[pack] {
                            ProgressView(value: progress)
                        }
                        if let status = manager.downloadStatus[pack] {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                LabeledContent("Storage Folder") {
                    Button("Reveal in Finder") {
                        let url = AIModelPack.modelsRootDirectory
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } header: {
                Text("On-Demand Core ML Models")
            } footer: {
                Text("Models run locally on Apple Neural Engine and are only downloaded when you choose.")
            }

            Section {
                LabeledContent("RAW AI Denoise") {
                    Text(".RAF, .DNG, .ARW, .CR3, .NEF & all supported RAWs")
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Rendered AI Denoise") {
                    Text("JPEG, HEIC & TIFF via NIND UTNet")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("AI Denoise Coverage")
            } footer: {
                Text("Rendered AI Denoise previews live on the Metal canvas; RAW sensor AI Denoise renders at full resolution on Export.")
            }
        }
        .formStyle(.grouped)
            .onAppear {
                manager.refreshInstalled()
                hairMatting.refreshInstalled()
            }
    }
}

// MARK: - Shortcuts Pane

private struct SettingsShortcutsPane: View {
    var body: some View {
        Form {
            Section("Culling & DuckSort Sync") {
                shortcutRow("Pick flag", "P")
                shortcutRow("Reject flag", "X")
                shortcutRow("Clear flag", "U")
                shortcutRow("Set star rating", "0 – 5")
                shortcutRow("Reveal in DuckSort", "G  /  ⇧⌘R")
            }

            Section("Editing") {
                shortcutRow("Undo / Redo", "⌘Z  /  ⇧⌘Z")
                shortcutRow("Copy / Paste adjustments", "⇧⌘C  /  ⇧⌘V")
                shortcutRow("Switch Inspector tabs (Edits → History)", "⌘1 – ⌘6")
                shortcutRow("White Balance Eyedropper", "W")
                shortcutRow("Cycle Before / After", "\\")
                shortcutRow("Toggle Shadow & Highlight Clipping", "J  (or ⌥⌘J)")
                shortcutRow("Toggle Mask Overlay (Masks tab)", "O")
                shortcutRow("Shrink / Grow Active Brush (Masks & Repair)", "[  /  ]")
                shortcutRow("Type exact slider value", "Click Numeric Readout")
                shortcutRow("Fine slider scrub / Reset slider", "Hold ⇧  /  Double-Click")
                shortcutRow("Apply Crop / Cancel Tool", "Return  /  Esc")
                shortcutRow("Save .duckdevelop recipe", "⌘S")
                shortcutRow("Export photo", "⇧⌘E")
            }

            Section("Navigation & View") {
                shortcutRow("Previous / Next photo", "←  /  →  (or ⌘←  /  ⌘→)")
                shortcutRow("Show / Hide Filmstrip", "F  (or ⇧⌘F)")
                shortcutRow("Zoom In / Out / Fit", "⌘+  /  ⌘-  /  ⌘0")
                shortcutRow("Zoom canvas", "Scroll Wheel / Trackpad Pinch")
                shortcutRow("Pan while zoomed (any tool)", "Hold Space + Drag")
                shortcutRow("Show / Hide Inspector", "⌥⌘I")
                shortcutRow("Open Settings", "⌘,")
            }
        }
        .formStyle(.grouped)
    }

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        LabeledContent(title) {
            Text(keys)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Plugins Pane

private struct SettingsPluginsPane: View {
    var body: some View {
        ExtensionsSheetView(isEmbeddedInSettings: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Updates Pane

private struct SettingsUpdatesPane: View {
    @ObservedObject var updater = AppUpdateService.shared

    var body: some View {
        Form {
            Section {
                LabeledContent("Installed Version") {
                    HStack(spacing: 6) {
                        Text("v\(updater.currentVersionString)")
                            .fontWeight(.semibold)
                        if !updater.currentBuildString.isEmpty {
                            Text("(Build \(updater.currentBuildString))")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                LabeledContent("Status") {
                    statusView
                }

                HStack {
                    Button {
                        Task { await updater.checkForUpdates(userInitiated: true) }
                    } label: {
                        Label("Check for Updates", systemImage: "arrow.clockwise")
                    }
                    .disabled(isBusy)

                    Spacer()

                    Button("GitHub Releases…") {
                        updater.openReleasesPage()
                    }
                    .buttonStyle(.link)
                }
            } header: {
                Text("Software Update")
            } footer: {
                Text("Checks GitHub Releases for newer versions of DuckDevelop and installs updates directly in place with automatic relaunch.")
            }

            if let release = activeRelease {
                Section {
                    HStack(alignment: .firstTextBaseline) {
                        Text(release.name.isEmpty ? release.tagName : release.name)
                            .font(.headline)
                        Spacer()
                        if let dmg = release.dmgAsset {
                            Text(ByteCountFormatter.string(fromByteCount: dmg.size, countStyle: .file))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if !release.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ScrollView {
                            Text(release.body)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .frame(minHeight: 100, maxHeight: 180)
                    }

                    HStack(spacing: 12) {
                        if case .downloaded(_, let dmgURL) = updater.state {
                            Button {
                                NSWorkspace.shared.open(dmgURL)
                            } label: {
                                Label("Open DMG", systemImage: "externaldrive.badge.checkmark")
                            }
                            .buttonStyle(.borderedProminent)

                            Button("Reveal in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([dmgURL])
                            }
                        } else {
                            Button {
                                Task { await updater.installAndRelaunch(for: release) }
                            } label: {
                                if case .downloading = updater.state {
                                    HStack(spacing: 6) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("Downloading Update…")
                                    }
                                } else if case .installing = updater.state {
                                    HStack(spacing: 6) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("Installing & Relaunching…")
                                    }
                                } else {
                                    Label(
                                        updater.canInstallInPlace ? "Install & Relaunch" : "Download & Open DMG",
                                        systemImage: "arrow.down.circle.fill"
                                    )
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isBusy)

                            if updater.canInstallInPlace {
                                Button("Download DMG") {
                                    Task { await updater.downloadAndOpenDMG(for: release) }
                                }
                                .disabled(isBusy)
                            }
                        }

                        Button("View on GitHub") {
                            NSWorkspace.shared.open(release.htmlURL)
                        }
                    }
                } header: {
                    Text("Available Update")
                }
            }

            Section {
                Toggle("Automatically check for updates on launch", isOn: $updater.autoCheckEnabled)
            } header: {
                Text("Automatic Checks")
            } footer: {
                Text("When enabled, DuckDevelop checks GitHub Releases once at startup and updates the DuckDevelop menu if a newer version is available.")
            }
        }
        .formStyle(.grouped)
    }

    private var isBusy: Bool {
        switch updater.state {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    private var activeRelease: GitHubRelease? {
        switch updater.state {
        case .available(let release, _), .downloading(let release), .installing(let release), .downloaded(let release, _):
            return release
        default:
            return nil
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch updater.state {
        case .idle:
            Text("Not checked yet")
                .foregroundStyle(.secondary)
        case .checking:
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking GitHub Releases…")
                    .foregroundStyle(.secondary)
            }
        case .upToDate(let checkedAt):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Up to date (checked \(checkedAt.formatted(date: .omitted, time: .shortened)))")
                    .foregroundStyle(.secondary)
            }
        case .available(_, let latestVersion):
            HStack(spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text("\(latestVersion) is available")
                    .fontWeight(.medium)
            }
        case .downloading(let release):
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Downloading \(release.tagName)…")
                    .foregroundStyle(.secondary)
            }
        case .installing(let release):
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Installing \(release.tagName) & relaunching…")
                    .foregroundStyle(.secondary)
            }
        case .downloaded(_, let dmgURL):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Saved \(dmgURL.lastPathComponent) to Downloads")
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

// MARK: - About Pane

private struct SettingsAboutPane: View {
    private var versionString: String {
        let short = AppUpdateService.shared.currentVersionString
        let build = AppUpdateService.shared.currentBuildString
        return "v\(short) (Build \(build))"
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Application") {
                    Text("DuckDevelop")
                        .fontWeight(.semibold)
                }

                LabeledContent("Installed Version") {
                    Text(versionString)
                        .foregroundStyle(.secondary)
                }

                LabeledContent("Engine Compatibility") {
                    Text("RAWmakase 0.15.0 (schema 11+)")
                        .font(.callout.monospaced())
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button("Reveal App Support") {
                        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
                        let url = base.appendingPathComponent("DuckDevelop", isDirectory: true)
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button("GitHub Releases…") {
                        if let url = URL(string: "https://github.com/Duckwithkeys/DuckDevelop/releases") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.link)
                }
            } header: {
                Text("About DuckDevelop")
            } footer: {
                Text("Companion RAW developer for DuckSort, powered by RAWmakase's Metal engine.")
            }
        }
        .formStyle(.grouped)
    }
}
