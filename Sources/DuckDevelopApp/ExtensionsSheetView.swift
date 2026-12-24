//
//  ExtensionsSheetView.swift
//  DuckDevelop
//
//  Plugin / Extension Manager powered by RAWmakase's `rawmakase-extensions` crate.
//  Lists installed `.rmext` plugins, enables/disables, installs from disk, and removes.
//

import DuckDevelopBinding
import SwiftUI
import UniformTypeIdentifiers

struct ExtensionsSheetView: View {
    var isEmbeddedInSettings: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var items: [ExtensionInfo] = []
    @State private var statusMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Plugins")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button {
                    installPackage()
                } label: {
                    Label("Install .rmext…", systemImage: "plus.circle")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if let statusMessage {
                Text(statusMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }

            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "puzzlepiece")
                        .font(.system(size: 28))
                        .foregroundStyle(.secondary.opacity(0.7))
                    Text("No plugins installed")
                        .font(.system(size: 13, weight: .medium))
                    Text("Install a RAWmakase .rmext extension package to manage it here.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 140)
                .padding(16)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(items, id: \.id) { ext in
                            HStack(alignment: .top, spacing: 10) {
                                Toggle("", isOn: Binding(
                                    get: { ext.enabled },
                                    set: { val in toggle(id: ext.id, enabled: val) }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .labelsHidden()

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(ext.name)
                                            .font(.system(size: 12.5, weight: .semibold))
                                        Text("v\(ext.version)")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                    if !ext.description.isEmpty {
                                        Text(ext.description)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }

                                Spacer()

                                Button(role: .destructive) {
                                    remove(id: ext.id)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Remove plugin")
                            }
                            .padding(12)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: 240)
            }

            if !isEmbeddedInSettings {
                Divider().opacity(0.25)

                HStack {
                    Spacer()
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: isEmbeddedInSettings ? nil : 440)
        .onAppear(perform: reload)
    }

    private func reload() {
        Task.detached(priority: .userInitiated) {
            do {
                let loaded = try listExtensions()
                await MainActor.run {
                    items = loaded
                }
            } catch {
                await MainActor.run {
                    statusMessage = "Could not load plugins: \(error.localizedDescription)"
                }
            }
        }
    }

    private func installPackage() {
        let panel = NSOpenPanel()
        panel.title = "Install RAWmakase Extension (.rmext)"
        panel.allowedContentTypes = [UTType(filenameExtension: "rmext") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task.detached(priority: .userInitiated) {
            do {
                let info = try installExtensionPackage(packagePath: url.path)
                let loaded = try listExtensions()
                await MainActor.run {
                    items = loaded
                    statusMessage = "Installed \(info.name) v\(info.version)"
                }
            } catch {
                await MainActor.run {
                    statusMessage = "Install failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func toggle(id: String, enabled: Bool) {
        do {
            items = try setExtensionEnabled(id: id, enabled: enabled)
        } catch {
            statusMessage = "Update failed: \(error.localizedDescription)"
        }
    }

    private func remove(id: String) {
        do {
            items = try removeExtension(id: id)
            statusMessage = "Removed plugin"
        } catch {
            statusMessage = "Remove failed: \(error.localizedDescription)"
        }
    }
}
