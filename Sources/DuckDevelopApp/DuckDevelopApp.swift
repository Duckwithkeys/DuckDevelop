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
    @StateObject private var model: DuckDevelopModel

    init() {
        _ = HeadlessExportRunner.runIfRequested()
        _model = StateObject(wrappedValue: DuckDevelopModel())
    }

    var body: some Scene {
        WindowGroup {
            DuckDevelopView(model: model)
                .frame(minWidth: 960, minHeight: 640)
                .preferredColorScheme(.dark)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    Self.applyDockIcon()
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Photos or Folder…") {
                    model.openPhotoPanel()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Open Folder…") {
                    model.openFolderPanel()
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Button("Save Recipe") {
                    model.saveRecipe()
                }
                .keyboardShortcut("s", modifiers: .command)

                Button("Export…") {
                    model.exportPhotoPanel()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                Divider()

                Button("Previous Photo") {
                    model.selectPreviousPhoto()
                }
                .keyboardShortcut(.leftArrow, modifiers: [])

                Button("Next Photo") {
                    model.selectNextPhoto()
                }
                .keyboardShortcut(.rightArrow, modifiers: [])

                Divider()

                Button("Zoom In") {
                    model.zoomScale = min(16.0, model.zoomScale * 1.35)
                }
                .keyboardShortcut("=", modifiers: .command)

                Button("Zoom Out") {
                    let next = max(1.0, model.zoomScale / 1.35)
                    model.zoomScale = next
                    if next <= 1.01 { model.panOffset = .zero }
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Zoom to Fit") {
                    model.zoomScale = 1.0
                    model.panOffset = .zero
                }
                .keyboardShortcut("0", modifiers: .command)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!(model.history?.canUndo ?? false))

                Button("Redo") { model.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!(model.history?.canRedo ?? false))
            }
        }
    }

    @MainActor
    private static func applyDockIcon() {
        let isDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let iconName = isDark ? "AppIcon-Dark" : "AppIcon-Light"
        if let url = Bundle.module.url(forResource: iconName, withExtension: "png", subdirectory: "Resources/AppIcons"),
           let image = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = image
        }
    }
}
