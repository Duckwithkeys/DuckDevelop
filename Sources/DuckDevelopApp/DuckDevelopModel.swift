//
//  DuckDevelopModel.swift
//  DuckDevelop
//
//  MainActor ViewModel bridging DuckDevelopFFI (RAWmakase Rust/Metal engine)
//  to DuckDevelop's native macOS SwiftUI + Liquid Glass UI.
//

import AppKit
import CoreGraphics
import DuckDevelopBinding
import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum PhotoSourcePairKind: String, Sendable {
    case raw = "RAW"
    case jpeg = "JPEG"
    case other = "IMAGE"
}

struct PairedPhotoSource: Equatable, Sendable {
    let rawURL: URL?
    let jpegURL: URL?
    let activeURL: URL

    var hasBoth: Bool { rawURL != nil && jpegURL != nil }

    var activeKind: PhotoSourcePairKind {
        let ext = activeURL.pathExtension.lowercased()
        if Self.rawExtensions.contains(ext) { return .raw }
        if ext == "jpg" || ext == "jpeg" { return .jpeg }
        return .other
    }

    static let rawExtensions: Set<String> = [
        "raf", "arw", "dng", "cr2", "cr3", "nef", "nrw", "orf", "rw2", "pef", "srw"
    ]

    static func discover(for url: URL) -> PairedPhotoSource {
        let dir = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let fm = FileManager.default
        let siblings = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []

        var foundRAW: URL? = nil
        var foundJPEG: URL? = nil

        for file in siblings {
            guard file.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(stem) == .orderedSame else {
                continue
            }
            let ext = file.pathExtension.lowercased()
            if rawExtensions.contains(ext) {
                foundRAW = file
            } else if ext == "jpg" || ext == "jpeg" {
                foundJPEG = file
            }
        }

        // Default to RAW when both exist (Photomator style)
        let preferred = foundRAW ?? foundJPEG ?? url
        return PairedPhotoSource(rawURL: foundRAW, jpegURL: foundJPEG, activeURL: preferred)
    }
}

struct DevelopControlSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let controlIDs: [String]

    static let all: [DevelopControlSection] = [
        DevelopControlSection(
            id: "wb",
            title: "White Balance",
            icon: "thermometer.sun",
            controlIDs: ["temperature", "tint", "incremental_temperature", "incremental_tint"]
        ),
        DevelopControlSection(
            id: "basic",
            title: "Basic Tone",
            icon: "sun.max",
            controlIDs: ["exposure", "contrast", "highlights", "shadows", "whites", "blacks"]
        ),
        DevelopControlSection(
            id: "presence",
            title: "Presence",
            icon: "sparkles",
            controlIDs: ["texture", "clarity", "dehaze", "vibrance", "saturation"]
        ),
        DevelopControlSection(
            id: "parametric",
            title: "Tone Curve (Parametric)",
            icon: "point.topleft.down.to.point.bottomright.curvepath",
            controlIDs: ["parametric_highlights", "parametric_lights", "parametric_darks", "parametric_shadows", "curve_saturation"]
        ),
        DevelopControlSection(
            id: "detail",
            title: "Sharpening & Denoise",
            icon: "camera.filters",
            controlIDs: [
                "sharpening_amount", "sharpening_radius", "sharpening_detail", "sharpening_masking",
                "ai_denoise_amount",
                "luminance_noise", "luminance_detail", "luminance_contrast",
                "color_noise", "color_noise_detail", "color_noise_smoothness"
            ]
        ),
        DevelopControlSection(
            id: "grading",
            title: "Color Grading",
            icon: "paintpalette",
            controlIDs: ["grading_blending", "grading_balance"]
        ),
        DevelopControlSection(
            id: "effects",
            title: "Effects & Vignette",
            icon: "circle.dashed",
            controlIDs: [
                "vignette_amount", "vignette_midpoint", "vignette_feather",
                "grain_amount", "grain_size", "grain_roughness"
            ]
        ),
        DevelopControlSection(
            id: "optics",
            title: "Lens & Transform",
            icon: "crop.rotate",
            controlIDs: [
                "straighten", "transform_vertical", "transform_horizontal",
                "transform_rotate", "transform_aspect", "transform_scale",
                "transform_offset_x", "transform_offset_y",
                "lens_distortion", "manual_distortion", "lens_vignetting",
                "lens_vignette_amount", "lens_vignette_midpoint"
            ]
        ),
        DevelopControlSection(
            id: "calibration",
            title: "Calibration",
            icon: "slider.horizontal.below.square.filled.and.square",
            controlIDs: [
                "shadow_tint",
                "red_primary_hue", "red_primary_saturation",
                "green_primary_hue", "green_primary_saturation",
                "blue_primary_hue", "blue_primary_saturation"
            ]
        ),
    ]
}

final class FrameRelay: FrameSink, @unchecked Sendable {
    var onFrame: (@Sendable (Frame) -> Void)?
    var onFailed: (@Sendable (UInt64, String) -> Void)?

    func frame(frame: Frame) {
        onFrame?(frame)
    }

    func failed(revision: UInt64, message: String) {
        onFailed?(revision, message)
    }
}

@MainActor
final class DuckDevelopModel: ObservableObject {
    @Published var photo: PhotoInfo? = nil
    @Published var sourcePair: PairedPhotoSource? = nil
    @Published var controls: [String: Control] = [:]
    @Published var curve: Curve? = nil
    @Published var history: History? = nil
    @Published var profiles: [ProfileInfo] = []
    @Published var activeProfile: String? = nil
    @Published var presets: [PresetInfo] = []
    @Published var hdrEnabled: Bool = false
    @Published var aiDenoiseEnabled: Bool = false

    @Published var renderedImage: NSImage? = nil
    @Published var scopeData: ScopeData? = nil
    @Published var renderStatusText: String = ""
    @Published var isBusy: Bool = false
    @Published var errorMessage: String? = nil
    @Published var statusToast: String? = nil

    // Viewer state
    @Published var zoomScale: CGFloat = 1.0
    @Published var panOffset: CGSize = .zero
    @Published var showScopes: Bool = true
    @Published var scopeMode: ScopeMode = .waveform
    @Published var isInspectorOpen: Bool = true
    @Published var rating: Int = 0
    @Published var pickFlag: Int = 0 // 1 = picked, -1 = rejected, 0 = none

    enum ScopeMode: String, CaseIterable, Identifiable {
        case waveform = "Waveform"
        case histogram = "Histogram"
        var id: String { rawValue }
    }

    private var editor: Editor?
    private var activeKey: UInt64 = 0
    private var minRevision: UInt64 = 0
    private var lastFrameRevision: UInt64 = 0

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dataDir = support.appendingPathComponent("DuckDevelop", isDirectory: true)
        let cacheDir = caches.appendingPathComponent("DuckDevelop", isDirectory: true)
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let relay = FrameRelay()
        relay.onFrame = { [weak self] frame in
            let image = Self.makeNSImage(from: frame)
            let scope = ScopeData.compute(rgba: frame.rgba, width: Int(frame.width), height: Int(frame.height))
            let rev = frame.revision
            let ms = frame.renderMs
            let gpu = frame.gpu
            let draft = frame.draft
            Task { @MainActor [weak self] in
                guard let self, rev >= self.minRevision, rev >= self.lastFrameRevision else { return }
                self.lastFrameRevision = rev
                self.renderedImage = image
                if let scope { self.scopeData = scope }
                let backend = gpu ? "Metal" : "CPU"
                self.renderStatusText = String(format: "%@ · %.1f ms%@", backend, ms, draft ? " (draft)" : "")
            }
        }
        relay.onFailed = { [weak self] _, message in
            Task { @MainActor [weak self] in
                self?.errorMessage = message
            }
        }

        do {
            let cfg = Config(
                dataDir: dataDir.path,
                cacheDir: cacheDir.path,
                buildId: "duckdevelop-0.1.0",
                gpu: true
            )
            let ed = try Editor(config: cfg, sink: relay)
            self.editor = ed
            self.presets = ed.presets()
            ed.setView(maxEdge: 1800)
        } catch {
            self.errorMessage = "Engine failed to initialize: \(error.localizedDescription)"
        }
    }

    func openPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = "Open Photo in DuckDevelop"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openPhoto(url: url)
    }

    func openPhoto(url: URL, forceSpecificFile: Bool = false) {
        guard let editor else { return }
        let pair: PairedPhotoSource
        if forceSpecificFile {
            let discovered = PairedPhotoSource.discover(for: url)
            pair = PairedPhotoSource(rawURL: discovered.rawURL, jpegURL: discovered.jpegURL, activeURL: url)
        } else {
            pair = PairedPhotoSource.discover(for: url)
        }
        sourcePair = pair
        let targetURL = pair.activeURL
        let recipePath = sidecarURL(for: targetURL).path

        let key = editor.ask()
        activeKey = key
        isBusy = true
        errorMessage = nil
        zoomScale = 1.0
        panOffset = .zero

        Task.detached(priority: .userInitiated) { [editor] in
            do {
                let opened = try editor.open(key: key, path: targetURL.path, recipePath: recipePath)
                await MainActor.run { [weak self] in
                    guard let self, self.activeKey == key else { return }
                    self.minRevision = opened.revision
                    self.lastFrameRevision = 0
                    self.apply(state: opened.state)
                    self.isBusy = false
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.activeKey == key else { return }
                    self.isBusy = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func switchSource(to kind: PhotoSourcePairKind) {
        guard let pair = sourcePair else { return }
        if kind == .raw, let raw = pair.rawURL, raw != pair.activeURL {
            openPhoto(url: raw, forceSpecificFile: true)
        } else if kind == .jpeg, let jpg = pair.jpegURL, jpg != pair.activeURL {
            openPhoto(url: jpg, forceSpecificFile: true)
        }
    }

    func setControl(_ id: String, value: Float, held: Bool) {
        guard let editor, activeKey != 0 else { return }
        do {
            let updated = try editor.setParameter(key: activeKey, name: id, value: value, held: held)
            controls[updated.id] = updated
            history = editor.history()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func resetControl(_ id: String) {
        guard let editor, activeKey != 0 else { return }
        do {
            let updated = try editor.resetParameter(key: activeKey, name: id)
            controls[updated.id] = updated
            history = editor.history()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func releaseGesture() {
        guard let editor, activeKey != 0 else { return }
        editor.release(key: activeKey)
        history = editor.history()
    }

    func autoTone() {
        guard let editor, activeKey != 0 else { return }
        let key = activeKey
        isBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                let st = try editor.autoTone(key: key)
                await MainActor.run { [weak self] in
                    guard let self, self.activeKey == key else { return }
                    self.apply(state: st)
                    self.isBusy = false
                    self.flashToast("Auto Tone Applied")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isBusy = false
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func autoWhiteBalance() {
        guard let editor, activeKey != 0 else { return }
        let key = activeKey
        isBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                let st = try editor.autoWhiteBalance(key: key)
                await MainActor.run { [weak self] in
                    guard let self, self.activeKey == key else { return }
                    self.apply(state: st)
                    self.isBusy = false
                    self.flashToast("Auto White Balance")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isBusy = false
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func resetAll() {
        guard let editor, activeKey != 0 else { return }
        do {
            let st = try editor.resetAll(key: activeKey)
            apply(state: st)
            flashToast("Reset to Default")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func applyPreset(_ preset: PresetInfo) {
        guard let editor, activeKey != 0 else { return }
        let key = activeKey
        isBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                let st = try editor.applyPreset(key: key, presetId: preset.id)
                await MainActor.run { [weak self] in
                    guard let self, self.activeKey == key else { return }
                    self.apply(state: st)
                    self.isBusy = false
                    self.flashToast("Preset: \(preset.name)")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isBusy = false
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func selectProfile(_ name: String) {
        guard let editor, activeKey != 0 else { return }
        do {
            let st = try editor.setProfile(key: activeKey, profileName: name)
            apply(state: st)
            flashToast("Profile: \(name)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setHDR(_ enabled: Bool) {
        guard let editor, activeKey != 0 else { return }
        do {
            let st = try editor.setHdr(key: activeKey, enabled: enabled)
            apply(state: st)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setAIDenoise(_ enabled: Bool) {
        guard let editor, activeKey != 0 else { return }
        do {
            let st = try editor.setAiDenoise(key: activeKey, enabled: enabled)
            apply(state: st)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func curveInsert(x: Float, y: Float) -> UInt32? {
        guard let editor, activeKey != 0 else { return nil }
        do {
            let res = try editor.curveInsert(key: activeKey, x: x, y: y)
            curve = res.curve
            history = editor.history()
            return res.index
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func curveMove(index: UInt32, x: Float, y: Float, held: Bool) {
        guard let editor, activeKey != 0 else { return }
        do {
            curve = try editor.curveMove(key: activeKey, index: index, x: x, y: y, held: held)
            history = editor.history()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func curveRemove(index: UInt32) {
        guard let editor, activeKey != 0 else { return }
        do {
            curve = try editor.curveRemove(key: activeKey, index: index)
            history = editor.history()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func curveReset() {
        guard let editor, activeKey != 0 else { return }
        do {
            curve = try editor.curveReset(key: activeKey)
            history = editor.history()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func undo() {
        guard let editor, activeKey != 0 else { return }
        do {
            let st = try editor.undo(key: activeKey)
            apply(state: st)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func redo() {
        guard let editor, activeKey != 0 else { return }
        do {
            let st = try editor.redo(key: activeKey)
            apply(state: st)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveSidecar() {
        guard let editor, activeKey != 0, let pair = sourcePair else { return }
        let outURL = sidecarURL(for: pair.activeURL)
        let key = activeKey
        Task.detached(priority: .userInitiated) {
            do {
                try editor.saveEdit(key: key, path: outURL.path)
                await MainActor.run { [weak self] in
                    self?.history = editor.history()
                    self?.flashToast("Saved \(outURL.lastPathComponent)")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func exportPhoto() {
        guard let editor, activeKey != 0, let photo else { return }
        guard let snap = try? editor.snapshot(key: activeKey) else { return }

        let panel = NSSavePanel()
        let stem = URL(fileURLWithPath: photo.name).deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(stem).jpg"
        panel.allowedContentTypes = [.jpeg, .tiff, .png]
        panel.allowsOtherFileTypes = true
        panel.title = "Export Edited Photo"
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        isBusy = true
        Task.detached(priority: .userInitiated) {
            do {
                let notice = try snap.export(path: dest.path)
                await MainActor.run { [weak self] in
                    self?.isBusy = false
                    self?.flashToast(notice ?? "Exported \(dest.lastPathComponent)")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isBusy = false
                    self?.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func sidecarURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("duckdevelop")
    }

    private func apply(state: EditorState) {
        photo = state.photo
        var map: [String: Control] = [:]
        for c in state.controls { map[c.id] = c }
        controls = map
        curve = state.curve
        history = state.history
        profiles = state.profiles
        activeProfile = state.activeProfile
        hdrEnabled = state.hdr
        aiDenoiseEnabled = state.aiDenoise
    }

    private func flashToast(_ text: String) {
        statusToast = text
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if self?.statusToast == text {
                self?.statusToast = nil
            }
        }
    }

    private nonisolated static func makeNSImage(from frame: Frame) -> NSImage? {
        let w = Int(frame.width)
        let h = Int(frame.height)
        guard w > 0, h > 0, frame.rgba.count >= w * h * 4 else { return nil }
        let data = Data(frame.rgba)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else {
            return nil
        }
        return NSImage(cgImage: cg, size: NSSize(width: w, height: h))
    }
}
