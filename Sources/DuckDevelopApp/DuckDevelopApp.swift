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
    @StateObject private var model = DuckDevelopModel()

    var body: some Scene {
        WindowGroup {
            DuckDevelopView(model: model)
                .frame(minWidth: 960, minHeight: 640)
                .preferredColorScheme(.dark)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Photos…") {
                    model.openPhotoPanel()
                }
                .keyboardShortcut("o", modifiers: .command)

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
}
