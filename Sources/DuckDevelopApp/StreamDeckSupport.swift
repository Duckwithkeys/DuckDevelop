//
//  StreamDeckSupport.swift
//  DuckDevelop
//
//  Localhost HTTP/JSON bridge (127.0.0.1:47124) and interactive Stream Deck+
//  hardware configurator for 8 LCD keys, 4 rotary dials (rotate + in-press),
//  and 4 touchscreen strip tap zones.
//

import AppKit
import Foundation
import Network
import SwiftUI

struct StreamDeckAction: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let category: String
    let systemImage: String
    let isDialCapable: Bool
    let defaultStep: Float

    static let catalog: [StreamDeckAction] = [
        // None
        .init(id: "none", title: "Unassigned", category: "General", systemImage: "minus.circle", isDialCapable: true, defaultStep: 0),

        // Develop Actions
        .init(id: "auto_enhance", title: "Auto Enhance", category: "Develop", systemImage: "wand.and.stars", isDialCapable: false, defaultStep: 0),
        .init(id: "before_after", title: "Before / After", category: "Develop", systemImage: "rectangle.split.2x1", isDialCapable: false, defaultStep: 0),
        .init(id: "undo", title: "Undo", category: "Develop", systemImage: "arrow.uturn.backward", isDialCapable: false, defaultStep: 0),
        .init(id: "redo", title: "Redo", category: "Develop", systemImage: "arrow.uturn.forward", isDialCapable: false, defaultStep: 0),
        .init(id: "reset_all", title: "Reset All Edits", category: "Develop", systemImage: "arrow.counterclockwise", isDialCapable: false, defaultStep: 0),
        .init(id: "export", title: "Export Photo…", category: "Develop", systemImage: "square.and.arrow.up", isDialCapable: false, defaultStep: 0),

        // Tabs
        .init(id: "tab_edits", title: "Tab: Edits", category: "Workspace", systemImage: "slider.horizontal.3", isDialCapable: false, defaultStep: 0),
        .init(id: "tab_crop", title: "Tab: Crop", category: "Workspace", systemImage: "crop", isDialCapable: false, defaultStep: 0),
        .init(id: "tab_masks", title: "Tab: Masks", category: "Workspace", systemImage: "circle.lefthalf.filled", isDialCapable: false, defaultStep: 0),
        .init(id: "tab_repair", title: "Tab: Repair", category: "Workspace", systemImage: "bandage", isDialCapable: false, defaultStep: 0),
        .init(id: "tab_history", title: "Tab: History", category: "Workspace", systemImage: "clock.arrow.circlepath", isDialCapable: false, defaultStep: 0),
        .init(id: "cycle_tab", title: "Cycle Tab", category: "Workspace", systemImage: "arrow.triangle.2.circlepath", isDialCapable: false, defaultStep: 0),
        .init(id: "toggle_inspector", title: "Toggle Sidebar", category: "Workspace", systemImage: "sidebar.right", isDialCapable: false, defaultStep: 0),
        .init(id: "reveal_ducksort", title: "Reveal in DuckSort", category: "Workspace", systemImage: "square.grid.2x2", isDialCapable: false, defaultStep: 0),

        // Navigation & Culling
        .init(id: "prev_photo", title: "Previous Photo", category: "Culling", systemImage: "chevron.left", isDialCapable: false, defaultStep: 0),
        .init(id: "next_photo", title: "Next Photo", category: "Culling", systemImage: "chevron.right", isDialCapable: false, defaultStep: 0),
        .init(id: "flag_pick", title: "Pick Flag", category: "Culling", systemImage: "flag.fill", isDialCapable: false, defaultStep: 0),
        .init(id: "flag_reject", title: "Reject Flag", category: "Culling", systemImage: "flag.slash.fill", isDialCapable: false, defaultStep: 0),
        .init(id: "flag_clear", title: "Unflag", category: "Culling", systemImage: "flag", isDialCapable: false, defaultStep: 0),
        .init(id: "rate_0", title: "Clear Rating", category: "Culling", systemImage: "star.slash", isDialCapable: false, defaultStep: 0),
        .init(id: "rate_1", title: "Rate 1 Star", category: "Culling", systemImage: "star.fill", isDialCapable: false, defaultStep: 0),
        .init(id: "rate_2", title: "Rate 2 Stars", category: "Culling", systemImage: "star.fill", isDialCapable: false, defaultStep: 0),
        .init(id: "rate_3", title: "Rate 3 Stars", category: "Culling", systemImage: "star.fill", isDialCapable: false, defaultStep: 0),
        .init(id: "rate_4", title: "Rate 4 Stars", category: "Culling", systemImage: "star.fill", isDialCapable: false, defaultStep: 0),
        .init(id: "rate_5", title: "Rate 5 Stars", category: "Culling", systemImage: "star.fill", isDialCapable: false, defaultStep: 0),

        // Rotary Dials (also usable as reset/step buttons)
        .init(id: "exposure", title: "Exposure", category: "Dials", systemImage: "sun.max", isDialCapable: true, defaultStep: 0.1),
        .init(id: "contrast", title: "Contrast", category: "Dials", systemImage: "circle.lefthalf.filled", isDialCapable: true, defaultStep: 0.05),
        .init(id: "highlights", title: "Highlights", category: "Dials", systemImage: "sun.max.trianglebadge.exclamationmark", isDialCapable: true, defaultStep: 0.05),
        .init(id: "shadows", title: "Shadows", category: "Dials", systemImage: "moon.fill", isDialCapable: true, defaultStep: 0.05),
        .init(id: "whites", title: "Whites", category: "Dials", systemImage: "circle.fill", isDialCapable: true, defaultStep: 0.05),
        .init(id: "blacks", title: "Blacks", category: "Dials", systemImage: "circle", isDialCapable: true, defaultStep: 0.05),
        .init(id: "temperature", title: "Temperature", category: "Dials", systemImage: "thermometer.medium", isDialCapable: true, defaultStep: 150),
        .init(id: "tint", title: "Tint", category: "Dials", systemImage: "eyedropper", isDialCapable: true, defaultStep: 3),
        .init(id: "vibrance", title: "Vibrance", category: "Dials", systemImage: "sparkles", isDialCapable: true, defaultStep: 0.05),
        .init(id: "saturation", title: "Saturation", category: "Dials", systemImage: "paintpalette", isDialCapable: true, defaultStep: 0.05),
        .init(id: "clarity", title: "Clarity", category: "Dials", systemImage: "diamond", isDialCapable: true, defaultStep: 0.05),
        .init(id: "dehaze", title: "Dehaze", category: "Dials", systemImage: "cloud.sun", isDialCapable: true, defaultStep: 0.05),
        .init(id: "zoom", title: "Zoom", category: "Dials", systemImage: "magnifyingglass", isDialCapable: true, defaultStep: 0.15),
        .init(id: "brush_size", title: "Repair Brush Size", category: "Dials", systemImage: "paintbrush", isDialCapable: true, defaultStep: 0.005),

        // Reset helpers (great for Dial In-Press!)
        .init(id: "reset_exposure", title: "Reset Exposure", category: "Dial Press", systemImage: "arrow.counterclockwise", isDialCapable: false, defaultStep: 0),
        .init(id: "reset_contrast", title: "Reset Contrast", category: "Dial Press", systemImage: "arrow.counterclockwise", isDialCapable: false, defaultStep: 0),
        .init(id: "reset_highlights", title: "Reset Highlights", category: "Dial Press", systemImage: "arrow.counterclockwise", isDialCapable: false, defaultStep: 0),
        .init(id: "reset_shadows", title: "Reset Shadows", category: "Dial Press", systemImage: "arrow.counterclockwise", isDialCapable: false, defaultStep: 0),
        .init(id: "zoom_fit", title: "Zoom to Fit", category: "Dial Press", systemImage: "arrow.up.left.and.arrow.down.right", isDialCapable: false, defaultStep: 0),
    ]

    static func byID(_ id: String) -> StreamDeckAction {
        catalog.first(where: { $0.id == id }) ?? catalog[0]
    }
}

struct StreamDeckDialSlot: Codable, Hashable, Sendable {
    var rotateActionID: String
    var pressActionID: String
    var touchTapActionID: String
    var sensitivity: Double
}

struct StreamDeckConfig: Codable, Hashable, Sendable {
    var isEnabled: Bool
    var port: UInt16
    var keys: [String]
    var dials: [StreamDeckDialSlot]

    static let defaultsKey = "duckdevelop.streamDeckConfig"

    static var defaultProfile: StreamDeckConfig {
        StreamDeckConfig(
            isEnabled: true,
            port: 47124,
            keys: [
                "auto_enhance", "before_after", "undo", "export",
                "flag_pick", "flag_reject", "prev_photo", "next_photo",
            ],
            dials: [
                .init(rotateActionID: "exposure", pressActionID: "reset_exposure", touchTapActionID: "before_after", sensitivity: 1.0),
                .init(rotateActionID: "contrast", pressActionID: "reset_contrast", touchTapActionID: "auto_enhance", sensitivity: 1.0),
                .init(rotateActionID: "highlights", pressActionID: "reset_highlights", touchTapActionID: "cycle_tab", sensitivity: 1.0),
                .init(rotateActionID: "shadows", pressActionID: "reset_shadows", touchTapActionID: "reveal_ducksort", sensitivity: 1.0),
            ]
        )
    }

    static func load() -> StreamDeckConfig {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              var cfg = try? JSONDecoder().decode(StreamDeckConfig.self, from: data) else {
            return .defaultProfile
        }
        if cfg.keys.count < 8 { cfg.keys.append(contentsOf: Array(repeating: "none", count: 8 - cfg.keys.count)) }
        if cfg.dials.count < 4 {
            cfg.dials.append(contentsOf: Array(repeating: .init(rotateActionID: "none", pressActionID: "none", touchTapActionID: "none", sensitivity: 1.0), count: 4 - cfg.dials.count))
        }
        return cfg
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

@MainActor
final class StreamDeckBridge: ObservableObject {
    @Published var config: StreamDeckConfig
    @Published private(set) var isListening = false
    @Published private(set) var lastStatus = "Bridge disabled"

    private var listener: NWListener?
    private weak var model: DuckDevelopModel?
    private var lastFocusedAt: TimeInterval = Date().timeIntervalSince1970
    private var focusObserver: NSObjectProtocol?

    init(model: DuckDevelopModel) {
        self.model = model
        self.config = StreamDeckConfig.load()
        self.focusObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.lastFocusedAt = Date().timeIntervalSince1970
            }
        }
        if config.isEnabled {
            start()
        }
    }

    func updateConfig(_ next: StreamDeckConfig) {
        let portChanged = next.port != config.port
        let enabledChanged = next.isEnabled != config.isEnabled
        config = next
        config.save()
        if enabledChanged || portChanged {
            stop()
            if config.isEnabled {
                start()
            }
        }
    }

    func autoPopulateDefaults() {
        var next = StreamDeckConfig.defaultProfile
        next.isEnabled = config.isEnabled
        next.port = config.port
        updateConfig(next)
        lastStatus = "Auto-populated Stream Deck+ defaults"
    }

    func start() {
        stop()
        guard let nwPort = NWEndpoint.Port(rawValue: config.port) else {
            lastStatus = "Invalid port"
            return
        }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
        do {
            let l = try NWListener(using: params)
            l.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isListening = true
                        self.lastStatus = "Listening on 127.0.0.1:\(self.config.port)"
                    case .failed(let err):
                        self.isListening = false
                        self.lastStatus = "Bridge error: \(err.localizedDescription)"
                    case .cancelled:
                        self.isListening = false
                        self.lastStatus = "Bridge stopped"
                    default:
                        break
                    }
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                self?.handle(connection: conn)
            }
            l.start(queue: .global(qos: .userInitiated))
            listener = l
        } catch {
            lastStatus = "Could not start bridge: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isListening = false
        lastStatus = "Bridge disabled"
    }

    nonisolated private func handle(connection: NWConnection) {
        connection.start(queue: .global(qos: .userInitiated))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self, let data, let raw = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let firstLine = raw.split(separator: "\r\n", maxSplits: 1).first.map(String.init) ?? ""
            let parts = firstLine.split(separator: " ")
            let method = parts.first.map(String.init) ?? "GET"
            let path = parts.count > 1 ? String(parts[1]) : "/"
            let bodyString = raw.components(separatedBy: "\r\n\r\n").dropFirst().joined(separator: "\r\n\r\n")

            Task { @MainActor [weak self] in
                guard let self else { connection.cancel(); return }
                let (status, json) = self.route(method: method, path: path, body: bodyString)
                let resp = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: \(json.utf8.count)\r\nConnection: close\r\n\r\n\(json)"
                connection.send(content: Data(resp.utf8), completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    private func route(method: String, path: String, body: String) -> (String, String) {
        if method == "OPTIONS" {
            return ("204 No Content", "")
        }
        if method == "GET", path == "/state" {
            let state: [String: Any] = [
                "app": "DuckDevelop",
                "isActive": NSApp.isActive,
                "lastFocusedAt": lastFocusedAt,
                "photo": model?.pairedSource?.baseName ?? "",
                "rating": model?.rating ?? 0,
                "flag": model?.flag.rawValue ?? 0,
                "autoToneApplied": model?.isAutoToneApplied ?? false,
                "beforeAfter": model?.beforeAfterMode.rawValue ?? "Off",
                "activeTab": model?.activeTab.rawValue ?? "Edits",
                "zoom": Double(model?.zoomScale ?? 1.0),
                "showInspector": model?.showInspector ?? true,
            ]
            return ("200 OK", Self.jsonString(state))
        }
        if method == "GET", path == "/catalog" {
            let data = (try? JSONEncoder().encode(StreamDeckAction.catalog)) ?? Data("[]".utf8)
            return ("200 OK", String(decoding: data, as: UTF8.self))
        }
        if method == "GET", path == "/profile" {
            let data = (try? JSONEncoder().encode(config)) ?? Data("{}".utf8)
            return ("200 OK", String(decoding: data, as: UTF8.self))
        }
        if method == "POST", path == "/command" {
            guard let data = body.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let actionID = obj["action"] as? String else {
                return ("400 Bad Request", "{\"ok\":false,\"error\":\"Missing action\"}")
            }
            let delta = (obj["delta"] as? Double).map(Float.init)
            let ok = dispatch(actionID: actionID, delta: delta)
            lastStatus = ok ? "Ran \(StreamDeckAction.byID(actionID).title)" : "Unknown action: \(actionID)"
            return (ok ? "200 OK" : "404 Not Found", "{\"ok\":\(ok)}")
        }
        return ("404 Not Found", "{\"error\":\"Not found\"}")
    }

    @discardableResult
    func dispatch(actionID: String, delta: Float? = nil) -> Bool {
        guard let model else { return false }
        switch actionID {
        case "none": return true
        case "auto_enhance": model.applyAutoTone(); return true
        case "before_after": model.cycleBeforeAfter(); return true
        case "undo": model.undo(); return true
        case "redo": model.redo(); return true
        case "reset_all": model.resetAll(); return true
        case "export": model.showExportSheet = true; return true
        case "tab_edits": model.activeTab = .edits; model.showInspector = true; return true
        case "tab_crop": model.activeTab = .crop; model.showInspector = true; return true
        case "tab_masks": model.activeTab = .masks; model.showInspector = true; return true
        case "tab_repair": model.activeTab = .repair; model.showInspector = true; return true
        case "tab_history": model.activeTab = .history; model.showInspector = true; return true
        case "cycle_tab":
            let all = DevelopInspectorTab.allCases
            if let i = all.firstIndex(of: model.activeTab) {
                model.activeTab = all[(i + 1) % all.count]
                model.showInspector = true
            }
            return true
        case "toggle_inspector": model.showInspector.toggle(); return true
        case "reveal_ducksort": model.revealInDuckSort(); return true
        case "prev_photo": model.selectPreviousPhoto(); return true
        case "next_photo": model.selectNextPhoto(); return true
        case "flag_pick": model.setFlag(.picked); return true
        case "flag_reject": model.setFlag(.rejected); return true
        case "flag_clear": model.setFlag(.none); return true
        case "rate_0": model.setRating(0); return true
        case "rate_1": model.setRating(1); return true
        case "rate_2": model.setRating(2); return true
        case "rate_3": model.setRating(3); return true
        case "rate_4": model.setRating(4); return true
        case "rate_5": model.setRating(5); return true
        case "zoom_fit": model.zoomScale = 1.0; model.panOffset = .zero; return true
        case "zoom":
            let step = delta ?? StreamDeckAction.byID("zoom").defaultStep
            let next = min(16.0, max(0.5, model.zoomScale + CGFloat(step)))
            model.zoomScale = next
            if next <= 1.01 { model.panOffset = .zero }
            return true
        case "brush_size":
            let step = CGFloat(delta ?? StreamDeckAction.byID("brush_size").defaultStep)
            model.repairBrushRadius = min(0.10, max(0.001, model.repairBrushRadius + step))
            return true
        case "reset_exposure": model.setControl(id: "exposure", value: 0, held: false); return true
        case "reset_contrast": model.setControl(id: "contrast", value: 0, held: false); return true
        case "reset_highlights": model.setControl(id: "highlights", value: 0, held: false); return true
        case "reset_shadows": model.setControl(id: "shadows", value: 0, held: false); return true
        case "exposure", "contrast", "highlights", "shadows", "whites", "blacks",
             "temperature", "tint", "vibrance", "saturation", "clarity", "dehaze":
            let cur = model.controls[actionID]?.value ?? 0
            let step = delta ?? StreamDeckAction.byID(actionID).defaultStep
            model.setControl(id: actionID, value: cur + step, held: false)
            return true
        default:
            return false
        }
    }

    func exportProfilePanel() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "DuckDevelop-StreamDeckPlus.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: url)
            lastStatus = "Exported \(url.lastPathComponent)"
        }
    }

    private static func jsonString(_ dict: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Interactive Stream Deck+ Hardware Configurator

struct StreamDeckSettingsSheet: View {
    @ObservedObject var bridge: StreamDeckBridge
    @Environment(\.dismiss) private var dismiss

    enum Selection: Hashable {
        case key(Int)
        case dial(Int)
    }

    @State private var selection: Selection = .key(0)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Stream Deck+ Configuration", systemImage: "square.grid.2x2")
                    .font(.headline)
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(bridge.isListening ? Color.green : Color.secondary)
                        .frame(width: 8, height: 8)
                    Text(bridge.lastStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: Binding(
                get: { bridge.config.isEnabled },
                set: { on in
                    var next = bridge.config
                    next.isEnabled = on
                    bridge.updateConfig(next)
                }
            )) {
                Text("Enable local Stream Deck+ bridge (127.0.0.1:\(String(bridge.config.port)))")
            }

            // Hardware Mockup: 2x4 LCD Keys + Touch Strip + 4 Rotary Dials
            VStack(spacing: 12) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(0..<8, id: \.self) { idx in
                        let action = StreamDeckAction.byID(bridge.config.keys[idx])
                        let isSelected = selection == .key(idx)
                        Button { selection = .key(idx) } label: {
                            VStack(spacing: 5) {
                                Image(systemName: action.systemImage)
                                    .font(.system(size: 16, weight: .medium))
                                Text(action.title)
                                    .font(.system(size: 10, weight: .medium))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 58)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.28) : Color.white.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isSelected ? Color.accentColor : Color.white.opacity(0.14), lineWidth: isSelected ? 1.5 : 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Touch Strip + Rotary Dials
                HStack(spacing: 10) {
                    ForEach(0..<4, id: \.self) { idx in
                        let slot = bridge.config.dials[idx]
                        let isSelected = selection == .dial(idx)
                        Button { selection = .dial(idx) } label: {
                            VStack(spacing: 6) {
                                VStack(spacing: 2) {
                                    Text(StreamDeckAction.byID(slot.rotateActionID).title)
                                        .font(.system(size: 10, weight: .semibold))
                                        .lineLimit(1)
                                    Text("Tap: \(StreamDeckAction.byID(slot.touchTapActionID).title)")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .padding(.horizontal, 4)
                                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))

                                Circle()
                                    .fill(isSelected ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.10))
                                    .frame(width: 42, height: 42)
                                    .overlay(Circle().stroke(isSelected ? Color.accentColor : Color.white.opacity(0.22), lineWidth: isSelected ? 1.5 : 1))
                                    .overlay(
                                        Text("D\(idx + 1)")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    )

                                Text("Press: \(StreamDeckAction.byID(slot.pressActionID).title)")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(6)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Inspector for selected Key or Dial
            Group {
                switch selection {
                case .key(let idx):
                    HStack {
                        Text("LCD Key \(idx + 1) Action:")
                            .font(.subheadline.weight(.medium))
                        Picker("", selection: Binding(
                            get: { bridge.config.keys[idx] },
                            set: { val in
                                var next = bridge.config
                                next.keys[idx] = val
                                bridge.updateConfig(next)
                            }
                        )) {
                            ForEach(StreamDeckAction.catalog) { act in
                                Text("\(act.category) — \(act.title)").tag(act.id)
                            }
                        }
                        .labelsHidden()
                    }
                case .dial(let idx):
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Dial \(idx + 1) Mapping")
                            .font(.subheadline.weight(.medium))
                        HStack {
                            Text("Rotate:").frame(width: 82, alignment: .leading).font(.caption)
                            Picker("", selection: Binding(
                                get: { bridge.config.dials[idx].rotateActionID },
                                set: { val in
                                    var next = bridge.config
                                    next.dials[idx].rotateActionID = val
                                    bridge.updateConfig(next)
                                }
                            )) {
                                ForEach(StreamDeckAction.catalog.filter(\.isDialCapable)) { act in
                                    Text(act.title).tag(act.id)
                                }
                            }
                            .labelsHidden()
                        }
                        HStack {
                            Text("In-Press:").frame(width: 82, alignment: .leading).font(.caption)
                            Picker("", selection: Binding(
                                get: { bridge.config.dials[idx].pressActionID },
                                set: { val in
                                    var next = bridge.config
                                    next.dials[idx].pressActionID = val
                                    bridge.updateConfig(next)
                                }
                            )) {
                                ForEach(StreamDeckAction.catalog) { act in
                                    Text("\(act.category) — \(act.title)").tag(act.id)
                                }
                            }
                            .labelsHidden()
                        }
                        HStack {
                            Text("Touchscreen:").frame(width: 82, alignment: .leading).font(.caption)
                            Picker("", selection: Binding(
                                get: { bridge.config.dials[idx].touchTapActionID },
                                set: { val in
                                    var next = bridge.config
                                    next.dials[idx].touchTapActionID = val
                                    bridge.updateConfig(next)
                                }
                            )) {
                                ForEach(StreamDeckAction.catalog) { act in
                                    Text("\(act.category) — \(act.title)").tag(act.id)
                                }
                            }
                            .labelsHidden()
                        }
                    }
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            HStack {
                Button("Auto-Populate Defaults") {
                    bridge.autoPopulateDefaults()
                }
                Button("Export Profile JSON…") {
                    bridge.exportProfilePanel()
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640)
    }
}
