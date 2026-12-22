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
    private var focusObservers: [NSObjectProtocol] = []

    var isStreamDeckAppInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.elgato.StreamDeck") != nil
            || FileManager.default.fileExists(atPath: "/Applications/Elgato Stream Deck.app")
    }

    init(model: DuckDevelopModel) {
        self.model = model
        self.config = StreamDeckConfig.load()
        let center = NotificationCenter.default
        for name in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification] {
            let obs = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.lastFocusedAt = Date().timeIntervalSince1970
                }
            }
            focusObservers.append(obs)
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
            let controlIDs = [
                "exposure", "contrast", "highlights", "shadows", "whites", "blacks",
                "temperature", "tint", "vibrance", "saturation", "clarity", "dehaze",
            ]
            var controlValues: [String: Double] = [:]
            for id in controlIDs {
                controlValues[id] = Double(model?.controls[id]?.value ?? 0)
            }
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
                "brushSize": Double(model?.repairBrushRadius ?? 0.02),
                "showInspector": model?.showInspector ?? true,
                "controls": controlValues,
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

    func installStreamDeckPlugin() {
        let fm = FileManager.default
        let pluginsRoot = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.elgato.StreamDeck/Plugins", isDirectory: true)
        let bundleURL = pluginsRoot.appendingPathComponent("com.ducksort.streamdeck.sdPlugin", isDirectory: true)
        let imagesURL = bundleURL.appendingPathComponent("images", isDirectory: true)
        let actionsURL = imagesURL.appendingPathComponent("actions", isDirectory: true)

        do {
            try fm.createDirectory(at: actionsURL, withIntermediateDirectories: true)
            let manifest = Self.pluginManifest
            try manifest.write(to: bundleURL.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
            try Self.pluginHTML.write(to: bundleURL.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)

            if let appIcon = NSApp.applicationIconImage {
                Self.writePNG(appIcon, size: 144, to: imagesURL.appendingPathComponent("plugin.png"))
                Self.writePNG(appIcon, size: 144, to: imagesURL.appendingPathComponent("key.png"))
                Self.writePNG(appIcon, size: 144, to: imagesURL.appendingPathComponent("dial.png"))
                Self.writePNG(appIcon, size: 56, to: imagesURL.appendingPathComponent("category.png"))
            }
            Self.generateActionIcons(into: actionsURL)

            if !config.isEnabled {
                var next = config
                next.isEnabled = true
                updateConfig(next)
            }

            let restart = Process()
            restart.executableURL = URL(fileURLWithPath: "/bin/sh")
            restart.arguments = ["-c", "pkill -x 'Stream Deck' 2>/dev/null || true; sleep 0.6; open -a 'Elgato Stream Deck' 2>/dev/null || true"]
            try? restart.run()

            lastStatus = "Installed plugin & restarted Stream Deck"
        } catch {
            lastStatus = "Plugin install failed: \(error.localizedDescription)"
        }
    }

    private static func writePNG(_ image: NSImage, size: CGFloat, to url: URL) {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func generateActionIcons(into outDir: URL) {
        let size = NSSize(width: 144, height: 144)
        let specs: [(String, String, NSColor, NSColor, NSColor?)] = [
            ("approve_people", "person.crop.circle.badge.checkmark", .white, NSColor(srgbRed: 0.35, green: 0.30, blue: 0.78, alpha: 1), nil),
            ("open_people", "person.2.fill", .white, NSColor(srgbRed: 0.30, green: 0.32, blue: 0.65, alpha: 1), nil),
            ("flag_pick", "flag.fill", NSColor(srgbRed: 0.25, green: 0.90, blue: 0.45, alpha: 1), NSColor(srgbRed: 0.10, green: 0.24, blue: 0.14, alpha: 1), nil),
            ("flag_pick_active", "flag.fill", .white, NSColor(srgbRed: 0.14, green: 0.62, blue: 0.28, alpha: 1), NSColor(srgbRed: 0.45, green: 1.0, blue: 0.62, alpha: 1)),
            ("flag_reject", "flag.slash.fill", NSColor(srgbRed: 1.0, green: 0.33, blue: 0.33, alpha: 1), NSColor(srgbRed: 0.28, green: 0.10, blue: 0.10, alpha: 1), nil),
            ("flag_reject_active", "flag.slash.fill", .white, NSColor(srgbRed: 0.72, green: 0.16, blue: 0.16, alpha: 1), NSColor(srgbRed: 1.0, green: 0.50, blue: 0.50, alpha: 1)),
            ("flag_clear", "flag", .lightGray, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("rate_0", "star.slash", .lightGray, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("rate_1", "star.fill", NSColor(srgbRed: 1.0, green: 0.76, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.24, green: 0.20, blue: 0.08, alpha: 1), nil),
            ("rate_2", "star.fill", NSColor(srgbRed: 1.0, green: 0.76, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.24, green: 0.20, blue: 0.08, alpha: 1), nil),
            ("rate_3", "star.fill", NSColor(srgbRed: 1.0, green: 0.76, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.24, green: 0.20, blue: 0.08, alpha: 1), nil),
            ("rate_4", "star.fill", NSColor(srgbRed: 1.0, green: 0.76, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.24, green: 0.20, blue: 0.08, alpha: 1), nil),
            ("rate_5", "star.fill", NSColor(srgbRed: 1.0, green: 0.76, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.24, green: 0.20, blue: 0.08, alpha: 1), nil),
            ("prev_photo", "chevron.left", .white, NSColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 1), nil),
            ("next_photo", "chevron.right", .white, NSColor(srgbRed: 0.16, green: 0.17, blue: 0.20, alpha: 1), nil),
            ("open_duckdevelop", "camera.aperture", .white, NSColor(srgbRed: 0.85, green: 0.52, blue: 0.10, alpha: 1), nil),
            ("open_flagged_duckdevelop", "wand.and.stars", NSColor(srgbRed: 1.0, green: 0.82, blue: 0.22, alpha: 1), NSColor(srgbRed: 0.26, green: 0.22, blue: 0.08, alpha: 1), nil),
            ("reveal_ducksort", "square.grid.2x2.fill", .white, NSColor(srgbRed: 0.08, green: 0.58, blue: 0.65, alpha: 1), nil),
            ("copy_routed", "doc.on.doc.fill", .white, NSColor(srgbRed: 0.10, green: 0.42, blue: 0.85, alpha: 1), nil),
            ("move_routed", "folder.fill", .white, NSColor(srgbRed: 0.10, green: 0.42, blue: 0.85, alpha: 1), nil),
            ("select_all", "checkmark.square.fill", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("clear_selection", "xmark.square", .lightGray, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("open_rules", "gearshape.fill", .white, NSColor(srgbRed: 0.20, green: 0.22, blue: 0.26, alpha: 1), nil),
            ("auto_enhance", "wand.and.stars", NSColor(srgbRed: 1.0, green: 0.82, blue: 0.22, alpha: 1), NSColor(srgbRed: 0.26, green: 0.22, blue: 0.08, alpha: 1), nil),
            ("auto_enhance_active", "wand.and.stars", NSColor(srgbRed: 0.14, green: 0.10, blue: 0.02, alpha: 1), NSColor(srgbRed: 0.98, green: 0.78, blue: 0.16, alpha: 1), NSColor(srgbRed: 1.0, green: 0.94, blue: 0.55, alpha: 1)),
            ("before_after", "rectangle.split.2x1.fill", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("undo", "arrow.uturn.backward", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("redo", "arrow.uturn.forward", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("reset_all", "arrow.counterclockwise", NSColor(srgbRed: 1.0, green: 0.45, blue: 0.40, alpha: 1), NSColor(srgbRed: 0.26, green: 0.12, blue: 0.12, alpha: 1), nil),
            ("export", "square.and.arrow.up", .white, NSColor(srgbRed: 0.05, green: 0.42, blue: 0.90, alpha: 1), nil),
            ("tab_edits", "slider.horizontal.3", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("tab_crop", "crop", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("tab_masks", "circle.lefthalf.filled", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("tab_repair", "bandage", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("tab_history", "clock.arrow.circlepath", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("cycle_tab", "arrow.triangle.2.circlepath", .white, NSColor(srgbRed: 0.18, green: 0.22, blue: 0.30, alpha: 1), nil),
            ("toggle_inspector", "sidebar.right", .white, NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1), nil),
            ("tag", "tag.fill", NSColor(srgbRed: 0.45, green: 0.80, blue: 1.0, alpha: 1), NSColor(srgbRed: 0.10, green: 0.22, blue: 0.32, alpha: 1), nil),
            ("exposure", "sun.max.fill", NSColor(srgbRed: 1.0, green: 0.84, blue: 0.28, alpha: 1), NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("contrast", "circle.lefthalf.filled", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("highlights", "sun.max.trianglebadge.exclamationmark", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("shadows", "moon.fill", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("whites", "circle.fill", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("blacks", "circle", .lightGray, NSColor(srgbRed: 0.12, green: 0.12, blue: 0.14, alpha: 1), nil),
            ("temperature", "thermometer.medium", NSColor(srgbRed: 1.0, green: 0.65, blue: 0.25, alpha: 1), NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("tint", "eyedropper", NSColor(srgbRed: 0.82, green: 0.55, blue: 1.0, alpha: 1), NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("vibrance", "sparkles", NSColor(srgbRed: 0.45, green: 0.90, blue: 1.0, alpha: 1), NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("saturation", "paintpalette.fill", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("clarity", "diamond.fill", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("dehaze", "cloud.sun.fill", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("zoom", "magnifyingglass", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("zoom_fit", "arrow.up.left.and.arrow.down.right", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("brush_size", "paintbrush.fill", .white, NSColor(srgbRed: 0.18, green: 0.18, blue: 0.20, alpha: 1), nil),
            ("scrub_photo", "photo.on.rectangle.angled", .white, NSColor(srgbRed: 0.16, green: 0.20, blue: 0.28, alpha: 1), nil),
            ("scrub_rating", "star.fill", NSColor(srgbRed: 1.0, green: 0.76, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.24, green: 0.20, blue: 0.08, alpha: 1), nil),
            ("none", "minus", NSColor(white: 0.35, alpha: 1), NSColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 1), nil),
        ]
        for (name, symbolName, fg, bg, ringColor) in specs {
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let rect = NSRect(origin: .zero, size: size)
            let path = NSBezierPath(roundedRect: rect.insetBy(dx: 3, dy: 3), xRadius: 24, yRadius: 24)
            bg.setFill()
            path.fill()
            if let ring = ringColor {
                ring.setStroke()
                path.lineWidth = 5
            } else {
                NSColor(white: 1.0, alpha: 0.12).setStroke()
                path.lineWidth = 2
            }
            path.stroke()
            let cfg = NSImage.SymbolConfiguration(pointSize: 64, weight: .semibold).applying(.init(paletteColors: [fg]))
            if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let s = sym.size
                sym.draw(in: NSRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2, width: s.width, height: s.height))
            }
            NSGraphicsContext.restoreGraphicsState()
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: outDir.appendingPathComponent("\(name).png"), options: .atomic)
            }
        }
    }

    private static let pluginManifest = """
    {
      "Name": "DuckSort & DuckDevelop",
      "Description": "Live Stream Deck+ control for DuckSort (127.0.0.1:47123) and DuckDevelop (127.0.0.1:47124). Auto-switches with the focused window.",
      "Author": "Duckwithkeys",
      "Version": "0.2.0",
      "SDKVersion": 2,
      "CodePath": "index.html",
      "Category": "DuckSort & DuckDevelop",
      "CategoryIcon": "images/category",
      "Icon": "images/plugin",
      "OS": [{ "Platform": "mac", "MinimumVersion": "14.0" }],
      "Software": { "MinimumVersion": "6.5" },
      "Actions": [
        {
          "UUID": "com.ducksort.streamdeck.key",
          "Name": "Duck Key Slot",
          "Tooltip": "Runs the configured LCD Key slot from DuckSort or DuckDevelop.",
          "Icon": "images/key",
          "States": [{ "Image": "images/key", "TitleAlignment": "bottom" }],
          "Controllers": ["Keypad"]
        },
        {
          "UUID": "com.ducksort.streamdeck.dial",
          "Name": "Duck Dial / Touch Strip",
          "Tooltip": "Maps Rotate, Dial In-Press, and Touchscreen Tap to your configured slot.",
          "Icon": "images/dial",
          "States": [{ "Image": "images/dial" }],
          "Controllers": ["Encoder"],
          "Encoder": {
            "layout": "$B1",
            "TriggerDescription": {
              "Rotate": "Adjust parameter or scrub",
              "Push": "Dial in-press action",
              "Touch": "Touchscreen tap action"
            }
          }
        }
      ]
    }
    """

    private static let pluginHTML = """
    <!DOCTYPE html><html><head><meta charset="utf-8"><title>DuckSort &amp; DuckDevelop</title></head><body><script>
    const PORTS = { ducksort: 47123, duckdevelop: 47124 };
    let ws = null;
    let forcedApp = null; // { app: "ducksort"|"duckdevelop", until: timestampMs }
    const contexts = new Map();
    const imageCache = new Map();
    async function safeFetchJSON(url, opts) { try { const r = await fetch(url, opts); return r.ok ? await r.json() : null; } catch (_) { return null; } }
    async function detectActiveAppAndState() {
      const [dd, ds] = await Promise.all([
        safeFetchJSON(`http://127.0.0.1:${PORTS.duckdevelop}/state`),
        safeFetchJSON(`http://127.0.0.1:${PORTS.ducksort}/state`),
      ]);
      if (forcedApp && Date.now() < forcedApp.until) {
        const targetState = forcedApp.app === "duckdevelop" ? dd : ds;
        if (targetState) return { app: forcedApp.app, state: targetState };
      } else {
        forcedApp = null;
      }
      if (ds && !dd) return { app: "ducksort", state: ds };
      if (dd && !ds) return { app: "duckdevelop", state: dd };
      if (!ds && !dd) return { app: "ducksort", state: null };
      if (dd.isActive && !ds.isActive) return { app: "duckdevelop", state: dd };
      if (ds.isActive && !dd.isActive) return { app: "ducksort", state: ds };
      return (dd.lastFocusedAt || 0) > (ds.lastFocusedAt || 0)
        ? { app: "duckdevelop", state: dd }
        : { app: "ducksort", state: ds };
    }
    async function fetchProfileAndCatalog(app) {
      const p = PORTS[app];
      const [profile, catalog] = await Promise.all([
        safeFetchJSON(`http://127.0.0.1:${p}/profile`),
        safeFetchJSON(`http://127.0.0.1:${p}/catalog`),
      ]);
      return { profile, catalog: catalog || [] };
    }
    function catalogItem(id, catalog) { return catalog.find(x => x.id === id) || null; }
    function titleFor(id, catalog) { const item = catalogItem(id, catalog); return item ? item.title : (id === "none" ? "" : id); }
    function iconNameFor(id, state, app) {
      if (!id || id === "none") return "none";
      if (id === "auto_enhance" && app === "duckdevelop" && state && state.autoToneApplied) return "auto_enhance_active";
      if (id === "flag_pick" && state) {
        if ((app === "duckdevelop" && state.flag === 1) || (app === "ducksort" && state.pick === 1)) return "flag_pick_active";
      }
      if (id === "flag_reject" && state) {
        if ((app === "duckdevelop" && state.flag === -1) || (app === "ducksort" && state.pick === -1)) return "flag_reject_active";
      }
      if (id.startsWith("tag:")) return "tag";
      if (id.startsWith("reset_")) return "reset_all";
      return id;
    }
    function formatDialValue(app, id, state, tapTitle) {
      if (!state) return tapTitle ? ("Tap: " + tapTitle) : "";
      if (app === "duckdevelop") {
        const c = state.controls || {};
        if (id === "exposure" && c.exposure !== undefined) return (c.exposure >= 0 ? "+" : "") + c.exposure.toFixed(2) + " EV";
        if (id === "temperature" && c.temperature !== undefined) return Math.round(c.temperature) + " K";
        if (id === "tint" && c.tint !== undefined) return (c.tint >= 0 ? "+" : "") + Math.round(c.tint);
        if (id === "zoom" && state.zoom !== undefined) return Math.round(state.zoom * 100) + "%";
        if (id === "brush_size" && state.brushSize !== undefined) return (state.brushSize * 100).toFixed(1) + "%";
        if (c[id] !== undefined) {
          const pct = Math.round(c[id] * 100);
          return (pct > 0 ? "+" : "") + pct;
        }
      } else {
        if (id === "scrub_photo") {
          const count = state.totalVisible || 0;
          return state.photo ? `${state.photo} (${count})` : `${count} photos`;
        }
        if (id === "scrub_rating") return state.rating ? `${state.rating}★` : "Unrated";
      }
      return tapTitle ? ("Tap: " + tapTitle) : "";
    }
    async function loadIconDataURL(name) {
      if (imageCache.has(name)) return imageCache.get(name);
      try {
        const res = await fetch(`images/actions/${name}.png`);
        if (!res.ok) return null;
        const blob = await res.blob();
        const url = await new Promise(r => { const fr = new FileReader(); fr.onload = () => r(fr.result); fr.readAsDataURL(blob); });
        imageCache.set(name, url);
        return url;
      } catch (_) { return null; }
    }
    async function sendCommand(app, action, delta) {
      const body = delta === undefined ? { action } : { action, delta };
      await safeFetchJSON(`http://127.0.0.1:${PORTS[app]}/command`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
      });
    }
    function keyIndexFromCoords(c) { return c ? ((c.row || 0) * 4 + (c.column || 0)) : 0; }
    async function refreshAllTitles() {
      if (!ws || ws.readyState !== 1 || contexts.size === 0) return;
      const { app, state } = await detectActiveAppAndState();
      const { profile, catalog } = await fetchProfileAndCatalog(app);
      if (!profile) return;
      for (const [ctx, info] of contexts.entries()) {
        if (info.action === "com.ducksort.streamdeck.key") {
          const idx = keyIndexFromCoords(info.coordinates) % 8;
          const actionID = (profile.keys && profile.keys[idx]) || "none";
          ws.send(JSON.stringify({ event: "setTitle", context: ctx, payload: { title: "", target: 0 } }));
          const iconName = iconNameFor(actionID, state, app);
          if (info.lastIcon !== iconName) {
            const img = (await loadIconDataURL(iconName)) || (await loadIconDataURL("none"));
            if (img) {
              ws.send(JSON.stringify({ event: "setImage", context: ctx, payload: { image: img, target: 0 } }));
              info.lastIcon = iconName;
            }
          }
        } else if (info.action === "com.ducksort.streamdeck.dial") {
          const idx = (info.coordinates ? info.coordinates.column : 0) % 4;
          const slot = profile.dials && profile.dials[idx];
          if (!slot) continue;
          const mainTitle = titleFor(slot.rotateActionID, catalog) || "Dial " + (idx + 1);
          const tapTitle = titleFor(slot.touchTapActionID, catalog);
          const iconName = iconNameFor(slot.rotateActionID !== "none" ? slot.rotateActionID : slot.pressActionID, state, app);
          const iconURL = await loadIconDataURL(iconName);
          const value = formatDialValue(app, slot.rotateActionID, state, tapTitle);
          const payload = { title: mainTitle, value };
          if (iconURL) payload.icon = iconURL;
          ws.send(JSON.stringify({ event: "setFeedback", context: ctx, payload }));
        }
      }
    }
    function connectElgatoStreamDeckSocket(inPort, inPluginUUID, inRegisterEvent) {
      ws = new WebSocket(`ws://127.0.0.1:${inPort}`);
      ws.onopen = () => {
        ws.send(JSON.stringify({ event: inRegisterEvent, uuid: inPluginUUID }));
        setInterval(refreshAllTitles, 200);
      };
      ws.onmessage = async (evt) => {
        let msg; try { msg = JSON.parse(evt.data); } catch (_) { return; }
        const { event, action, context, payload } = msg;
        if (event === "willAppear") { contexts.set(context, { action, coordinates: payload && payload.coordinates, lastIcon: null }); refreshAllTitles(); return; }
        if (event === "willDisappear") { contexts.delete(context); return; }
        const maybeSwitchApp = (id) => {
          if (id === "open_duckdevelop" || id === "open_flagged_duckdevelop") {
            forcedApp = { app: "duckdevelop", until: Date.now() + 2500 };
          } else if (id === "reveal_ducksort") {
            forcedApp = { app: "ducksort", until: Date.now() + 2500 };
          }
        };
        if (event === "keyDown") {
          const { app } = await detectActiveAppAndState();
          const { profile } = await fetchProfileAndCatalog(app);
          if (!profile) return;
          const actionID = profile.keys && profile.keys[keyIndexFromCoords(payload && payload.coordinates) % 8];
          if (actionID && actionID !== "none") {
            await sendCommand(app, actionID);
            maybeSwitchApp(actionID);
            setTimeout(refreshAllTitles, 60);
          }
          return;
        }
        if (event === "dialRotate" || event === "dialDown" || event === "touchTap") {
          const { app } = await detectActiveAppAndState();
          const { profile, catalog } = await fetchProfileAndCatalog(app);
          if (!profile) return;
          const slot = profile.dials && profile.dials[((payload && payload.coordinates) ? payload.coordinates.column : 0) % 4];
          if (!slot) return;
          if (event === "dialRotate") {
            const item = catalogItem(slot.rotateActionID, catalog);
            const step = (item && item.defaultStep) ? item.defaultStep : 0.05;
            await sendCommand(app, slot.rotateActionID, ((payload && payload.ticks) || 1) * (slot.sensitivity || 1.0) * step);
          } else if (event === "dialDown") {
            await sendCommand(app, slot.pressActionID);
            maybeSwitchApp(slot.pressActionID);
          } else if (event === "touchTap") {
            await sendCommand(app, slot.touchTapActionID);
            maybeSwitchApp(slot.touchTapActionID);
          }
          setTimeout(refreshAllTitles, 60);
        }
      };
    }
    </script></body></html>
    """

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
    @State private var dialSlotTab: Int = 0 // 0 = Rotate, 1 = In-Press, 2 = Touchscreen
    @State private var searchText: String = ""
    @State private var selectedCategory: String = "All"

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

            if !bridge.isStreamDeckAppInstalled {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Elgato Stream Deck app isn't installed yet.")
                        .font(.caption)
                    Spacer()
                    Button("Download from Elgato…") {
                        if let url = URL(string: "https://www.elgato.com/us/en/s/downloads") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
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
                    VStack(alignment: .leading, spacing: 8) {
                        Text("LCD Key \(idx + 1) Action")
                            .font(.subheadline.weight(.medium))
                        StreamDeckActionPickerView(
                            actions: StreamDeckAction.catalog,
                            selectedID: bridge.config.keys[idx],
                            searchText: $searchText,
                            selectedCategory: $selectedCategory
                        ) { val in
                            var next = bridge.config
                            next.keys[idx] = val
                            bridge.updateConfig(next)
                        }
                    }
                case .dial(let idx):
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Dial \(idx + 1)")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Picker("", selection: $dialSlotTab) {
                                Text("Rotate").tag(0)
                                Text("In-Press").tag(1)
                                Text("Touchscreen").tag(2)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 260)
                        }
                        let filteredActions = dialSlotTab == 0 ? StreamDeckAction.catalog.filter(\.isDialCapable) : StreamDeckAction.catalog
                        let currentID = dialSlotTab == 0
                            ? bridge.config.dials[idx].rotateActionID
                            : (dialSlotTab == 1 ? bridge.config.dials[idx].pressActionID : bridge.config.dials[idx].touchTapActionID)
                        StreamDeckActionPickerView(
                            actions: filteredActions,
                            selectedID: currentID,
                            searchText: $searchText,
                            selectedCategory: $selectedCategory
                        ) { val in
                            var next = bridge.config
                            if dialSlotTab == 0 {
                                next.dials[idx].rotateActionID = val
                            } else if dialSlotTab == 1 {
                                next.dials[idx].pressActionID = val
                            } else {
                                next.dials[idx].touchTapActionID = val
                            }
                            bridge.updateConfig(next)
                        }
                    }
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))

            HStack {
                Button("Install / Update Stream Deck Plugin") {
                    bridge.installStreamDeckPlugin()
                }
                .buttonStyle(.borderedProminent)
                Button("Auto-Populate Defaults") {
                    bridge.autoPopulateDefaults()
                }
                Button("Export Profile JSON…") {
                    bridge.exportProfilePanel()
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 680)
    }
}

private struct StreamDeckActionPickerView: View {
    let actions: [StreamDeckAction]
    let selectedID: String
    @Binding var searchText: String
    @Binding var selectedCategory: String
    let onSelect: (String) -> Void

    private var categories: [String] {
        var seen: Set<String> = []
        var list = ["All"]
        for act in actions where seen.insert(act.category).inserted {
            list.append(act.category)
        }
        return list
    }

    private var filtered: [StreamDeckAction] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let activeCat = categories.contains(selectedCategory) ? selectedCategory : "All"
        return actions.filter { act in
            if activeCat != "All" && act.category != activeCat { return false }
            if q.isEmpty { return true }
            return act.title.lowercased().contains(q) || act.category.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Search actions…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.callout)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(categories, id: \.self) { cat in
                        let active = (categories.contains(selectedCategory) ? selectedCategory : "All") == cat
                        Button { selectedCategory = cat } label: {
                            Text(cat)
                                .font(.caption.weight(active ? .semibold : .regular))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3)
                                .background(active ? Color.accentColor : Color.white.opacity(0.08), in: Capsule())
                                .foregroundStyle(active ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 6)], spacing: 6) {
                    ForEach(filtered) { act in
                        let isSelected = act.id == selectedID
                        Button { onSelect(act.id) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: act.systemImage)
                                    .font(.caption)
                                    .frame(width: 16)
                                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                Text(act.title)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.caption2.weight(.bold))
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(isSelected ? Color.accentColor : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 168)
        }
    }
}
