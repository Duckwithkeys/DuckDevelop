//
//  SettingsWindow.swift
//  DuckDevelop
//
//  Unified macOS Settings window matching DuckSort's native NSToolbar (.preference style)
//  with Liquid Glass icon+label tabs at the top.
//

import AppKit
import SwiftUI

// MARK: - Tab Enum

enum DuckDevelopSettingsTab: String, CaseIterable, Identifiable {
    case general   = "General"
    case export    = "Export"
    case aiModels  = "AI Models"
    case shortcuts = "Shortcuts"
    case plugins   = "Plugins"
    case about     = "About"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .general:   return "gearshape"
        case .export:    return "square.and.arrow.up"
        case .aiModels:  return "sparkles"
        case .shortcuts: return "keyboard"
        case .plugins:   return "puzzlepiece.extension"
        case .about:     return "info.circle"
        }
    }

    var toolbarIdentifier: NSToolbarItem.Identifier {
        NSToolbarItem.Identifier("DuckDevelopSettings.\(rawValue)")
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
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let navModel = DuckDevelopSettingsNavigationModel(selectedTab: initialTab)
        self.navigationModel = navModel

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = initialTab.rawValue
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.toolbarStyle = .preference
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 680, height: 460)
        window.backgroundColor = .windowBackgroundColor
        window.appearance = NSAppearance(named: .darkAqua)

        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("DuckDevelopSettingsToolbar"))
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = initialTab.toolbarIdentifier
        window.toolbar = toolbar

        let rootView = DuckDevelopSettingsRootView(model: model, navigationModel: navModel)
            .preferredColorScheme(.dark)
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: 780, height: 540)
        hosting.autoresizingMask = [.width, .height]
        window.contentView = hosting
        window.delegate = self
        window.center()

        let wc = NSWindowController(window: window)
        self.windowController = wc
        wc.showWindow(nil)
        winFocus(window)
    }

    private func winFocus(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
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
    @ObservedObject var model: DuckDevelopModel
    @ObservedObject var navigationModel: DuckDevelopSettingsNavigationModel

    var body: some View {
        Group {
            switch navigationModel.selectedTab {
            case .general:
                SettingsGeneralPane(model: model)
            case .export:
                SettingsExportPane(model: model)
            case .aiModels:
                SettingsAIModelsPane()
            case .shortcuts:
                SettingsShortcutsPane()
            case .plugins:
                SettingsPluginsPane()
            case .about:
                SettingsAboutPane()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: 680, idealWidth: 780, minHeight: 460, idealHeight: 540)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Shared Section Card

private struct SettingsCard<Content: View>: View {
    let title: String
    let systemImage: String?
    @ViewBuilder var content: () -> Content

    init(_ title: String, systemImage: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.75)
            )
        }
    }
}

// MARK: - General Pane

private struct SettingsGeneralPane: View {
    @ObservedObject var model: DuckDevelopModel
    @AppStorage("duckdevelop.defaultShowScopeHUD") private var defaultShowScopeHUD = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsCard("Workspace", systemImage: "macwindow") {
                    Toggle("Show Scope HUD by default when opening photos", isOn: $defaultShowScopeHUD)
                        .onChange(of: defaultShowScopeHUD) { _, newValue in
                            model.showScopeHUD = newValue
                        }
                    Divider().opacity(0.35)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Default Crop Ratio")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("Always resets to Original when switching to a new photo so crops never carry over accidentally.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("Original")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                }

                SettingsCard("Sidecar & DuckSort Sync", systemImage: "arrow.triangle.2.circlepath") {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Clean .duckdevelop sidecars")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("Sidecar files are only written when actual edits are applied. Unedited photos stay sidecar-free.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Divider().opacity(0.35)
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "link.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Live XMP & Reveal Sync")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("Flags (P / X / U) and star ratings (0–5) sync immediately to DuckSort via XMP sidecars. Press G or ⇧⌘R to reveal the photo in DuckSort.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(24)
        }
    }
}

// MARK: - Export Pane

private struct SettingsExportPane: View {
    @ObservedObject var model: DuckDevelopModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsCard("Default Export Format", systemImage: "photo.badge.arrow.down") {
                    HStack {
                        Text("Format")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Picker("", selection: $model.exportFormat) {
                            ForEach(ExportFormat.allCases) { fmt in
                                Text(fmt.rawValue).tag(fmt)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                    }

                    if model.exportFormat == .jpeg || model.exportFormat == .jxl {
                        Divider().opacity(0.35)
                        HStack {
                            Text("Quality")
                                .font(.system(size: 12.5, weight: .medium))
                            Slider(value: $model.exportQuality, in: 40...100, step: 1)
                            Text("\(Int(model.exportQuality.rounded()))%")
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 42, alignment: .trailing)
                        }
                    }

                    Divider().opacity(0.35)
                    Text("Supported export formats: JPEG, TIFF (16-bit), and JPEG XL. Existing PNG, HEIC, and HIF files can still be opened and edited.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                SettingsCard("Metadata", systemImage: "tag") {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("EXIF, XMP & IPTC preserved")
                                .font(.system(size: 12.5, weight: .medium))
                            Text("When exporting through DuckSort or standalone, camera metadata, ratings, flags, keywords, and copyright fields are retained.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(24)
        }
    }
}

// MARK: - AI Models Pane

private struct SettingsAIModelsPane: View {
    @ObservedObject private var manager = AIModelManager.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsCard("On-Demand Core ML Models", systemImage: "cpu") {
                    Text("Models run locally on Apple Neural Engine and are downloaded only when you choose.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ForEach(AIModelPack.allCases) { pack in
                        Divider().opacity(0.35)
                        let installed = manager.isInstalled(pack)
                        let downloading = manager.isDownloading(pack)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .center, spacing: 12) {
                                Image(systemName: installed ? "checkmark.circle.fill" : "arrow.down.circle")
                                    .font(.system(size: 20))
                                    .foregroundStyle(installed ? .green : .secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pack.displayName)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text("\(pack.sizeLabel) • \(pack.licenseLabel)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if downloading {
                                    ProgressView()
                                        .controlSize(.small)
                                } else if installed {
                                    Button("Remove", role: .destructive) {
                                        manager.remove(pack)
                                    }
                                    .controlSize(.small)
                                } else {
                                    Button("Download") {
                                        manager.download(pack)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                            if let status = manager.downloadStatus[pack] {
                                Text(status)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if downloading, let progress = manager.downloadProgress[pack] {
                                ProgressView(value: progress)
                            }
                        }
                    }

                    Divider().opacity(0.35)
                    HStack {
                        Text(AIModelPack.modelsRootDirectory.path)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Reveal in Finder") {
                            let url = AIModelPack.modelsRootDirectory
                            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(url)
                        }
                        .controlSize(.small)
                    }
                }

                SettingsCard("AI Denoise Preview", systemImage: "camera.filters") {
                    Text("RAWmakase AI Denoise applies to RAW files only (.RAF, .DNG, .ARW, .CR3). Check fine detail at 100% zoom when evaluating denoise strength.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(24)
        }
        .onAppear {
            manager.refreshInstalled()
        }
    }
}

// MARK: - Shortcuts Pane

private struct SettingsShortcutsPane: View {
    private let groups: [(String, [(String, String)])] = [
        ("Culling & DuckSort Sync", [
            ("P", "Pick flag"),
            ("X", "Reject flag"),
            ("U", "Clear flag"),
            ("0 – 5", "Set star rating"),
            ("G  /  ⇧⌘R", "Reveal in DuckSort"),
        ]),
        ("Editing", [
            ("⌘Z", "Undo"),
            ("⇧⌘Z", "Redo"),
            ("\\", "Cycle Before / After"),
            ("⌘S", "Save .duckdevelop recipe"),
            ("⇧⌘E", "Export photo"),
        ]),
        ("Navigation & View", [
            ("⌘←  /  ⌘→", "Previous / Next photo"),
            ("⌘+  /  ⌘-  /  ⌘0", "Zoom In / Out / Fit"),
            ("Scroll Wheel", "Zoom canvas"),
            ("⌥⌘I", "Show / Hide Inspector"),
            ("⌘,", "Open Settings"),
        ]),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(groups, id: \.0) { title, rows in
                    SettingsCard(title) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                            if idx > 0 {
                                Divider().opacity(0.28)
                            }
                            HStack {
                                Text(row.1)
                                    .font(.system(size: 12.5))
                                Spacer()
                                Text(row.0)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
    }
}

// MARK: - Plugins Pane

private struct SettingsPluginsPane: View {
    var body: some View {
        ExtensionsSheetView()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - About Pane

private struct SettingsAboutPane: View {
    private var versionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.4"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 84, height: 84)
            }
            VStack(spacing: 4) {
                Text("DuckDevelop")
                    .font(.title2.weight(.bold))
                Text(versionString)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("Companion RAW developer for DuckSort, powered by RAWmakase's Metal engine.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 10) {
                Button("GitHub Releases") {
                    if let url = URL(string: "https://github.com/Duckwithkeys/DuckDevelop/releases") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("Reveal App Support") {
                    let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("DuckDevelop", isDirectory: true)
                    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(url)
                }
            }
            .controlSize(.regular)

            Text("Engine compatibility verified: DuckDevelop 0.1.4 ↔ RAWmakase 0.14.0 (schema 11)")
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .padding(.top, 8)
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
