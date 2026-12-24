//
//  DuckDevelopModel.swift
//  DuckDevelop
//
//  Main @MainActor state model for DuckDevelop:
//  - RAW + JPEG pairing (Photomator-style, defaults to RAW, toggleable to JPEG)
//  - Full RAWmakase Develop state (60 sliders, Crop, HSL, Grading, Lens, Retouch, Red-Eye, Masks)
//  - Per-model on-demand ONNX downloads (Subject/Background, Sky, AI Denoise, Lensfun)
//  - XMP Flags & Stars sidecar persistence + History timeline
//

import AppKit
import Combine
import DuckDevelopBinding
import DuckDevelopCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Inspector Tabs & Tool Enums

enum DevelopInspectorTab: String, CaseIterable, Identifiable {
    case edits = "Edits"
    case crop = "Crop"
    case masks = "Masks"
    case repair = "Repair"
    case history = "History"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .edits: return "slider.horizontal.3"
        case .crop: return "crop"
        case .masks: return "circle.lefthalf.filled"
        case .repair: return "bandage"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

enum PhotoFlag: Int, CaseIterable, Sendable {
    case none = 0
    case picked = 1
    case rejected = -1
}

enum MaskOverlayStyle: String, CaseIterable, Identifiable, Sendable {
    case ruby = "Ruby Red"
    case green = "Green"
    case white = "White"
    case bw = "B&W Mask"

    var id: String { rawValue }
}

enum CropAspectRatio: String, CaseIterable, Identifiable {
    case free = "Free"
    case original = "Original"
    case r1x1 = "1:1"
    case r4x3 = "4:3"
    case r3x2 = "3:2"
    case r16x9 = "16:9"
    case r5x4 = "5:4"
    case r4x5 = "4:5"
    case r9x16 = "9:16"

    var id: String { rawValue }

    func ratio(originalAspect: CGFloat) -> CGFloat? {
        switch self {
        case .free: return nil
        case .original: return originalAspect > 0 ? originalAspect : 1.5
        case .r1x1: return 1.0
        case .r4x3: return 4.0 / 3.0
        case .r3x2: return 3.0 / 2.0
        case .r16x9: return 16.0 / 9.0
        case .r5x4: return 5.0 / 4.0
        case .r4x5: return 4.0 / 5.0
        case .r9x16: return 9.0 / 16.0
        }
    }
}

enum CropOverlayType: String, CaseIterable, Identifiable {
    case ruleOfThirds = "Rule of Thirds"
    case goldenSpiral = "Golden Spiral"
    case goldenRatio = "Golden Ratio"
    case triangles = "Triangle"
    case center = "Center"
    case grid = "Grid"
    case none = "None"

    var id: String { rawValue }
}

enum ExportFormat: String, CaseIterable, Identifiable {
    case jpeg = "JPEG"
    case tiff = "TIFF (16-bit)"
    case jxl = "JPEG XL"

    var id: String { rawValue }
    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .tiff: return "tif"
        case .jxl: return "jxl"
        }
    }
}

struct FilmstripItem: Identifiable, Equatable {
    let id = UUID()
    let source: PairedPhotoSource
    var thumbnail: NSImage?
}

struct HistoryEntry: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let timestamp: Date
}

// MARK: - RAW + JPEG Pairing

struct PairedPhotoSource: Equatable, Sendable {
    enum ActiveKind: String, CaseIterable, Sendable {
        case raw = "RAW"
        case jpeg = "JPEG"
    }

    let rawURL: URL?
    let jpegURL: URL?
    var active: ActiveKind

    var activeURL: URL? {
        switch active {
        case .raw: return rawURL ?? jpegURL
        case .jpeg: return jpegURL ?? rawURL
        }
    }

    var hasBoth: Bool { rawURL != nil && jpegURL != nil }

    var renderedLabel: String {
        guard let ext = jpegURL?.pathExtension.lowercased(), !ext.isEmpty else { return "JPEG" }
        switch ext {
        case "jpg", "jpeg": return "JPEG"
        case "hif": return "HIF"
        case "heif": return "HEIF"
        case "heic": return "HEIC"
        case "png": return "PNG"
        case "tif", "tiff": return "TIFF"
        case "jxl": return "JXL"
        case "webp": return "WEBP"
        default: return ext.uppercased()
        }
    }

    var baseName: String {
        (rawURL ?? jpegURL)?.deletingPathExtension().lastPathComponent ?? "Untitled"
    }

    var recipeSidecarURL: URL? {
        guard let url = activeURL else { return nil }
        return url.deletingPathExtension().appendingPathExtension("duckdevelop")
    }

    var xmpSidecarURL: URL? {
        guard let url = rawURL ?? jpegURL else { return nil }
        return url.deletingPathExtension().appendingPathExtension("xmp")
    }

    static let rawExtensions: Set<String> = [
        "raf", "dng", "arw", "cr2", "cr3", "nef", "nrw", "orf", "rw2", "pef", "srw", "iiq", "3fr"
    ]
    static let renderedExtensions: Set<String> = [
        "jpg", "jpeg", "hif", "heic", "heif", "png", "tif", "tiff", "jxl", "webp"
    ]

    static func discover(for url: URL) -> PairedPhotoSource {
        let ext = url.pathExtension.lowercased()
        let dir = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let fm = FileManager.default

        var foundRaw: URL? = rawExtensions.contains(ext) ? url : nil
        var foundJpeg: URL? = renderedExtensions.contains(ext) ? url : nil

        if let siblings = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for sibling in siblings {
                guard sibling.deletingPathExtension().lastPathComponent.caseInsensitiveCompare(stem) == .orderedSame else {
                    continue
                }
                let sibExt = sibling.pathExtension.lowercased()
                if foundRaw == nil, rawExtensions.contains(sibExt) {
                    foundRaw = sibling
                } else if foundJpeg == nil, renderedExtensions.contains(sibExt) {
                    foundJpeg = sibling
                }
            }
        }
        return PairedPhotoSource(rawURL: foundRaw, jpegURL: foundJpeg, active: foundRaw != nil ? .raw : .jpeg)
    }
}

// MARK: - XMP Flags & Stars Helper

enum XMPRatingFlagStore {
    static func read(from xmpURL: URL) -> (rating: Int, flag: PhotoFlag) {
        guard let text = try? String(contentsOf: xmpURL, encoding: .utf8) else {
            return (0, .none)
        }
        var rating = 0
        if let r = extractInt(pattern: #"xmp:Rating="(-?\d+)""#, in: text)
            ?? extractInt(pattern: #"<xmp:Rating>(-?\d+)</xmp:Rating>"#, in: text) {
            rating = min(5, max(0, r))
        }
        var flag: PhotoFlag = .none
        if let pick = extractInt(pattern: #"digiKam:PickLabel="(\d+)""#, in: text) {
            if pick == 3 { flag = .picked }
            else if pick == 1 { flag = .rejected }
        } else if text.contains("xmp:Label=\"Picked\"") || text.contains("xmp:Label=\"Green\"") {
            flag = .picked
        } else if text.contains("xmp:Label=\"Rejected\"") || text.contains("xmp:Label=\"Red\"") {
            flag = .rejected
        }
        return (rating, flag)
    }

    static func write(rating: Int, flag: PhotoFlag, to xmpURL: URL) {
        let pickVal: Int
        let labelVal: String
        switch flag {
        case .picked:
            pickVal = 3
            labelVal = "Picked"
        case .rejected:
            pickVal = 1
            labelVal = "Rejected"
        case .none:
            pickVal = 0
            labelVal = ""
        }
        if var text = try? String(contentsOf: xmpURL, encoding: .utf8), text.contains("rdf:Description") {
            text = replaceOrInsertAttr(in: text, key: "xmp:Rating", value: "\(rating)")
            text = replaceOrInsertAttr(in: text, key: "digiKam:PickLabel", value: "\(pickVal)")
            if !labelVal.isEmpty {
                text = replaceOrInsertAttr(in: text, key: "xmp:Label", value: labelVal)
            }
            try? text.write(to: xmpURL, atomically: true, encoding: .utf8)
            return
        }
        let xml = """
        <?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:digiKam="http://www.digikam.org/ns/1.0/"
            xmp:Rating="\(rating)"
            digiKam:PickLabel="\(pickVal)"\(labelVal.isEmpty ? "" : "\n            xmp:Label=\"\(labelVal)\"")/>
         </rdf:RDF>
        </x:xmpmeta>
        <?xpacket end="w"?>
        """
        try? xml.write(to: xmpURL, atomically: true, encoding: .utf8)
    }

    private static func extractInt(pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }

    private static func replaceOrInsertAttr(in text: String, key: String, value: String) -> String {
        let pattern = "\(key)=\"[^\"]*\""
        if let regex = try? NSRegularExpression(pattern: pattern),
           regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil {
            return regex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "\(key)=\"\(value)\""
            )
        }
        if let range = text.range(of: "<rdf:Description") {
            var copy = text
            copy.insert(contentsOf: " \(key)=\"\(value)\"", at: range.upperBound)
            return copy
        }
        return text
    }
}

// MARK: - Frame Relay

private final class FrameRelay: FrameSink, @unchecked Sendable {
    var onFrame: (@Sendable (Frame) -> Void)?
    var onFailed: (@Sendable (String) -> Void)?

    func frame(frame: Frame) { onFrame?(frame) }
    func failed(revision: UInt64, message: String) { onFailed?(message) }
}

private final class MergeProgressRelay: MergeProgressSink, @unchecked Sendable {
    let onProgress: @Sendable (String, Float) -> Void
    init(_ onProgress: @escaping @Sendable (String, Float) -> Void) { self.onProgress = onProgress }
    func progress(stage: String, fraction: Float) { onProgress(stage, fraction) }
}

// MARK: - Main ViewModel

@MainActor
final class DuckDevelopModel: ObservableObject {
    enum ScopeMode: String, CaseIterable, Identifiable {
        case waveform = "Waveform"
        case histogram = "Histogram"
        var id: String { rawValue }
    }

    // Multi-Photo Filmstrip
    @Published var filmstrip: [FilmstripItem] = []
    @Published var currentFilmstripIndex: Int = 0

    // Export Sheet State
    @Published var showExportSheet = false
    @Published var exportFormat: ExportFormat = .jpeg
    @Published var exportQuality: Double = 92
    @Published var exportSuperRes: SuperResolutionMode = .off
    @Published var exportDeband: DebandLevel = .off
    @Published var repairMode: RepairMode = .aiRemove
    @Published var repairBrushRadius: CGFloat = 0.012
    @Published var repairBrushErase: Bool = false
    @Published var repairFeather: CGFloat = 0.45
    @Published var repairOpacity: CGFloat = 1.0
    @Published var repairStrokes: [RepairStroke] = []
    struct AppliedRepairOp: Sendable {
        let mode: RepairMode
        let strokes: [RepairStroke]
        let radiusFraction: CGFloat
        let feather: CGFloat
        let opacity: CGFloat
        let cloneSource: CGPoint?
    }

    @Published var cloneSourcePoint: CGPoint? = nil
    @Published var isApplyingRepair = false
    @Published var canUndoRepair = false
    private var repairUndoStack: [NSImage] = []
    private var appliedRepairOps: [AppliedRepairOp] = []

    var hasRepairStrokes: Bool {
        repairStrokes.contains { !$0.erase && !$0.points.isEmpty }
    }

    func clearRepairStroke() {
        repairStrokes.removeAll()
    }

    func undoLastRepair() {
        guard let prev = repairUndoStack.popLast() else { return }
        if !appliedRepairOps.isEmpty { appliedRepairOps.removeLast() }
        canUndoRepair = !repairUndoStack.isEmpty
        previewImage = prev
        previewBuffer = nil
        regionImage = nil
        regionRectNormalized = nil
        statusBanner = "Undid last repair"
    }

    func applyRepairStroke() {
        guard let img = previewImage,
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
              hasRepairStrokes else { return }

        let beforeImage = img
        let mode = repairMode
        let strokes = repairStrokes.filter { !$0.points.isEmpty }
        let radius = repairBrushRadius
        let feather = repairFeather
        let opacity = repairOpacity
        let srcPt = cloneSourcePoint

        isApplyingRepair = true
        if mode == .aiRemove {
            statusBanner = "Running LaMa AI Object Removal..."
        }

        Task.detached(priority: .userInitiated) {
            do {
                let resultCG: CGImage
                switch mode {
                case .aiRemove:
                    resultCG = try await RepairService.applyLaMa(
                        to: cg,
                        strokes: strokes,
                        radiusFraction: radius
                    )
                case .clone:
                    guard let src = srcPt else {
                        await MainActor.run { [weak self] in
                            self?.isApplyingRepair = false
                            self?.statusBanner = "⌥-click on the photo first to set a Clone source point."
                        }
                        return
                    }
                    resultCG = RepairService.applyCloneStamp(
                        to: cg,
                        sourceNormalized: src,
                        strokes: strokes,
                        radiusFraction: radius,
                        feather: feather,
                        opacity: opacity
                    )
                }
                let op = AppliedRepairOp(
                    mode: mode,
                    strokes: strokes,
                    radiusFraction: radius,
                    feather: feather,
                    opacity: opacity,
                    cloneSource: srcPt
                )
                let outImage = NSImage(cgImage: resultCG, size: NSSize(width: resultCG.width, height: resultCG.height))
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.repairUndoStack.append(beforeImage)
                    if self.repairUndoStack.count > 12 { self.repairUndoStack.removeFirst() }
                    self.appliedRepairOps.append(op)
                    self.canUndoRepair = true
                    self.previewImage = outImage
                    self.previewBuffer = nil
                    // Exit zoomed-in region tile mode so future Edits (Exposure, Color, etc.) render full-frame with repairs preserved!
                    self.regionImage = nil
                    self.regionRectNormalized = nil
                    if self.isInRegionView {
                        self.isInRegionView = false
                        self.editor?.setView(maxEdge: 2048)
                    }
                    self.repairStrokes.removeAll()
                    self.isApplyingRepair = false
                    self.recordHistory(mode == .aiRemove ? "AI Remove (LaMa)" : "Clone Stamp")
                    if mode == .aiRemove {
                        self.statusBanner = "AI Remove applied"
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isApplyingRepair = false
                    self?.statusBanner = "Repair failed: \(error.localizedDescription)"
                }
            }
        }
    }

    // Mask overlay & brush state
    @Published var showMaskOverlay = true {
        didSet { refreshMaskOverlayIfNeeded() }
    }
    @Published var maskOverlayStyle: MaskOverlayStyle = .ruby {
        didSet { refreshMaskOverlayIfNeeded() }
    }
    @Published var maskOverlayImage: NSImage?
    @Published var isEditingMaskSlider = false {
        didSet { refreshMaskOverlayIfNeeded() }
    }
    @Published var isSpacePanning = false
    @Published var selectedMaskComponentIndex: UInt32?
    @Published var maskBrushRadius: Float = 0.05
    @Published var maskBrushFeather: Float = 0.5
    @Published var maskBrushFlow: Float = 1.0
    @Published var maskBrushDensity: Float = 1.0
    @Published var maskBrushAutoMask = false
    @Published var maskBrushErase = false

    // Photo & Render State
    @Published var pairedSource: PairedPhotoSource?
    @Published var photoInfo: PhotoInfo?
    @Published var previewImage: NSImage?
    @Published var previewBuffer: PreviewPixelBuffer?
    @Published var regionImage: NSImage?
    @Published var regionRectNormalized: CGRect?
    @Published var scopeData: ScopeData?
    @Published var renderMs: Double = 0
    @Published var isLoading = false
    @Published var isExporting = false
    @Published var statusBanner: String? {
        didSet {
            bannerDismissTask?.cancel()
            guard statusBanner != nil else { return }
            bannerDismissTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                self?.statusBanner = nil
            }
        }
    }
    private var bannerDismissTask: Task<Void, Never>?

    // Inspector & Navigation
    @Published var activeTab: DevelopInspectorTab = .edits {
        didSet { refreshMaskOverlayIfNeeded() }
    }
    @Published var previousTab: DevelopInspectorTab = .edits
    @Published var draftCrop: (l: Float, t: Float, r: Float, b: Float)?
    private var preCropSnapshot: (l: Float, t: Float, r: Float, b: Float)?
    @Published var showInspector = true
    @Published var showScopeHUD = true
    @Published var isAutoToneApplied = false
    private var autoToneAppliedKeys: Set<String> = []

    private var currentAutoToneKey: String? {
        pairedSource?.recipeSidecarURL?.path ?? pairedSource?.activeURL?.path
    }
    @Published var zoomScale: CGFloat = 1.0
    @Published var panOffset: CGSize = .zero

    // Flags & Stars
    @Published var rating: Int = 0
    @Published var flag: PhotoFlag = .none

    // Core Controls, Curve, Presets, Profiles
    @Published var controls: [String: Control] = [:]
    @Published var curveState: Curve?
    @Published var history: History?
    @Published var presets: [PresetInfo] = []
    @Published var profiles: [ProfileInfo] = []
    @Published var activeProfile: String?
    @Published var isHDR = false
    @Published var isAIDenoise = false

    // Extended Develop State (Crop, HSL, Grading, Lens, Retouch, Red-Eye, Masks)
    @Published var extended: ExtendedState? {
        didSet {
            maskOverlayRevision &+= 1
            refreshMaskOverlayIfNeeded()
        }
    }

    // Tool-specific UI state
    @Published var isWBEyedropperActive = false
    @Published var isMixerTATActive = false
    @Published var isCurveTATActive = false
    @Published var curveHoverLuma: Float? = nil
    @Published var mixerTATComponent: UInt8 = 0 // 0=Hue, 1=Sat, 2=Lum
    @Published var isPointColorPickerActive = false
    @Published var isColorRangePickerActive = false
    var colorRangePendingMaskIndex: UInt32 = 0
    var colorRangePendingOp: String = "Add"
    @Published var beforeAfterMode: BeforeAfterMode = .off
    @Published var beforeImage: NSImage?
    @Published var beforeAfterSplit: CGFloat = 0.5
    @Published var customBeforeRecipeJSON: String?
    @Published var showMergeSheet = false
    @Published var showExtensionsSheet = false
    @Published var mergeMode: Int = 0
    @Published var isMerging = false
    @Published var mergeStageText: String = ""
    @Published var mergeProgress: Double = 0
    @Published var detectedLensName: String = ""
    @Published var disabledPanels: Set<String> = []
    private var panelControlSnapshots: [String: [String: Float]] = [:]
    private var panelExtSnapshots: [String: ExtendedState] = [:]
    @Published var cropAspectRatio: CropAspectRatio = .original
    @Published var cropOverlay: CropOverlayType = .ruleOfThirds
    @Published var spotModeIsClone = false
    @Published var spotRadius: Float = 0.022
    @Published var spotFeather: Float = 0.5
    @Published var spotOpacity: Float = 1.0
    @Published var selectedSpotIndex: UInt32?
    @Published var redEyeIsPet = false
    @Published var redEyePupilSize: Float = 0.5
    @Published var redEyeDarken: Float = 0.5
    @Published var selectedRedEyeIndex: UInt32?
    @Published var selectedMaskIndex: UInt32? {
        didSet {
            if selectedMaskIndex != oldValue {
                maskOverlayImage = nil
            }
            refreshMaskOverlayIfNeeded()
        }
    }

    // Per-Model AI Downloads & Mask Generation
    @Published var modelPacks: [ModelPackStatus] = []
    @Published var pendingModelDownloadPrompt: String? // "subject" | "sky" | "denoise"
    @Published var isGeneratingAIMask = false
    @Published var historyEntries: [HistoryEntry] = []

    private var maskOverlayRevision: UInt64 = 0
    private var cachedMaskOverlay: (key: UInt64, maskIndex: UInt32, rev: UInt64, overlay: MaskOverlay)?
    private var maskOverlayTask: Task<Void, Never>?

    private var editor: Editor?
    private let relay = FrameRelay()
    var currentKey: UInt64?
    private var shownRevision: UInt64 = 0
    private var latestFrameRGBA: Data?
    private var latestFrameWidth: UInt32 = 0
    private var latestFrameHeight: UInt32 = 0
    private var downloadPollTimer: Timer?
    private var autoSaveTask: Task<Void, Never>?
    private var pendingResetSidecarDeletion = false
    private var viewportRegionTask: Task<Void, Never>?
    private var repairReplayTask: Task<Void, Never>?
    private var isInRegionView = false

    init() {
        setupEngine()
        loadInitialCLIArguments()
        registerDuckSortCommandListener()
    }

    private func registerDuckSortCommandListener() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.ducksort.duckdevelop.command"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo else { return }
            let action = info["action"] as? String ?? "open"
            let paths = (info["paths"] as? [String]) ?? []
            let urls = paths.map { URL(fileURLWithPath: $0) }
            let formatRaw = info["format"] as? String ?? ExportFormat.jpeg.rawValue
            let quality = (info["quality"] as? Int) ?? 92
            let outDirPath = info["outDir"] as? String
            Task { @MainActor [weak self] in
                guard let self else { return }
                NSApp.unhide(nil)
                let mainWindows = NSApp.windows.filter { $0.canBecomeMain }
                var showedWindow = false
                for win in mainWindows {
                    if win.isMiniaturized { win.deminiaturize(nil) }
                    win.makeKeyAndOrderFront(nil)
                    showedWindow = true
                }
                if !showedWindow, Bundle.main.bundleURL.pathExtension == "app" {
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = true
                    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
                }
                NSApp.activate(ignoringOtherApps: true)
                if !urls.isEmpty {
                    self.openPhotos(urls: urls)
                }
                if action == "export", let outDirPath {
                    let fmt = ExportFormat(rawValue: formatRaw) ?? .jpeg
                    self.batchExportToDirectory(URL(fileURLWithPath: outDirPath), format: fmt, quality: UInt8(clamping: quality))
                }
            }
        }
    }

    func batchExportToDirectory(_ outDir: URL, format: ExportFormat, quality: UInt8) {
        guard let editor, !filmstrip.isEmpty else { return }
        if history?.unsaved == true { saveRecipe() }
        let items = filmstrip.map { $0.source }
        isExporting = true
        statusBanner = "Exporting \(items.count) photos for DuckSort..."
        Task.detached(priority: .userInitiated) {
            var done = 0
            for src in items {
                guard let photoURL = src.activeURL else { continue }
                let sidecar = src.recipeSidecarURL
                let recipePath = sidecar.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.path : nil }
                let destURL = outDir.appendingPathComponent("\(src.baseName).\(format.fileExtension)")
                do {
                    let key = editor.ask()
                    _ = try editor.open(key: key, path: photoURL.path, recipePath: recipePath)
                    let snap = try editor.snapshot(key: key)
                    _ = try snap.exportWithQuality(path: destURL.path, quality: quality)
                    done += 1
                    let progressDone = done
                    await MainActor.run { [weak self] in
                        self?.statusBanner = "Exported \(progressDone) / \(items.count)..."
                    }
                } catch {}
            }
            let finalDone = done
            await MainActor.run { [weak self] in
                self?.isExporting = false
                self?.statusBanner = "Exported \(finalDone) of \(items.count) photos to \(outDir.lastPathComponent)"
                if let idx = self?.currentFilmstripIndex {
                    self?.loadFilmstripItem(at: idx)
                }
            }
        }
    }

    private func loadInitialCLIArguments() {
        var urls: [URL] = []
        for arg in CommandLine.arguments {
            if arg.hasPrefix("--photo=") {
                let path = String(arg.dropFirst("--photo=".count))
                urls.append(URL(fileURLWithPath: path))
            } else if arg.hasPrefix("--photos-file=") {
                let listPath = String(arg.dropFirst("--photos-file=".count))
                if let text = try? String(contentsOfFile: listPath, encoding: .utf8) {
                    for line in text.split(whereSeparator: \.isNewline) {
                        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty {
                            urls.append(URL(fileURLWithPath: trimmed))
                        }
                    }
                }
            }
        }
        if !urls.isEmpty {
            openPhotos(urls: urls)
        }
    }

    private func setupEngine() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("DuckDevelop", isDirectory: true)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("DuckDevelop", isDirectory: true)
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)

        relay.onFrame = { [weak self] frame in
            let image = Self.makeNSImage(from: frame)
            let rev = frame.revision
            let ms = frame.renderMs
            let region = frame.region
            let scope = (region == nil)
                ? ScopeData.compute(rgba: frame.rgba, width: Int(frame.width), height: Int(frame.height))
                : nil
            let rgba = frame.rgba
            let w = frame.width
            let h = frame.height
            Task { @MainActor [weak self] in
                guard let self, rev >= self.shownRevision else { return }
                self.shownRevision = rev
                self.renderMs = ms
                if let reg = region, reg.count == 4,
                   let info = self.photoInfo, info.width > 0, info.height > 0 {
                    // Never stomp over active Clone Stamp / LaMa repairs with an un-repaired RAWmakase region tile!
                    // Also switch RAWmakase back to full-frame view so subsequent slider edits render immediately.
                    guard self.appliedRepairOps.isEmpty else {
                        self.regionImage = nil
                        self.regionRectNormalized = nil
                        if self.isInRegionView {
                            self.isInRegionView = false
                            self.editor?.setView(maxEdge: 2048)
                        }
                        self.isLoading = false
                        return
                    }
                    let fw = CGFloat(info.width)
                    let fh = CGFloat(info.height)
                    self.regionImage = image
                    self.regionRectNormalized = CGRect(
                        x: CGFloat(reg[0]) / fw,
                        y: CGFloat(reg[1]) / fh,
                        width: CGFloat(reg[2]) / fw,
                        height: CGFloat(reg[3]) / fh
                    )
                } else {
                    if let scope { self.scopeData = scope }
                    self.latestFrameRGBA = rgba
                    self.latestFrameWidth = w
                    self.latestFrameHeight = h
                    if self.zoomScale <= 1.05 {
                        self.regionImage = nil
                        self.regionRectNormalized = nil
                    }
                    if !self.appliedRepairOps.isEmpty,
                       let baseCG = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                        let ops = self.appliedRepairOps
                        let hasAI = ops.contains { $0.mode == .aiRemove }
                        // Show the updated edit frame immediately when LaMa is in the stack so dragging sliders stays 60fps!
                        if hasAI {
                            self.previewImage = image
                            self.previewBuffer = PreviewPixelBuffer(width: Int(w), height: Int(h), rgba: rgba, revision: rev)
                        }
                        self.repairReplayTask?.cancel()
                        self.repairReplayTask = Task.detached(priority: .userInitiated) {
                            if hasAI {
                                // Debounce Core ML LaMa replay until slider drag settles (~180ms)
                                try? await Task.sleep(nanoseconds: 180_000_000)
                                guard !Task.isCancelled else { return }
                            }
                            var cg = baseCG
                            for op in ops {
                                guard !Task.isCancelled else { return }
                                switch op.mode {
                                case .aiRemove:
                                    if let healed = try? await RepairService.applyLaMa(
                                        to: cg, strokes: op.strokes, radiusFraction: op.radiusFraction
                                    ) {
                                        cg = healed
                                    }
                                case .clone:
                                    if let src = op.cloneSource {
                                        cg = RepairService.applyCloneStamp(
                                            to: cg,
                                            sourceNormalized: src,
                                            strokes: op.strokes,
                                            radiusFraction: op.radiusFraction,
                                            feather: op.feather,
                                            opacity: op.opacity
                                        )
                                    }
                                }
                            }
                            guard !Task.isCancelled else { return }
                            let repaired = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                            await MainActor.run { [weak self] in
                                guard let self, rev >= self.shownRevision, !self.appliedRepairOps.isEmpty else { return }
                                self.previewImage = repaired
                                self.previewBuffer = nil
                            }
                        }
                    } else {
                        self.repairReplayTask?.cancel()
                        self.previewImage = image
                        self.previewBuffer = PreviewPixelBuffer(width: Int(w), height: Int(h), rgba: rgba, revision: rev)
                    }
                }
                self.isLoading = false
            }
        }
        relay.onFailed = { [weak self] msg in
            Task { @MainActor [weak self] in
                self?.statusBanner = "Render error: \(msg)"
                self?.isLoading = false
            }
        }

        do {
            let cfg = Config(
                dataDir: appSupport.path,
                cacheDir: caches.path,
                buildId: "duckdevelop-0.2",
                gpu: true
            )
            let ed = try Editor(config: cfg, sink: relay)
            ed.setView(maxEdge: 2048)
            self.editor = ed
            self.presets = ed.presets()
            self.modelPacks = ed.modelStatuses()
        } catch {
            statusBanner = "Engine startup failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Per-Panel On/Off Switches & Resets

    static func controlIDs(forPanel id: String) -> [String] {
        switch id {
        case "wb":
            return ["temperature", "tint", "incremental_temperature", "incremental_tint"]
        case "tone":
            return ["exposure", "contrast", "highlights", "shadows", "whites", "blacks"]
        case "presence":
            return ["texture", "clarity", "dehaze", "vibrance", "saturation"]
        case "levels":
            return ["black_point", "midtone", "white_point"]
        case "detail":
            return ["sharpening_amount", "sharpening_radius", "sharpening_detail", "sharpening_masking"]
        case "noise":
            return ["luminance_noise", "luminance_detail", "luminance_contrast", "color_noise", "color_noise_detail", "color_noise_smoothness"]
        case "ai_denoise":
            return ["ai_denoise_amount"]
        case "transform":
            return ["transform_vertical", "transform_horizontal", "transform_rotate", "transform_aspect", "transform_scale", "transform_offset_x", "transform_offset_y"]
        case "effects":
            return ["vignette_amount", "vignette_midpoint", "vignette_feather", "grain_amount", "grain_size", "grain_roughness"]
        case "calibration":
            return ["shadow_tint", "red_primary_hue", "red_primary_saturation", "green_primary_hue", "green_primary_saturation", "blue_primary_hue", "blue_primary_saturation"]
        default:
            return []
        }
    }

    func isPanelEnabled(_ id: String) -> Bool {
        !disabledPanels.contains(id)
    }

    func setPanelEnabled(_ id: String, enabled: Bool) {
        if enabled {
            guard disabledPanels.remove(id) != nil else { return }
            if let snap = panelControlSnapshots.removeValue(forKey: id) {
                for (cid, val) in snap {
                    setControl(id: cid, value: val, held: false)
                }
            }
            if let extSnap = panelExtSnapshots.removeValue(forKey: id) {
                restoreExtended(forPanel: id, from: extSnap)
            }
            refreshHistoryAndState(label: "Enable \(id.capitalized)")
        } else {
            guard disabledPanels.insert(id).inserted else { return }
            var snap: [String: Float] = [:]
            for cid in Self.controlIDs(forPanel: id) {
                if let c = controls[cid] { snap[cid] = c.value }
            }
            if !snap.isEmpty { panelControlSnapshots[id] = snap }
            if let ext = extended { panelExtSnapshots[id] = ext }
            resetPanelValuesOnly(id)
            refreshHistoryAndState(label: "Bypass \(id.capitalized)")
        }
    }

    func resetPanel(_ id: String) {
        disabledPanels.remove(id)
        panelControlSnapshots.removeValue(forKey: id)
        panelExtSnapshots.removeValue(forKey: id)
        resetPanelValuesOnly(id)
        refreshHistoryAndState(label: "Reset \(id.capitalized)")
    }

    private func resetPanelValuesOnly(_ id: String) {
        guard let editor, let key = currentKey else { return }
        for cid in Self.controlIDs(forPanel: id) {
            if let updated = try? editor.resetParameter(key: key, name: cid) {
                controls[updated.id] = updated
            }
        }
        switch id {
        case "curve":
            if let c = try? editor.curveReset(key: key) {
                curveState = c
            }
        case "mixer":
            if let ext = extended {
                for ch in ext.hsl {
                    _ = try? editor.setHsl(key: key, channel: ch.index, component: 0, value: 0, held: false)
                    _ = try? editor.setHsl(key: key, channel: ch.index, component: 1, value: 0, held: false)
                    _ = try? editor.setHsl(key: key, channel: ch.index, component: 2, value: 0, held: false)
                }
                if ext.monochrome {
                    _ = try? editor.setMonochrome(key: key, on: false)
                }
                for ch in 0..<8 {
                    _ = try? editor.setGrayMix(key: key, channel: UInt8(ch), value: 0, held: false)
                }
                extended = try? editor.extendedState(key: key)
            }
        case "grading":
            for r in 0..<4 {
                _ = try? editor.setGradingWheel(key: key, region: UInt8(r), hue: 0, saturation: 0, luminance: 0, held: false)
            }
            _ = try? editor.setGradingBlendBalance(key: key, blending: 0.5, balance: 0, held: false)
            extended = try? editor.extendedState(key: key)
        case "ai_denoise":
            setAIDenoise(false)
        case "lens":
            _ = try? editor.setLensFlag(key: key, flag: "builtin", on: false)
            _ = try? editor.setLensFlag(key: key, flag: "profile", on: false)
            _ = try? editor.setLensFlag(key: key, flag: "ca", on: false)
            extended = try? editor.extendedState(key: key)
        case "distortion":
            _ = try? editor.setLensSlider(key: key, name: "distortion", value: 1.0, held: false)
            _ = try? editor.setLensSlider(key: key, name: "manual_distortion", value: 0.0, held: false)
            extended = try? editor.extendedState(key: key)
        case "defringe":
            _ = try? editor.setLensSlider(key: key, name: "defringe_purple", value: 0.0, held: false)
            _ = try? editor.setLensSlider(key: key, name: "defringe_green", value: 0.0, held: false)
            extended = try? editor.extendedState(key: key)
        case "vignetting":
            _ = try? editor.setLensSlider(key: key, name: "vignetting", value: 1.0, held: false)
            _ = try? editor.setLensSlider(key: key, name: "lens_vignette", value: 0.0, held: false)
            _ = try? editor.setLensSlider(key: key, name: "lens_vignette_midpoint", value: 0.5, held: false)
            extended = try? editor.extendedState(key: key)
        case "effects":
            _ = try? editor.setEffectExtra(key: key, name: "vignette_roundness", value: 0.0, held: false)
            _ = try? editor.setEffectExtra(key: key, name: "vignette_highlights", value: 0.0, held: false)
            extended = try? editor.extendedState(key: key)
        default:
            break
        }
    }

    private func restoreExtended(forPanel id: String, from snap: ExtendedState) {
        guard let editor, let key = currentKey else { return }
        switch id {
        case "mixer":
            for ch in snap.hsl {
                _ = try? editor.setHsl(key: key, channel: ch.index, component: 0, value: ch.hue, held: false)
                _ = try? editor.setHsl(key: key, channel: ch.index, component: 1, value: ch.saturation, held: false)
                _ = try? editor.setHsl(key: key, channel: ch.index, component: 2, value: ch.luminance, held: false)
            }
            _ = try? editor.setMonochrome(key: key, on: snap.monochrome)
            for (i, v) in snap.grayMix.enumerated() {
                _ = try? editor.setGrayMix(key: key, channel: UInt8(i), value: v, held: false)
            }
        case "grading":
            for w in snap.grading {
                _ = try? editor.setGradingWheel(key: key, region: w.index, hue: w.hue, saturation: w.saturation, luminance: w.luminance, held: false)
            }
            _ = try? editor.setGradingBlendBalance(key: key, blending: snap.gradingBlending, balance: snap.gradingBalance, held: false)
        case "lens":
            _ = try? editor.setLensFlag(key: key, flag: "builtin", on: snap.lens.builtin)
            _ = try? editor.setLensFlag(key: key, flag: "profile", on: snap.lens.profile)
            _ = try? editor.setLensFlag(key: key, flag: "ca", on: snap.lens.ca)
        case "distortion":
            _ = try? editor.setLensSlider(key: key, name: "distortion", value: snap.lens.distortion, held: false)
            _ = try? editor.setLensSlider(key: key, name: "manual_distortion", value: snap.lens.manualDistortion, held: false)
        case "defringe":
            _ = try? editor.setLensSlider(key: key, name: "defringe_purple", value: snap.lens.defringePurple, held: false)
            _ = try? editor.setLensSlider(key: key, name: "defringe_green", value: snap.lens.defringeGreen, held: false)
        case "vignetting":
            _ = try? editor.setLensSlider(key: key, name: "vignetting", value: snap.lens.vignetting, held: false)
            _ = try? editor.setLensSlider(key: key, name: "lens_vignette", value: snap.lens.lensVignette, held: false)
            _ = try? editor.setLensSlider(key: key, name: "lens_vignette_midpoint", value: snap.lens.lensVignetteMidpoint, held: false)
        case "effects":
            _ = try? editor.setEffectExtra(key: key, name: "vignette_roundness", value: snap.vignetteRoundness, held: false)
            _ = try? editor.setEffectExtra(key: key, name: "vignette_highlights", value: snap.vignetteHighlights, held: false)
        default:
            break
        }
        extended = try? editor.extendedState(key: key)
    }

    // MARK: - Point Color, Mixer TAT, Effects Extras & Monochrome

    func sampleRGBAtNormalizedPoint(_ nx: CGFloat, _ ny: CGFloat) -> (r: Float, g: Float, b: Float)? {
        guard let rgba = latestFrameRGBA, latestFrameWidth > 0, latestFrameHeight > 0 else { return nil }
        let w = Int(latestFrameWidth)
        let h = Int(latestFrameHeight)
        let px = min(w - 1, max(0, Int(nx * CGFloat(w))))
        let py = min(h - 1, max(0, Int(ny * CGFloat(h))))
        var sr: Float = 0, sg: Float = 0, sb: Float = 0, count: Float = 0
        rgba.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for dy in -2...2 {
                let yy = min(h - 1, max(0, py + dy))
                for dx in -2...2 {
                    let xx = min(w - 1, max(0, px + dx))
                    let off = (yy * w + xx) * 4
                    sr += Float(ptr[off]) / 255.0
                    sg += Float(ptr[off + 1]) / 255.0
                    sb += Float(ptr[off + 2]) / 255.0
                    count += 1
                }
            }
        }
        guard count > 0 else { return nil }
        return (sr / count, sg / count, sb / count)
    }

    /// Maps an sRGB sample to the nearest of the 8 HSL mixer channels (0=Red .. 7=Magenta).
    static func hslChannelForRGB(r: Float, g: Float, b: Float) -> UInt8 {
        DevelopMath.hslChannelForRGB(r: r, g: g, b: b)
    }

    func addPointColorAtNormalizedPoint(_ nx: CGFloat, _ ny: CGFloat) {
        isPointColorPickerActive = false
        guard let editor, let key = currentKey,
              let rgb = sampleRGBAtNormalizedPoint(nx, ny) else { return }
        if let ext = try? editor.addPointColorRgb(key: key, r: rgb.r, g: rgb.g, b: rgb.b) {
            extended = ext
            refreshHistoryAndState(label: "Add Point Color")
        }
    }

    func updatePointColor(index: UInt32, hueShift: Float, satShift: Float, lumShift: Float, range: Float, variance: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.updatePointColor(key: key, index: index, hueShift: hueShift, satShift: satShift, lumShift: lumShift, range: range, variance: variance, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Point Color") }
        }
    }

    func deletePointColor(index: UInt32) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.deletePointColor(key: key, index: index) {
            extended = ext
            refreshHistoryAndState(label: "Delete Point Color")
        }
    }

    func setEffectExtra(_ name: String, value: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setEffectExtra(key: key, name: name, value: value, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: name.replacingOccurrences(of: "_", with: " ").capitalized) }
        }
    }

    func rerollGrainSeed() {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.rerollGrainSeed(key: key) {
            extended = ext
            refreshHistoryAndState(label: "New Grain Seed")
        }
    }

    func setMonochrome(_ on: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setMonochrome(key: key, on: on) {
            extended = ext
            refreshHistoryAndState(label: on ? "Black & White" : "Color")
        }
    }

    func setGrayMix(channel: UInt8, value: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setGrayMix(key: key, channel: channel, value: value, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "B&W Mix") }
        }
    }

    // MARK: - Open & RAW/JPEG Switching

    func openPhotoPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .rawImage, .folder]
        panel.message = "Choose photos or a folder to develop"
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            openPhotos(urls: panel.urls)
        }
    }

    func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder of RAW or JPEG photos to develop"
        if panel.runModal() == .OK, let folder = panel.url {
            openPhotos(urls: [folder])
        }
    }

    func openPhotos(urls: [URL]) {
        // Expand any selected directories into their supported RAW/JPEG files
        let fm = FileManager.default
        let supported = PairedPhotoSource.rawExtensions.union(PairedPhotoSource.renderedExtensions)
        var expanded: [URL] = []
        for url in urls {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let entries = try? fm.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    let matching = entries
                        .filter { supported.contains($0.pathExtension.lowercased()) }
                        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                    expanded.append(contentsOf: matching)
                }
            } else if supported.contains(url.pathExtension.lowercased()) {
                expanded.append(url)
            }
        }

        // Deduplicate paired RAW+JPEG stems so each shot appears once in the filmstrip
        var seenStems = Set<String>()
        var items: [FilmstripItem] = []
        for url in expanded {
            let pair = PairedPhotoSource.discover(for: url)
            let stemKey = (pair.rawURL ?? pair.jpegURL)?.deletingPathExtension().path.lowercased() ?? url.path.lowercased()
            if seenStems.insert(stemKey).inserted {
                items.append(FilmstripItem(source: pair, thumbnail: nil))
            }
        }
        guard !items.isEmpty else {
            statusBanner = "No supported RAW or JPEG photos found."
            return
        }
        // Automatically clean up any empty/unedited .duckdevelop sidecars on open
        for item in items {
            if let sidecar = item.source.recipeSidecarURL,
               FileManager.default.fileExists(atPath: sidecar.path),
               Self.isRecipeFileUnedited(sidecar) {
                try? FileManager.default.removeItem(at: sidecar)
                notifyDuckSortEdited(sidecarURL: sidecar, removed: true)
            }
        }
        filmstrip = items
        currentFilmstripIndex = 0
        loadFilmstripItem(at: 0)
        loadFilmstripThumbnails()
    }

    func openPhoto(url: URL) {
        openPhotos(urls: [url])
    }

    /// Saves the active recipe (if edited) and closes all open photos, returning to the start screen.
    func closeAllPhotos() {
        beforeAfterMode = .off
        beforeImage = nil
        customBeforeRecipeJSON = nil
        autoSaveTask?.cancel()
        if currentKey != nil, pairedSource != nil, (history?.unsaved == true || pendingResetSidecarDeletion) {
            saveRecipe(silent: true)
        }
        currentKey = nil
        pairedSource = nil
        filmstrip = []
        currentFilmstripIndex = 0
        previewImage = nil
        previewBuffer = nil
        regionImage = nil
        latestFrameRGBA = nil
        latestFrameWidth = 0
        latestFrameHeight = 0
        extended = nil
        selectedMaskIndex = nil
        selectedMaskComponentIndex = nil
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        isSpacePanning = false
        cachedMaskOverlay = nil
        maskOverlayImage = nil
        maskOverlayTask?.cancel()
        draftCrop = nil
        preCropSnapshot = nil
        zoomScale = 1.0
        panOffset = .zero
        scopeData = nil
        history = nil
        disabledPanels = []
        panelControlSnapshots = [:]
        panelExtSnapshots = [:]
        activeTab = .edits
        statusBanner = nil
        showExportSheet = false
        isAutoToneApplied = false
        autoToneAppliedKeys.removeAll()
    }

    func selectFilmstripIndex(_ idx: Int) {
        guard idx >= 0, idx < filmstrip.count, idx != currentFilmstripIndex else { return }
        if history?.unsaved == true {
            saveRecipe()
        }
        currentFilmstripIndex = idx
        loadFilmstripItem(at: idx)
    }

    func selectNextPhoto() {
        guard !filmstrip.isEmpty else { return }
        selectFilmstripIndex(min(filmstrip.count - 1, currentFilmstripIndex + 1))
    }

    func selectPreviousPhoto() {
        guard !filmstrip.isEmpty else { return }
        selectFilmstripIndex(max(0, currentFilmstripIndex - 1))
    }

    private func loadFilmstripItem(at idx: Int) {
        guard idx >= 0, idx < filmstrip.count else { return }
        let source = filmstrip[idx].source
        pairedSource = source
        selectedMaskIndex = nil
        selectedMaskComponentIndex = nil
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        isSpacePanning = false
        cachedMaskOverlay = nil
        maskOverlayImage = nil
        maskOverlayTask?.cancel()
        repairStrokes.removeAll()
        repairUndoStack.removeAll()
        appliedRepairOps.removeAll()
        canUndoRepair = false
        cloneSourcePoint = nil
        let key = source.recipeSidecarURL?.path ?? source.activeURL?.path
        isAutoToneApplied = key.map { autoToneAppliedKeys.contains($0) } ?? false
        loadFlagsAndRating()
        historyEntries = [HistoryEntry(title: "Opened \(source.baseName)", timestamp: Date())]
        loadActiveSource()
    }

    private func loadFilmstripThumbnails() {
        let items = filmstrip
        for (idx, item) in items.enumerated() {
            guard let url = item.source.jpegURL ?? item.source.rawURL else { continue }
            Task.detached(priority: .utility) {
                let thumb = Self.makeFastThumbnail(url: url, maxPixel: 140)
                await MainActor.run { [weak self] in
                    guard let self, idx < self.filmstrip.count, self.filmstrip[idx].id == item.id else { return }
                    self.filmstrip[idx].thumbnail = thumb
                }
            }
        }
    }

    private nonisolated static func makeFastThumbnail(url: URL, maxPixel: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    func switchSourceKind(_ kind: PairedPhotoSource.ActiveKind) {
        guard var src = pairedSource, src.active != kind else { return }
        if kind == .raw, src.rawURL == nil { return }
        if kind == .jpeg, src.jpegURL == nil { return }
        src.active = kind
        pairedSource = src
        recordHistory("Switched to \(kind.rawValue)")
        loadActiveSource()
    }

    private func loadActiveSource() {
        guard let editor, let activeURL = pairedSource?.activeURL else { return }
        beforeImage = nil
        customBeforeRecipeJSON = nil
        cropAspectRatio = .original
        draftCrop = nil
        selectedMaskIndex = nil
        selectedMaskComponentIndex = nil
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        isSpacePanning = false
        cachedMaskOverlay = nil
        maskOverlayImage = nil
        maskOverlayTask?.cancel()
        isLoading = true
        statusBanner = nil
        let key = editor.ask()
        currentKey = key
        shownRevision = 0
        let sidecar = pairedSource?.recipeSidecarURL
        let recipePath = sidecar.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.path : nil }

        Task.detached(priority: .userInitiated) {
            do {
                let opened: Opened
                var proxyNotice: String? = nil
                do {
                    opened = try editor.open(key: key, path: activeURL.path, recipePath: recipePath)
                } catch let err as EditorError where Self.friendlyMessage(err).localizedCaseInsensitiveContains("too large") {
                    await MainActor.run { [weak self] in
                        guard let self, self.currentKey == key else { return }
                        self.statusBanner = "Preparing high-res preview for oversized photo..."
                    }
                    guard let proxy = Self.makeOversizeProxy(for: activeURL) else {
                        throw err
                    }
                    opened = try editor.open(key: key, path: proxy.url.path, recipePath: recipePath)
                    let mp = Int((Double(proxy.origW) * Double(proxy.origH) / 1_000_000.0).rounded())
                    proxyNotice = "Opened \(proxy.origW)×\(proxy.origH) (\(mp) MP) as \(proxy.proxyW)×\(proxy.proxyH) preview"
                }
                let ext = try? editor.extendedState(key: key)
                let notice = proxyNotice
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.apply(state: opened.state)
                    self.extended = ext
                    self.revalidateMaskSelection()
                    if let notice {
                        self.statusBanner = notice
                    }
                    if self.beforeAfterMode != .off {
                        self.refreshBeforeImage()
                    }
                    self.zoomScale = 1.0
                    self.panOffset = .zero
                    self.regionImage = nil
                    self.regionRectNormalized = nil
                    if self.isInRegionView {
                        self.isInRegionView = false
                        self.editor?.setView(maxEdge: 2048)
                    }
                }
            } catch let err as EditorError {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    if case .Library(let kind, _) = err, kind == .cancelled { return }
                    self.isLoading = false
                    self.statusBanner = "Could not open photo: \(Self.friendlyMessage(err))"
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isLoading = false
                    self.statusBanner = "Could not open photo: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Generates (and caches in tmp) a high-resolution subsampled proxy for >150 MP raster photos
    /// (such as 4× Super-Resolution exports or giant panoramas) using ImageIO's low-memory decoder.
    private nonisolated static func makeOversizeProxy(for url: URL) -> (url: URL, origW: Int, origH: Int, proxyW: Int, proxyH: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let origW = (props?[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let origH = (props?[kCGImagePropertyPixelHeight] as? Int) ?? 0
        guard origW > 0, origH > 0 else { return nil }

        let targetMaxPixel = DevelopMath.oversizeProxyMaxEdge(width: origW, height: origH)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int64(((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0).rounded())

        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("DuckDevelop-OversizeProxy", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        var hash: UInt64 = 14695981039346656037
        for byte in "\(url.path)|\(size)|\(mtime)|\(targetMaxPixel)".utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        let proxyURL = cacheDir.appendingPathComponent("proxy-\(String(hash, radix: 16)).jpg")

        if FileManager.default.fileExists(atPath: proxyURL.path),
           let cachedSrc = CGImageSourceCreateWithURL(proxyURL as CFURL, nil),
           let cachedProps = CGImageSourceCopyPropertiesAtIndex(cachedSrc, 0, nil) as? [CFString: Any],
           let cw = cachedProps[kCGImagePropertyPixelWidth] as? Int,
           let ch = cachedProps[kCGImagePropertyPixelHeight] as? Int,
           cw > 0, ch > 0 {
            return (proxyURL, origW, origH, cw, ch)
        }

        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMaxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        guard let dest = CGImageDestinationCreateWithURL(proxyURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let destOpts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.96]
        CGImageDestinationAddImage(dest, cg, destOpts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (proxyURL, origW, origH, cg.width, cg.height)
    }

    // MARK: - Full-Resolution 1:1 Pixel Viewport Zoom (RAWmakase View::Region)

    func updateViewportRegion(availRect: CGRect, imgRect: CGRect) {
        viewportRegionTask?.cancel()
        guard let editor, let info = photoInfo, info.width > 0, info.height > 0 else { return }
        if zoomScale <= 1.05 || !appliedRepairOps.isEmpty {
            if isInRegionView {
                isInRegionView = false
                regionImage = nil
                regionRectNormalized = nil
                if appliedRepairOps.isEmpty {
                    editor.setView(maxEdge: 2048)
                }
            }
            return
        }
        let fullW = Int(info.width)
        let fullH = Int(info.height)
        viewportRegionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard let self, !Task.isCancelled, self.zoomScale > 1.05 else { return }
            let visible = availRect.intersection(imgRect)
            guard !visible.isNull, visible.width > 4, visible.height > 4 else { return }
            // Normalize visible rect to [0, 1] in image space with 12% overscan for silky micro-pans
            let nx0 = (visible.minX - imgRect.minX) / max(1, imgRect.width)
            let ny0 = (visible.minY - imgRect.minY) / max(1, imgRect.height)
            let nw = visible.width / max(1, imgRect.width)
            let nh = visible.height / max(1, imgRect.height)
            let padX = nw * 0.12
            let padY = nh * 0.12
            let rx0 = max(0, Int(floor((nx0 - padX) * CGFloat(fullW))))
            let ry0 = max(0, Int(floor((ny0 - padY) * CGFloat(fullH))))
            let rx1 = min(fullW, Int(ceil((nx0 + nw + padX) * CGFloat(fullW))))
            let ry1 = min(fullH, Int(ceil((ny0 + nh + padY) * CGFloat(fullH))))
            let rw = max(16, rx1 - rx0)
            let rh = max(16, ry1 - ry0)
            self.isInRegionView = true
            editor.setViewRegion(x: UInt32(rx0), y: UInt32(ry0), width: UInt32(rw), height: UInt32(rh))
        }
    }

    // MARK: - Flags & Stars

    private func loadFlagsAndRating() {
        guard let xmp = pairedSource?.xmpSidecarURL else {
            rating = 0
            flag = .none
            return
        }
        let loaded = XMPRatingFlagStore.read(from: xmp)
        rating = loaded.rating
        flag = loaded.flag
    }

    func setRating(_ newRating: Int) {
        let clamped = min(5, max(0, newRating))
        rating = (rating == clamped) ? 0 : clamped
        if let xmp = pairedSource?.xmpSidecarURL {
            XMPRatingFlagStore.write(rating: rating, flag: flag, to: xmp)
            notifyDuckSortXMPUpdated(xmpURL: xmp)
        }
        recordHistory(rating == 0 ? "Cleared Star Rating" : "Rated \(rating) ★")
    }

    func setFlag(_ newFlag: PhotoFlag) {
        flag = (flag == newFlag) ? .none : newFlag
        if let xmp = pairedSource?.xmpSidecarURL {
            XMPRatingFlagStore.write(rating: rating, flag: flag, to: xmp)
            notifyDuckSortXMPUpdated(xmpURL: xmp)
        }
        let label = flag == .picked ? "Picked" : (flag == .rejected ? "Rejected" : "Unflagged")
        recordHistory("Flag: \(label)")
    }

    private func notifyDuckSortXMPUpdated(xmpURL: URL) {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.ducksort.duckdevelop.xmpUpdated"),
            object: nil,
            userInfo: [
                "xmpPath": xmpURL.path,
                "rating": rating,
                "pick": flag.rawValue,
            ],
            deliverImmediately: true
        )
    }

    func revealInDuckSort() {
        guard let url = pairedSource?.activeURL else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.ducksort.duckdevelop.reveal"),
            object: nil,
            userInfo: ["photoPath": url.path],
            deliverImmediately: true
        )
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName == "DuckSort" || $0.bundleIdentifier == "com.oliver.DuckSort"
        }) {
            running.unhide()
            if let appURL = running.bundleURL, appURL.pathExtension == "app" {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            } else {
                running.activate()
            }
        } else {
            let appURL = URL(fileURLWithPath: "/Applications/DuckSort.app")
            if FileManager.default.fileExists(atPath: appURL.path) {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            }
        }
    }

    // MARK: - Core Sliders, WB, Presets, Profiles, Curve

    func setControl(id: String, value: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let updated = try? editor.setParameter(key: key, name: id, value: value, held: held) {
            controls[updated.id] = updated
            if !held {
                refreshHistoryAndState(label: "\(updated.label): \(updated.text)")
            }
        }
    }

    func resetControl(id: String) {
        guard let editor, let key = currentKey else { return }
        if let updated = try? editor.resetParameter(key: key, name: id) {
            controls[updated.id] = updated
            refreshHistoryAndState(label: "Reset \(updated.label)")
        }
    }

    func applyAutoTone() {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.autoTone(key: key) {
            apply(state: st)
            isAutoToneApplied = true
            if let k = currentAutoToneKey { autoToneAppliedKeys.insert(k) }
            recordHistory("Auto Tone")
        }
    }

    func applyAutoWB() {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.autoWhiteBalance(key: key) {
            apply(state: st)
            recordHistory("Auto White Balance")
        }
    }

    func applyWBPreset(_ name: String) {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.applyWbPreset(key: key, preset: name) {
            apply(state: st)
            recordHistory("WB: \(name)")
        }
    }

    func pickWBAtNormalizedPoint(_ nx: CGFloat, _ ny: CGFloat) {
        guard let editor, let key = currentKey,
              let rgba = latestFrameRGBA,
              latestFrameWidth > 0, latestFrameHeight > 0 else { return }
        let w = Int(latestFrameWidth)
        let h = Int(latestFrameHeight)
        let px = min(w - 1, max(0, Int(nx * CGFloat(w))))
        let py = min(h - 1, max(0, Int(ny * CGFloat(h))))
        // Average a 5x5 patch around the click for noise-resistant sampling
        var sr: Float = 0, sg: Float = 0, sb: Float = 0, count: Float = 0
        rgba.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            for dy in -2...2 {
                let yy = min(h - 1, max(0, py + dy))
                for dx in -2...2 {
                    let xx = min(w - 1, max(0, px + dx))
                    let idx = (yy * w + xx) * 4
                    sr += Float(ptr[idx]) / 255.0
                    sg += Float(ptr[idx + 1]) / 255.0
                    sb += Float(ptr[idx + 2]) / 255.0
                    count += 1
                }
            }
        }
        guard count > 0 else { return }
        if let st = try? editor.sampleWbFromRgb(key: key, r: sr / count, g: sg / count, b: sb / count) {
            apply(state: st)
            isWBEyedropperActive = false
            recordHistory("WB Eyedropper")
        }
    }

    func applyPreset(id: String) {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.applyPreset(key: key, presetId: id) {
            apply(state: st)
            refreshExtended()
            let title = presets.first(where: { $0.id == id })?.name ?? id
            recordHistory("Preset: \(title)")
        }
    }

    func selectProfile(name: String) {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.setProfile(key: key, profileName: name) {
            apply(state: st)
            recordHistory("Profile: \(name)")
        }
    }

    func setHDR(_ on: Bool) {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.setHdr(key: key, enabled: on) {
            apply(state: st)
            recordHistory(on ? "HDR On" : "HDR Off")
        }
    }

    func setAIDenoise(_ on: Bool) {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.setAiDenoise(key: key, enabled: on) {
            apply(state: st)
            recordHistory(on ? "AI Denoise On" : "AI Denoise Off")
        }
    }

    func resetAll() {
        guard let editor, let key = currentKey else { return }
        repairStrokes.removeAll()
        repairUndoStack.removeAll()
        appliedRepairOps.removeAll()
        canUndoRepair = false
        cloneSourcePoint = nil
        regionImage = nil
        regionRectNormalized = nil
        if let st = try? editor.resetAll(key: key) {
            apply(state: st)
            refreshExtended()
            isAutoToneApplied = false
            if let k = currentAutoToneKey { autoToneAppliedKeys.remove(k) }
            pendingResetSidecarDeletion = true
            editor.setView(maxEdge: 2048)
            recordHistory("Reset All Edits")
        }
    }

    // MARK: - Curve

    func insertCurvePoint(x: Float, y: Float) -> UInt32? {
        guard let editor, let key = currentKey else { return nil }
        if let inserted = try? editor.curveInsert(key: key, x: x, y: y) {
            curveState = inserted.curve
            refreshHistoryAndState(label: "Tone Curve Point")
            return inserted.index
        }
        return nil
    }

    func moveCurvePoint(index: UInt32, x: Float, y: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let c = try? editor.curveMove(key: key, index: index, x: x, y: y, held: held) {
            curveState = c
            if !held { refreshHistoryAndState(label: "Adjusted Tone Curve") }
        }
    }

    func removeCurvePoint(index: UInt32) {
        guard let editor, let key = currentKey else { return }
        if let c = try? editor.curveRemove(key: key, index: index) {
            curveState = c
            refreshHistoryAndState(label: "Removed Curve Point")
        }
    }

    func resetCurve() {
        guard let editor, let key = currentKey else { return }
        if let c = try? editor.curveReset(key: key) {
            curveState = c
            refreshHistoryAndState(label: "Reset Tone Curve")
        }
    }

    func applyCurvePreset(_ preset: ToneCurvePreset) {
        guard let editor, let key = currentKey else { return }
        guard var latest = try? editor.curveReset(key: key) else { return }
        let pts = preset.points
        if let first = pts.first, first.y != 0 {
            if let c = try? editor.curveMove(key: key, index: 0, x: first.x, y: first.y, held: true) {
                latest = c
            }
        }
        if let last = pts.last, last.y != 1 {
            let lastIdx = UInt32(max(0, latest.points.count - 1))
            if let c = try? editor.curveMove(key: key, index: lastIdx, x: last.x, y: last.y, held: true) {
                latest = c
            }
        }
        if pts.count > 2 {
            for pt in pts[1..<(pts.count - 1)] {
                if let inserted = try? editor.curveInsert(key: key, x: pt.x, y: pt.y) {
                    latest = inserted.curve
                }
            }
        }
        if let last = latest.points.last {
            let lastIdx = UInt32(max(0, latest.points.count - 1))
            if let c = try? editor.curveMove(key: key, index: lastIdx, x: last.x, y: last.y, held: false) {
                latest = c
            }
        }
        curveState = latest
        refreshHistoryAndState(label: "Curve: \(preset.rawValue)")
    }

    func toggleCurveTAT() {
        let next = !isCurveTATActive
        isWBEyedropperActive = false
        isPointColorPickerActive = false
        isColorRangePickerActive = false
        isMixerTATActive = false
        isCurveTATActive = next
        if !next { curveHoverLuma = nil }
    }

    // MARK: - Crop, Straighten & Orientation

    func enterTab(_ tab: DevelopInspectorTab) {
        guard tab != activeTab else { return }
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        isSpacePanning = false
        if activeTab == .crop {
            commitDraftCrop(switchTo: tab)
            return
        }
        if tab == .crop {
            previousTab = activeTab
            let cur = extended?.crop
            let box = (l: cur?.left ?? 0, t: cur?.top ?? 0, r: cur?.right ?? 1, b: cur?.bottom ?? 1)
            preCropSnapshot = box
            draftCrop = box
            // Show full uncropped frame underneath the interactive crop box (just like RAWmakase / Lightroom)
            if let editor, let key = currentKey, (box.l > 0.001 || box.t > 0.001 || box.r < 0.999 || box.b < 0.999) {
                _ = try? editor.setCrop(key: key, left: 0, top: 0, right: 1, bottom: 1, held: true)
            }
        }
        activeTab = tab
        if tab == .masks { refreshModelStatuses() }
    }

    func commitCropAndReturn() {
        guard activeTab == .crop else { return }
        commitDraftCrop(switchTo: previousTab == .crop ? .edits : previousTab)
    }

    func cancelCropAndReturn() {
        guard activeTab == .crop else { return }
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        isSpacePanning = false
        if let prev = preCropSnapshot, let editor, let key = currentKey {
            if let ext = try? editor.setCrop(key: key, left: prev.l, top: prev.t, right: prev.r, bottom: prev.b, held: false) {
                extended = ext
            }
        }
        draftCrop = nil
        preCropSnapshot = nil
        activeTab = (previousTab == .crop) ? .edits : previousTab
    }

    private func commitDraftCrop(switchTo targetTab: DevelopInspectorTab) {
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        isSpacePanning = false
        if let box = draftCrop, let editor, let key = currentKey {
            if let ext = try? editor.setCrop(key: key, left: box.l, top: box.t, right: box.r, bottom: box.b, held: false) {
                extended = ext
                refreshHistoryAndState(label: "Crop")
            }
        }
        draftCrop = nil
        preCropSnapshot = nil
        activeTab = targetTab
        if targetTab == .masks { refreshModelStatuses() }
    }

    func setCrop(left: Float, top: Float, right: Float, bottom: Float, held: Bool) {
        if activeTab == .crop {
            draftCrop = (l: left, t: top, r: right, b: bottom)
            return
        }
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setCrop(key: key, left: left, top: top, right: right, bottom: bottom, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Crop") }
        }
    }

    func setStraighten(_ angle: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setStraighten(key: key, angle: angle, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: String(format: "Straighten %.1f°", angle)) }
        }
    }

    func autoStraighten() {
        guard let editor, let key = currentKey, let rgba = latestFrameRGBA else { return }
        if let ext = try? editor.autoStraightenFrame(key: key, rgba: rgba, width: latestFrameWidth, height: latestFrameHeight) {
            extended = ext
            refreshHistoryAndState(label: String(format: "Auto Straighten (%.1f°)", ext.crop.straighten))
        }
    }

    func rotate90(clockwise: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.rotate90(key: key, clockwise: clockwise) {
            extended = ext
            refreshHistoryAndState(label: clockwise ? "Rotate 90° CW" : "Rotate 90° CCW")
        }
    }

    func flipAxis(horizontal: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.flipAxis(key: key, horizontal: horizontal) {
            extended = ext
            refreshHistoryAndState(label: horizontal ? "Flip Horizontal" : "Flip Vertical")
        }
    }

    func setConstrainCrop(_ on: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setConstrainCrop(key: key, on: on) {
            extended = ext
            refreshHistoryAndState(label: on ? "Constrain Crop On" : "Constrain Crop Off")
        }
    }

    func resetCrop() {
        if activeTab == .crop {
            draftCrop = (0, 0, 1, 1)
            preCropSnapshot = (0, 0, 1, 1)
        }
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.resetCrop(key: key) {
            extended = ext
            cropAspectRatio = .original
            refreshHistoryAndState(label: "Reset Crop")
        }
    }

    // MARK: - Refine, HSL, Color Grading, Lens, Vignette Style

    func setLevels(blackPoint: Float, whitePoint: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setLevels(key: key, blackPoint: blackPoint, whitePoint: whitePoint, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Levels") }
        }
    }

    func updateMaskGeometry(index: UInt32, x0: Float, y0: Float, x1: Float, y1: Float, feather: Float, angle: Float = 0, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.updateMaskGeometry(key: key, index: index, x0: x0, y0: y0, x1: x1, y1: y1, feather: feather, angle: angle, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Adjusted Mask") }
        }
    }

    func importLensProfilePanel() {
        guard let editor else { return }
        let panel = NSOpenPanel()
        panel.title = "Import Lens Profile"
        panel.allowedContentTypes = [
            UTType(filenameExtension: "lcp") ?? .data,
            .xml,
        ]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let name = try editor.importLensProfile(sourcePath: url.path)
            statusBanner = "Imported lens profile: \(name)"
        } catch {
            statusBanner = "Lens profile import failed: \(error.localizedDescription)"
        }
    }

    func runHDRMerge(urls rawURLs: [URL], align: Bool, deghost: UInt8) {
        guard rawURLs.count >= 2 else {
            statusBanner = "Select at least 2 RAW photos to merge to HDR."
            return
        }
        let folder = rawURLs[0].deletingLastPathComponent().path
        let stem = rawURLs[0].deletingPathExtension().lastPathComponent
        let paths = rawURLs.map(\.path)
        isMerging = true
        mergeStageText = "Starting HDR Merge…"
        mergeProgress = 0
        let sink = MergeProgressRelay { [weak self] stage, frac in
            Task { @MainActor [weak self] in
                self?.mergeStageText = stage
                self?.mergeProgress = Double(frac)
            }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let out = try mergeHdrDng(
                    paths: paths,
                    outputFolder: folder,
                    stem: stem,
                    align: align,
                    deghost: deghost,
                    progress: sink
                )
                await MainActor.run {
                    self?.isMerging = false
                    self?.showMergeSheet = false
                    self?.statusBanner = "Saved HDR DNG: \(URL(fileURLWithPath: out).lastPathComponent)"
                    self?.openPhotos(urls: [URL(fileURLWithPath: out)])
                }
            } catch {
                await MainActor.run {
                    self?.isMerging = false
                    self?.statusBanner = "HDR Merge failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func runPanoramaMerge(urls rawURLs: [URL], projection: UInt8, hdr: Bool) {
        guard rawURLs.count >= 2 else {
            statusBanner = "Select at least 2 RAW photos to stitch a panorama."
            return
        }
        let outURL = rawURLs[0].deletingLastPathComponent()
            .appendingPathComponent("\(rawURLs[0].deletingPathExtension().lastPathComponent)-Pano.dng")
        let paths = rawURLs.map(\.path)
        isMerging = true
        mergeStageText = "Starting Panorama Stitch…"
        mergeProgress = 0
        let sink = MergeProgressRelay { [weak self] stage, frac in
            Task { @MainActor [weak self] in
                self?.mergeStageText = stage
                self?.mergeProgress = Double(frac)
            }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let out = try mergePanoramaDng(
                    paths: paths,
                    outputPath: outURL.path,
                    projection: projection,
                    hdr: hdr,
                    progress: sink
                )
                await MainActor.run {
                    self?.isMerging = false
                    self?.showMergeSheet = false
                    self?.statusBanner = "Saved Panorama DNG: \(URL(fileURLWithPath: out).lastPathComponent)"
                    self?.openPhotos(urls: [URL(fileURLWithPath: out)])
                }
            } catch {
                await MainActor.run {
                    self?.isMerging = false
                    self?.statusBanner = "Panorama Stitch failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func beforeAfterTransfer(mode: UInt8) {
        guard let editor, let key = currentKey else { return }
        do {
            if let updated = try editor.beforeAfterTransfer(key: key, mode: mode, beforeJson: customBeforeRecipeJSON) {
                customBeforeRecipeJSON = updated
            }
            extended = try? editor.extendedState(key: key)
            refreshBeforeImage()
            let label = mode == 0 ? "Copy Before → After" : (mode == 1 ? "Copy After → Before" : "Swap Before & After")
            refreshHistoryAndState(label: label)
            statusBanner = label
        } catch {
            statusBanner = "Before/After failed: \(error.localizedDescription)"
        }
    }

    func resetBeforeToOriginal() {
        customBeforeRecipeJSON = nil
        refreshBeforeImage()
        statusBanner = "Before reset to unedited original"
    }

    func cycleBeforeAfter() {
        let next = beforeAfterMode.next()
        beforeAfterMode = next
        if next == .off {
            beforeImage = nil
            return
        }
        if beforeImage == nil {
            refreshBeforeImage()
        }
    }

    func refreshBeforeImage() {
        guard let editor, let key = currentKey else { return }
        let json = customBeforeRecipeJSON
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let frame = try? editor.renderBeforeFrame(key: key, maxEdge: 1600, beforeJson: json) else { return }
            let img = Self.makeNSImage(from: frame)
            await MainActor.run {
                guard let self, self.currentKey == key else { return }
                self.beforeImage = img
            }
        }
    }

    func beginColorRangePick(maskIndex: UInt32, op: String) {
        isWBEyedropperActive = false
        isPointColorPickerActive = false
        isMixerTATActive = false
        isCurveTATActive = false
        curveHoverLuma = nil
        colorRangePendingMaskIndex = maskIndex
        colorRangePendingOp = op
        isColorRangePickerActive = true
    }

    func addColorRangeMaskAtNormalizedPoint(_ nx: CGFloat, _ ny: CGFloat, amount: Float = 0.35) {
        isColorRangePickerActive = false
        guard let editor, let key = currentKey,
              let rgb = sampleRGBAtNormalizedPoint(nx, ny) else { return }
        if let ext = try? editor.addColorRangeMaskComponent(
            key: key,
            maskIndex: colorRangePendingMaskIndex,
            op: colorRangePendingOp,
            r: rgb.r, g: rgb.g, b: rgb.b,
            amount: amount
        ) {
            extended = ext
            selectedMaskIndex = colorRangePendingMaskIndex
            if let mask = ext.masks.first(where: { $0.index == colorRangePendingMaskIndex }) {
                selectedMaskComponentIndex = mask.components.last?.index
            }
            showMaskOverlay = true
            refreshHistoryAndState(label: "\(colorRangePendingOp) Color Range to Mask")
        }
    }

    func updateColorRangeAmount(maskIndex: UInt32, compIndex: UInt32, amount: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.updateColorRangeAmount(
            key: key,
            maskIndex: maskIndex,
            compIndex: compIndex,
            amount: amount,
            held: held
        ) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Color Range Refine") }
        }
    }

    func updateLuminanceRange(
        maskIndex: UInt32,
        compIndex: UInt32,
        low: Float,
        high: Float,
        falloffLow: Float = 0.1,
        falloffHigh: Float = 0.1,
        held: Bool
    ) {
        guard let editor, let key = currentKey else { return }
        let clamped = DevelopMath.clampLuminanceRange(low: low, high: high)
        if let ext = try? editor.updateLuminanceRange(
            key: key,
            maskIndex: maskIndex,
            compIndex: compIndex,
            low: clamped.low,
            high: clamped.high,
            falloffLow: falloffLow,
            falloffHigh: falloffHigh,
            held: held
        ) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Luminance Range") }
        }
    }

    // MARK: - Mask ViewMapping FFI & On-Demand Overlay

    func maskViewToImage(u: Float, v: Float) -> MaskPoint {
        guard let editor, let key = currentKey else { return MaskPoint(x: u, y: v) }
        return (try? editor.maskViewToImage(key: key, u: u, v: v)) ?? MaskPoint(x: u, y: v)
    }

    func maskImageToView(x: Float, y: Float) -> MaskPoint {
        guard let editor, let key = currentKey else { return MaskPoint(x: x, y: y) }
        return (try? editor.maskImageToView(key: key, x: x, y: y)) ?? MaskPoint(x: x, y: y)
    }

    func maskViewRadius(x: Float, y: Float, radius: Float) -> MaskPoint {
        guard let editor, let key = currentKey else { return MaskPoint(x: radius, y: radius) }
        return (try? editor.maskViewRadius(key: key, x: x, y: y, radius: radius)) ?? MaskPoint(x: radius, y: radius)
    }

    func maskViewPointsToImage(_ pointsUv: [Float]) -> [Float] {
        guard let editor, let key = currentKey else { return pointsUv }
        return (try? editor.maskViewPointsToImage(key: key, pointsUv: pointsUv)) ?? pointsUv
    }

    func maskImageAspect() -> Float {
        guard let editor, let key = currentKey else { return 1.0 }
        return (try? editor.maskImageAspect(key: key)) ?? 1.0
    }

    private func defaultViewCenteredMaskCoords(kind: String) -> (Float, Float, Float, Float) {
        switch kind {
        case "linear":
            let p0 = maskViewToImage(u: 0.5, v: 0.25)
            let p1 = maskViewToImage(u: 0.5, v: 0.75)
            return (p0.x, p0.y, p1.x, p1.y)
        case "radial":
            let center = maskViewToImage(u: 0.5, v: 0.5)
            let right = maskViewToImage(u: 0.72, v: 0.5)
            let bottom = maskViewToImage(u: 0.5, v: 0.72)
            let aspect = max(0.01, maskImageAspect())
            let sx: Float = aspect >= 1 ? 1.0 : aspect
            let sy: Float = aspect >= 1 ? (1.0 / aspect) : 1.0
            let rx = min(0.6, max(0.04, hypot((right.x - center.x) * sx, (right.y - center.y) * sy)))
            let ry = min(0.6, max(0.04, hypot((bottom.x - center.x) * sx, (bottom.y - center.y) * sy)))
            return (center.x, center.y, rx, ry)
        case "luminance":
            return (0.5, 0.0, 1.0, 1.0)
        default:
            return (0.5, 0.5, 0.5, 0.5)
        }
    }

    func refreshMaskOverlayIfNeeded() {
        guard activeTab == .masks,
              showMaskOverlay,
              !isEditingMaskSlider,
              let editor,
              let key = currentKey,
              let maskIdx = selectedMaskIndex,
              let mask = extended?.masks.first(where: { $0.index == maskIdx }),
              !mask.hidden else {
            maskOverlayTask?.cancel()
            if maskOverlayImage != nil { maskOverlayImage = nil }
            return
        }

        let rev = maskOverlayRevision
        let style = maskOverlayStyle

        if let cached = cachedMaskOverlay,
           cached.key == key,
           cached.maskIndex == maskIdx,
           cached.rev == rev {
            maskOverlayImage = Self.makeMaskOverlayImage(
                alpha: cached.overlay.alpha,
                width: Int(cached.overlay.width),
                height: Int(cached.overlay.height),
                style: style
            )
            return
        }

        maskOverlayTask?.cancel()
        maskOverlayTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let overlay = try? editor.maskOverlayWeights(key: key, maskIndex: maskIdx, maxEdge: 960) else {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key, self.selectedMaskIndex == maskIdx, self.maskOverlayRevision == rev else { return }
                    self.maskOverlayImage = nil
                }
                return
            }
            if Task.isCancelled { return }
            let img = Self.makeMaskOverlayImage(
                alpha: overlay.alpha,
                width: Int(overlay.width),
                height: Int(overlay.height),
                style: style
            )
            await MainActor.run { [weak self] in
                guard let self,
                      self.currentKey == key,
                      self.selectedMaskIndex == maskIdx,
                      self.maskOverlayRevision == rev else { return }
                self.cachedMaskOverlay = (key: key, maskIndex: maskIdx, rev: rev, overlay: overlay)
                if self.activeTab == .masks && self.showMaskOverlay && !self.isEditingMaskSlider {
                    if self.maskOverlayStyle == style {
                        self.maskOverlayImage = img
                    } else {
                        self.maskOverlayImage = Self.makeMaskOverlayImage(
                            alpha: overlay.alpha,
                            width: Int(overlay.width),
                            height: Int(overlay.height),
                            style: self.maskOverlayStyle
                        )
                    }
                }
            }
        }
    }

    nonisolated static func makeMaskOverlayImage(alpha: Data, width: Int, height: Int, style: MaskOverlayStyle) -> NSImage? {
        guard width > 0, height > 0, alpha.count >= width * height else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        alpha.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            switch style {
            case .ruby:
                for i in 0..<(width * height) {
                    let rawA = Int(ptr[i])
                    guard rawA > 0 else { continue }
                    // Ruby Red: rgb(235, 38, 48) at 55% peak alpha (140/255)
                    let a = (rawA * 140) / 255
                    rgba[i * 4] = UInt8((a * 235) / 255)
                    rgba[i * 4 + 1] = UInt8((a * 38) / 255)
                    rgba[i * 4 + 2] = UInt8((a * 48) / 255)
                    rgba[i * 4 + 3] = UInt8(a)
                }
            case .green:
                for i in 0..<(width * height) {
                    let rawA = Int(ptr[i])
                    guard rawA > 0 else { continue }
                    let a = (rawA * 140) / 255
                    rgba[i * 4] = UInt8((a * 38) / 255)
                    rgba[i * 4 + 1] = UInt8((a * 214) / 255)
                    rgba[i * 4 + 2] = UInt8((a * 96) / 255)
                    rgba[i * 4 + 3] = UInt8(a)
                }
            case .white:
                for i in 0..<(width * height) {
                    let rawA = Int(ptr[i])
                    guard rawA > 0 else { continue }
                    let a = (rawA * 166) / 255
                    rgba[i * 4] = UInt8(a)
                    rgba[i * 4 + 1] = UInt8(a)
                    rgba[i * 4 + 2] = UInt8(a)
                    rgba[i * 4 + 3] = UInt8(a)
                }
            case .bw:
                for i in 0..<(width * height) {
                    let v = ptr[i]
                    rgba[i * 4] = v
                    rgba[i * 4 + 1] = v
                    rgba[i * 4 + 2] = v
                    rgba[i * 4 + 3] = 255
                }
            }
        }
        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }

    private func revalidateMaskSelection() {
        let masks = extended?.masks ?? []
        if let sel = selectedMaskIndex,
           let mask = masks.first(where: { $0.index == sel }) {
            if let ci = selectedMaskComponentIndex,
               mask.components.contains(where: { $0.index == ci }) {
                return
            }
            selectedMaskComponentIndex = mask.components.last?.index
        } else {
            selectedMaskIndex = masks.last?.index
            selectedMaskComponentIndex = masks.last?.components.last?.index
        }
    }

    func addMaskComponent(maskIndex: UInt32, op: String, kind: String) {
        guard let editor, let key = currentKey else { return }
        let (x0, y0, x1, y1) = defaultViewCenteredMaskCoords(kind: kind)
        if let ext = try? editor.addMaskComponent(
            key: key,
            maskIndex: maskIndex,
            op: op,
            kind: kind,
            x0: x0, y0: y0, x1: x1, y1: y1,
            radius: maskBrushRadius,
            feather: maskBrushFeather
        ) {
            extended = ext
            selectedMaskIndex = maskIndex
            if let mask = ext.masks.first(where: { $0.index == maskIndex }) {
                selectedMaskComponentIndex = mask.components.last?.index
            }
            showMaskOverlay = true
            refreshHistoryAndState(label: "\(op) \(kind.capitalized) to Mask")
        }
    }

    func addAIMaskComponent(maskIndex: UInt32, op: String, kind: String) {
        refreshModelStatuses()
        let packId = (kind == "sky") ? "sky" : "subject"
        guard let pack = modelPack(id: packId) else { return }
        if !pack.installed {
            pendingModelDownloadPrompt = packId
            return
        }
        guard pack.runtimeAvailable else {
            statusBanner = "ONNX Runtime (libonnxruntime.dylib) not found. Install RAWmakase.app or place libonnxruntime.dylib in ~/Library/Application Support/RAWmakase/runtime."
            return
        }
        guard let editor, let key = currentKey, let rgba = latestFrameRGBA else { return }
        let w = latestFrameWidth, h = latestFrameHeight
        isGeneratingAIMask = true
        statusBanner = "\(op)ing \(kind)..."
        Task.detached(priority: .userInitiated) {
            do {
                let ext = try editor.addAiMaskComponent(key: key, maskIndex: maskIndex, op: op, kind: kind, rgba: rgba, width: w, height: h)
                await MainActor.run { [weak self] in
                    self?.isGeneratingAIMask = false
                    self?.extended = ext
                    self?.selectedMaskIndex = maskIndex
                    if let m = ext.masks.first(where: { $0.index == maskIndex }) {
                        self?.selectedMaskComponentIndex = m.components.last?.index
                    }
                    self?.showMaskOverlay = true
                    self?.statusBanner = nil
                    self?.refreshHistoryAndState(label: "\(op) AI \(kind.capitalized)")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isGeneratingAIMask = false
                    self?.statusBanner = Self.friendlyMessage(error)
                }
            }
        }
    }

    func updateComponentGeometry(maskIndex: UInt32, compIndex: UInt32, x0: Float, y0: Float, x1: Float, y1: Float, feather: Float, angle: Float = 0, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.updateComponentGeometry(key: key, maskIndex: maskIndex, compIndex: compIndex, x0: x0, y0: y0, x1: x1, y1: y1, feather: feather, angle: angle, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Adjusted Mask") }
        }
    }

    func setComponentInvert(maskIndex: UInt32, compIndex: UInt32, invert: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setComponentInvert(key: key, maskIndex: maskIndex, compIndex: compIndex, invert: invert) {
            extended = ext
            refreshHistoryAndState(label: invert ? "Inverted Mask Component" : "Uninverted Mask Component")
        }
    }

    func removeMaskComponent(maskIndex: UInt32, compIndex: UInt32) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.removeMaskComponent(key: key, maskIndex: maskIndex, compIndex: compIndex) {
            extended = ext
            revalidateMaskSelection()
            refreshHistoryAndState(label: "Removed Mask Component")
        }
    }

    func addMaskBrushStroke(index: UInt32, compIndex: UInt32, pointsXY: [Float], eraseOverride: Bool? = nil) {
        guard let editor, let key = currentKey else { return }
        let effectiveErase = eraseOverride ?? maskBrushErase
        if let ext = try? editor.addComponentBrushStroke(
            key: key,
            maskIndex: index,
            compIndex: compIndex,
            pointsXy: pointsXY,
            radius: maskBrushRadius,
            feather: maskBrushFeather,
            flow: maskBrushFlow,
            density: maskBrushDensity,
            erase: effectiveErase,
            autoMask: maskBrushAutoMask
        ) {
            extended = ext
            showMaskOverlay = true
            refreshHistoryAndState(label: effectiveErase ? "Erased Mask Brush" : "Painted Mask Brush")
        }
    }

    func setParametric(index: UInt8, value: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setParametric(key: key, index: index, value: value, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Refine Tone") }
        }
    }

    func setCurveSaturation(_ value: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setCurveSaturation(key: key, value: value, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Refine Saturation") }
        }
    }

    func setHSL(channel: UInt8, component: UInt8, value: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setHsl(key: key, channel: channel, component: component, value: value, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Color Mixer") }
        }
    }

    func setGradingWheel(region: UInt8, hue: Float, saturation: Float, luminance: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setGradingWheel(key: key, region: region, hue: hue, saturation: saturation, luminance: luminance, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Color Grading") }
        }
    }

    func setGradingBlendBalance(blending: Float, balance: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setGradingBlendBalance(key: key, blending: blending, balance: balance, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Color Grading Balance") }
        }
    }

    func setLensFlag(_ flag: String, on: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setLensFlag(key: key, flag: flag, on: on) {
            extended = ext
            refreshHistoryAndState(label: "Lens Correction: \(flag)")
        }
    }

    func setLensSlider(_ name: String, value: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setLensSlider(key: key, name: name, value: value, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Lens: \(name)") }
        }
    }

    func setVignetteStyle(_ code: UInt8) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setVignetteStyle(key: key, style: code) {
            extended = ext
            refreshHistoryAndState(label: "Vignette Style")
        }
    }

    // MARK: - Spot Removal (Heal & Clone)

    func addSpot(at cx: Float, cy: Float) {
        guard let editor, let key = currentKey else { return }
        let sx = min(0.95, cx + max(0.05, spotRadius * 2.5))
        let sy = cy
        if let ext = try? editor.addSpot(
            key: key,
            isClone: spotModeIsClone,
            cx: cx, cy: cy, sx: sx, sy: sy,
            radius: spotRadius, feather: spotFeather, opacity: spotOpacity
        ) {
            extended = ext
            selectedSpotIndex = ext.spots.last?.index
            refreshHistoryAndState(label: spotModeIsClone ? "Added Clone Spot" : "Added Heal Spot")
        }
    }

    func updateSpot(_ spot: SpotItem, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.updateSpot(
            key: key,
            index: spot.index,
            isClone: spot.isClone,
            cx: spot.cx, cy: spot.cy, sx: spot.sx, sy: spot.sy,
            radius: spot.radius, feather: spot.feather, opacity: spot.opacity,
            held: held
        ) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Adjusted Spot") }
        }
    }

    func removeSpot(index: UInt32) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.removeSpot(key: key, index: index) {
            extended = ext
            selectedSpotIndex = nil
            refreshHistoryAndState(label: "Removed Spot")
        }
    }

    func clearSpots() {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.clearSpots(key: key) {
            extended = ext
            selectedSpotIndex = nil
            refreshHistoryAndState(label: "Cleared All Spots")
        }
    }

    // MARK: - Red-Eye

    func addRedEye(cx: Float, cy: Float, radius: Float = 0.025) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.addRedEye(
            key: key,
            isPet: redEyeIsPet,
            cx: cx, cy: cy,
            rx: radius, ry: radius,
            pupilSize: redEyePupilSize,
            darken: redEyeDarken
        ) {
            extended = ext
            selectedRedEyeIndex = ext.redEyes.last?.index
            refreshHistoryAndState(label: redEyeIsPet ? "Added Pet-Eye" : "Added Red-Eye")
        }
    }

    func updateRedEye(_ item: RedEyeItem, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.updateRedEye(
            key: key,
            index: item.index,
            isPet: item.isPet,
            cx: item.cx, cy: item.cy,
            rx: item.rx, ry: item.ry,
            pupilSize: item.pupilSize,
            darken: item.darken,
            held: held
        ) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Adjusted Red-Eye") }
        }
    }

    func removeRedEye(index: UInt32) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.removeRedEye(key: key, index: index) {
            extended = ext
            selectedRedEyeIndex = nil
            refreshHistoryAndState(label: "Removed Red-Eye")
        }
    }

    func clearRedEyes() {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.clearRedEyes(key: key) {
            extended = ext
            selectedRedEyeIndex = nil
            refreshHistoryAndState(label: "Cleared Red-Eyes")
        }
    }

    // MARK: - Masks & Per-Model AI Downloads

    func refreshModelStatuses() {
        guard let editor else { return }
        modelPacks = editor.modelStatuses()
    }

    func modelPack(id: String) -> ModelPackStatus? {
        modelPacks.first(where: { $0.id == id })
    }

    func requestAIMask(kind: String) {
        refreshModelStatuses()
        let packId = (kind == "sky") ? "sky" : "subject"
        guard let pack = modelPack(id: packId) else { return }
        if !pack.installed {
            pendingModelDownloadPrompt = packId
            return
        }
        guard pack.runtimeAvailable else {
            statusBanner = "ONNX Runtime (libonnxruntime.dylib) not found. Install RAWmakase.app or place libonnxruntime.dylib in ~/Library/Application Support/RAWmakase/runtime."
            return
        }
        runAIMask(kind: kind)
    }

    func downloadModelPack(id: String) {
        guard let editor else { return }
        pendingModelDownloadPrompt = nil
        statusBanner = "Downloading \(id.capitalized) model pack..."
        startDownloadPolling()
        Task.detached(priority: .userInitiated) {
            do {
                let updated = try editor.downloadModelPack(id: id)
                await MainActor.run { [weak self] in
                    self?.stopDownloadPolling()
                    self?.modelPacks = updated
                    self?.statusBanner = "\(id.capitalized) model installed!"
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.stopDownloadPolling()
                    self?.refreshModelStatuses()
                    self?.statusBanner = "Download failed: \(error.localizedDescription)"
                }
            }
        }
    }

    private func startDownloadPolling() {
        stopDownloadPolling()
        downloadPollTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshModelStatuses()
            }
        }
    }

    private func stopDownloadPolling() {
        downloadPollTimer?.invalidate()
        downloadPollTimer = nil
    }

    private func runAIMask(kind: String) {
        guard let editor, let key = currentKey, let rgba = latestFrameRGBA else { return }
        let w = latestFrameWidth
        let h = latestFrameHeight
        isGeneratingAIMask = true
        statusBanner = "Detecting \(kind)..."
        Task.detached(priority: .userInitiated) {
            do {
                let ext = try editor.addAiMask(key: key, kind: kind, rgba: rgba, width: w, height: h)
                await MainActor.run { [weak self] in
                    self?.isGeneratingAIMask = false
                    self?.extended = ext
                    self?.selectedMaskIndex = ext.masks.last?.index
                    self?.selectedMaskComponentIndex = ext.masks.last?.components.first?.index
                    self?.showMaskOverlay = true
                    self?.statusBanner = nil
                    self?.refreshHistoryAndState(label: "AI Mask: \(kind.capitalized)")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isGeneratingAIMask = false
                    self?.statusBanner = Self.friendlyMessage(error)
                }
            }
        }
    }

    func addShapeMask(kind: String) {
        guard let editor, let key = currentKey else { return }
        let title: String
        switch kind {
        case "linear": title = "Linear Gradient"
        case "radial": title = "Radial Gradient"
        case "luminance": title = "Luminance Range"
        default: title = "Brush Mask"
        }
        let (x0, y0, x1, y1) = defaultViewCenteredMaskCoords(kind: kind)
        if let ext = try? editor.addShapeMask(key: key, kind: kind, name: title, x0: x0, y0: y0, x1: x1, y1: y1, radius: maskBrushRadius, feather: maskBrushFeather) {
            extended = ext
            selectedMaskIndex = ext.masks.last?.index
            selectedMaskComponentIndex = ext.masks.last?.components.last?.index
            showMaskOverlay = true
            refreshHistoryAndState(label: "Added \(title)")
        }
    }

    func updateMaskMeta(index: UInt32, hidden: Bool, invert: Bool, amount: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.updateMaskMeta(key: key, index: index, hidden: hidden, invert: invert, amount: amount, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Updated Mask") }
        }
    }

    func updateMaskAdjust(index: UInt32, adjust: MaskLocalAdjust, held: Bool) {
        // Turn off the mask overlay completely once editing starts so the photo stays clear after releasing the slider.
        if showMaskOverlay { showMaskOverlay = false }
        isEditingMaskSlider = held
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.updateMaskAdjust(key: key, index: index, adjust: adjust, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Adjusted Mask") }
        }
    }

    func resetMaskAdjust(index: UInt32) {
        guard let editor, let key = currentKey else { return }
        let zero = MaskLocalAdjust(
            temperature: 0, tint: 0, exposure: 0, contrast: 0,
            highlights: 0, shadows: 0, whites: 0, blacks: 0,
            texture: 0, clarity: 0, dehaze: 0, hue: 0,
            saturation: 0, sharpness: 0, noise: 0
        )
        isEditingMaskSlider = false
        if let mask = extended?.masks.first(where: { $0.index == index }) {
            _ = try? editor.updateMaskMeta(key: key, index: index, hidden: mask.hidden, invert: mask.invert, amount: 1.0, held: true)
        }
        if let ext = try? editor.updateMaskAdjust(key: key, index: index, adjust: zero, held: false) {
            extended = ext
            refreshHistoryAndState(label: "Reset Mask Adjustments")
        }
    }

    func removeMask(index: UInt32) {
        guard let editor, let key = currentKey else { return }
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        if let ext = try? editor.removeMask(key: key, index: index) {
            extended = ext
            revalidateMaskSelection()
            refreshHistoryAndState(label: "Removed Mask")
        }
    }

    func clearMasks() {
        guard let editor, let key = currentKey else { return }
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        cachedMaskOverlay = nil
        maskOverlayImage = nil
        maskOverlayTask?.cancel()
        if let ext = try? editor.clearMasks(key: key) {
            extended = ext
            selectedMaskIndex = nil
            selectedMaskComponentIndex = nil
            refreshHistoryAndState(label: "Cleared All Masks")
        }
    }

    // MARK: - Undo / Redo / Save / Export

    func undo() {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.undo(key: key) {
            pendingResetSidecarDeletion = false
            apply(state: st)
            refreshExtended()
            revalidateMaskSelection()
            recordHistory("Undo")
        }
    }

    func redo() {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.redo(key: key) {
            apply(state: st)
            refreshExtended()
            revalidateMaskSelection()
            recordHistory("Redo")
        }
    }

    func saveRecipe(silent: Bool = false) {
        guard let editor, let key = currentKey, let dest = pairedSource?.recipeSidecarURL else { return }
        if pendingResetSidecarDeletion {
            pendingResetSidecarDeletion = false
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
                notifyDuckSortEdited(sidecarURL: dest, removed: true)
            }
            history = editor.history()
            if !silent {
                statusBanner = "Reverted to original"
            }
            return
        }
        if silent && history?.unsaved != true {
            return
        }
        do {
            try editor.saveEdit(key: key, path: dest.path)
            if Self.isRecipeFileUnedited(dest) {
                try? FileManager.default.removeItem(at: dest)
                notifyDuckSortEdited(sidecarURL: dest, removed: true)
                history = editor.history()
                if !silent {
                    statusBanner = "No edits to save"
                }
                return
            }
            history = editor.history()
            notifyDuckSortEdited(sidecarURL: dest, removed: false)
            if !silent {
                statusBanner = "Saved \(dest.lastPathComponent)"
            }
        } catch {
            if !silent {
                statusBanner = "Save failed: \(error.localizedDescription)"
            }
        }
    }

    /// Returns `true` when a `.duckdevelop` JSON sidecar contains only default/neutral values
    /// (nothing actually modifying the image).
    static func isRecipeFileUnedited(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let recipe = root["recipe"] as? [String: Any] else {
            return false
        }
        func isZero(_ v: Any?) -> Bool {
            guard let n = v as? NSNumber else { return true }
            return abs(n.doubleValue) < 1e-4
        }
        func isVal(_ v: Any?, _ target: Double) -> Bool {
            guard let n = v as? NSNumber else { return true }
            return abs(n.doubleValue - target) < 1e-4
        }
        func allZero(_ arr: [[Double]]) -> Bool {
            arr.allSatisfy { $0.allSatisfy { abs($0) < 1e-4 } }
        }
        func isDefaultCurve(_ curve: [String: Any]?) -> Bool {
            guard let pts = curve?["points"] as? [[Double]] else { return true }
            return pts.count == 2
                && pts[0].count == 2 && abs(pts[0][0]) < 1e-4 && abs(pts[0][1]) < 1e-4
                && pts[1].count == 2 && abs(pts[1][0] - 1.0) < 1e-4 && abs(pts[1][1] - 1.0) < 1e-4
        }

        // Core scalar sliders
        let zeroKeys = [
            "exposure", "tint", "contrast", "highlights", "shadows", "whites", "blacks",
            "black_point", "saturation", "vibrance", "noise_luma", "noise_chroma",
            "sharpening", "straighten", "rotation"
        ]
        for k in zeroKeys where !isZero(recipe[k]) { return false }
        if !isVal(recipe["white_point"], 1.0) { return false }
        if !isVal(recipe["midtone"], 1.0) { return false }
        if (recipe["flip_x"] as? Bool) == true || (recipe["flip_y"] as? Bool) == true { return false }
        if let preset = recipe["preset_name"] as? String, !preset.isEmpty { return false }
        if let masks = recipe["masks"] as? [Any], !masks.isEmpty { return false }
        if let spots = recipe["spots"] as? [Any], !spots.isEmpty { return false }
        if let redeye = recipe["red_eyes"] as? [Any], !redeye.isEmpty { return false }

        // Crop
        if let crop = recipe["crop"] as? [Double], crop.count == 4 {
            if abs(crop[0]) > 1e-4 || abs(crop[1]) > 1e-4 || abs(crop[2] - 1.0) > 1e-4 || abs(crop[3] - 1.0) > 1e-4 {
                return false
            }
        }
        // Tone curve
        if !isDefaultCurve(recipe["curve"] as? [String: Any]) { return false }
        // HSL & Color Grading
        if let hsl = recipe["hsl"] as? [[Double]], !allZero(hsl) { return false }
        if let grading = recipe["grading"] as? [[Double]], !allZero(grading) { return false }
        // Transform
        if let t = recipe["transform"] as? [String: Any] {
            for k in ["vertical", "horizontal", "rotate", "aspect", "offset_x", "offset_y"] where !isZero(t[k]) { return false }
            if !isVal(t["scale"], 1.0) { return false }
        }
        // Effects
        if let fx = recipe["effects"] as? [String: Any] {
            for k in ["clarity", "texture", "dehaze", "grain", "vignette", "lens_vignette", "shadow_tint", "balance"] where !isZero(fx[k]) {
                return false
            }
            if (fx["monochrome"] as? Bool) == true { return false }
            if let param = fx["parametric"] as? [Double], param.contains(where: { abs($0) > 1e-4 }) { return false }
            if let defringe = fx["defringe"] as? [Double], defringe.contains(where: { abs($0) > 1e-4 }) { return false }
            if let g = fx["global_grade"] as? [Double], g.contains(where: { abs($0) > 1e-4 }) { return false }
            if let cal = fx["calibration"] as? [[Double]], !allZero(cal) { return false }
            if let chs = fx["channels"] as? [[String: Any]] {
                for ch in chs where !isDefaultCurve(ch) { return false }
            }
        }
        return true
    }

    private func scheduleAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.saveRecipe(silent: true)
        }
    }

    private func notifyDuckSortEdited(sidecarURL: URL, removed: Bool) {
        var info: [String: Any] = [
            "sidecarPath": sidecarURL.path,
            "removed": removed,
        ]
        if let photoPath = pairedSource?.activeURL?.path {
            info["photoPath"] = photoPath
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.ducksort.duckdevelop.edited"),
            object: nil,
            userInfo: info,
            deliverImmediately: true
        )
    }

    func exportPhotoPanel() {
        showExportSheet = true
    }

    func exportCurrent(format: ExportFormat, quality: UInt8) {
        guard let editor, let key = currentKey else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(pairedSource?.baseName ?? "Export").\(format.fileExtension)"
        panel.message = "Export developed photo as \(format.rawValue)"
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let superRes = exportSuperRes
        let deband = exportDeband
        let repairOps = appliedRepairOps
        isExporting = true
        statusBanner = "Exporting \(dest.lastPathComponent)..."
        Task.detached(priority: .userInitiated) {
            do {
                let snap = try editor.snapshot(key: key)
                let notice = try snap.exportWithQuality(path: dest.path, quality: quality)

                var finalDest = dest
                var outFormat = format
                var finalW = 0
                var finalH = 0
                var jxlFallbackNote: String? = nil

                if !repairOps.isEmpty || deband != .off || superRes != .off {
                    guard let srcImg = CGImageSourceCreateWithURL(dest as CFURL, nil),
                          var cg = CGImageSourceCreateImageAtIndex(srcImg, 0, nil) else {
                        throw NSError(domain: "DuckDevelopExport", code: -1, userInfo: [
                            NSLocalizedDescriptionKey: "Could not read exported image for AI post-processing."
                        ])
                    }
                    if !repairOps.isEmpty {
                        await MainActor.run { [weak self] in
                            self?.statusBanner = "Applying \(repairOps.count) repair(s) at full resolution..."
                        }
                        for op in repairOps {
                            switch op.mode {
                            case .aiRemove:
                                cg = try await RepairService.applyLaMa(
                                    to: cg,
                                    strokes: op.strokes,
                                    radiusFraction: op.radiusFraction
                                )
                            case .clone:
                                if let src = op.cloneSource {
                                    cg = RepairService.applyCloneStamp(
                                        to: cg,
                                        sourceNormalized: src,
                                        strokes: op.strokes,
                                        radiusFraction: op.radiusFraction,
                                        feather: op.feather,
                                        opacity: op.opacity
                                    )
                                }
                            }
                        }
                    }
                    if deband != .off {
                        await MainActor.run { [weak self] in
                            self?.statusBanner = "Debanding (\(deband.rawValue))..."
                        }
                        cg = DebandFilter.apply(to: cg, level: deband)
                    }
                    if superRes != .off {
                        await MainActor.run { [weak self] in
                            self?.statusBanner = "Upscaling \(superRes.rawValue) with Real-ESRGAN..."
                        }
                        cg = try await SuperResolutionService.upscale(image: cg, mode: superRes) { done, total in
                            Task { @MainActor [weak self] in
                                self?.statusBanner = "Upscaling \(superRes.rawValue) with Real-ESRGAN (\(done)/\(total) tiles)..."
                            }
                        }
                    }
                    finalW = cg.width
                    finalH = cg.height
                    // macOS ImageIO can read JXL but cannot encode JXL — write lossless 16-bit TIFF cleanly
                    if format == .jxl {
                        let tiffURL = dest.deletingPathExtension().appendingPathExtension("tiff")
                        try? FileManager.default.removeItem(at: dest)
                        finalDest = tiffURL
                        outFormat = .tiff
                        jxlFallbackNote = " (saved as TIFF — macOS ImageIO cannot encode JXL)"
                    }
                    try Self.writeCGImage(cg, to: finalDest, format: outFormat, quality: quality)
                }

                await MainActor.run { [weak self] in
                    self?.isExporting = false
                    var tags: [String] = []
                    if finalW > 0 && finalH > 0 { tags.append("\(finalW)×\(finalH)") }
                    if deband != .off { tags.append("Deband \(deband.rawValue)") }
                    if superRes != .off { tags.append("SR \(superRes.rawValue)") }
                    let suffix = tags.isEmpty ? "" : " (\(tags.joined(separator: ", ")))"
                    self?.statusBanner = "Exported \(finalDest.lastPathComponent)\(suffix)\(jxlFallbackNote ?? "")"
                    _ = notice
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isExporting = false
                    self?.statusBanner = "Export failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    nonisolated private static func writeCGImage(_ image: CGImage, to url: URL, format: ExportFormat, quality: UInt8) throws {
        let utType: UTType = {
            switch format {
            case .jpeg: return .jpeg
            case .tiff: return .tiff
            case .jxl: return UTType("public.jpeg-xl") ?? .tiff
            }
        }()
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, utType.identifier as CFString, 1, nil) else {
            throw NSError(domain: "DuckDevelopExport", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "Could not create image destination for \(format.rawValue)."
            ])
        }
        let opts: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: Double(quality) / 100.0
        ]
        CGImageDestinationAddImage(dest, image, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "DuckDevelopExport", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "Failed to write processed \(format.rawValue) file."
            ])
        }
    }

    func exportAllFilmstrip(format: ExportFormat, quality: UInt8) {
        guard let editor, !filmstrip.isEmpty else { return }
        if history?.unsaved == true { saveRecipe() }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "Choose destination folder for \(filmstrip.count) developed \(format.rawValue) photos"
        guard panel.runModal() == .OK, let outDir = panel.url else { return }

        let items = filmstrip.map { $0.source }
        isExporting = true
        statusBanner = "Batch exporting \(items.count) photos..."
        Task.detached(priority: .userInitiated) {
            var done = 0
            for src in items {
                guard let photoURL = src.activeURL else { continue }
                let sidecar = src.recipeSidecarURL
                let recipePath = sidecar.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.path : nil }
                let destURL = outDir.appendingPathComponent("\(src.baseName).\(format.fileExtension)")
                do {
                    let key = editor.ask()
                    _ = try editor.open(key: key, path: photoURL.path, recipePath: recipePath)
                    let snap = try editor.snapshot(key: key)
                    _ = try snap.exportWithQuality(path: destURL.path, quality: quality)
                    done += 1
                    let progressDone = done
                    await MainActor.run { [weak self] in
                        self?.statusBanner = "Exported \(progressDone) / \(items.count)..."
                    }
                } catch {
                    // Continue exporting remaining photos
                }
            }
            let finalDone = done
            await MainActor.run { [weak self] in
                self?.isExporting = false
                self?.statusBanner = "Batch exported \(finalDone) of \(items.count) photos to \(outDir.lastPathComponent)"
                if let idx = self?.currentFilmstripIndex {
                    self?.loadFilmstripItem(at: idx)
                }
            }
        }
    }

    // MARK: - Helpers

    nonisolated static func friendlyMessage(_ error: Error) -> String {
        if let err = error as? EditorError {
            switch err {
            case .Library(_, let message): return message
            case .UnknownControl(let name): return "Unknown control: \(name)"
            case .UnknownPreset(let id): return "Unknown preset: \(id)"
            case .UnknownProfile(let name): return "Unknown profile: \(name)"
            case .NoSuchPoint(let index): return "Curve has no point \(index)"
            case .Thread(let message): return message
            }
        }
        return error.localizedDescription
    }

    private func recordHistory(_ title: String) {
        if title != "Reset All Edits" && title != "Undo" && title != "Redo" {
            pendingResetSidecarDeletion = false
        }
        historyEntries.append(HistoryEntry(title: title, timestamp: Date()))
        if historyEntries.count > 100 {
            historyEntries.removeFirst(historyEntries.count - 100)
        }
    }

    private func refreshHistoryAndState(label: String) {
        history = editor?.history()
        recordHistory(label)
        scheduleAutoSave()
    }

    private func refreshExtended() {
        guard let editor, let key = currentKey else { return }
        extended = try? editor.extendedState(key: key)
        detectedLensName = editor.photoLensName(key: key)
    }

    private func apply(state: EditorState) {
        photoInfo = state.photo
        controls = Dictionary(uniqueKeysWithValues: state.controls.map { ($0.id, $0) })
        curveState = state.curve
        history = state.history
        profiles = state.profiles
        activeProfile = state.activeProfile
        isHDR = state.hdr
        isAIDenoise = state.aiDenoise
    }

    private nonisolated static func makeNSImage(from frame: Frame) -> NSImage? {
        let w = Int(frame.width)
        let h = Int(frame.height)
        guard w > 0, h > 0 else { return nil }
        let data = frame.rgba
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: w, height: h))
    }
}
