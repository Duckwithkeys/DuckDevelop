//
//  DuckDevelopApp.swift
//  DuckDevelop
//
//  Entry point for DuckDevelop (supports `--photo=/path/to/file.RAF` CLI handoff
//  from DuckSort as well as Cmd+O / Undo / Redo / Save / Export commands).
//

import AppKit
import SwiftUI

@main
struct DuckDevelopApp: App {
    @State private var model: DuckDevelopModel
    @ObservedObject private var updater = AppUpdateService.shared

    init() {
        _ = HeadlessExportRunner.runIfRequested()
        _model = State(initialValue: DuckDevelopModel())
    }

    var body: some Scene {
        WindowGroup {
            DuckDevelopView(model: model)
                .frame(minWidth: 1260, minHeight: 740)
                .preferredColorScheme(.dark)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    Self.applyDockIcon()
                    NSApp.activate(ignoringOtherApps: true)
                    updater.checkOnLaunchIfEnabled()
                }
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(updater.availableUpdateVersion.map { "Update Available (\($0))…" } ?? "Check for Updates…") {
                    DuckDevelopSettingsWindowController.shared.show(model: model, initialTab: .updates)
                    Task {
                        await AppUpdateService.shared.checkForUpdates(userInitiated: true)
                    }
                }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    DuckDevelopSettingsWindowController.shared.show(model: model, initialTab: .general)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(replacing: .newItem) {
                Button("Open Photos or Folder…") {
                    model.openPhotoPanel()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Open Folder…") {
                    model.openFolderPanel()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Divider()

                Button("Save Recipe") {
                    model.saveRecipe()
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(model.pairedSource == nil)

                Button("Export…") {
                    model.exportPhotoPanel()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model.pairedSource == nil)

                Divider()

                Button("Revert to Original") {
                    model.resetAll()
                }
                .disabled(model.pairedSource == nil)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(model.pairedSource == nil)

                Button("Redo") { model.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(model.pairedSource == nil)
            }
            CommandGroup(after: .pasteboard) {
                Divider()
                Button("Copy Adjustments") {
                    model.copyAdjustments()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(model.pairedSource == nil)

                Button("Paste Adjustments") {
                    model.pasteAdjustments()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])
                .disabled(model.pairedSource == nil || !model.hasCopiedAdjustments)
            }
            CommandGroup(after: .toolbar) {
                Button("Zoom In") {
                    model.zoomScale = min(16.0, model.zoomScale * 1.35)
                }
                .keyboardShortcut("=", modifiers: .command)
                .disabled(model.pairedSource == nil)

                Button("Zoom Out") {
                    let next = max(0.5, model.zoomScale / 1.35)
                    model.zoomScale = next
                    if next <= 1.01 { model.panOffset = .zero }
                }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(model.pairedSource == nil)

                Button("Zoom to Fit") {
                    model.zoomScale = 1.0
                    model.panOffset = .zero
                }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(model.pairedSource == nil)

                Divider()

                Button(model.showInspector ? "Hide Inspector" : "Show Inspector") {
                    model.showInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(model.pairedSource == nil)

                Button(model.showFilmstrip ? "Hide Filmstrip" : "Show Filmstrip") {
                    model.showFilmstrip.toggle()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(model.filmstrip.count <= 1)

                Button("Cycle Before / After") {
                    model.cycleBeforeAfter()
                }
                .disabled(model.pairedSource == nil)

                Button(
                    (model.showShadowClipping || model.showHighlightClipping)
                        ? "Hide Clipping Warnings"
                        : "Show Clipping Warnings"
                ) {
                    model.toggleClippingWarnings()
                }
                .keyboardShortcut("j", modifiers: [.command, .option])
                .disabled(model.pairedSource == nil)

                Toggle("Show Scope HUD", isOn: Binding(
                    get: { model.showScopeHUD },
                    set: { model.showScopeHUD = $0 }
                ))
                .disabled(model.pairedSource == nil)

                Divider()

                ForEach(Array(DevelopInspectorTab.allCases.enumerated()), id: \.element.id) { idx, tab in
                    Button("\(tab.rawValue) Tab") {
                        model.showInspector = true
                        model.activeTab = tab
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(idx + 1)")), modifiers: .command)
                    .disabled(model.pairedSource == nil)
                }
            }
            CommandMenu("Photo") {
                Button("Previous Photo") {
                    model.selectPreviousPhoto()
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)
                .disabled(model.filmstrip.count <= 1)

                Button("Next Photo") {
                    model.selectNextPhoto()
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)
                .disabled(model.filmstrip.count <= 1)

                Divider()

                Button("Reveal in DuckSort") {
                    model.revealInDuckSort()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.pairedSource == nil)

                Divider()

                Button("Toggle Pick Flag") {
                    model.setFlag(.picked)
                }
                .disabled(model.pairedSource == nil)

                Button("Toggle Reject Flag") {
                    model.setFlag(.rejected)
                }
                .disabled(model.pairedSource == nil)

                Menu("Rating") {
                    ForEach(0...5, id: \.self) { stars in
                        Button(stars == 0 ? "No Rating" : "\(stars) \(stars == 1 ? "Star" : "Stars")") {
                            model.setRating(stars)
                        }
                    }
                }
                .disabled(model.pairedSource == nil)

                Divider()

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
            }
        }
    }

    @MainActor
    private static func applyDockIcon() {
        // When running as a packaged .app with a compiled multi-appearance Assets.car (CFBundleIconName = AppIcon),
        // leave applicationIconImage = nil so macOS switches Light / Dark / Clear / Tinted icons natively!
        if Bundle.main.object(forInfoDictionaryKey: "CFBundleIconName") != nil,
           Bundle.main.url(forResource: "Assets", withExtension: "car") != nil {
            NSApp.applicationIconImage = nil
            return
        }
        // Inset the full-bleed PNG to Apple's macOS Dock squircle bounds (~80.5% centered)
        // so it matches the visual size of native macOS icons in the Dock.
        let isDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let iconName = isDark ? "AppIcon-Dark" : "AppIcon-Light"
        let iconURL: URL? =
            Bundle.main.url(forResource: iconName, withExtension: "png", subdirectory: "AppIcons")
            ?? Bundle.main.url(forResource: iconName, withExtension: "png")
            ?? (Bundle.main.bundleURL.pathExtension != "app"
                ? Bundle.module.url(forResource: iconName, withExtension: "png", subdirectory: "Resources/AppIcons")
                : nil)
        if let url = iconURL,
           let raw = NSImage(contentsOf: url) {
            let canvasSize = NSSize(width: 1024, height: 1024)
            let inset: CGFloat = 100 // 824×824 inside 1024×1024 (~80.5%, Apple HIG macOS icon grid)
            let drawRect = NSRect(x: inset, y: inset, width: 1024 - inset * 2, height: 1024 - inset * 2)
            let padded = NSImage(size: canvasSize)
            padded.lockFocus()
            NSColor.clear.setFill()
            NSRect(origin: .zero, size: canvasSize).fill()
            let clip = NSBezierPath(roundedRect: drawRect, xRadius: 185, yRadius: 185)
            clip.addClip()
            raw.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            padded.unlockFocus()
            NSApp.applicationIconImage = padded
        }
    }
}
