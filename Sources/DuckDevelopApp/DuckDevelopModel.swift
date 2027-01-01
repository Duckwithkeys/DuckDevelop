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
import Observation
import UniformTypeIdentifiers

// MARK: - Inspector Tabs & Tool Enums

enum DevelopInspectorTab: String, CaseIterable, Identifiable {
    case edits = "Edits"
    case crop = "Crop"
    case masks = "Masks"
    case depth = "Depth"
    case repair = "Repair"
    case history = "History"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .edits: return "slider.horizontal.3"
        case .crop: return "crop"
        case .masks: return "circle.lefthalf.filled"
        case .depth: return "square.3.layers.3d.top.filled"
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

enum FilmstripFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All Photos"
    case picked = "Picked"
    case threeStarsPlus = "Rated 3★+"
    case edited = "Edited"

    var id: String { rawValue }

    var shortBadge: String? {
        switch self {
        case .all: return nil
        case .picked: return "Picked"
        case .threeStarsPlus: return "3★+"
        case .edited: return "Edited"
        }
    }
}

struct RecentPhotoEntry: Codable, Identifiable, Equatable, Sendable {
    var id: String { path }
    let path: String
    let displayName: String
    let isFolder: Bool
    let photoCount: Int
    let timestamp: Date
}

struct CopiedDevelopEdits {
    let sourceName: String
    let profileName: String?
    let profileAmount: Float
    let isHDR: Bool
    let isAIDenoise: Bool
    let wbExplicitlyEdited: Bool
    let controlValues: [String: Float]
    let curvePoints: [CurvePoint]
    let refineCurveSat: Float
    let parametric: [Float]
    let blackPoint: Float
    let whitePoint: Float
    let monochrome: Bool
    let grayMix: [Float]
    let hsl: [HslChannel]
    let grading: [GradingWheel]
    let gradingBlending: Float
    let gradingBalance: Float
    let lensBuiltin: Bool
    let lensProfile: Bool
    let lensCA: Bool
    let lensDistortion: Float
    let lensManualDistortion: Float
    let defringePurple: Float
    let defringePurpleLow: Float
    let defringePurpleHigh: Float
    let defringeGreen: Float
    let defringeGreenLow: Float
    let defringeGreenHigh: Float
    let lensVignetting: Float
    let lensManualVignette: Float
    let lensVignetteMidpoint: Float
    let vignetteStyle: UInt8
    let vignetteRoundness: Float
    let vignetteHighlights: Float
    let lutPath: String?
    let lutIntensity: Float
    let jpegDenoiseEnabled: Bool
    let jpegDenoiseStrength: Float
    /// Sanitized RAWmakase `"recipe"` JSON dictionary (with geometry/crop/masks removed) for unopened filmstrip paste
    let sanitizedRecipeDict: [String: Any]?
}

enum MaskOverlayStyle: String, CaseIterable, Identifiable, Sendable {
    case ruby = "Ruby Red"
    case green = "Green"
    case white = "White"
    case bw = "B&W Mask"

    var id: String { rawValue }

    var metalStyleCode: Int32 {
        switch self {
        case .ruby: return 1
        case .green: return 2
        case .white: return 3
        case .bw: return 4
        }
    }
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
    case heif = "HEIF (.heic)"
    case tiff = "TIFF (16-bit)"
    case jxl = "JPEG XL"

    var id: String { rawValue }
    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .heif: return "heic"
        case .tiff: return "tif"
        case .jxl: return "jxl"
        }
    }
}

struct FilmstripItem: Identifiable, Equatable {
    let id = UUID()
    let source: PairedPhotoSource
    var thumbnail: NSImage?
    var rating: Int = 0
    var flag: PhotoFlag = .none
    var hasEditSidecar: Bool = false
}

enum HistoryDomain: Sendable, Equatable {
    case engine(steps: Int)
    case fx
    case repair
    case metadata
}

struct HistoryEntry: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let timestamp: Date
    let fxSnapshot: DevelopFXSidecar?
    let domain: HistoryDomain

    init(title: String, timestamp: Date, fxSnapshot: DevelopFXSidecar? = nil, domain: HistoryDomain = .engine(steps: 1)) {
        self.title = title
        self.timestamp = timestamp
        self.fxSnapshot = fxSnapshot
        self.domain = domain
    }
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
        let parsed = FastXMPMetadataParser.read(from: xmpURL)
        let flag: PhotoFlag
        switch parsed.flagCode {
        case 1: flag = .picked
        case -1: flag = .rejected
        default: flag = .none
        }
        return (parsed.rating, flag)
    }

    static func write(rating: Int, flag: PhotoFlag, to xmpURL: URL) throws {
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
            text = ensureXmlns(in: text, prefix: "xmp", uri: "http://ns.adobe.com/xap/1.0/")
            text = ensureXmlns(in: text, prefix: "digiKam", uri: "http://www.digikam.org/ns/1.0/")
            text = replaceOrInsertAttr(in: text, key: "xmp:Rating", value: "\(rating)")
            text = replaceOrInsertAttr(in: text, key: "digiKam:PickLabel", value: "\(pickVal)")
            if !labelVal.isEmpty {
                text = replaceOrInsertAttr(in: text, key: "xmp:Label", value: labelVal)
            } else {
                text = removeAttr(in: text, key: "xmp:Label")
            }
            try text.write(to: xmpURL, atomically: true, encoding: .utf8)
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
        try xml.write(to: xmpURL, atomically: true, encoding: .utf8)
    }

    private static func extractInt(pattern: String, in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return Int(text[range])
    }

    private static func ensureXmlns(in text: String, prefix: String, uri: String) -> String {
        if text.contains("xmlns:\(prefix)=") { return text }
        if let range = text.range(of: "<rdf:Description") {
            var copy = text
            copy.insert(contentsOf: " xmlns:\(prefix)=\"\(uri)\"", at: range.upperBound)
            return copy
        }
        return text
    }

    private static func removeAttr(in text: String, key: String) -> String {
        let pattern = #"\s*"# + NSRegularExpression.escapedPattern(for: key) + #"="[^"]*""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: ""
        )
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
@Observable
final class DuckDevelopModel {
    enum ScopeMode: String, CaseIterable, Identifiable {
        case waveform = "Waveform"
        case histogram = "Histogram"
        var id: String { rawValue }
    }

    // Multi-Photo Filmstrip
    var filmstrip: [FilmstripItem] = []
    var currentFilmstripIndex: Int = 0

    // Export Sheet State
    var showExportSheet = false
    var exportFormat: ExportFormat = .jpeg
    var exportQuality: Double = 92
    var exportSuperRes: SuperResolutionMode = .off
    var exportDeband: DebandLevel = .off

    // MARK: - Phase 1 Post-Stage FX (.cube LUT, JPEG/HEIF AI Denoise, Shake Reduction)
    var activeCubeLUT: ParsedCubeLUT? = nil
    var activeCubeLUTPath: String? = nil

    var activeMetalLUTConfig: MetalCubeLUTConfig? {
        guard let lut = activeCubeLUT, cubeLUTIntensity > 0.001 else { return nil }
        let id = "\(activeCubeLUTPath ?? lut.title)#\(lut.dimension)"
        return MetalCubeLUTConfig(
            id: id,
            dimension: lut.dimension,
            domainMin: SIMD3<Float>(lut.domainMin.0, lut.domainMin.1, lut.domainMin.2),
            domainMax: SIMD3<Float>(lut.domainMax.0, lut.domainMax.1, lut.domainMax.2),
            rgbaData: lut.rgbaData,
            intensity: cubeLUTIntensity
        )
    }
    var cubeLUTIntensity: Float = 1.0

    var jpegDenoiseEnabled: Bool = false
    var jpegDenoiseStrength: Float = 0.75
    var isRunningJPEGDenoise: Bool = false

    // Phase 3: Depth Engine (Depth Anything V2 -> Depth Mask, Lens Blur, 3D Relight, Atmospheric Fog)
    var depthFX: DepthEffectsFX = DepthEffectsFX()
    var cachedDepthMap: DepthMapBuffer? = nil
    var isEstimatingDepth: Bool = false
    var isDepthFocusPickerActive: Bool = false
    var isDepthRangePreviewActive: Bool = false
    var depthRangePreviewImage: NSImage? = nil
    var depthRangeFarBound: Float = 0.0
    var depthRangeNearBound: Float = 0.55
    var depthRangeFeather: Float = 0.12
    var depthRangeInvert: Bool = false
    private var cachedDepthEffectsCG: CGImage? = nil
    private var cachedDepthEffectsRGBA: (rgba: Data, width: Int, height: Int)? = nil
    private var depthEffectsTask: Task<Void, Never>? = nil
    private var cachedMaskSpaceDepthMap: DepthMapBuffer? = nil
    private var cachedPreviewDepthMap: (sourceW: UInt32, sourceH: UInt32, sourceKey: UInt64, map: DepthMapBuffer)? = nil

    // Phase 4: Guided Perspective (#8), Skin Retouch (#9), Licenses
    var isGuidedPerspectiveActive: Bool = false
    var perspectiveGuides: [PerspectiveGuideLine] = []

    var isSkinRetouchActive: Bool = false
    var showSkinRetouchMask: Bool = false
    var isComparingSkinRetouch: Bool = false
    var skinBrushRadius: Float = 0.04
    var skinStrength: Float = 0.65
    var skinTexturePreserve: Float = 0.50
    var skinRetouchStrokes: [SkinRetouchStrokeFX] = []

    var showLicensesSheet: Bool = false
    /// Non-nil when the currently open photo exceeded RAWmakase's interactive decode limit
    /// and was opened via a subsampled proxy preview.
    var activeOversizeProxyInfo: (origW: Int, origH: Int, proxyW: Int, proxyH: Int)? = nil
    private var cachedRetouchFXCG: CGImage? = nil
    private var cachedRetouchFXRGBA: (rgba: Data, width: Int, height: Int)? = nil
    private var retouchFXTask: Task<Void, Never>? = nil

    private var baseRenderedCG: CGImage? = nil

    /// Returns `baseRenderedCG` if already built, or lazily wraps `latestFrameRGBA` on demand
    /// so normal RAW editing stays zero-NSImage while Depth Studio, LUTs, Skin Retouch, and
    /// JPEG AI Denoise always have a valid CGImage the instant they are enabled.
    private func ensureBaseRenderedCG() -> CGImage? {
        if let base = baseRenderedCG { return base }
        guard let rgba = latestFrameRGBA, latestFrameWidth > 0, latestFrameHeight > 0 else { return nil }
        let cg = OnnxImageHelpers.makeCGImage(
            rgba: rgba,
            width: Int(latestFrameWidth),
            height: Int(latestFrameHeight)
        )
        baseRenderedCG = cg
        return cg
    }
    private var cachedJPEGDenoisedCG: CGImage? = nil
    private var cachedJPEGDenoisedRGBA: (rgba: Data, width: Int, height: Int)? = nil
    private var fxTask: Task<Void, Never>? = nil

    var currentFXSidecar: DevelopFXSidecar {
        DevelopFXSidecar(
            lutPath: activeCubeLUTPath,
            lutIntensity: cubeLUTIntensity,
            lutEnabled: isPanelEnabled("lut"),
            jpegDenoiseEnabled: jpegDenoiseEnabled,
            jpegDenoiseStrength: jpegDenoiseStrength,
            depthEffects: depthFX.isActive ? depthFX : nil,
            skinRetouchStrokes: skinRetouchStrokes.isEmpty ? nil : skinRetouchStrokes,
            repairOps: appliedRepairOps.isEmpty ? nil : appliedRepairOps.map(Self.makeRepairOpFX)
        )
    }

    /// `.duckdevelop-fx` sidecars that exist but could not be read. Autosave skips them so
    /// a damaged or newer-format file is never overwritten or deleted.
    @ObservationIgnored private var fxSidecarLoadFailures = FXSidecarLoadFailures()
    /// Banner explaining why the current photo's `.duckdevelop-fx` could not be loaded.
    @ObservationIgnored private var fxSidecarLoadErrorBanner: String? = nil

    private func allowedFXSidecarURLs(for src: PairedPhotoSource?) -> [URL] {
        guard let src else { return [] }
        return Set([src.activeURL, src.rawURL, src.jpegURL].compactMap { $0 })
            .filter { fxSidecarLoadFailures.allowsWrite(for: $0) }
    }

    func saveFXSidecar(async: Bool = true) {
        let fx = currentFXSidecar
        let src = pairedSource
        let targets = allowedFXSidecarURLs(for: src)
        let filmstripIdx = currentFilmstripIndex
        guard async else {
            // Synchronous path for explicit user save (Cmd+S)
            for u in targets {
                do {
                    try fx.save(for: u)
                } catch {
                    let name = DevelopFXSidecar.sidecarURL(for: u).lastPathComponent
                    statusBanner = "Could not save \(name): \(error.localizedDescription)"
                }
            }
            refreshCurrentFilmstripSidecarBadge()
            return
        }
        // Snapshot on MainActor and write off-thread so NAS/network volumes never stall the UI.
        Task.detached(priority: .utility) {
            var firstError: String?
            for u in targets {
                do {
                    try fx.save(for: u)
                } catch {
                    if firstError == nil {
                        let name = DevelopFXSidecar.sidecarURL(for: u).lastPathComponent
                        firstError = "Could not save \(name): \(error.localizedDescription)"
                    }
                }
            }
            let hasSidecar = src.map { Self.hasEditSidecarOnDisk(for: $0) }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if let firstError {
                    self.statusBanner = firstError
                }
                if let hasSidecar,
                   self.filmstrip.indices.contains(filmstripIdx),
                   self.filmstrip[filmstripIdx].source.activeURL == src?.activeURL {
                    self.filmstrip[filmstripIdx].hasEditSidecar = hasSidecar
                } else {
                    self.refreshCurrentFilmstripSidecarBadge()
                }
            }
        }
    }

    private func refreshCurrentFilmstripSidecarBadge() {
        guard currentFilmstripIndex >= 0, currentFilmstripIndex < filmstrip.count else { return }
        let src = filmstrip[currentFilmstripIndex].source
        filmstrip[currentFilmstripIndex].hasEditSidecar = Self.hasEditSidecarOnDisk(for: src)
    }

    nonisolated static func hasEditSidecarOnDisk(for source: PairedPhotoSource) -> Bool {
        let fm = FileManager.default
        if let sidecar = source.recipeSidecarURL, fm.fileExists(atPath: sidecar.path) {
            return true
        }
        for u in [source.activeURL, source.rawURL, source.jpegURL].compactMap({ $0 }) {
            if fm.fileExists(atPath: DevelopFXSidecar.sidecarURL(for: u).path) {
                return true
            }
        }
        return false
    }

    func loadFXSidecar(for source: PairedPhotoSource) {
        fxTask?.cancel()
        fxTask = nil
        depthEffectsTask?.cancel()
        depthEffectsTask = nil
        retouchFXTask?.cancel()
        retouchFXTask = nil
        cachedJPEGDenoisedCG = nil
        cachedJPEGDenoisedRGBA = nil
        cachedDepthMap = nil
        cachedMaskSpaceDepthMap = nil
        cachedPreviewDepthMap = nil
        cachedDepthEffectsCG = nil
        cachedDepthEffectsRGBA = nil
        cachedRetouchFXCG = nil
        cachedRetouchFXRGBA = nil
        isRunningJPEGDenoise = false
        isEstimatingDepth = false
        isDepthFocusPickerActive = false
        isDepthRangePreviewActive = false
        depthRangePreviewImage = nil
        isGuidedPerspectiveActive = false
        perspectiveGuides = []
        isSkinRetouchActive = false
        showSkinRetouchMask = false
        isComparingSkinRetouch = false

        fxSidecarLoadErrorBanner = nil
        var loadedFX: DevelopFXSidecar? = nil
        if let url = source.activeURL {
            do {
                loadedFX = try DevelopFXSidecar.loadThrowing(for: url)
                fxSidecarLoadFailures.clear(photoURL: url)
            } catch {
                // Keep the damaged file untouched on disk and tell the photographer,
                // instead of treating it as "no effects" and deleting it on the next save.
                fxSidecarLoadFailures.markFailed(photoURL: url)
                let name = DevelopFXSidecar.sidecarURL(for: url).lastPathComponent
                fxSidecarLoadErrorBanner = "Could not read \(name); effects will not be saved for this photo: \(error.localizedDescription)"
                statusBanner = fxSidecarLoadErrorBanner
            }
        }
        if let fx = loadedFX {
            activeCubeLUTPath = fx.lutPath
            cubeLUTIntensity = fx.lutIntensity
            if let path = fx.lutPath, FileManager.default.fileExists(atPath: path) {
                activeCubeLUT = try? CubeLUTParser.parse(url: URL(fileURLWithPath: path))
            } else {
                activeCubeLUT = nil
            }
            jpegDenoiseEnabled = fx.jpegDenoiseEnabled
            jpegDenoiseStrength = fx.jpegDenoiseStrength
            depthFX = fx.depthEffects ?? DepthEffectsFX()
            skinRetouchStrokes = fx.skinRetouchStrokes ?? []
            if let last = skinRetouchStrokes.last {
                skinStrength = last.strength
                skinTexturePreserve = last.texturePreserve
            }
            appliedRepairOps = (fx.repairOps ?? []).map(Self.makeAppliedRepairOp)
            canUndoRepair = !appliedRepairOps.isEmpty
            if !fx.lutEnabled, fx.lutPath?.isEmpty == false {
                // Saved while the LUT section was off: reopen it bypassed, keeping the LUT.
                disabledPanels.insert("lut")
                panelBypassSnapshots["lut"] = PanelBypassSnapshot(lutPath: fx.lutPath, lutIntensity: fx.lutIntensity)
                activeCubeLUT = nil
            }
        } else {
            activeCubeLUT = nil
            activeCubeLUTPath = nil
            cubeLUTIntensity = 1.0
            jpegDenoiseEnabled = false
            jpegDenoiseStrength = 0.75
            depthFX = DepthEffectsFX()
            skinRetouchStrokes = []
            appliedRepairOps = []
            canUndoRepair = false
        }
    }

    // MARK: - Phase 3 Depth Engine Actions

    nonisolated static func makeRustDepthParams(_ fx: DepthEffectsFX) -> DepthEffectsParams {
        DepthEffectsParams(
            blurEnabled: fx.blurEnabled,
            focalDepth: fx.focalDepth,
            focalRange: fx.focalRange,
            blurRadius: fx.blurRadius,
            bokehBoost: fx.bokehBoost,
            relightEnabled: fx.relightEnabled,
            lightX: fx.lightX,
            lightY: fx.lightY,
            lightZ: fx.lightZ,
            relightIntensity: fx.relightIntensity,
            relightRadius: fx.relightRadius,
            relightWarmth: fx.relightWarmth,
            relightAmbient: fx.relightAmbient,
            fogEnabled: fx.fogEnabled,
            fogDensity: fx.fogDensity,
            fogStart: fx.fogStart,
            fogHeightFalloff: fx.fogHeightFalloff,
            fogTintR: fx.fogTintR,
            fogTintG: fx.fogTintG,
            fogTintB: fx.fogTintB
        )
    }

    func updateDepthFX(_ mutate: (inout DepthEffectsFX) -> Void, held: Bool = false) {
        mutate(&depthFX)
        if !depthFX.isActive {
            depthEffectsTask?.cancel()
            cachedDepthEffectsCG = nil
            cachedDepthEffectsRGBA = nil
            isDepthFocusPickerActive = false
            recompositePreviewFX()
            if !held { saveFXSidecar() }
            return
        }
        guard AIModelManager.shared.isInstalled(.depthAnythingV2) else {
            statusBanner = "Download Depth Anything V2 first to use Depth effects."
            return
        }
        scheduleDepthEffectsRender(held: held)
        if !held {
            saveFXSidecar()
        }
    }

    func resetDepthFX() {
        depthEffectsTask?.cancel()
        depthFX = DepthEffectsFX()
        cachedDepthEffectsCG = nil
        cachedDepthEffectsRGBA = nil
        isDepthFocusPickerActive = false
        recompositePreviewFX()
        saveFXSidecar()
        recordHistory("Reset Depth Effects", domain: .fx)
    }

    func pickDepthFocusAtNormalizedPoint(_ nx: CGFloat, _ ny: CGFloat) {
        isDepthFocusPickerActive = false
        guard let map = cachedDepthMap, map.width > 0, map.height > 0 else { return }
        let px = min(Int(map.width) - 1, max(0, Int((nx * CGFloat(map.width)).rounded(.down))))
        let py = min(Int(map.height) - 1, max(0, Int((ny * CGFloat(map.height)).rounded(.down))))
        let idx = py * Int(map.width) + px
        guard idx < map.depth.count else { return }
        let sampled = Float(map.depth[idx]) / 255.0
        updateDepthFX({ fx in
            fx.blurEnabled = true
            fx.focalDepth = sampled
        }, held: false)
        statusBanner = "Focus depth set to \(Int((sampled * 100).rounded()))%"
    }

    func scheduleDepthEffectsRender(held: Bool) {
        guard depthFX.isActive,
              let expectedKey = currentKey,
              let modelURL = AIModelPack.depthAnythingV2.onnxModelURL else { return }
        let inputSource: (rgba: Data, w: UInt32, h: UInt32)? = {
            if let raw = latestFrameRGBA, latestFrameWidth > 0, latestFrameHeight > 0 {
                return (raw, latestFrameWidth, latestFrameHeight)
            }
            if let base = ensureBaseRenderedCG(), let raw = OnnxImageHelpers.extractRGBA(from: base) {
                return (raw, UInt32(base.width), UInt32(base.height))
            }
            return nil
        }()
        guard let src = inputSource else { return }
        let fxSnapshot = depthFX
        let rustParams = Self.makeRustDepthParams(fxSnapshot)
        let existingDepth = cachedDepthMap
        let baseW = src.w
        let baseH = src.h
        let baseRGBA = src.rgba
        let needsCG = !appliedRepairOps.isEmpty

        depthEffectsTask?.cancel()
        if existingDepth == nil {
            isEstimatingDepth = true
            statusBanner = "Estimating 3D depth map (Depth Anything V2)…"
        }

        depthEffectsTask = Task.detached(priority: .userInitiated) {
            if held {
                // Lightweight 35ms debounce while dragging sliders
                try? await Task.sleep(nanoseconds: 35_000_000)
                if Task.isCancelled { return }
            }
            do {
                let depthMap: DepthMapBuffer
                if let existingDepth {
                    depthMap = existingDepth
                } else {
                    depthMap = try estimateDepthMap(
                        modelPath: modelURL.path,
                        rgba: baseRGBA,
                        width: baseW,
                        height: baseH
                    )
                }
                if Task.isCancelled { return }
                var workRGBA = baseRGBA
                try applyDepthEffects(
                    rgba: &workRGBA,
                    depth: depthMap.depth,
                    width: baseW,
                    height: baseH,
                    depthWidth: depthMap.width,
                    depthHeight: depthMap.height,
                    params: rustParams
                )
                if Task.isCancelled { return }
                let outW = Int(baseW)
                let outH = Int(baseH)
                let outRGBA = workRGBA
                let outCG: CGImage? = needsCG
                    ? OnnxImageHelpers.makeCGImage(rgba: outRGBA, width: outW, height: outH)
                    : nil
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == expectedKey, !Task.isCancelled else { return }
                    self.isEstimatingDepth = false
                    self.cachedDepthMap = depthMap
                    self.cachedDepthEffectsRGBA = (rgba: outRGBA, width: outW, height: outH)
                    self.cachedDepthEffectsCG = outCG ?? (self.appliedRepairOps.isEmpty ? nil : OnnxImageHelpers.makeCGImage(rgba: outRGBA, width: outW, height: outH))
                    if existingDepth == nil {
                        self.statusBanner = "3D depth map ready"
                    }
                    self.recompositePreviewFX()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == expectedKey else { return }
                    self.isEstimatingDepth = false
                    self.statusBanner = "Depth engine failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    func beginDepthRangePreview() {
        guard let editor, let key = currentKey,
              let modelURL = AIModelPack.depthAnythingV2.onnxModelURL else {
            return
        }
        isDepthRangePreviewActive = true
        if cachedMaskSpaceDepthMap != nil {
            updateDepthRangePreview()
            return
        }
        isEstimatingDepth = true
        statusBanner = "Estimating 3D depth map for live preview…"
        Task.detached(priority: .userInitiated) {
            do {
                let frame = try editor.renderMaskSourceFrame(key: key)
                let depthMap = try estimateDepthMap(
                    modelPath: modelURL.path,
                    rgba: frame.rgba,
                    width: frame.width,
                    height: frame.height
                )
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isEstimatingDepth = false
                    self.cachedMaskSpaceDepthMap = depthMap
                    self.statusBanner = "Adjust Far/Near sliders or click photo to center depth band"
                    if self.isDepthRangePreviewActive {
                        self.updateDepthRangePreview()
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isEstimatingDepth = false
                    self.isDepthRangePreviewActive = false
                    self.statusBanner = "Depth preview failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    private var depthRangePreviewTask: Task<Void, Never>?

    func updateDepthRangePreview() {
        depthRangePreviewTask?.cancel()
        guard isDepthRangePreviewActive, let depthMap = cachedMaskSpaceDepthMap,
              let editor, let key = currentKey else { return }
        let farBound = depthRangeFarBound
        let nearBound = depthRangeNearBound
        let feather = depthRangeFeather
        let invert = depthRangeInvert

        // Downsample 2048px depth map once to <=640px for instant interactive slider drags
        // (full-res `cachedMaskSpaceDepthMap` is still used when committing the final mask).
        let previewDepth: DepthMapBuffer
        if let cached = cachedPreviewDepthMap,
           cached.sourceKey == key,
           cached.sourceW == depthMap.width,
           cached.sourceH == depthMap.height {
            previewDepth = cached.map
        } else {
            let maxDim = max(depthMap.width, depthMap.height)
            if maxDim > 640 {
                let scale = 640.0 / Double(maxDim)
                let pw = max(1, Int((Double(depthMap.width) * scale).rounded()))
                let ph = max(1, Int((Double(depthMap.height) * scale).rounded()))
                let sw = Int(depthMap.width)
                let sh = Int(depthMap.height)
                var small = [UInt8](repeating: 0, count: pw * ph)
                depthMap.depth.withUnsafeBytes { raw in
                    guard let src = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                    for y in 0..<ph {
                        let sy = min(sh - 1, (y * sh) / ph)
                        let sRow = sy * sw
                        let dRow = y * pw
                        for x in 0..<pw {
                            let sx = min(sw - 1, (x * sw) / pw)
                            small[dRow + x] = src[sRow + sx]
                        }
                    }
                }
                let down = DepthMapBuffer(width: UInt32(pw), height: UInt32(ph), depth: Data(small))
                cachedPreviewDepthMap = (depthMap.width, depthMap.height, key, down)
                previewDepth = down
            } else {
                cachedPreviewDepthMap = (depthMap.width, depthMap.height, key, depthMap)
                previewDepth = depthMap
            }
        }

        depthRangePreviewTask = Task.detached(priority: .userInitiated) { [weak self] in
            let mask = buildDepthRangeMask(
                depth: previewDepth.depth,
                width: previewDepth.width,
                height: previewDepth.height,
                farBound: farBound,
                nearBound: nearBound,
                feather: feather,
                invert: invert
            )
            if Task.isCancelled { return }
            let preview: NSImage?
            if let warped = try? editor.warpMaskPreview(
                key: key,
                width: mask.width,
                height: mask.height,
                coverage: mask.coverage,
                maxEdge: 640
            ) {
                preview = Self.makeRubyMaskOverlay(
                    coverage: warped.alpha,
                    width: Int(warped.width),
                    height: Int(warped.height)
                )
            } else {
                preview = Self.makeRubyMaskOverlay(
                    coverage: mask.coverage,
                    width: Int(mask.width),
                    height: Int(mask.height)
                )
            }
            if Task.isCancelled { return }
            await MainActor.run {
                guard let self, self.currentKey == key, self.isDepthRangePreviewActive else { return }
                self.depthRangePreviewImage = preview
            }
        }
    }

    func pickDepthRangeCenterAt(viewU: CGFloat, viewV: CGFloat) {
        guard isDepthRangePreviewActive, let depthMap = cachedMaskSpaceDepthMap,
              depthMap.width > 0, depthMap.height > 0 else { return }
        let imgPt = maskViewToImage(u: Float(viewU), v: Float(viewV))
        let px = min(Int(depthMap.width) - 1, max(0, Int((imgPt.x * Float(depthMap.width)).rounded(.down))))
        let py = min(Int(depthMap.height) - 1, max(0, Int((imgPt.y * Float(depthMap.height)).rounded(.down))))
        let idx = py * Int(depthMap.width) + px
        guard idx < depthMap.depth.count else { return }
        let center = Float(depthMap.depth[idx]) / 255.0
        let halfSpan = max(0.08, (depthRangeNearBound - depthRangeFarBound) * 0.5)
        depthRangeFarBound = max(0.0, center - halfSpan)
        depthRangeNearBound = min(1.0, center + halfSpan)
        updateDepthRangePreview()
    }

    func endDepthRangePreview() {
        depthRangePreviewTask?.cancel()
        depthRangePreviewTask = nil
        isDepthRangePreviewActive = false
        depthRangePreviewImage = nil
    }

    func createDepthRangeMask(
        farBound: Float,
        nearBound: Float,
        feather: Float,
        invert: Bool = false,
        addToMask: UInt32? = nil,
        op: String = "Add"
    ) {
        guard let editor, let key = currentKey,
              let modelURL = AIModelPack.depthAnythingV2.onnxModelURL else {
            statusBanner = "Download Depth Anything V2 first to use Depth Range Mask."
            return
        }
        isGeneratingAIMask = true
        let cachedMaskDepth = cachedMaskSpaceDepthMap
        statusBanner = cachedMaskDepth == nil ? "Estimating depth for Depth Range mask…" : "Building Depth Range mask…"
        Task.detached(priority: .userInitiated) {
            do {
                let depthMap: DepthMapBuffer
                if let cachedMaskDepth {
                    depthMap = cachedMaskDepth
                } else {
                    let frame = try editor.renderMaskSourceFrame(key: key)
                    depthMap = try estimateDepthMap(
                        modelPath: modelURL.path,
                        rgba: frame.rgba,
                        width: frame.width,
                        height: frame.height
                    )
                }
                let mask = buildDepthRangeMask(
                    depth: depthMap.depth,
                    width: depthMap.width,
                    height: depthMap.height,
                    farBound: farBound,
                    nearBound: nearBound,
                    feather: feather,
                    invert: invert
                )
                let ext = try editor.addCustomBitmapMask(
                    key: key,
                    name: "Depth Range",
                    maskIndex: addToMask,
                    op: op,
                    width: mask.width,
                    height: mask.height,
                    coverage: mask.coverage
                )
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isGeneratingAIMask = false
                    self.cachedMaskSpaceDepthMap = depthMap
                    self.extended = ext
                    let mIdx = addToMask ?? (ext.masks.last?.index ?? 0)
                    let cIdx = ext.masks.first(where: { $0.index == mIdx })?.components.last?.index ?? 0
                    let ck = MaskComponentKey(maskIndex: mIdx, compIndex: cIdx)
                    self.baseBitmapByComponent[ck] = mask
                    self.refineParamsByComponent[ck] = (expand: 0, feather: 0, guided: true)
                    self.selectedMaskIndex = mIdx
                    self.selectedMaskComponentIndex = cIdx
                    self.syncRefineSlidersForSelection()
                    self.showMaskOverlay = true
                    self.refreshHistoryAndState(label: addToMask != nil ? "\(op) Depth Range" : "Depth Range Mask")
                    self.statusBanner = "Depth Range mask created"
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isGeneratingAIMask = false
                    self.statusBanner = "Depth mask failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    func importCubeLUT() {
        let panel = NSOpenPanel()
        panel.message = "Select a .cube 3D LUT file"
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let parsed = try CubeLUTParser.parse(url: url)
            // Choosing a LUT turns a bypassed LUT section back on.
            disabledPanels.remove("lut")
            panelBypassSnapshots.removeValue(forKey: "lut")
            activeCubeLUT = parsed
            activeCubeLUTPath = url.path
            if cubeLUTIntensity <= 0.01 { cubeLUTIntensity = 1.0 }
            saveFXSidecar()
            recompositePreviewFX()
            recordHistory("Applied LUT: \(parsed.title)", domain: .fx)
            statusBanner = "Loaded 3D LUT “\(parsed.title)” (\(parsed.dimension)³)"
        } catch {
            statusBanner = "LUT error: \(error.localizedDescription)"
        }
    }

    func clearCubeLUT() {
        activeCubeLUT = nil
        activeCubeLUTPath = nil
        saveFXSidecar()
        recompositePreviewFX()
        recordHistory("Cleared 3D LUT", domain: .fx)
    }

    func setCubeLUTIntensity(_ value: Float, held: Bool) {
        cubeLUTIntensity = min(1, max(0, value))
        recompositePreviewFX()
        if !held {
            saveFXSidecar()
        }
    }

    func cancelOnnxPostProcessing() {
        cancelOnnxJob()
        fxTask?.cancel()
        fxTask = nil
        isRunningJPEGDenoise = false
        statusBanner = "AI processing cancelled"
    }

    func scheduleJPEGDenoiseRender(debounceMs: UInt64 = 0, recordHistoryOnComplete: Bool = false) {
        let isRAW = (pairedSource?.active == .raw && pairedSource?.rawURL != nil)
        guard !isRAW, jpegDenoiseEnabled, AIModelManager.shared.isInstalled(.jpegDenoise) else { return }
        guard let base = ensureBaseRenderedCG() ?? currentPreviewNSImage()?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        fxTask?.cancel()
        if debounceMs == 0 {
            isRunningJPEGDenoise = true
            statusBanner = "Running NIND AI Denoise (JPEG/HEIF)…"
        }
        fxTask = Task { @MainActor [weak self] in
            if debounceMs > 0 {
                try? await Task.sleep(nanoseconds: debounceMs * 1_000_000)
                guard !Task.isCancelled, let self, self.jpegDenoiseEnabled else { return }
                self.isRunningJPEGDenoise = true
            }
            do {
                let denoised = try await JPEGDenoiseService.denoise(image: base, strength: 1.0)
                let denoisedRGBA = await Task.detached(priority: .userInitiated) {
                    OnnxImageHelpers.extractRGBA(from: denoised).map { ($0, denoised.width, denoised.height) }
                }.value
                guard !Task.isCancelled, let self else { return }
                self.cachedJPEGDenoisedCG = denoised
                self.cachedJPEGDenoisedRGBA = denoisedRGBA
                self.isRunningJPEGDenoise = false
                self.regionImage = nil
                self.regionBuffer = nil
                self.regionRectNormalized = nil
                self.recompositePreviewFX()
                if recordHistoryOnComplete {
                    self.recordHistory("JPEG/HEIF AI Denoise")
                    self.statusBanner = "NIND AI Denoise applied"
                }
            } catch {
                guard let self else { return }
                self.isRunningJPEGDenoise = false
                if recordHistoryOnComplete {
                    self.jpegDenoiseEnabled = false
                    self.statusBanner = "AI Denoise failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    func toggleJPEGDenoise(_ enabled: Bool) {
        let isRAW = (pairedSource?.active == .raw && pairedSource?.rawURL != nil)
        guard !isRAW else { return }
        jpegDenoiseEnabled = enabled
        saveFXSidecar()
        if !enabled {
            fxTask?.cancel()
            isRunningJPEGDenoise = false
            cachedJPEGDenoisedCG = nil
            cachedJPEGDenoisedRGBA = nil
            recompositePreviewFX()
            return
        }
        scheduleJPEGDenoiseRender(debounceMs: 0, recordHistoryOnComplete: true)
    }

    var hasActivePostStageFX: Bool {
        let isRAW = (pairedSource?.active == .raw && pairedSource?.rawURL != nil)
        let hasDenoise = !isRAW && jpegDenoiseEnabled && jpegDenoiseStrength > 0.001
        let hasRetouch = !skinRetouchStrokes.isEmpty
        let hasDepth = depthFX.isActive
        let hasLUT = activeCubeLUT != nil && cubeLUTIntensity > 0.001
        return hasDenoise || hasRetouch || hasDepth || hasLUT
    }

    func setJPEGDenoiseStrength(_ value: Float, held: Bool) {
        jpegDenoiseStrength = min(1, max(0, value))
        recompositePreviewFX()
        if !held { saveFXSidecar() }
    }

    /// Re-applies live post-stage effects (cached JPEG/HEIF Denoise,
    /// Depth Studio, and GPU `.cube` 3D LUT) on top of `baseRenderedCG`
    /// without re-demosaicing the RAW.
    // MARK: - Phase 4 Guided Perspective, Liquify & Skin Retouch

    func applyGuidedPerspective() {
        let aspect: Float = {
            if let info = photoInfo, info.height > 0 {
                return Float(info.width) / Float(info.height)
            }
            return 1.5
        }()
        guard let sol = GuidedPerspectiveSolver.solve(guides: perspectiveGuides, aspectRatio: aspect) else {
            statusBanner = "Draw at least 2 vertical or horizontal guide lines first."
            return
        }
        setControl(id: "transform_vertical", value: sol.vertical, held: true)
        setControl(id: "transform_horizontal", value: sol.horizontal, held: true)
        setControl(id: "transform_rotate", value: sol.rotate, held: true)
        setControl(id: "transform_scale", value: sol.scale, held: false)
        isGuidedPerspectiveActive = false
        perspectiveGuides = []
        statusBanner = "Applied Guided Perspective"
    }

    /// Invalidates cached depth maps whenever image geometry changes (crop, straighten,
    /// rotate, flip, perspective/upright, or lens distortion) so preview depth effects
    /// and depth-range masks never drift out of alignment with the rendered frame.
    private func invalidateDepthCaches() {
        depthEffectsTask?.cancel()
        depthEffectsTask = nil
        cachedDepthMap = nil
        cachedMaskSpaceDepthMap = nil
        cachedPreviewDepthMap = nil
        cachedDepthEffectsCG = nil
        cachedDepthEffectsRGBA = nil
        depthRangePreviewImage = nil
    }

    private nonisolated static func isGeometryControl(_ id: String) -> Bool {
        id.hasPrefix("transform_") || id == "distortion"
    }

    func resetPerspectiveTransform() {
        guard let editor, let key = currentKey else { return }
        perspectiveGuides = []
        isGuidedPerspectiveActive = false
        invalidateDepthCaches()
        _ = try? editor.setParameter(key: key, name: "transform_vertical", value: 0, held: true)
        _ = try? editor.setParameter(key: key, name: "transform_horizontal", value: 0, held: true)
        _ = try? editor.setParameter(key: key, name: "transform_rotate", value: 0, held: true)
        if let updated = try? editor.setParameter(key: key, name: "transform_scale", value: 1.0, held: false) {
            controls[updated.id] = updated
        }
        refreshExtended()
        refreshHistoryAndState(label: "Reset Perspective")
    }

    func addSkinRetouchStroke(pointsXY: [Float]) {
        guard pointsXY.count >= 2 else { return }
        skinRetouchStrokes.append(SkinRetouchStrokeFX(
            radius: skinBrushRadius,
            strength: skinStrength,
            texturePreserve: skinTexturePreserve,
            pointsXY: pointsXY
        ))
        scheduleRetouchFXRender()
        saveFXSidecar()
        recordHistory("Skin Retouch", domain: .fx)
    }

    func updateSkinRetouchSettings(held: Bool) {
        guard !skinRetouchStrokes.isEmpty else { return }
        for i in skinRetouchStrokes.indices {
            skinRetouchStrokes[i].strength = skinStrength
            skinRetouchStrokes[i].texturePreserve = skinTexturePreserve
        }
        scheduleRetouchFXRender()
        if !held {
            saveFXSidecar()
            recordHistory("Skin Retouch Adjust", domain: .fx)
        }
    }

    func undoSkinRetouchStroke() {
        guard !skinRetouchStrokes.isEmpty else { return }
        skinRetouchStrokes.removeLast()
        scheduleRetouchFXRender()
        saveFXSidecar()
        recordHistory("Undo Skin Retouch", domain: .fx)
    }

    func clearSkinRetouchStrokes() {
        guard !skinRetouchStrokes.isEmpty else { return }
        skinRetouchStrokes.removeAll()
        showSkinRetouchMask = false
        isComparingSkinRetouch = false
        scheduleRetouchFXRender()
        saveFXSidecar()
        recordHistory("Clear Skin Retouch", domain: .fx)
    }

    func scheduleRetouchFXRender() {
        retouchFXTask?.cancel()
        guard !skinRetouchStrokes.isEmpty else {
            cachedRetouchFXCG = nil
            cachedRetouchFXRGBA = nil
            recompositePreviewFX()
            return
        }
        guard let expectedKey = currentKey else { return }
        let inputSource: (rgba: Data, w: UInt32, h: UInt32)? = {
            if let raw = latestFrameRGBA, latestFrameWidth > 0, latestFrameHeight > 0 {
                return (raw, latestFrameWidth, latestFrameHeight)
            }
            if let base = ensureBaseRenderedCG(), let raw = OnnxImageHelpers.extractRGBA(from: base) {
                return (raw, UInt32(base.width), UInt32(base.height))
            }
            return nil
        }()
        guard let src = inputSource else { return }
        let skin = skinRetouchStrokes.map {
            SkinRetouchStrokeFfi(radius: $0.radius, strength: $0.strength, texturePreserve: $0.texturePreserve, pointsXy: $0.pointsXY)
        }
        let bw = src.w
        let bh = src.h
        let baseRGBA = src.rgba
        let needsCG = !appliedRepairOps.isEmpty

        retouchFXTask = Task.detached(priority: .userInitiated) {
            do {
                var workRGBA = baseRGBA
                try applySkinRetouchStrokes(rgba: &workRGBA, width: bw, height: bh, strokes: skin)
                if Task.isCancelled { return }
                let outW = Int(bw)
                let outH = Int(bh)
                let outRGBA = workRGBA
                let outCG: CGImage? = needsCG
                    ? OnnxImageHelpers.makeCGImage(rgba: outRGBA, width: outW, height: outH)
                    : nil
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == expectedKey, !Task.isCancelled else { return }
                    self.cachedRetouchFXRGBA = (rgba: outRGBA, width: outW, height: outH)
                    self.cachedRetouchFXCG = outCG ?? (self.appliedRepairOps.isEmpty ? nil : OnnxImageHelpers.makeCGImage(rgba: outRGBA, width: outW, height: outH))
                    self.recompositePreviewFX()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == expectedKey else { return }
                    self.statusBanner = "Retouch error: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    func recompositePreviewFX() {
        let isRAW = (pairedSource?.active == .raw && pairedSource?.rawURL != nil)
        let hasDenoise = !isRAW && jpegDenoiseEnabled && (cachedJPEGDenoisedRGBA != nil || cachedJPEGDenoisedCG != nil) && jpegDenoiseStrength > 0.001
        let hasRetouch = !skinRetouchStrokes.isEmpty && !isComparingSkinRetouch && (cachedRetouchFXRGBA != nil || cachedRetouchFXCG != nil)
        let hasDepth = depthFX.isActive && (cachedDepthEffectsRGBA != nil || cachedDepthEffectsCG != nil)
        let hasLUT = activeCubeLUT != nil && cubeLUTIntensity > 0.001

        // Fast Metal RGBA path (99.9% of edits — zero CGImage/NSImage allocations, stays on MTKView!)
        // Note: `.cube` 3D LUT is evaluated directly on the GPU in `MetalCanvasShader.duck_fs`
        // with zero main-thread CIContext readback.
        if appliedRepairOps.isEmpty,
           let baseRGBA = latestFrameRGBA,
           latestFrameWidth > 0, latestFrameHeight > 0 {
            let w = Int(latestFrameWidth)
            let h = Int(latestFrameHeight)
            guard hasDenoise || hasRetouch || hasDepth else {
                previewImage = nil
                previewBuffer = PreviewPixelBuffer(
                    width: w,
                    height: h,
                    rgba: baseRGBA,
                    revision: allocateTextureRevision()
                )
                return
            }

            var currentRGBA = baseRGBA
            if hasRetouch, let ret = cachedRetouchFXRGBA, ret.width == w, ret.height == h {
                currentRGBA = ret.rgba
            }
            if hasDenoise, let den = cachedJPEGDenoisedRGBA, den.width == w, den.height == h {
                currentRGBA = OnnxImageHelpers.blendRGBA(
                    original: currentRGBA,
                    processed: den.rgba,
                    width: w,
                    height: h,
                    strength: jpegDenoiseStrength
                )
            }
            if hasDepth, let dep = cachedDepthEffectsRGBA, dep.width == w, dep.height == h {
                currentRGBA = dep.rgba
            }
            previewImage = nil
            previewBuffer = PreviewPixelBuffer(
                width: w,
                height: h,
                rgba: currentRGBA,
                revision: allocateTextureRevision()
            )
            return
        }

        // Fallback CGImage path when CPU Repair (LaMa / Clone Stamp) is active on the photo
        guard let base = ensureBaseRenderedCG() else { return }
        guard hasDenoise || hasRetouch || hasDepth || hasLUT else {
            previewImage = NSImage(cgImage: base, size: NSSize(width: base.width, height: base.height))
            previewBuffer = nil
            return
        }

        var current = base
        if hasRetouch, let retCG = cachedRetouchFXCG ?? cachedRetouchFXRGBA.flatMap({ OnnxImageHelpers.makeCGImage(rgba: $0.rgba, width: $0.width, height: $0.height) }) {
            current = retCG
        }
        if hasDenoise, let denoised = cachedJPEGDenoisedCG {
            current = OnnxImageHelpers.blend(original: current, processed: denoised, strength: jpegDenoiseStrength)
        }
        if hasDepth, let depthCG = cachedDepthEffectsCG ?? cachedDepthEffectsRGBA.flatMap({ OnnxImageHelpers.makeCGImage(rgba: $0.rgba, width: $0.width, height: $0.height) }) {
            current = depthCG
        }
        if let lut = activeCubeLUT, cubeLUTIntensity > 0.001 {
            current = CubeLUTFilter.apply(to: current, lut: lut, intensity: cubeLUTIntensity)
        }
        previewImage = NSImage(cgImage: current, size: NSSize(width: current.width, height: current.height))
        previewBuffer = nil
    }
    var repairMode: RepairMode = .aiRemove
    var repairBrushRadius: CGFloat = 0.012
    var repairBrushErase: Bool = false
    var repairFeather: CGFloat = 0.45
    var repairOpacity: CGFloat = 1.0
    var repairStrokes: [RepairStroke] = []
    struct AppliedRepairOp: Sendable {
        let mode: RepairMode
        let strokes: [RepairStroke]
        let radiusFraction: CGFloat
        let feather: CGFloat
        let opacity: CGFloat
        let cloneSource: CGPoint?
    }

    nonisolated static func makeRepairOpFX(_ op: AppliedRepairOp) -> RepairOpFX {
        let fxStrokes = op.strokes.map { stroke in
            var xy: [Float] = []
            xy.reserveCapacity(stroke.points.count * 2)
            for pt in stroke.points {
                xy.append(Float(pt.x))
                xy.append(Float(pt.y))
            }
            return RepairStrokeFX(
                pointsXY: xy,
                erase: stroke.erase,
                radiusFraction: Float(stroke.radiusFraction)
            )
        }
        return RepairOpFX(
            mode: op.mode,
            strokes: fxStrokes,
            radiusFraction: Float(op.radiusFraction),
            feather: Float(op.feather),
            opacity: Float(op.opacity),
            cloneSourceX: op.cloneSource.map { Float($0.x) },
            cloneSourceY: op.cloneSource.map { Float($0.y) }
        )
    }

    nonisolated static func makeAppliedRepairOp(_ fx: RepairOpFX) -> AppliedRepairOp {
        let strokes = fx.strokes.map { s -> RepairStroke in
            var pts: [CGPoint] = []
            let pairCount = s.pointsXY.count / 2
            pts.reserveCapacity(pairCount)
            for i in 0..<pairCount {
                pts.append(CGPoint(x: CGFloat(s.pointsXY[i * 2]), y: CGFloat(s.pointsXY[i * 2 + 1])))
            }
            return RepairStroke(
                points: pts,
                erase: s.erase,
                radiusFraction: CGFloat(s.radiusFraction)
            )
        }
        let cloneSource: CGPoint? = {
            if let sx = fx.cloneSourceX, let sy = fx.cloneSourceY {
                return CGPoint(x: CGFloat(sx), y: CGFloat(sy))
            }
            return nil
        }()
        return AppliedRepairOp(
            mode: fx.mode,
            strokes: strokes,
            radiusFraction: CGFloat(fx.radiusFraction),
            feather: CGFloat(fx.feather),
            opacity: CGFloat(fx.opacity),
            cloneSource: cloneSource
        )
    }

    var cloneSourcePoint: CGPoint? = nil
    var isApplyingRepair = false
    var canUndoRepair = false
    private var repairUndoStack: [NSImage] = []
    private var appliedRepairOps: [AppliedRepairOp] = []
    private var repairRedoOps: [AppliedRepairOp] = []

    var hasRepairStrokes: Bool {
        repairStrokes.contains { !$0.erase && !$0.points.isEmpty }
    }

    func clearRepairStroke() {
        repairStrokes.removeAll()
    }

    private func replayPersistedRepairsOnPreview() {
        guard !appliedRepairOps.isEmpty else {
            repairReplayTask?.cancel()
            recompositePreviewFX()
            return
        }
        guard let baseCG = ensureBaseRenderedCG() else { return }
        let ops = appliedRepairOps
        let expectedKey = currentKey
        repairReplayTask?.cancel()
        repairReplayTask = Task.detached(priority: .userInitiated) {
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
                guard let self, self.currentKey == expectedKey, !self.appliedRepairOps.isEmpty else { return }
                self.previewImage = repaired
                self.previewBuffer = nil
            }
        }
    }

    func undoLastRepair() {
        guard !appliedRepairOps.isEmpty || !repairUndoStack.isEmpty else { return }
        let prev = repairUndoStack.popLast()
        if !appliedRepairOps.isEmpty { appliedRepairOps.removeLast() }
        canUndoRepair = !appliedRepairOps.isEmpty || !repairUndoStack.isEmpty
        regionImage = nil
        regionBuffer = nil
        regionRectNormalized = nil
        saveFXSidecar()
        if let prev {
            previewImage = prev
            previewBuffer = nil
        } else {
            replayPersistedRepairsOnPreview()
        }
        statusBanner = "Undid last repair"
    }

    func applyRepairStroke() {
        guard let img = currentPreviewNSImage(),
              let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let expectedKey = currentKey,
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

        repairReplayTask?.cancel()
        repairApplyTask?.cancel()
        repairApplyGen &+= 1
        let gen = repairApplyGen
        repairApplyTask = Task.detached(priority: .userInitiated) {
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
                            guard let self else { return }
                            if self.repairApplyGen == gen {
                                self.isApplyingRepair = false
                            }
                            if self.currentKey == expectedKey {
                                self.statusBanner = "⌥-click on the photo first to set a Clone source point."
                            }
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
                if Task.isCancelled {
                    await MainActor.run { [weak self] in
                        guard let self, self.repairApplyGen == gen else { return }
                        self.isApplyingRepair = false
                    }
                    return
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
                    if self.repairApplyGen == gen {
                        self.isApplyingRepair = false
                    }
                    guard self.currentKey == expectedKey, !Task.isCancelled, self.repairApplyGen == gen else { return }
                    self.repairUndoStack.append(beforeImage)
                    if self.repairUndoStack.count > 12 { self.repairUndoStack.removeFirst() }
                    self.appliedRepairOps.append(op)
                    self.repairRedoOps.removeAll()
                    self.canUndoRepair = true
                    self.previewImage = outImage
                    self.previewBuffer = nil
                    // Exit zoomed-in region tile mode so future Edits (Exposure, Color, etc.) render full-frame with repairs preserved!
                    self.regionImage = nil
                    self.regionBuffer = nil
                    self.regionRectNormalized = nil
                    if self.isInRegionView {
                        self.isInRegionView = false
                        self.editor?.setView(maxEdge: 2048)
                    }
                    self.repairStrokes.removeAll()
                    self.saveFXSidecar()
                    self.recordHistory(mode == .aiRemove ? "AI Remove (LaMa)" : "Clone Stamp", domain: .repair)
                    if mode == .aiRemove {
                        self.statusBanner = "AI Remove applied"
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.repairApplyGen == gen {
                        self.isApplyingRepair = false
                    }
                    if self.currentKey == expectedKey {
                        self.statusBanner = "Repair failed: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    // Mask overlay & brush state
    var showMaskOverlay = true {
        didSet { refreshMaskOverlayIfNeeded() }
    }
    var maskOverlayStyle: MaskOverlayStyle = .ruby {
        didSet { refreshMaskOverlayIfNeeded() }
    }
    var maskOverlayImage: NSImage?
    var maskOverlayBuffer: MaskOverlayBuffer?
    var isEditingMaskSlider = false {
        didSet { refreshMaskOverlayIfNeeded() }
    }
    var isSpacePanning = false
    var selectedMaskComponentIndex: UInt32?
    var maskBrushRadius: Float = 0.05
    var maskBrushFeather: Float = 0.5
    var maskBrushFlow: Float = 1.0
    var maskBrushDensity: Float = 1.0
    var maskBrushAutoMask = false
    var maskBrushErase = false

    // Photo & Render State
    var pairedSource: PairedPhotoSource?
    var photoInfo: PhotoInfo?
    var previewImage: NSImage? {
        didSet { syncPreviewDisplaySize() }
    }
    var previewBuffer: PreviewPixelBuffer? {
        didSet { syncPreviewDisplaySize() }
    }

    /// Separate `@Observable` display size updated ONLY when dimensions actually change (not on
    /// every 60fps pixel revision) so `DuckDevelopView.photoCanvas` never invalidates the toolbar,
    /// filmstrip, or inspector during slider drags.
    private(set) var previewDisplaySize: CGSize?

    private func syncPreviewDisplaySize() {
        let next: CGSize?
        if let buf = previewBuffer, buf.width > 0, buf.height > 0 {
            next = CGSize(width: buf.width, height: buf.height)
        } else if let img = previewImage, img.size.width > 0, img.size.height > 0 {
            next = img.size
        } else {
            next = nil
        }
        if previewDisplaySize != next {
            previewDisplaySize = next
        }
    }

    /// Display size of the active preview frame (reads `previewDisplaySize` without subscribing to
    /// 60fps `previewBuffer` pixel updates).
    var activePreviewSize: CGSize? {
        previewDisplaySize
    }

    @ObservationIgnored private var cachedPreviewNSImageRev: UInt64 = .max
    @ObservationIgnored private var cachedPreviewNSImage: NSImage?

    /// Pre-grouped and sorted presets cache computed once when `presets` loads so `EditsPanelView`
    /// never runs `Dictionary(grouping:)` + locale sorts on every slider tick.
    private(set) var groupedPresets: [(group: String, items: [PresetInfo])] = []

    /// Cached count of filmstrip items with a RAW file so toolbar/menu commands never scan O(N) on every body pass.
    var hasMultipleRawPhotos: Bool {
        var count = 0
        for item in filmstrip {
            if item.source.rawURL != nil {
                count += 1
                if count >= 2 { return true }
            }
        }
        return false
    }

    /// Returns `previewImage` if already built, or caches an `NSImage` per `previewBuffer.revision`
    /// so 120Hz Clone Stamp cursor hover never allocates full-resolution `CGImage`/`NSImage` objects.
    func currentPreviewNSImage() -> NSImage? {
        if let img = previewImage { return img }
        if let buf = previewBuffer, buf.width > 0, buf.height > 0 {
            if cachedPreviewNSImageRev == buf.revision, let cached = cachedPreviewNSImage {
                return cached
            }
            if let cg = OnnxImageHelpers.makeCGImage(rgba: buf.rgba, width: buf.width, height: buf.height) {
                let ns = NSImage(cgImage: cg, size: NSSize(width: buf.width, height: buf.height))
                cachedPreviewNSImageRev = buf.revision
                cachedPreviewNSImage = ns
                return ns
            }
        }
        guard let rgba = latestFrameRGBA, latestFrameWidth > 0, latestFrameHeight > 0 else { return nil }
        guard let cg = OnnxImageHelpers.makeCGImage(
            rgba: rgba,
            width: Int(latestFrameWidth),
            height: Int(latestFrameHeight)
        ) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: Int(latestFrameWidth), height: Int(latestFrameHeight)))
    }
    var regionImage: NSImage?
    var regionBuffer: PreviewPixelBuffer?
    var regionRectNormalized: CGRect?
    var scopeData: ScopeData?
    var renderMs: Double = 0
    var isLoading = false
    var isExporting = false
    var statusBanner: String? {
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
    var activeTab: DevelopInspectorTab = .edits {
        didSet { refreshMaskOverlayIfNeeded() }
    }
    var previousTab: DevelopInspectorTab = .edits
    var draftCrop: (l: Float, t: Float, r: Float, b: Float)?
    private var preCropSnapshot: (l: Float, t: Float, r: Float, b: Float)?
    var showInspector = true
    var showFilmstrip = true
    var filmstripFilter: FilmstripFilter = .all
    var showShadowClipping = false
    var showHighlightClipping = false
    var exifSummaryLine: String = ""
    var recentEntries: [RecentPhotoEntry] = []
    private(set) var copiedAdjustments: CopiedDevelopEdits?
    private var asShotWBValues: [String: Float] = [:]
    private var wbExplicitlyEdited = false

    var hasCopiedAdjustments: Bool {
        copiedAdjustments != nil
    }

    var activeClippingModeCode: Int32 {
        switch (showShadowClipping, showHighlightClipping) {
        case (false, false): return 0
        case (true, false):  return 1
        case (false, true):  return 2
        case (true, true):   return 3
        }
    }

    func toggleClippingWarnings() {
        if showShadowClipping || showHighlightClipping {
            showShadowClipping = false
            showHighlightClipping = false
        } else {
            showShadowClipping = true
            showHighlightClipping = true
        }
    }

    var showScopeHUD = true {
        didSet {
            scopeThrottleBox?.setVisible(showScopeHUD)
            if showScopeHUD {
                refreshScopeFromLatestFrame()
            }
        }
    }

    private func refreshScopeFromLatestFrame() {
        guard let rgba = latestFrameRGBA, latestFrameWidth > 0, latestFrameHeight > 0 else { return }
        let w = Int(latestFrameWidth)
        let h = Int(latestFrameHeight)
        let expectedKey = currentKey
        Task.detached(priority: .utility) {
            let scope = ScopeData.compute(rgba: rgba, width: w, height: h)
            await MainActor.run { [weak self] in
                guard let self, self.currentKey == expectedKey, self.showScopeHUD, let scope else { return }
                self.scopeData = scope
            }
        }
    }
    var isAutoToneApplied = false
    private var autoToneAppliedKeys: Set<String> = []
    private var preAutoToneValuesByKey: [String: [String: Float]] = [:]

    private var preAutoToneValues: [String: Float] {
        get { currentAutoToneKey.flatMap { preAutoToneValuesByKey[$0] } ?? [:] }
        set {
            if let k = currentAutoToneKey {
                if newValue.isEmpty {
                    preAutoToneValuesByKey.removeValue(forKey: k)
                } else {
                    preAutoToneValuesByKey[k] = newValue
                }
            }
        }
    }

    private var currentAutoToneKey: String? {
        pairedSource?.recipeSidecarURL?.path ?? pairedSource?.activeURL?.path
    }
    var zoomScale: CGFloat = 1.0
    var panOffset: CGSize = .zero

    // Flags & Stars
    var rating: Int = 0
    var flag: PhotoFlag = .none

    // Core Controls, Curve, Presets, Profiles
    var controls: [String: Control] = [:]
    var curveState: Curve?
    var history: History?
    var presets: [PresetInfo] = []
    var profiles: [ProfileInfo] = []
    var activeProfile: String?
    var isHDR = false
    var isAIDenoise = false
    var isAIUpscale = false
    var sdrRenditionMode: Int = UserDefaults.standard.integer(forKey: "duckdevelop.sdrRenditionMode") {
        didSet {
            UserDefaults.standard.set(sdrRenditionMode, forKey: "duckdevelop.sdrRenditionMode")
        }
    }

    // Extended Develop State (Crop, HSL, Grading, Lens, Retouch, Red-Eye, Masks)
    var extended: ExtendedState? {
        didSet {
            maskOverlayRevision &+= 1
            refreshMaskOverlayIfNeeded()
        }
    }

    // Tool-specific UI state
    var isWBEyedropperActive = false
    var isMixerTATActive = false
    var isCurveTATActive = false
    var curveHoverLuma: Float? = nil

    // MARK: - Phase 2 Smart Masking State
    struct MaskComponentKey: Hashable {
        let maskIndex: UInt32
        let compIndex: UInt32
    }

    var isObjectSelectActive = false
    var isEncodingSAM = false
    var samPromptPoints: [SamPromptPoint] = []
    var samPreviewMask: MaskBuffer? = nil
    var samPreviewImage: NSImage? = nil
    var editingSamTarget: MaskComponentKey? = nil
    var samAddToMaskIndex: UInt32? = nil
    var samAddOp: String = "Add"
    var samPointsByComponent: [MaskComponentKey: [SamPromptPoint]] = [:]
    var portraitPartsByComponent: [MaskComponentKey: PortraitPartSelection] = [:]
    var refineParamsByComponent: [MaskComponentKey: (expand: Float, feather: Float, guided: Bool)] = [:]
    private var baseBitmapByComponent: [MaskComponentKey: MaskBuffer] = [:]
    var maskRefineExpandPx: Float = 0
    var maskRefineFeatherPx: Float = 0
    var maskRefineGuided: Bool = true
    var isRefiningMask = false
    private var usingCoreAISAM2 = false
    private var objectSelectTask: Task<Void, Never>?

    var aiMaskProgress: Double? = nil
    var aiMaskProgressLabel: String = ""
    /// Cached 4096px RAW proxy CGImage for the current photo + history step so consecutive
    /// Subject / Background / Object mask actions skip re-rendering the RAW proxy (~0 ms).
    private var cachedMaskProxy: (key: UInt64, historyIndex: Int, image: CGImage)?

    private func renderOrReuseMaskProxyCG(editor: Editor, key: UInt64) async throws -> CGImage {
        let histIdx = currentHistoryIndex
        if let hit = cachedMaskProxy, hit.key == key, hit.historyIndex == histIdx {
            return hit.image
        }
        let frame = try await Task.detached(priority: .userInitiated) {
            try editor.renderMaskSourceFrame(key: key)
        }.value
        guard let cg = OnnxImageHelpers.makeCGImage(
            rgba: frame.rgba,
            width: Int(frame.width),
            height: Int(frame.height)
        ) else {
            throw SubjectMattingError.invalidImage
        }
        cachedMaskProxy = (key: key, historyIndex: histIdx, image: cg)
        return cg
    }

    private func setAIMaskProgress(_ value: Double?, label: String = "") {
        aiMaskProgress = value
        aiMaskProgressLabel = label
        if !label.isEmpty {
            statusBanner = label
        }
    }

    private static func estimatedProgress(for status: String) -> Double {
        let s = status.lowercased()
        if s.contains("optimizing") { return 0.25 }
        if s.contains("loading") { return 0.22 }
        if s.contains("encoding") { return 0.65 }
        if s.contains("pass 1/2") { return 0.36 }
        if s.contains("pass 2/2") { return 0.68 }
        if s.contains("core ai 1024") || s.contains("apple vision") { return 0.45 }
        if s.contains("snapping object") { return 0.28 }
        if s.contains("refining object") { return 0.62 }
        if s.contains("snapping hair") { return 0.86 }
        return 0.50
    }

    func beginObjectSelectMask(
        editing target: MaskComponentKey? = nil,
        addToMask: UInt32? = nil,
        op: String = "Add"
    ) {
        guard let editor, let key = currentKey else { return }
        let useCoreAISAM2 = HairMattingModelAsset.sam2CoreAI.isInstalled
        let encURL = AIModelPack.samEncoder.onnxModelURL
        let hasONNXSam = encURL != nil && AIModelPack.samDecoder.onnxModelURL != nil
        guard useCoreAISAM2 || hasONNXSam else {
            statusBanner = "Download Click-to-Select Object (SAM 2.1) in AI Models to select objects."
            return
        }
        objectSelectTask?.cancel()
        usingCoreAISAM2 = useCoreAISAM2
        isWBEyedropperActive = false
        isPointColorPickerActive = false
        isColorRangePickerActive = false
        isMixerTATActive = false
        isCurveTATActive = false
        editingSamTarget = target
        samAddToMaskIndex = target == nil ? addToMask : nil
        samAddOp = op
        isObjectSelectActive = true
        samPromptPoints = target.flatMap { samPointsByComponent[$0] } ?? []
        samPreviewMask = nil
        samPreviewImage = nil
        isEncodingSAM = true
        setAIMaskProgress(
            0.12,
            label: target != nil
                ? "Loading photo to edit Object mask…"
                : (useCoreAISAM2 ? "Preparing photo for SAM 2.1 GPU…" : "Encoding photo for Object select…")
        )

        let existingPoints = samPromptPoints
        objectSelectTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                if useCoreAISAM2 {
                    self.setAIMaskProgress(0.25, label: "Preparing GPU tensor…")
                    let proxyCG = try await self.renderOrReuseMaskProxyCG(editor: editor, key: key)
                    try Task.checkCancellation()
                    guard self.currentKey == key, self.isObjectSelectActive else { return }
                    try await SubjectMattingManager.shared.encodeObjectSelect(image: proxyCG) { [weak self] status in
                        Task { @MainActor [weak self] in
                            guard let self, self.currentKey == key, self.isObjectSelectActive else { return }
                            self.setAIMaskProgress(Self.estimatedProgress(for: status), label: status)
                        }
                    }
                } else if let encURL {
                    let frame = try await Task.detached(priority: .userInitiated) {
                        try editor.renderMaskSourceFrame(key: key)
                    }.value
                    try Task.checkCancellation()
                    guard self.currentKey == key, self.isObjectSelectActive else { return }
                    self.setAIMaskProgress(0.50, label: "Encoding photo (SAM ONNX)…")
                    try await Task.detached(priority: .userInitiated) {
                        try samEncodeImage(
                            encoderPath: encURL.path,
                            rgba: frame.rgba,
                            width: frame.width,
                            height: frame.height
                        )
                    }.value
                }

                try Task.checkCancellation()
                guard self.currentKey == key, self.isObjectSelectActive else { return }
                self.isEncodingSAM = false
                self.setAIMaskProgress(nil)
                self.statusBanner = useCoreAISAM2
                    ? "SAM 2.1 ready — Click object (+), ⌥-click exclude (−), click a pin to remove"
                    : "Click object (+), ⌥-click exclude (−), click a pin to remove it"
                if !existingPoints.isEmpty {
                    self.rerunSamPrediction()
                }
            } catch is CancellationError {
                return
            } catch {
                guard self.currentKey == key else { return }
                self.isEncodingSAM = false
                self.isObjectSelectActive = false
                self.editingSamTarget = nil
                self.setAIMaskProgress(nil)
                self.statusBanner = "Object encode failed: \(Self.friendlyMessage(error))"
            }
        }
    }

    func addSamPromptPoint(viewU: CGFloat, viewV: CGFloat, positive: Bool) {
        guard isObjectSelectActive, !isEncodingSAM else { return }
        let imgPt = maskViewToImage(u: Float(viewU), v: Float(viewV))
        let pt = SamPromptPoint(x: imgPt.x, y: imgPt.y, positive: positive)
        samPromptPoints.append(pt)
        rerunSamPrediction()
    }

    func removeSamPromptPoint(at index: Int) {
        guard isObjectSelectActive, !isEncodingSAM,
              samPromptPoints.indices.contains(index) else { return }
        samPromptPoints.remove(at: index)
        if samPromptPoints.isEmpty {
            samPreviewMask = nil
            samPreviewImage = nil
        } else {
            rerunSamPrediction()
        }
    }

    func undoLastSamPromptPoint() {
        guard !samPromptPoints.isEmpty else { return }
        removeSamPromptPoint(at: samPromptPoints.count - 1)
    }

    private func rerunSamPrediction() {
        guard isObjectSelectActive, !isEncodingSAM, !samPromptPoints.isEmpty,
              let editor, let key = currentKey else { return }
        let useCoreAI = usingCoreAISAM2
        let decURL = AIModelPack.samDecoder.onnxModelURL
        guard useCoreAI || decURL != nil else { return }
        let pts = samPromptPoints
        let guided = maskRefineGuided

        objectSelectTask?.cancel()
        objectSelectTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let mask: MaskBuffer
                if useCoreAI {
                    let tuplePts = pts.map { (x: $0.x, y: $0.y, positive: $0.positive) }
                    // Warp SAM's native 256×256 mask directly in Rust without redundant 256→1024→1280 resampling.
                    let res = try await SubjectMattingManager.shared.predictObjectSelect(
                        points: tuplePts,
                        previewMaxEdge: 256,
                        guidedRefine: false
                    )
                    mask = MaskBuffer(width: UInt32(res.width), height: UInt32(res.height), coverage: res.coverage)
                } else if let decURL {
                    mask = try await Task.detached(priority: .userInitiated) {
                        try samPredictMask(
                            decoderPath: decURL.path,
                            points: pts,
                            guidedRefine: guided
                        )
                    }.value
                } else {
                    return
                }
                try Task.checkCancellation()

                let preview: NSImage? = await Task.detached(priority: .userInitiated) {
                    if let warped = try? editor.warpMaskPreview(
                        key: key,
                        width: mask.width,
                        height: mask.height,
                        coverage: mask.coverage,
                        maxEdge: 1280
                    ) {
                        return Self.makeRubyMaskOverlay(
                            coverage: warped.alpha,
                            width: Int(warped.width),
                            height: Int(warped.height)
                        )
                    } else {
                        return Self.makeRubyMaskOverlay(
                            coverage: mask.coverage,
                            width: Int(mask.width),
                            height: Int(mask.height)
                        )
                    }
                }.value
                try Task.checkCancellation()
                guard self.currentKey == key, self.isObjectSelectActive else { return }
                self.samPreviewMask = mask
                self.samPreviewImage = preview
            } catch is CancellationError {
                return
            } catch {
                guard self.currentKey == key else { return }
                self.statusBanner = "Object predict failed: \(Self.friendlyMessage(error))"
            }
        }
    }

    func commitObjectSelectMask() {
        guard let editor, let key = currentKey, let mask = samPreviewMask else {
            cancelObjectSelectMask()
            return
        }
        let savedPoints = samPromptPoints
        let target = editingSamTarget
        let addMaskIdx = samAddToMaskIndex
        let addOp = samAddOp
        let useCoreAI = usingCoreAISAM2
        let preference = subjectMattingTier

        objectSelectTask?.cancel()
        isObjectSelectActive = false
        usingCoreAISAM2 = false
        editingSamTarget = nil
        samAddToMaskIndex = nil
        samAddOp = "Add"
        samPromptPoints = []
        samPreviewMask = nil
        samPreviewImage = nil

        if useCoreAI {
            isGeneratingAIMask = true
            setAIMaskProgress(0.15, label: "Snapping object edges at full resolution…")
        }

        objectSelectTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isGeneratingAIMask = false
                self.setAIMaskProgress(nil)
                if useCoreAI {
                    SubjectMattingManager.shared.clearObjectSelectCache()
                }
            }
            do {
                let finalMask: MaskBuffer
                if useCoreAI {
                    let tuplePts = savedPoints.map { (x: $0.x, y: $0.y, positive: $0.positive) }
                    let fullRes = try await SubjectMattingManager.shared.buildFullResAndRefineObjectMask(
                        points: tuplePts,
                        guidedRefine: self.maskRefineGuided,
                        preference: preference
                    ) { [weak self] status in
                        Task { @MainActor [weak self] in
                            guard let self, self.currentKey == key else { return }
                            self.setAIMaskProgress(Self.estimatedProgress(for: status), label: status)
                        }
                    }
                    finalMask = MaskBuffer(
                        width: UInt32(fullRes.width),
                        height: UInt32(fullRes.height),
                        coverage: fullRes.coverage
                    )
                } else {
                    finalMask = mask
                }

                guard self.currentKey == key else { return }
                self.setAIMaskProgress(0.92, label: "Applying Object mask…")
                let ext: ExtendedState = try await Task.detached(priority: .userInitiated) {
                    if let target {
                        return try editor.replaceBitmapMaskComponent(
                            key: key,
                            maskIndex: target.maskIndex,
                            compIndex: target.compIndex,
                            name: nil,
                            width: finalMask.width,
                            height: finalMask.height,
                            coverage: finalMask.coverage
                        )
                    } else {
                        return try editor.addCustomBitmapMask(
                            key: key,
                            name: "Object",
                            maskIndex: addMaskIdx,
                            op: addOp,
                            width: finalMask.width,
                            height: finalMask.height,
                            coverage: finalMask.coverage
                        )
                    }
                }.value

                guard self.currentKey == key else { return }
                let compKey: MaskComponentKey
                if let target {
                    compKey = target
                    self.selectedMaskIndex = target.maskIndex
                    self.selectedMaskComponentIndex = target.compIndex
                } else {
                    let mIdx = addMaskIdx ?? (ext.masks.last?.index ?? 0)
                    let cIdx = ext.masks.first(where: { $0.index == mIdx })?.components.last?.index ?? 0
                    compKey = MaskComponentKey(maskIndex: mIdx, compIndex: cIdx)
                    self.selectedMaskIndex = mIdx
                    self.selectedMaskComponentIndex = cIdx
                }
                self.samPointsByComponent[compKey] = savedPoints
                self.baseBitmapByComponent[compKey] = finalMask
                self.refineParamsByComponent[compKey] = (expand: 0, feather: 0, guided: true)
                self.syncRefineSlidersForSelection()
                self.extended = ext
                self.cachedMaskOverlay = nil
                self.maskOverlayImage = nil
                self.maskOverlayBuffer = nil
                self.showMaskOverlay = true
                self.refreshMaskOverlayIfNeeded()
                let labelSuffix = useCoreAI ? "SAM 2.1" : "SAM"
                self.refreshHistoryAndState(
                    label: target != nil ? "Updated Object Mask (\(labelSuffix))" : "Object Mask (\(labelSuffix))"
                )
                self.statusBanner = target != nil
                    ? "Object mask updated (\(labelSuffix))"
                    : "Object mask created (\(labelSuffix))"
            } catch {
                guard self.currentKey == key else { return }
                self.statusBanner = "Failed to save object mask: \(Self.friendlyMessage(error))"
            }
        }
    }

    func cancelObjectSelectMask() {
        objectSelectTask?.cancel()
        objectSelectTask = nil
        isObjectSelectActive = false
        isEncodingSAM = false
        usingCoreAISAM2 = false
        editingSamTarget = nil
        samAddToMaskIndex = nil
        samAddOp = "Add"
        samPromptPoints = []
        samPreviewMask = nil
        samPreviewImage = nil
        setAIMaskProgress(nil)
        SubjectMattingManager.shared.clearObjectSelectCache()
    }

    var subjectMattingTier: SubjectMattingTierPreference = {
        if let raw = UserDefaults.standard.string(forKey: "DuckDevelop.subjectMattingTier"),
           let pref = SubjectMattingTierPreference(rawValue: raw) {
            return pref
        }
        return .auto
    }() {
        didSet {
            UserDefaults.standard.set(subjectMattingTier.rawValue, forKey: "DuckDevelop.subjectMattingTier")
        }
    }
    var subjectMattingFallbackNotice: String? = nil
    private var subjectMattingTask: Task<Void, Never>?

    /// Unified Subject / Background creator: routes through the macOS 27 Hair-Preserving
    /// Subject Matting stack (Pro 2048² MLX, Standard 1024² Core AI, Lightweight Classic ONNX,
    /// or Built-In Instant Apple Vision) based on Settings + Mac hardware memory profile.
    func requestBestSubjectMask(invert: Bool, addToMask: UInt32? = nil, op: String = "Add") {
        let resolved = SubjectMattingManager.shared.resolveTier(for: subjectMattingTier)
        if resolved.tier == .lightweightClassicONNX {
            createBiRefNetMask(invert: invert, addToMask: addToMask, op: op)
        } else {
            createNativeHairSubjectMask(invert: invert, addToMask: addToMask, op: op)
        }
    }

    func createNativeHairSubjectMask(invert: Bool, addToMask: UInt32? = nil, op: String = "Add") {
        guard let editor, let key = currentKey else { return }
        subjectMattingTask?.cancel()
        isGeneratingAIMask = true
        subjectMattingFallbackNotice = nil
        let preference = subjectMattingTier
        let label = invert ? "Background (Hair)" : "Subject (Hair)"
        setAIMaskProgress(0.08, label: "Rendering RAW proxy for \(label)…")

        subjectMattingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.setAIMaskProgress(nil)
            }
            do {
                let proxyCG = try await self.renderOrReuseMaskProxyCG(editor: editor, key: key)
                try Task.checkCancellation()
                guard self.currentKey == key else { return }

                self.setAIMaskProgress(0.18, label: "Starting AI Hair Matting…")

                let matte = try await SubjectMattingManager.shared.generateSubjectMatte(
                    from: proxyCG,
                    preference: preference
                ) { [weak self] status in
                    Task { @MainActor [weak self] in
                        guard let self, self.currentKey == key else { return }
                        self.setAIMaskProgress(Self.estimatedProgress(for: status), label: status)
                    }
                }
                try Task.checkCancellation()
                guard self.currentKey == key else { return }

                self.setAIMaskProgress(0.94, label: "Applying \(label) mask…")

                let coverage: Data = {
                    var buf = matte.alpha
                    if invert {
                        buf.withUnsafeMutableBytes { raw in
                            guard let base = raw.baseAddress else { return }
                            let count = raw.count
                            let u64Count = count / 8
                            let u64Ptr = base.assumingMemoryBound(to: UInt64.self)
                            for i in 0..<u64Count {
                                u64Ptr[i] = ~u64Ptr[i]
                            }
                            let u8Ptr = base.assumingMemoryBound(to: UInt8.self)
                            for i in (u64Count * 8)..<count {
                                u8Ptr[i] = ~u8Ptr[i]
                            }
                        }
                    }
                    return buf
                }()
                let maskW = UInt32(matte.width)
                let maskH = UInt32(matte.height)
                let ext = try await Task.detached(priority: .userInitiated) {
                    try editor.addCustomBitmapMask(
                        key: key,
                        name: label,
                        maskIndex: addToMask,
                        op: op,
                        width: maskW,
                        height: maskH,
                        coverage: coverage
                    )
                }.value
                try Task.checkCancellation()
                guard self.currentKey == key else { return }

                self.isGeneratingAIMask = false
                self.extended = ext
                let mIdx = addToMask ?? (ext.masks.last?.index ?? 0)
                let cIdx = ext.masks.first(where: { $0.index == mIdx })?.components.last?.index ?? 0
                let ck = MaskComponentKey(maskIndex: mIdx, compIndex: cIdx)
                self.baseBitmapByComponent[ck] = MaskBuffer(width: maskW, height: maskH, coverage: coverage)
                self.refineParamsByComponent[ck] = (expand: 0, feather: 0, guided: false)
                self.selectedMaskIndex = mIdx
                self.selectedMaskComponentIndex = cIdx
                self.syncRefineSlidersForSelection()
                self.showMaskOverlay = true
                self.subjectMattingFallbackNotice = matte.fallbackNotice
                self.refreshHistoryAndState(label: addToMask != nil ? "\(op) \(label)" : label)
                if let fallback = matte.fallbackNotice {
                    self.statusBanner = fallback
                } else {
                    self.statusBanner = "\(label) created (\(matte.tierUsed.displayLabel))"
                }
            } catch is CancellationError {
                if self.currentKey == key {
                    self.isGeneratingAIMask = false
                }
            } catch {
                if self.currentKey == key {
                    self.isGeneratingAIMask = false
                    self.statusBanner = "Subject mask failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    func createBiRefNetMask(invert: Bool, addToMask: UInt32? = nil, op: String = "Add") {
        guard let editor, let key = currentKey,
              let modelURL = AIModelPack.birefnetSubject.onnxModelURL else {
            statusBanner = "Download BiRefNet Lite first."
            return
        }
        isGeneratingAIMask = true
        let guided = maskRefineGuided
        let label = invert ? "Background (HQ)" : "Subject (HQ)"
        statusBanner = "Running BiRefNet Lite for \(label)…"
        Task.detached(priority: .userInitiated) {
            do {
                let frame = try editor.renderMaskSourceFrame(key: key)
                let mask = try runBirefnetMask(
                    modelPath: modelURL.path,
                    rgba: frame.rgba,
                    width: frame.width,
                    height: frame.height,
                    invert: invert,
                    guidedRefine: guided
                )
                let ext = try editor.addCustomBitmapMask(
                    key: key,
                    name: label,
                    maskIndex: addToMask,
                    op: op,
                    width: mask.width,
                    height: mask.height,
                    coverage: mask.coverage
                )
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isGeneratingAIMask = false
                    self.extended = ext
                    let mIdx = addToMask ?? (ext.masks.last?.index ?? 0)
                    let cIdx = ext.masks.first(where: { $0.index == mIdx })?.components.last?.index ?? 0
                    let ck = MaskComponentKey(maskIndex: mIdx, compIndex: cIdx)
                    self.baseBitmapByComponent[ck] = mask
                    self.refineParamsByComponent[ck] = (expand: 0, feather: 0, guided: true)
                    self.selectedMaskIndex = mIdx
                    self.selectedMaskComponentIndex = cIdx
                    self.syncRefineSlidersForSelection()
                    self.showMaskOverlay = true
                    self.refreshHistoryAndState(label: addToMask != nil ? "\(op) \(label)" : label)
                    self.statusBanner = addToMask != nil ? "\(op)ed \(label) to mask" : "\(label) mask created"
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isGeneratingAIMask = false
                    self.statusBanner = "BiRefNet failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    func createPortraitPartsMask(
        _ parts: PortraitPartSelection,
        title: String,
        editing target: MaskComponentKey? = nil,
        addToMask: UInt32? = nil,
        op: String = "Add"
    ) {
        guard let editor, let key = currentKey,
              let modelURL = AIModelPack.mediapipePortrait.onnxModelURL else {
            statusBanner = "Download MediaPipe Portrait Parts model first."
            return
        }
        isGeneratingAIMask = true
        let guided = maskRefineGuided
        statusBanner = target != nil ? "Updating portrait parts (\(title))…" : "Detecting portrait parts (\(title))…"
        Task.detached(priority: .userInitiated) {
            do {
                let frame = try editor.renderMaskSourceFrame(key: key)
                let mask = try runPortraitPartsMask(
                    selfieModelPath: modelURL.path,
                    rgba: frame.rgba,
                    width: frame.width,
                    height: frame.height,
                    parts: parts,
                    guidedRefine: guided
                )
                let ext: ExtendedState
                if let target {
                    ext = try editor.replaceBitmapMaskComponent(
                        key: key,
                        maskIndex: target.maskIndex,
                        compIndex: target.compIndex,
                        name: title,
                        width: mask.width,
                        height: mask.height,
                        coverage: mask.coverage
                    )
                } else {
                    ext = try editor.addCustomBitmapMask(
                        key: key,
                        name: title,
                        maskIndex: addToMask,
                        op: op,
                        width: mask.width,
                        height: mask.height,
                        coverage: mask.coverage
                    )
                }
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isGeneratingAIMask = false
                    self.extended = ext
                    let mIdx = target?.maskIndex ?? addToMask ?? (ext.masks.last?.index ?? 0)
                    let cIdx = target?.compIndex ?? (ext.masks.first(where: { $0.index == mIdx })?.components.last?.index ?? 0)
                    let ck = MaskComponentKey(maskIndex: mIdx, compIndex: cIdx)
                    self.portraitPartsByComponent[ck] = parts
                    self.baseBitmapByComponent[ck] = mask
                    self.refineParamsByComponent[ck] = (expand: 0, feather: 0, guided: true)
                    self.selectedMaskIndex = mIdx
                    self.selectedMaskComponentIndex = cIdx
                    self.syncRefineSlidersForSelection()
                    self.cachedMaskOverlay = nil
                    self.maskOverlayImage = nil
                    self.maskOverlayBuffer = nil
                    self.showMaskOverlay = true
                    self.refreshMaskOverlayIfNeeded()
                    self.refreshHistoryAndState(label: target != nil ? "Updated Portrait: \(title)" : "Portrait: \(title)")
                    self.statusBanner = target != nil ? "\(title) mask updated" : "\(title) mask created"
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.isGeneratingAIMask = false
                    self.statusBanner = "Portrait mask failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    func syncRefineSlidersForSelection() {
        guard let mIdx = selectedMaskIndex,
              let mask = extended?.masks.first(where: { $0.index == mIdx }),
              let cIdx = selectedMaskComponentIndex ?? mask.components.last?.index else { return }
        let ck = MaskComponentKey(maskIndex: mIdx, compIndex: cIdx)
        if let saved = refineParamsByComponent[ck] {
            maskRefineExpandPx = saved.expand
            maskRefineFeatherPx = saved.feather
            maskRefineGuided = saved.guided
        } else {
            maskRefineExpandPx = 0
            maskRefineFeatherPx = 0
            maskRefineGuided = true
        }
    }

    /// One-click Brush touch-up on ANY mask: ONLY reuses the TOPMOST (last) component
    /// if it is already a Brush with the exact same op (`Add` / `Subtract`), so alternating
    /// Erase (−) -> Paint (+) -> Erase (−) always stacks in the right order and never gets
    /// overwritten by a later component!
    func beginBrushTouchUp(maskIndex: UInt32, erase: Bool) {
        guard let mask = extended?.masks.first(where: { $0.index == maskIndex }) else { return }
        let targetOp = erase ? "Subtract" : "Add"
        if let topBrush = mask.components.last, topBrush.kind == "Brush", topBrush.op == targetOp {
            selectedMaskIndex = maskIndex
            selectedMaskComponentIndex = topBrush.index
            maskBrushErase = false
            showMaskOverlay = true
            statusBanner = erase
                ? "Erasing from \(mask.name) — paint to remove areas"
                : "Painting onto \(mask.name) — paint to add areas"
        } else {
            maskBrushErase = false
            addMaskComponent(maskIndex: maskIndex, op: targetOp, kind: "brush")
            statusBanner = erase
                ? "Added Erase Brush to \(mask.name) — paint to remove areas"
                : "Added Paint Brush to \(mask.name) — paint to add areas"
        }
    }

    func refineSelectedBitmapMask(resetToOriginal: Bool = false) {
        guard let editor, let key = currentKey,
              let mIdx = selectedMaskIndex,
              let mask = extended?.masks.first(where: { $0.index == mIdx }),
              let cIdx = selectedMaskComponentIndex ?? mask.components.last?.index else { return }
        let ck = MaskComponentKey(maskIndex: mIdx, compIndex: cIdx)
        if resetToOriginal {
            maskRefineExpandPx = 0
            maskRefineFeatherPx = 0
            maskRefineGuided = false
        }
        let exp = Int32(maskRefineExpandPx.rounded())
        let feather = maskRefineFeatherPx
        let guided = maskRefineGuided
        let cachedBase = baseBitmapByComponent[ck]
        isRefiningMask = true
        statusBanner = resetToOriginal ? "Restoring original mask edges…" : "Refining mask edges…"
        Task.detached(priority: .userInitiated) {
            do {
                let base: MaskBuffer
                if let cachedBase {
                    base = cachedBase
                } else {
                    base = try editor.readBitmapMaskCoverage(key: key, maskIndex: mIdx, compIndex: cIdx)
                }
                let ext = try editor.refineBitmapMask(
                    key: key,
                    maskIndex: mIdx,
                    compIndex: cIdx,
                    expandPx: exp,
                    featherPx: feather,
                    guidedFilter: guided,
                    sourceCoverage: base.coverage,
                    sourceWidth: base.width,
                    sourceHeight: base.height
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isRefiningMask = false
                    self.baseBitmapByComponent[ck] = base
                    self.refineParamsByComponent[ck] = (expand: Float(exp), feather: feather, guided: guided)
                    self.extended = ext
                    self.cachedMaskOverlay = nil
                    self.maskOverlayImage = nil
                    self.maskOverlayBuffer = nil
                    self.showMaskOverlay = true
                    self.refreshMaskOverlayIfNeeded()
                    self.refreshHistoryAndState(label: resetToOriginal ? "Reset Mask Refinement" : "Refined Mask Edges")
                    self.statusBanner = resetToOriginal ? "Restored original mask edges" : "Mask edges refined"
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isRefiningMask = false
                    self?.statusBanner = "Mask refine failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    nonisolated private static func makeRubyMaskOverlay(coverage: Data, width: Int, height: Int) -> NSImage? {
        guard width > 0, height > 0, coverage.count >= width * height else { return nil }
        var rgba = Data(count: width * height * 4)
        coverage.withUnsafeBytes { srcBuf in
            rgba.withUnsafeMutableBytes { dstBuf in
                let src = srcBuf.bindMemory(to: UInt8.self)
                let dst = dstBuf.bindMemory(to: UInt8.self)
                // Vibrant Photomator-style Ruby Red: rgb(255, 28, 28) at 72% peak alpha (184/255)
                // with a subtle gamma lift so fine wispy hair strands read clearly.
                var alphaLUT = [Int](repeating: 0, count: 256)
                for v in 1...255 {
                    let lifted = pow(Double(v) / 255.0, 0.85)
                    alphaLUT[v] = min(255, max(1, Int((lifted * 184.0).rounded())))
                }
                guard let sPtr = src.baseAddress, let dPtr = dst.baseAddress else { return }
                alphaLUT.withUnsafeBufferPointer { lutBuf in
                    guard let lut = lutBuf.baseAddress else { return }
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        let row = y * width
                        for x in 0..<width {
                            let i = row + x
                            let rawA = Int(sPtr[i])
                            guard rawA > 0 else { continue }
                            let a = lut[rawA]
                            let o = i * 4
                            dPtr[o] = UInt8(a)
                            dPtr[o + 1] = UInt8((28 * a) / 255)
                            dPtr[o + 2] = UInt8((28 * a) / 255)
                            dPtr[o + 3] = UInt8(a)
                        }
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: rgba as CFData),
              let cg = CGImage(
                width: width, height: height,
                bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }
    var mixerTATComponent: UInt8 = 0 // 0=Hue, 1=Sat, 2=Lum
    var isPointColorPickerActive = false
    var isColorRangePickerActive = false
    var colorRangePendingMaskIndex: UInt32 = 0
    var colorRangePendingOp: String = "Add"
    var beforeAfterMode: BeforeAfterMode = .off
    var beforeImage: NSImage?
    var beforeBuffer: PreviewPixelBuffer?
    private var shownScopeRevision: UInt64 = 0
    var beforeAfterSplit: CGFloat = 0.5
    var customBeforeRecipeJSON: String?
    var showMergeSheet = false
    var showExtensionsSheet = false
    var mergeMode: Int = 0
    var isMerging = false
    var mergeStageText: String = ""
    var mergeProgress: Double = 0
    var detectedLensName: String = ""
    var disabledPanels: Set<String> = []
    private var panelControlSnapshots: [String: [String: Float]] = [:]
    private var panelExtSnapshots: [String: ExtendedState] = [:]
    private struct PanelBypassSnapshot {
        var curvePoints: [CurvePoint]? = nil
        var pointColors: [PointColorItem]? = nil
        var lutPath: String? = nil
        var lutIntensity: Float? = nil
        var isHDR: Bool? = nil
        var isAIDenoise: Bool? = nil
        var isAIUpscale: Bool? = nil
        var jpegDenoiseEnabled: Bool? = nil
        var jpegDenoiseStrength: Float? = nil
    }
    private var panelBypassSnapshots: [String: PanelBypassSnapshot] = [:]
    var cropAspectRatio: CropAspectRatio = .original
    var cropOverlay: CropOverlayType = .ruleOfThirds
    var spotModeIsClone = false
    var spotRadius: Float = 0.022
    var spotFeather: Float = 0.5
    var spotOpacity: Float = 1.0
    var selectedSpotIndex: UInt32?
    var redEyeIsPet = false
    var redEyePupilSize: Float = 0.5
    var redEyeDarken: Float = 0.5
    var selectedRedEyeIndex: UInt32?
    var selectedMaskIndex: UInt32? {
        didSet {
            if selectedMaskIndex != oldValue {
                maskOverlayImage = nil
                maskOverlayBuffer = nil
            }
            refreshMaskOverlayIfNeeded()
        }
    }

    // Per-Model AI Downloads & Mask Generation
    var modelPacks: [ModelPackStatus] = []
    var pendingModelDownloadPrompt: String? // "subject" | "sky" | "denoise"
    var isGeneratingAIMask = false
    var historyEntries: [HistoryEntry] = []
    var currentHistoryIndex: Int = 0

    private var maskOverlayRevision: UInt64 = 0
    private var isDraggingMaskHandle = false
    private var cachedMaskOverlay: (key: UInt64, maskIndex: UInt32, rev: UInt64, maxEdge: UInt32, overlay: MaskOverlay)?
    private var maskOverlayTask: Task<Void, Never>?
    private var thumbnailLoadTask: Task<Void, Never>?
    private var xmpHydrateTask: Task<Void, Never>?
    nonisolated(unsafe) private static let thumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 360
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    private var editor: Editor?
    private let relay = FrameRelay()
    var currentKey: UInt64?
    private var shownRevision: UInt64 = 0
    private var nextTextureRevision: UInt64 = 1
    private var latestFrameRGBA: Data?
    private var latestFrameWidth: UInt32 = 0
    private var latestFrameHeight: UInt32 = 0
    nonisolated(unsafe) private var downloadPollTimer: Timer?
    nonisolated(unsafe) private var duckSortObserver: NSObjectProtocol?
    @ObservationIgnored nonisolated(unsafe) private var duckSortExportObserver: NSObjectProtocol?
    var duckSortExportStatus: DuckSortExportStatus?
    var isCancellingDuckSortExport: Bool = false
    @ObservationIgnored private var duckSortExportWatchdogTask: Task<Void, Never>?
    @ObservationIgnored private var duckSortExportDismissTask: Task<Void, Never>?
    @ObservationIgnored private var dismissedDuckSortExportJobID: UUID?
    @ObservationIgnored private var surfacedDuckSortExportJobID: UUID?
    private var autoSaveTask: Task<Void, Never>?
    private var pendingResetSidecarDeletion = false
    var isCurrentPhotoResetToClean = false
    private var viewportRegionTask: Task<Void, Never>?
    var isAutoBusy = false
    @ObservationIgnored private var beforeTask: Task<Void, Never>?
    @ObservationIgnored private var beforeGen: UInt64 = 0
    @ObservationIgnored private var repairApplyTask: Task<Void, Never>?
    @ObservationIgnored private var repairApplyGen: UInt64 = 0
    @ObservationIgnored private var repairReplayTask: Task<Void, Never>?
    private var isInRegionView = false

    /// Thread-safe visibility + ~15fps throttle for `ScopeData` so hidden scopes cost 0.0 ms
    /// and active slider drags never compute scopes more than ~15 times/sec.
    final class ScopeThrottleBox: @unchecked Sendable {
        private let lock = NSLock()
        private var lastTimestamp: CFAbsoluteTime = 0
        private var visible: Bool
        init(visible: Bool) { self.visible = visible }
        func setVisible(_ v: Bool) {
            lock.lock()
            visible = v
            if v { lastTimestamp = 0 }
            lock.unlock()
        }
        func resetThrottle() {
            lock.lock()
            lastTimestamp = 0
            lock.unlock()
        }
        var isVisible: Bool {
            lock.lock()
            defer { lock.unlock() }
            return visible
        }
        func shouldCompute(interval: CFAbsoluteTime = 0.065) -> Bool {
            let now = CFAbsoluteTimeGetCurrent()
            lock.lock()
            defer { lock.unlock() }
            guard visible else { return false }
            if now - lastTimestamp >= interval {
                lastTimestamp = now
                return true
            }
            return false
        }
    }
    private var scopeThrottleBox: ScopeThrottleBox?

    private func allocateTextureRevision() -> UInt64 {
        nextTextureRevision &+= 1
        if nextTextureRevision == .max { nextTextureRevision = 1 }
        return nextTextureRevision
    }

    init() {
        if let savedScope = UserDefaults.standard.object(forKey: "duckdevelop.defaultShowScopeHUD") as? Bool {
            showScopeHUD = savedScope
        }
        loadRecentEntries()
        setupEngine()
        loadInitialCLIArguments()
        registerDuckSortCommandListener()
        registerDuckSortExportListener()
    }

    deinit {
        if let observer = duckSortObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        if let observer = duckSortExportObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        downloadPollTimer?.invalidate()
    }

    private func registerDuckSortExportListener() {
        refreshDuckSortExportStatus(fromNotification: false)
        duckSortExportObserver = DistributedNotificationCenter.default().addObserver(
            forName: DuckSortExportStatusStore.notificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshDuckSortExportStatus(fromNotification: true)
            }
        }
    }

    func refreshDuckSortExportStatus(fromNotification: Bool) {
        guard let url = DuckSortExportStatusStore.defaultStatusFileURL() else { return }
        let status = DuckSortExportStatusStore.readValidated(
            from: url,
            maxTerminalAge: fromNotification ? 60 : 15
        )
        guard let status else {
            duckSortExportWatchdogTask?.cancel()
            duckSortExportWatchdogTask = nil
            isCancellingDuckSortExport = false
            if duckSortExportStatus != nil {
                duckSortExportStatus = nil
            }
            return
        }

        if status.jobID == dismissedDuckSortExportJobID && status.state != .running {
            return
        }

        duckSortExportStatus = status

        switch status.state {
        case .running:
            duckSortExportDismissTask?.cancel()
            duckSortExportDismissTask = nil
            if surfacedDuckSortExportJobID != status.jobID {
                surfacedDuckSortExportJobID = status.jobID
                isCancellingDuckSortExport = false
                if fromNotification && pairedSource == nil {
                    surfaceMainWindowIfAvailable()
                }
            }
            startDuckSortExportWatchdogIfNeeded()

        case .completed, .cancelled, .failed:
            duckSortExportWatchdogTask?.cancel()
            duckSortExportWatchdogTask = nil
            isCancellingDuckSortExport = false
            scheduleDuckSortExportAutoDismiss(for: status)
        }
    }

    private func surfaceMainWindowIfAvailable() {
        NSApp.unhide(nil)
        for win in NSApp.windows where win.canBecomeMain {
            if win.isMiniaturized { win.deminiaturize(nil) }
            win.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func startDuckSortExportWatchdogIfNeeded() {
        guard duckSortExportWatchdogTask == nil else { return }
        duckSortExportWatchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, !Task.isCancelled else { break }
                self.refreshDuckSortExportStatus(fromNotification: false)
                if self.duckSortExportStatus?.state != .running {
                    break
                }
            }
            self?.duckSortExportWatchdogTask = nil
        }
    }

    private func scheduleDuckSortExportAutoDismiss(for status: DuckSortExportStatus) {
        duckSortExportDismissTask?.cancel()
        let jobID = status.jobID
        let delaySeconds: UInt64 = {
            switch status.state {
            case .completed: return 6
            case .cancelled: return 5
            case .failed: return 10
            case .running: return 0
            }
        }()
        guard delaySeconds > 0 else { return }
        duckSortExportDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delaySeconds * 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            guard self.duckSortExportStatus?.jobID == jobID,
                  self.duckSortExportStatus?.state != .running else { return }
            self.duckSortExportStatus = nil
            if let url = DuckSortExportStatusStore.defaultStatusFileURL(),
               let onDisk = DuckSortExportStatusStore.readValidated(from: url, maxTerminalAge: nil, removeIfStale: false),
               onDisk.jobID == jobID,
               onDisk.state != .running {
                DuckSortExportStatusStore.remove(at: url)
            }
        }
    }

    func cancelDuckSortExport() {
        guard let status = duckSortExportStatus,
              status.state == .running,
              status.pid > 0,
              status.pid != ProcessInfo.processInfo.processIdentifier else {
            return
        }
        isCancellingDuckSortExport = true
        let rc = kill(status.pid, SIGTERM)
        if rc != 0 && errno == ESRCH {
            isCancellingDuckSortExport = false
            duckSortExportWatchdogTask?.cancel()
            duckSortExportWatchdogTask = nil
            duckSortExportStatus = nil
            if let url = DuckSortExportStatusStore.defaultStatusFileURL() {
                DuckSortExportStatusStore.remove(at: url)
            }
        }
    }

    func dismissDuckSortExportStatus() {
        if let status = duckSortExportStatus {
            dismissedDuckSortExportJobID = status.jobID
            if status.state != .running,
               let url = DuckSortExportStatusStore.defaultStatusFileURL(),
               let onDisk = DuckSortExportStatusStore.readValidated(from: url, maxTerminalAge: nil, removeIfStale: false),
               onDisk.jobID == status.jobID {
                DuckSortExportStatusStore.remove(at: url)
            }
        }
        duckSortExportDismissTask?.cancel()
        duckSortExportDismissTask = nil
        duckSortExportStatus = nil
    }

    private func registerDuckSortCommandListener() {
        duckSortObserver = DistributedNotificationCenter.default().addObserver(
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
        guard !filmstrip.isEmpty else { return }
        if history?.unsaved == true { saveRecipe() }
        let items = filmstrip.map { $0.source }
        let sdrMode = UInt8(clamping: sdrRenditionMode)
        isExporting = true
        statusBanner = "Exporting \(items.count) photos for DuckSort..."
        let onProgress: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                self?.statusBanner = "Exported \(done) / \(total)..."
            }
        }
        let sharedEditor = self.editor
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = await Self.runBatchExport(
                existingEditor: sharedEditor,
                sources: items,
                outDir: outDir,
                format: format,
                quality: quality,
                sdrRenditionMode: sdrMode,
                onProgress: onProgress
            )
            await MainActor.run {
                self?.isExporting = false
                if result.failed > 0 {
                    self?.statusBanner = "Exported \(result.succeeded) of \(items.count) photos (\(result.failed) failed)"
                } else {
                    self?.statusBanner = "Exported \(result.succeeded) of \(items.count) photos to \(outDir.lastPathComponent)"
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

        let scopeThrottle = ScopeThrottleBox(visible: showScopeHUD)
        self.scopeThrottleBox = scopeThrottle
        let scopeQueue = DispatchQueue(label: "com.duckdevelop.scope", qos: .utility)

        relay.onFrame = { [weak self] frame in
            let rev = frame.revision
            let ms = frame.renderMs
            let region = frame.region
            let rgba = frame.rgba
            let w = frame.width
            let h = frame.height
            // Compute histogram asynchronously off the Rust render thread ONLY when visible
            // (settled non-draft frames bypass the 65ms rate throttle, never visibility).
            let isSettledFrame = !frame.draft
            if region == nil && scopeThrottle.isVisible && (isSettledFrame || scopeThrottle.shouldCompute()) {
                if isSettledFrame { _ = scopeThrottle.shouldCompute() }
                scopeQueue.async { [weak self] in
                    let computed = ScopeData.compute(rgba: rgba, width: Int(w), height: Int(h))
                    Task { @MainActor [weak self] in
                        guard let self, rev >= self.shownScopeRevision else { return }
                        self.shownScopeRevision = rev
                        self.scopeData = computed
                    }
                }
            }
            Task { @MainActor [weak self] in
                guard let self, rev >= self.shownRevision else { return }
                self.shownRevision = rev
                self.renderMs = ms
                if let reg = region, reg.count == 4,
                   let info = self.photoInfo, info.width > 0, info.height > 0 {
                    // Never stomp over active Clone Stamp / LaMa repairs or post-stage FX (AI Denoise, Depth, Skin Smooth, LUT)
                    // with an unprocessed RAWmakase region tile!
                    guard self.appliedRepairOps.isEmpty && !self.hasActivePostStageFX else {
                        self.regionImage = nil
                        self.regionBuffer = nil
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
                    self.regionImage = nil
                    self.regionBuffer = PreviewPixelBuffer(width: Int(w), height: Int(h), rgba: rgba, revision: self.allocateTextureRevision())
                    self.regionRectNormalized = CGRect(
                        x: CGFloat(reg[0]) / fw,
                        y: CGFloat(reg[1]) / fh,
                        width: CGFloat(reg[2]) / fw,
                        height: CGFloat(reg[3]) / fh
                    )
                } else {
                    self.latestFrameRGBA = rgba
                    self.latestFrameWidth = w
                    self.latestFrameHeight = h
                    if self.zoomScale <= 1.05 {
                        self.regionImage = nil
                        self.regionBuffer = nil
                        self.regionRectNormalized = nil
                    }
                    self.cachedJPEGDenoisedCG = nil
                    self.cachedJPEGDenoisedRGBA = nil
                    self.cachedDepthEffectsCG = nil
                    self.cachedDepthEffectsRGBA = nil
                    self.cachedRetouchFXCG = nil
                    self.cachedRetouchFXRGBA = nil
                    let hasDepthFX = self.depthFX.isActive && AIModelManager.shared.isInstalled(.depthAnythingV2)
                    let hasRetouchFX = !self.skinRetouchStrokes.isEmpty
                    let isRAWFrame = (self.pairedSource?.active == .raw && self.pairedSource?.rawURL != nil)
                    let needsJPEGDenoise = !isRAWFrame && self.jpegDenoiseEnabled && AIModelManager.shared.isInstalled(.jpegDenoise)
                    let baseCG: CGImage? = needsJPEGDenoise
                        ? OnnxImageHelpers.makeCGImage(rgba: rgba, width: Int(w), height: Int(h))
                        : nil
                    self.baseRenderedCG = baseCG
                    if !self.appliedRepairOps.isEmpty {
                        let ops = self.appliedRepairOps
                        let hasAI = ops.contains { $0.mode == .aiRemove }
                        let frameW = Int(w)
                        let frameH = Int(h)
                        // Show the updated edit frame immediately so dragging sliders stays 60fps
                        // while AI or Clone Stamp repairs debounce and replay in the background.
                        self.previewImage = nil
                        self.previewBuffer = PreviewPixelBuffer(width: frameW, height: frameH, rgba: rgba, revision: self.allocateTextureRevision())
                        self.repairReplayTask?.cancel()
                        self.repairReplayTask = Task.detached(priority: .userInitiated) {
                            let debounceNs: UInt64 = hasAI ? 180_000_000 : (isSettledFrame ? 0 : 50_000_000)
                            if debounceNs > 0 {
                                try? await Task.sleep(nanoseconds: debounceNs)
                                guard !Task.isCancelled else { return }
                            }
                            guard var cg = baseCG ?? OnnxImageHelpers.makeCGImage(rgba: rgba, width: frameW, height: frameH) else {
                                return
                            }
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
                        // Fast Metal zero-NSImage path: upload raw RGBA directly to GPU!
                        // Active `.cube` 3D LUTs are sampled directly in `MetalCanvasShader.duck_fs`.
                        self.repairReplayTask?.cancel()
                        self.previewImage = nil
                        self.previewBuffer = PreviewPixelBuffer(width: Int(w), height: Int(h), rgba: rgba, revision: self.allocateTextureRevision())
                    }
                    if hasRetouchFX {
                        self.scheduleRetouchFXRender()
                    }
                    if needsJPEGDenoise {
                        self.scheduleJPEGDenoiseRender(debounceMs: 250, recordHistoryOnComplete: false)
                    }
                    if hasDepthFX {
                        self.scheduleDepthEffectsRender(held: true)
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
            let loadedPresets = ed.presets()
            self.presets = loadedPresets
            let grouped = Dictionary(grouping: loadedPresets) { preset in
                let g = preset.group.trimmingCharacters(in: .whitespacesAndNewlines)
                return g.isEmpty ? "General" : g
            }
            self.groupedPresets = grouped.keys
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                .map { groupName in
                    let items = (grouped[groupName] ?? []).sorted {
                        $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                    }
                    return (group: groupName, items: items)
                }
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

    func isPanelModified(_ id: String) -> Bool {
        if disabledPanels.contains(id) { return true }
        switch id {
        case "wb":
            if wbExplicitlyEdited { return true }
            if pairedSource?.active == .jpeg {
                let it = controls["incremental_temperature"]?.value ?? 0
                let ii = controls["incremental_tint"]?.value ?? 0
                return abs(it) > 1e-3 || abs(ii) > 1e-3
            }
            for cid in ["temperature", "tint"] {
                if let cur = controls[cid]?.value, let base = asShotWBValues[cid] {
                    let tol: Float = cid == "temperature" ? 2.0 : 0.25
                    if abs(cur - base) > tol { return true }
                }
            }
            return false
        case "tone":
            if isHDR { return true }
            return Self.controlIDs(forPanel: "tone").contains { abs(controls[$0]?.value ?? 0) > 1e-3 }
        case "presence", "calibration":
            return Self.controlIDs(forPanel: id).contains { abs(controls[$0]?.value ?? 0) > 1e-3 }
        case "curve":
            guard let pts = curveState?.points else { return false }
            if pts.count != 2 { return true }
            return abs(pts[0].x) > 1e-3 || abs(pts[0].y) > 1e-3
                || abs(pts[1].x - 1.0) > 1e-3 || abs(pts[1].y - 1.0) > 1e-3
        case "refine":
            guard let ext = extended else { return false }
            return abs(ext.refineCurveSat - 1.0) > 1e-3
                || ext.parametric.contains(where: { abs($0) > 1e-3 })
        case "levels":
            let bp = extended?.blackPoint ?? 0
            let wp = extended?.whitePoint ?? 1
            let mid = controls["midtone"]?.value ?? 0
            return abs(bp) > 1e-3 || abs(wp - 1.0) > 1e-3 || abs(mid) > 1e-3
        case "mixer":
            guard let ext = extended else { return false }
            if ext.monochrome || !ext.pointColors.isEmpty { return true }
            return ext.hsl.contains {
                abs($0.hue) > 1e-3 || abs($0.saturation) > 1e-3 || abs($0.luminance) > 1e-3
            }
        case "grading":
            guard let ext = extended else { return false }
            return ext.grading.contains {
                abs($0.saturation) > 1e-3 || abs($0.luminance) > 1e-3
            }
        case "detail":
            return isAIUpscale || (controls["sharpening_amount"]?.value ?? 0) > 1e-3
        case "noise":
            return (controls["luminance_noise"]?.value ?? 0) > 1e-3
                || (controls["color_noise"]?.value ?? 0) > 1e-3
        case "ai_denoise":
            return isAIDenoise || jpegDenoiseEnabled
        case "lens":
            guard let ext = extended else { return false }
            return ext.lens.builtin || ext.lens.profile || ext.lens.ca
        case "distortion":
            guard let ext = extended else { return false }
            return abs(ext.lens.distortion - 1.0) > 1e-3 || abs(ext.lens.manualDistortion) > 1e-3
        case "defringe":
            guard let ext = extended else { return false }
            return ext.lens.defringePurple > 1e-3 || ext.lens.defringeGreen > 1e-3
        case "vignetting":
            guard let ext = extended else { return false }
            return abs(ext.lens.vignetting - 1.0) > 1e-3 || abs(ext.lens.lensVignette) > 1e-3
        case "transform":
            for cid in Self.controlIDs(forPanel: "transform") {
                guard let c = controls[cid] else { continue }
                let neutral: Float = (c.min > 0) ? (c.max > 10 ? 100.0 : 1.0) : 0.0
                if abs(c.value - neutral) > 1e-3 { return true }
            }
            return false
        case "lut":
            return activeCubeLUT != nil
        case "effects":
            return abs(controls["vignette_amount"]?.value ?? 0) > 1e-3
                || (controls["grain_amount"]?.value ?? 0) > 1e-3
        default:
            return false
        }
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
            if let bypassSnap = panelBypassSnapshots.removeValue(forKey: id) {
                restoreBypassSnapshot(forPanel: id, from: bypassSnap)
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
            var bypass = PanelBypassSnapshot()
            switch id {
            case "tone":
                bypass.isHDR = isHDR
            case "curve":
                bypass.curvePoints = curveState?.points
            case "mixer":
                bypass.pointColors = extended?.pointColors
            case "lut":
                bypass.lutPath = activeCubeLUTPath
                bypass.lutIntensity = cubeLUTIntensity
            case "ai_denoise":
                bypass.isAIDenoise = isAIDenoise
                bypass.jpegDenoiseEnabled = jpegDenoiseEnabled
                bypass.jpegDenoiseStrength = jpegDenoiseStrength
            case "detail":
                bypass.isAIUpscale = isAIUpscale
            default:
                break
            }
            panelBypassSnapshots[id] = bypass
            if id == "lut" {
                // Non-destructive bypass: keep the LUT choice in .duckdevelop-fx but mark it
                // disabled so batch and DuckSort exports match the preview.
                activeCubeLUT = nil
                recompositePreviewFX()
                saveFXSidecar()
            } else {
                resetPanelValuesOnly(id)
            }
            refreshHistoryAndState(label: "Bypass \(id.capitalized)")
        }
    }

    /// Re-enables every bypassed section from its snapshot so the photo's real values are
    /// back in the engine, then drops all bypass state. Call before saving explicitly or
    /// leaving a photo so a bypass never reaches disk or leaks onto the next photo.
    private func restoreAllBypassedPanels() {
        for id in disabledPanels.sorted() {
            setPanelEnabled(id, enabled: true)
        }
        clearPanelBypassState()
    }

    private func clearPanelBypassState() {
        disabledPanels.removeAll()
        panelControlSnapshots.removeAll()
        panelExtSnapshots.removeAll()
        panelBypassSnapshots.removeAll()
    }

    private func restoreBypassSnapshot(forPanel id: String, from snap: PanelBypassSnapshot) {
        guard let editor, let key = currentKey else { return }
        switch id {
        case "tone":
            if let wasHDR = snap.isHDR, wasHDR != isHDR {
                setHDR(wasHDR)
            }
        case "curve":
            if let pts = snap.curvePoints, pts.count >= 2 {
                var latest = try? editor.curveReset(key: key)
                latest = (try? editor.curveMove(key: key, index: 0, x: pts[0].x, y: pts[0].y, held: true)) ?? latest
                latest = (try? editor.curveMove(key: key, index: 1, x: pts[pts.count - 1].x, y: pts[pts.count - 1].y, held: false)) ?? latest
                for interior in pts.dropFirst().dropLast() {
                    if let ins = try? editor.curveInsert(key: key, x: interior.x, y: interior.y) {
                        latest = ins.curve
                    }
                }
                if let latest { curveState = latest }
            }
        case "mixer":
            if let pcs = snap.pointColors, !pcs.isEmpty {
                for pc in pcs {
                    let (r, g, b) = Self.hsvToRGB(h: pc.hue, s: pc.saturation, v: pc.value)
                    if let extAfterAdd = try? editor.addPointColorRgb(key: key, r: r, g: g, b: b),
                       let added = extAfterAdd.pointColors.last {
                        _ = try? editor.updatePointColor(
                            key: key,
                            index: added.index,
                            hueShift: pc.hueShift,
                            satShift: pc.satShift,
                            lumShift: pc.lumShift,
                            range: pc.range,
                            variance: pc.variance,
                            held: false
                        )
                    }
                }
                extended = try? editor.extendedState(key: key)
            }
        case "lut":
            if let path = snap.lutPath, let parsed = try? CubeLUTParser.parse(url: URL(fileURLWithPath: path)) {
                activeCubeLUT = parsed
                activeCubeLUTPath = path
                cubeLUTIntensity = snap.lutIntensity ?? 1.0
                recompositePreviewFX()
            }
            // Write the LUT back as enabled for batch and DuckSort exports.
            saveFXSidecar()
        case "ai_denoise":
            if let wasRawAI = snap.isAIDenoise, wasRawAI != isAIDenoise {
                setAIDenoise(wasRawAI)
            }
            if let str = snap.jpegDenoiseStrength {
                jpegDenoiseStrength = str
            }
            if let wasJpeg = snap.jpegDenoiseEnabled, wasJpeg != jpegDenoiseEnabled {
                toggleJPEGDenoise(wasJpeg)
            }
        case "detail":
            if let wasUpscale = snap.isAIUpscale, wasUpscale != isAIUpscale {
                setAIUpscale(wasUpscale)
            }
        default:
            break
        }
    }

    private static func hsvToRGB(h: Float, s: Float, v: Float) -> (Float, Float, Float) {
        let hh = ((h.truncatingRemainder(dividingBy: 1.0)) + 1.0).truncatingRemainder(dividingBy: 1.0) * 6.0
        let c = v * s
        let x = c * (1.0 - abs(hh.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = v - c
        let (r1, g1, b1): (Float, Float, Float)
        switch Int(hh) {
        case 0: (r1, g1, b1) = (c, x, 0)
        case 1: (r1, g1, b1) = (x, c, 0)
        case 2: (r1, g1, b1) = (0, c, x)
        case 3: (r1, g1, b1) = (0, x, c)
        case 4: (r1, g1, b1) = (x, 0, c)
        default: (r1, g1, b1) = (c, 0, x)
        }
        return (min(1, max(0, r1 + m)), min(1, max(0, g1 + m)), min(1, max(0, b1 + m)))
    }

    func resetPanel(_ id: String) {
        if id == "wb" { wbExplicitlyEdited = false }
        disabledPanels.remove(id)
        panelControlSnapshots.removeValue(forKey: id)
        panelExtSnapshots.removeValue(forKey: id)
        panelBypassSnapshots.removeValue(forKey: id)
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
        case "tone":
            if isHDR {
                setHDR(false)
            }
            clearAutoToneBadge()
        case "curve":
            if let c = try? editor.curveReset(key: key) {
                curveState = c
            }
        case "refine":
            _ = try? editor.setCurveSaturation(key: key, value: 1.0, held: false)
            for i in 0..<4 {
                _ = try? editor.setParametric(key: key, index: UInt8(i), value: 0.0, held: false)
            }
            extended = try? editor.extendedState(key: key)
        case "levels":
            _ = try? editor.setLevels(key: key, blackPoint: 0.0, whitePoint: 1.0, held: false)
            extended = try? editor.extendedState(key: key)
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
                for pc in ext.pointColors.reversed() {
                    _ = try? editor.deletePointColor(key: key, index: pc.index)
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
            if jpegDenoiseEnabled {
                toggleJPEGDenoise(false)
            }
        case "detail":
            if isAIUpscale {
                setAIUpscale(false)
            }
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
            _ = try? editor.setEffectExtra(key: key, name: "defringe_purple_low", value: 0.3, held: false)
            _ = try? editor.setEffectExtra(key: key, name: "defringe_purple_high", value: 0.7, held: false)
            _ = try? editor.setLensSlider(key: key, name: "defringe_green", value: 0.0, held: false)
            _ = try? editor.setEffectExtra(key: key, name: "defringe_green_low", value: 0.4, held: false)
            _ = try? editor.setEffectExtra(key: key, name: "defringe_green_high", value: 0.6, held: false)
            extended = try? editor.extendedState(key: key)
        case "vignetting":
            _ = try? editor.setLensSlider(key: key, name: "vignetting", value: 1.0, held: false)
            _ = try? editor.setLensSlider(key: key, name: "lens_vignette", value: 0.0, held: false)
            _ = try? editor.setLensSlider(key: key, name: "lens_vignette_midpoint", value: 0.5, held: false)
            extended = try? editor.extendedState(key: key)
        case "lut":
            if activeCubeLUT != nil || activeCubeLUTPath != nil {
                clearCubeLUT()
            }
        case "effects":
            _ = try? editor.setVignetteStyle(key: key, style: 1)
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
        case "refine":
            _ = try? editor.setCurveSaturation(key: key, value: snap.refineCurveSat, held: false)
            for (i, v) in snap.parametric.enumerated() {
                _ = try? editor.setParametric(key: key, index: UInt8(i), value: v, held: false)
            }
        case "levels":
            _ = try? editor.setLevels(key: key, blackPoint: snap.blackPoint, whitePoint: snap.whitePoint, held: false)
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
            _ = try? editor.setEffectExtra(key: key, name: "defringe_purple_low", value: snap.defringePurpleLow, held: false)
            _ = try? editor.setEffectExtra(key: key, name: "defringe_purple_high", value: snap.defringePurpleHigh, held: false)
            _ = try? editor.setLensSlider(key: key, name: "defringe_green", value: snap.lens.defringeGreen, held: false)
            _ = try? editor.setEffectExtra(key: key, name: "defringe_green_low", value: snap.defringeGreenLow, held: false)
            _ = try? editor.setEffectExtra(key: key, name: "defringe_green_high", value: snap.defringeGreenHigh, held: false)
        case "vignetting":
            _ = try? editor.setLensSlider(key: key, name: "vignetting", value: snap.lens.vignetting, held: false)
            _ = try? editor.setLensSlider(key: key, name: "lens_vignette", value: snap.lens.lensVignette, held: false)
            _ = try? editor.setLensSlider(key: key, name: "lens_vignette_midpoint", value: snap.lens.lensVignetteMidpoint, held: false)
        case "effects":
            _ = try? editor.setVignetteStyle(key: key, style: snap.vignetteStyle)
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
        panel.message = "Choose a photo, multiple photos, or a folder to develop"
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
        thumbnailLoadTask?.cancel()
        xmpHydrateTask?.cancel()

        // O(N) single-pass directory stem indexer: pairs RAW+JPEG and checks .xmp / .duckdevelop / .duckdevelop-fx
        // from one directory listing per folder instead of O(N²) sibling rescans and thousands of fileExists calls!
        let catalogEntries = CatalogDirectoryIndexer.buildEntries(
            from: urls,
            rawExtensions: PairedPhotoSource.rawExtensions,
            renderedExtensions: PairedPhotoSource.renderedExtensions
        )
        guard !catalogEntries.isEmpty else {
            statusBanner = "No supported RAW or JPEG photos found."
            return
        }
        if currentKey != nil, pairedSource != nil {
            // Replacing the open photo: restore bypassed sections and save its real values.
            restoreAllBypassedPanels()
            saveRecipe(silent: true)
        }

        var items: [FilmstripItem] = []
        items.reserveCapacity(catalogEntries.count)
        var pendingXMP: [(index: Int, id: UUID, xmpURL: URL)] = []

        for (idx, entry) in catalogEntries.enumerated() {
            let pair = PairedPhotoSource(
                rawURL: entry.rawURL,
                jpegURL: entry.renderedURL,
                active: entry.rawURL != nil ? .raw : .jpeg
            )
            let thumbKey = (pair.jpegURL ?? pair.rawURL)?.path as NSString?
            let cachedThumb = thumbKey.flatMap { Self.thumbnailCache.object(forKey: $0) }

            // Hydrate item 0 immediately (< 0.1 ms) so the active photo's stars/flag are exact on frame 1,
            // and defer off-screen XMP disk reads to a background task so large shoots open instantaneously.
            var rating = 0
            var flag: PhotoFlag = .none
            if idx == 0, let xmpURL = entry.xmpURL {
                let meta = XMPRatingFlagStore.read(from: xmpURL)
                rating = meta.rating
                flag = meta.flag
            }
            let item = FilmstripItem(
                source: pair,
                thumbnail: cachedThumb,
                rating: rating,
                flag: flag,
                hasEditSidecar: entry.hasEditSidecar
            )
            items.append(item)
            if idx > 0, let xmpURL = entry.xmpURL {
                pendingXMP.append((index: idx, id: item.id, xmpURL: xmpURL))
            }
        }

        filmstrip = items
        filmstripFilter = .all
        currentFilmstripIndex = 0
        recordRecentOpened(inputURLs: urls, resolvedCount: items.count)
        loadFilmstripItem(at: 0)
        loadFilmstripThumbnails(around: 0)

        if !pendingXMP.isEmpty {
            xmpHydrateTask = Task.detached(priority: .utility) { [weak self] in
                var updates: [(index: Int, id: UUID, rating: Int, flag: PhotoFlag)] = []
                updates.reserveCapacity(pendingXMP.count)
                for job in pendingXMP {
                    if Task.isCancelled { return }
                    let meta = XMPRatingFlagStore.read(from: job.xmpURL)
                    if meta.rating != 0 || meta.flag != .none {
                        updates.append((job.index, job.id, meta.rating, meta.flag))
                    }
                }
                guard !updates.isEmpty, !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    for u in updates where u.index < self.filmstrip.count && self.filmstrip[u.index].id == u.id {
                        self.filmstrip[u.index].rating = u.rating
                        self.filmstrip[u.index].flag = u.flag
                    }
                }
            }
        }
    }

    func openPhoto(url: URL) {
        openPhotos(urls: [url])
    }

    /// Saves the active recipe (if edited) and closes all open photos, returning to the start screen.
    func closeAllPhotos() {
        beforeAfterMode = .off
        beforeTask?.cancel()
        beforeGen &+= 1
        beforeImage = nil
        beforeBuffer = nil
        shownScopeRevision = 0
        customBeforeRecipeJSON = nil
        restoreAllBypassedPanels()
        autoSaveTask?.cancel()
        if currentKey != nil, pairedSource != nil, ((history?.unsaved == true && !isCurrentPhotoResetToClean) || pendingResetSidecarDeletion) {
            saveRecipe(silent: true)
        }
        pendingResetSidecarDeletion = false
        isCurrentPhotoResetToClean = false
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
        maskOverlayBuffer = nil
        cachedMaskProxy = nil
        maskOverlayTask?.cancel()
        repairStrokes.removeAll()
        repairUndoStack.removeAll()
        appliedRepairOps.removeAll()
        repairRedoOps.removeAll()
        repairApplyTask?.cancel()
        repairApplyGen &+= 1
        repairReplayTask?.cancel()
        isApplyingRepair = false
        canUndoRepair = false
        cloneSourcePoint = nil
        thumbnailLoadTask?.cancel()
        xmpHydrateTask?.cancel()
        subjectMattingTask?.cancel()
        objectSelectTask?.cancel()
        neighborPreloadTask?.cancel()
        isInteractiveDraftActive = false
        isDraggingMaskHandle = false
        subjectMattingFallbackNotice = nil
        SubjectMattingManager.shared.unloadAllModelsNow()
        draftCrop = nil
        preCropSnapshot = nil
        zoomScale = 1.0
        panOffset = .zero
        scopeData = nil
        history = nil
        disabledPanels = []
        panelControlSnapshots = [:]
        panelExtSnapshots = [:]
        panelBypassSnapshots = [:]
        activeTab = .edits
        statusBanner = nil
        showExportSheet = false
        isAutoToneApplied = false
        autoToneAppliedKeys.removeAll()
        preAutoToneValuesByKey.removeAll()
    }

    func selectFilmstripIndex(_ idx: Int) {
        guard idx >= 0, idx < filmstrip.count, idx != currentFilmstripIndex else { return }
        let prevIdx = currentFilmstripIndex
        restoreAllBypassedPanels()
        if (history?.unsaved == true && !isCurrentPhotoResetToClean) || pendingResetSidecarDeletion {
            saveRecipe(silent: true)
        }
        pendingResetSidecarDeletion = false
        isCurrentPhotoResetToClean = false
        currentFilmstripIndex = idx
        loadFilmstripItem(at: idx)

        // On large shoots, trim far-away decoded NSImage references from the struct array (they stay
        // warm in `Self.thumbnailCache` up to 360 entries) and re-prioritize outward from `idx`!
        if filmstrip.count > 260 {
            let keepWindow = 180
            for i in 0..<filmstrip.count where abs(i - idx) > keepWindow && filmstrip[i].thumbnail != nil {
                filmstrip[i].thumbnail = nil
            }
        }
        if abs(idx - prevIdx) > 12 || filmstrip[idx].thumbnail == nil {
            loadFilmstripThumbnails(around: idx)
        }
    }

    func isFilmstripItemEdited(at idx: Int) -> Bool {
        guard filmstrip.indices.contains(idx) else { return false }
        let item = filmstrip[idx]
        let isCurrent = (idx == currentFilmstripIndex)
        if isCurrent && isCurrentPhotoResetToClean && !hasActivePostStageFX {
            return item.hasEditSidecar
        }
        return item.hasEditSidecar || (isCurrent && ((history?.unsaved ?? false) || hasActivePostStageFX))
    }

    func filmstripItemMatchesFilter(at idx: Int) -> Bool {
        guard filmstrip.indices.contains(idx) else { return false }
        let item = filmstrip[idx]
        let isCurrent = (idx == currentFilmstripIndex)
        let r = isCurrent ? rating : item.rating
        let f = isCurrent ? flag : item.flag
        let edited = isFilmstripItemEdited(at: idx)
        switch filmstripFilter {
        case .all:
            return true
        case .picked:
            return f == .picked
        case .threeStarsPlus:
            return r >= 3
        case .edited:
            return edited
        }
    }

    var filteredFilmstripIndices: [Int] {
        if filmstripFilter == .all {
            return Array(filmstrip.indices)
        }
        return filmstrip.indices.filter { filmstripItemMatchesFilter(at: $0) }
    }

    func selectNextPhoto() {
        guard !filmstrip.isEmpty else { return }
        let visible = filteredFilmstripIndices
        if let next = visible.first(where: { $0 > currentFilmstripIndex }) {
            selectFilmstripIndex(next)
        } else if filmstripFilter == .all {
            selectFilmstripIndex(min(filmstrip.count - 1, currentFilmstripIndex + 1))
        }
    }

    func selectPreviousPhoto() {
        guard !filmstrip.isEmpty else { return }
        let visible = filteredFilmstripIndices
        if let prev = visible.last(where: { $0 < currentFilmstripIndex }) {
            selectFilmstripIndex(prev)
        } else if filmstripFilter == .all {
            selectFilmstripIndex(max(0, currentFilmstripIndex - 1))
        }
    }

    func adjustActiveBrushSize(grow: Bool) {
        let factor: Float = grow ? (1.0 / 0.85) : 0.85
        if activeTab == .masks {
            maskBrushRadius = min(0.20, max(0.008, maskBrushRadius * factor))
        } else if activeTab == .repair {
            if isSkinRetouchActive {
                skinBrushRadius = min(0.18, max(0.008, skinBrushRadius * factor))
            } else {
                let cgFactor = CGFloat(factor)
                repairBrushRadius = min(0.10, max(0.001, repairBrushRadius * cgFactor))
            }
        }
    }

    // MARK: - Recent Shoots & Copy / Paste Adjustments

    private static let recentEntriesKey = "duckdevelop.recentEntries.v1"

    private func loadRecentEntries() {
        guard let data = UserDefaults.standard.data(forKey: Self.recentEntriesKey),
              let decoded = try? JSONDecoder().decode([RecentPhotoEntry].self, from: data) else {
            recentEntries = []
            return
        }
        let fm = FileManager.default
        recentEntries = decoded.filter { fm.fileExists(atPath: $0.path) }
    }

    private func recordRecentOpened(inputURLs: [URL], resolvedCount: Int) {
        guard let primary = inputURLs.first else { return }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        let targetURL: URL
        let folderFlag: Bool
        if inputURLs.count > 1 {
            targetURL = primary.deletingLastPathComponent()
            folderFlag = true
        } else if fm.fileExists(atPath: primary.path, isDirectory: &isDir), isDir.boolValue {
            targetURL = primary
            folderFlag = true
        } else {
            targetURL = primary
            folderFlag = false
        }
        let stdPath = targetURL.standardizedFileURL.path
        let entry = RecentPhotoEntry(
            path: stdPath,
            displayName: targetURL.lastPathComponent,
            isFolder: folderFlag,
            photoCount: resolvedCount,
            timestamp: Date()
        )
        var next = recentEntries.filter { $0.path != stdPath && fm.fileExists(atPath: $0.path) }
        next.insert(entry, at: 0)
        if next.count > 6 { next = Array(next.prefix(6)) }
        recentEntries = next
        if let encoded = try? JSONEncoder().encode(next) {
            UserDefaults.standard.set(encoded, forKey: Self.recentEntriesKey)
        }
    }

    func openRecent(_ entry: RecentPhotoEntry) {
        let url = URL(fileURLWithPath: entry.path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            recentEntries.removeAll { $0.path == entry.path }
            statusBanner = "Item is no longer available on disk."
            return
        }
        openPhotos(urls: [url])
    }

    func clearRecentEntries() {
        recentEntries = []
        UserDefaults.standard.removeObject(forKey: Self.recentEntriesKey)
    }

    private static let geometryControlIDs: Set<String> = [
        "transform_vertical", "transform_horizontal", "transform_rotate",
        "transform_aspect", "transform_scale", "transform_offset_x", "transform_offset_y"
    ]

    private static let geometryRecipeJSONKeys: Set<String> = [
        "crop", "crop_left", "crop_top", "crop_right", "crop_bottom",
        "straighten", "rotation", "orientation", "flip_h", "flip_v",
        "flip_horizontal", "flip_vertical", "masks", "spots", "redeye", "red_eye",
        "transform_vertical", "transform_horizontal", "transform_rotate",
        "transform_aspect", "transform_scale", "transform_offset_x", "transform_offset_y"
    ]

    func copyAdjustments() {
        guard let src = pairedSource, let ext = extended else { return }
        var vals: [String: Float] = [:]
        for (cid, ctrl) in controls where !Self.geometryControlIDs.contains(cid) {
            vals[cid] = ctrl.value
        }

        var sanitizedRecipe: [String: Any]? = nil
        if let editor, let key = currentKey {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dd-copy-\(UUID().uuidString).duckdevelop")
            defer { try? FileManager.default.removeItem(at: tmp) }
            if (try? editor.saveEdit(key: key, path: tmp.path)) != nil,
               let data = try? Data(contentsOf: tmp),
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               var recipe = root["recipe"] as? [String: Any] {
                for gk in Self.geometryRecipeJSONKeys {
                    recipe.removeValue(forKey: gk)
                }
                var cleanedRoot = root
                cleanedRoot["recipe"] = recipe
                sanitizedRecipe = cleanedRoot
            }
        }

        copiedAdjustments = CopiedDevelopEdits(
            sourceName: src.baseName,
            profileName: activeProfile,
            profileAmount: ext.profileAmount,
            isHDR: isHDR,
            isAIDenoise: isAIDenoise,
            wbExplicitlyEdited: wbExplicitlyEdited,
            controlValues: vals,
            curvePoints: curveState?.points ?? [CurvePoint(x: 0, y: 0), CurvePoint(x: 1, y: 1)],
            refineCurveSat: ext.refineCurveSat,
            parametric: ext.parametric,
            blackPoint: ext.blackPoint,
            whitePoint: ext.whitePoint,
            monochrome: ext.monochrome,
            grayMix: ext.grayMix,
            hsl: ext.hsl,
            grading: ext.grading,
            gradingBlending: ext.gradingBlending,
            gradingBalance: ext.gradingBalance,
            lensBuiltin: ext.lens.builtin,
            lensProfile: ext.lens.profile,
            lensCA: ext.lens.ca,
            lensDistortion: ext.lens.distortion,
            lensManualDistortion: ext.lens.manualDistortion,
            defringePurple: ext.lens.defringePurple,
            defringePurpleLow: ext.defringePurpleLow,
            defringePurpleHigh: ext.defringePurpleHigh,
            defringeGreen: ext.lens.defringeGreen,
            defringeGreenLow: ext.defringeGreenLow,
            defringeGreenHigh: ext.defringeGreenHigh,
            lensVignetting: ext.lens.vignetting,
            lensManualVignette: ext.lens.lensVignette,
            lensVignetteMidpoint: ext.lens.lensVignetteMidpoint,
            vignetteStyle: ext.vignetteStyle,
            vignetteRoundness: ext.vignetteRoundness,
            vignetteHighlights: ext.vignetteHighlights,
            lutPath: isPanelEnabled("lut") ? activeCubeLUTPath : nil,
            lutIntensity: cubeLUTIntensity,
            jpegDenoiseEnabled: jpegDenoiseEnabled,
            jpegDenoiseStrength: jpegDenoiseStrength,
            sanitizedRecipeDict: sanitizedRecipe
        )
        statusBanner = "Copied adjustments from \(src.baseName)"
    }

    func pasteAdjustments() {
        guard let copied = copiedAdjustments, let editor, let key = currentKey else { return }
        disabledPanels.removeAll()
        panelControlSnapshots.removeAll()
        panelExtSnapshots.removeAll()
        panelBypassSnapshots.removeAll()

        if let prof = copied.profileName, profiles.contains(where: { $0.name == prof }) {
            _ = try? editor.setProfile(key: key, profileName: prof)
        }
        _ = try? editor.setHdr(key: key, enabled: copied.isHDR)
        if copied.isAIDenoise != isAIDenoise {
            _ = try? editor.setAiDenoise(key: key, enabled: copied.isAIDenoise)
        }

        // Batch all standard develop controls into ONE FFI edit transaction
        var paramNames: [String] = []
        var paramValues: [Float] = []
        paramNames.reserveCapacity(copied.controlValues.count)
        paramValues.reserveCapacity(copied.controlValues.count)
        for (cid, val) in copied.controlValues where controls[cid] != nil {
            paramNames.append(cid)
            paramValues.append(val)
        }
        if !paramNames.isEmpty {
            _ = try? editor.setParametersBatch(key: key, names: paramNames, values: paramValues)
        }

        // Apply Tone Curve
        var latestCurve = try? editor.curveReset(key: key)
        if copied.curvePoints.count >= 2 {
            let first = copied.curvePoints[0]
            let last = copied.curvePoints[copied.curvePoints.count - 1]
            latestCurve = (try? editor.curveMove(key: key, index: 0, x: first.x, y: first.y, held: true)) ?? latestCurve
            latestCurve = (try? editor.curveMove(key: key, index: 1, x: last.x, y: last.y, held: true)) ?? latestCurve
            for interior in copied.curvePoints.dropFirst().dropLast() {
                if let ins = try? editor.curveInsert(key: key, x: interior.x, y: interior.y) {
                    latestCurve = ins.curve
                }
            }
        }

        // Batch ALL extended settings (HSL, Grading, Parametric, Gray Mix, Lens, Vignette, Levels,
        // Profile Amount) into ONE single FFI call + ONE undo step + ONE render!
        var hslFlat = [Float](repeating: 0, count: 24)
        for ch in copied.hsl where ch.index < 8 {
            let base = Int(ch.index) * 3
            hslFlat[base] = ch.hue
            hslFlat[base + 1] = ch.saturation
            hslFlat[base + 2] = ch.luminance
        }
        var gradingFlat = [Float](repeating: 0, count: 12)
        for w in copied.grading where w.index < 4 {
            let base = Int(w.index) * 3
            gradingFlat[base] = w.hue
            gradingFlat[base + 1] = w.saturation
            gradingFlat[base + 2] = w.luminance
        }
        let batch = ExtendedBatchUpdate(
            hslFlat: hslFlat,
            gradingFlat: gradingFlat,
            gradingBlending: copied.gradingBlending,
            gradingBalance: copied.gradingBalance,
            parametric: Array(copied.parametric.prefix(4)),
            curveSaturation: copied.refineCurveSat,
            monochrome: copied.monochrome,
            grayMix: Array(copied.grayMix.prefix(8)),
            lensBuiltin: copied.lensBuiltin,
            lensProfile: copied.lensProfile,
            lensCa: copied.lensCA,
            lensDistortion: copied.lensDistortion,
            lensVignetting: copied.lensVignetting,
            lensManualDistortion: copied.lensManualDistortion,
            defringePurple: copied.defringePurple,
            defringeGreen: copied.defringeGreen,
            defringePurpleLow: copied.defringePurpleLow,
            defringePurpleHigh: copied.defringePurpleHigh,
            defringeGreenLow: copied.defringeGreenLow,
            defringeGreenHigh: copied.defringeGreenHigh,
            lensVignette: copied.lensManualVignette,
            lensVignetteMidpoint: copied.lensVignetteMidpoint,
            vignetteStyle: copied.vignetteStyle,
            vignetteRoundness: copied.vignetteRoundness,
            vignetteHighlights: copied.vignetteHighlights,
            profileAmount: copied.profileAmount,
            blackPoint: copied.blackPoint,
            whitePoint: copied.whitePoint
        )
        if let st = try? editor.applyExtendedBatch(key: key, batch: batch) {
            extended = st
        }
        apply(state: editor.state())
        if let latestCurve {
            curveState = latestCurve
        }
        wbExplicitlyEdited = copied.wbExplicitlyEdited

        // Apply Post-Stage FX (.cube LUT + JPEG Denoise)
        if let lutPath = copied.lutPath {
            if let parsed = try? CubeLUTParser.parse(url: URL(fileURLWithPath: lutPath)) {
                activeCubeLUT = parsed
                activeCubeLUTPath = lutPath
                cubeLUTIntensity = copied.lutIntensity
            } else {
                activeCubeLUT = nil
                activeCubeLUTPath = nil
                cubeLUTIntensity = 1.0
            }
        } else {
            activeCubeLUT = nil
            activeCubeLUTPath = nil
            cubeLUTIntensity = 1.0
        }
        jpegDenoiseEnabled = copied.jpegDenoiseEnabled
        jpegDenoiseStrength = copied.jpegDenoiseStrength
        recompositePreviewFX()

        refreshHistoryAndState(label: "Paste Adjustments")
        saveRecipe(silent: true)
        saveFXSidecar()
        statusBanner = "Pasted adjustments from \(copied.sourceName)"
    }

    func pasteAdjustments(toFilmstripIndex idx: Int) {
        guard filmstrip.indices.contains(idx), let copied = copiedAdjustments else { return }
        if idx == currentFilmstripIndex {
            pasteAdjustments()
            return
        }
        let targetSource = filmstrip[idx].source
        let fm = FileManager.default
        var failures: [String] = []

        // Recipe: merge into the target's .duckdevelop, but never replace one we cannot parse.
        if let sidecarURL = targetSource.recipeSidecarURL,
           let templateRoot = copied.sanitizedRecipeDict,
           templateRoot["recipe"] is [String: Any] {
            do {
                let existingData = fm.fileExists(atPath: sidecarURL.path) ? try Data(contentsOf: sidecarURL) : nil
                let destRoot = try RecipePasteMerger.merge(
                    existingData: existingData,
                    templateRoot: templateRoot,
                    targetName: sidecarURL.lastPathComponent
                )
                let outData = try JSONSerialization.data(withJSONObject: destRoot, options: [.prettyPrinted, .sortedKeys])
                try outData.write(to: sidecarURL, options: .atomic)
                notifyDuckSortEdited(sidecarURL: sidecarURL, removed: false, photoURL: targetSource.activeURL)
            } catch {
                // Skip this target entirely so its recipe and FX stay as they were.
                statusBanner = "Skipped \(targetSource.baseName): \(error.localizedDescription)"
                return
            }
        }

        // FX: merge into the existing .duckdevelop-fx and write it for every RAW/JPEG
        // companion, matching saveFXSidecar. An unreadable FX sidecar is left untouched.
        if let primaryURL = targetSource.activeURL ?? targetSource.rawURL ?? targetSource.jpegURL {
            do {
                var fx = try DevelopFXSidecar.loadThrowing(for: primaryURL) ?? DevelopFXSidecar()
                fx.lutPath = copied.lutPath
                fx.lutIntensity = copied.lutIntensity
                fx.jpegDenoiseEnabled = copied.jpegDenoiseEnabled
                fx.jpegDenoiseStrength = copied.jpegDenoiseStrength
                for u in Set([targetSource.activeURL, targetSource.rawURL, targetSource.jpegURL].compactMap { $0 }) {
                    do {
                        try fx.save(for: u)
                    } catch {
                        failures.append("\(DevelopFXSidecar.sidecarURL(for: u).lastPathComponent): \(error.localizedDescription)")
                    }
                }
            } catch {
                failures.append("\(DevelopFXSidecar.sidecarURL(for: primaryURL).lastPathComponent) could not be read, so effects were not pasted")
            }
        }

        filmstrip[idx].hasEditSidecar = Self.hasEditSidecarOnDisk(for: targetSource)
        if failures.isEmpty {
            statusBanner = "Pasted adjustments to \(targetSource.baseName)"
        } else {
            statusBanner = "Pasted adjustments to \(targetSource.baseName), but: \(failures.joined(separator: "; "))"
        }
    }

    private func loadFilmstripItem(at idx: Int) {
        guard idx >= 0, idx < filmstrip.count else { return }
        // Callers restore bypassed sections before saving the previous photo; never let
        // its snapshots apply to the photo being opened.
        clearPanelBypassState()
        let source = filmstrip[idx].source
        pairedSource = source
        selectedMaskIndex = nil
        selectedMaskComponentIndex = nil
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        isSpacePanning = false
        cachedMaskOverlay = nil
        maskOverlayImage = nil
        maskOverlayBuffer = nil
        cachedMaskProxy = nil
        maskOverlayTask?.cancel()
        repairStrokes.removeAll()
        repairUndoStack.removeAll()
        appliedRepairOps.removeAll()
        repairRedoOps.removeAll()
        repairApplyTask?.cancel()
        repairApplyGen &+= 1
        repairReplayTask?.cancel()
        isApplyingRepair = false
        canUndoRepair = false
        cloneSourcePoint = nil
        loadFXSidecar(for: source)
        let key = source.recipeSidecarURL?.path ?? source.activeURL?.path
        isAutoToneApplied = key.map { autoToneAppliedKeys.contains($0) } ?? false
        loadFlagsAndRating()
        historyEntries = [HistoryEntry(title: "Opened \(source.baseName)", timestamp: Date(), fxSnapshot: currentFXSidecar, domain: .metadata)]
        currentHistoryIndex = 0
        loadActiveSource()
        preloadFilmstripNeighbors(around: idx)
    }

    private func loadFilmstripThumbnails(around centerIndex: Int) {
        thumbnailLoadTask?.cancel()
        guard !filmstrip.isEmpty else { return }
        // Cap prefetch window to 240 tiles around centerIndex (inside the 360-item thumbnailCache)
        // so opening 2,000+ photo shoots never evicts visible tiles or thrashes disk/CPU.
        let order = CenterOutOrder.indices(count: filmstrip.count, center: centerIndex).prefix(240)

        struct ThumbJob: Sendable {
            let idx: Int
            let id: UUID
            let primaryURL: URL
            let fallbackURL: URL?
        }

        var jobs: [ThumbJob] = []
        jobs.reserveCapacity(order.count)
        for idx in order {
            if filmstrip[idx].thumbnail != nil { continue }
            guard let primaryURL = filmstrip[idx].source.jpegURL ?? filmstrip[idx].source.rawURL else { continue }
            if let cached = Self.thumbnailCache.object(forKey: primaryURL.path as NSString) {
                filmstrip[idx].thumbnail = cached
                continue
            }
            let fallbackURL: URL? = (filmstrip[idx].source.jpegURL != nil) ? filmstrip[idx].source.rawURL : nil
            jobs.append(ThumbJob(idx: idx, id: filmstrip[idx].id, primaryURL: primaryURL, fallbackURL: fallbackURL))
        }
        guard !jobs.isEmpty else { return }

        // Bounded concurrency (4 workers) ordered outward from `centerIndex`, committing
        // in batches of up to 10 items so opening large shoots triggers ~10x fewer SwiftUI diffs.
        thumbnailLoadTask = Task.detached(priority: .utility) { [weak self] in
            await withTaskGroup(of: (Int, UUID, String, CGImage)?.self) { group in
                let maxConcurrent = 4
                var inFlight = 0
                var pendingBatch: [(Int, UUID, String, CGImage)] = []
                pendingBatch.reserveCapacity(10)

                func flushBatch() async {
                    guard !pendingBatch.isEmpty else { return }
                    let batch = pendingBatch
                    pendingBatch.removeAll(keepingCapacity: true)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        for (idx, id, path, cg) in batch {
                            let thumb = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                            let approxBytes = max(1, cg.width * cg.height * 4)
                            Self.thumbnailCache.setObject(thumb, forKey: path as NSString, cost: approxBytes)
                            if idx < self.filmstrip.count, self.filmstrip[idx].id == id {
                                self.filmstrip[idx].thumbnail = thumb
                            }
                        }
                    }
                }

                func consumeNext() async {
                    guard let res = await group.next() else { return }
                    inFlight -= 1
                    if let item = res {
                        pendingBatch.append(item)
                        if pendingBatch.count >= 10 {
                            await flushBatch()
                        }
                    }
                }

                for job in jobs {
                    if Task.isCancelled { break }
                    if inFlight >= maxConcurrent {
                        await consumeNext()
                    }
                    inFlight += 1
                    group.addTask {
                        guard !Task.isCancelled,
                              let cg = FilmstripThumbnailLoader.makeThumbnailCG(
                                  primaryURL: job.primaryURL,
                                  fallbackURL: job.fallbackURL,
                                  maxPixel: 140
                              ) else {
                            return nil
                        }
                        return (job.idx, job.id, job.primaryURL.path, cg)
                    }
                }
                while inFlight > 0 {
                    await consumeNext()
                }
                await flushBatch()
            }
        }
    }

    func switchSourceKind(_ kind: PairedPhotoSource.ActiveKind) {
        guard var src = pairedSource, src.active != kind else { return }
        if kind == .raw, src.rawURL == nil { return }
        if kind == .jpeg, src.jpegURL == nil { return }
        src.active = kind
        pairedSource = src
        recordHistory("Switched to \(kind.rawValue)", domain: .metadata)
        loadActiveSource()
    }

    private func loadActiveSource() {
        guard let editor, let activeURL = pairedSource?.activeURL else { return }
        beforeTask?.cancel()
        beforeGen &+= 1
        beforeImage = nil
        beforeBuffer = nil
        shownScopeRevision = 0
        cachedPreviewDepthMap = nil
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
        maskOverlayBuffer = nil
        cachedMaskProxy = nil
        maskOverlayTask?.cancel()
        exifSummaryLine = ""
        activeOversizeProxyInfo = nil
        wbExplicitlyEdited = false
        asShotWBValues = [:]
        isLoading = true
        statusBanner = fxSidecarLoadErrorBanner
        let key = editor.ask()
        currentKey = key
        shownRevision = 0
        let sidecar = pairedSource?.recipeSidecarURL
        let recipePath = sidecar.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.path : nil }
        let hadSavedWB: Bool = {
            guard let rp = recipePath,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: rp)),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rec = root["recipe"] as? [String: Any] else { return false }
            return !(rec["white_balance"] is NSNull) && rec["white_balance"] != nil
        }()

        Task.detached(priority: .userInitiated) {
            let exifLine = Self.extractHeaderEXIFSummary(from: activeURL)
            do {
                let opened: Opened
                var proxyNotice: String? = nil
                var proxyInfo: (origW: Int, origH: Int, proxyW: Int, proxyH: Int)? = nil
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
                    proxyInfo = (proxy.origW, proxy.origH, proxy.proxyW, proxy.proxyH)
                    let mp = Int((Double(proxy.origW) * Double(proxy.origH) / 1_000_000.0).rounded())
                    proxyNotice = "Opened \(proxy.origW)×\(proxy.origH) (\(mp) MP) as \(proxy.proxyW)×\(proxy.proxyH) preview"
                }
                let ext = try? editor.extendedState(key: key)
                let notice = proxyNotice
                let resolvedProxyInfo = proxyInfo
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key else { return }
                    self.activeOversizeProxyInfo = resolvedProxyInfo
                    self.apply(state: opened.state)
                    self.extended = ext
                    var baselineWB: [String: Float] = [:]
                    if let t = self.controls["temperature"]?.value { baselineWB["temperature"] = t }
                    if let ti = self.controls["tint"]?.value { baselineWB["tint"] = ti }
                    self.asShotWBValues = baselineWB
                    self.wbExplicitlyEdited = hadSavedWB
                    if !exifLine.isEmpty {
                        self.exifSummaryLine = exifLine
                    } else if let cam = self.photoInfo?.camera.trimmingCharacters(in: .whitespacesAndNewlines), !cam.isEmpty {
                        self.exifSummaryLine = cam
                    }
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
                    self.regionBuffer = nil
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

    private nonisolated static func extractHeaderEXIFSummary(from url: URL) -> String {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return ""
        }
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        var parts: [String] = []

        if let model = (tiff?[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !model.isEmpty {
            parts.append(model)
        }
        if let focal = (exif?[kCGImagePropertyExifFocalLenIn35mmFilm] as? Double)
            ?? (exif?[kCGImagePropertyExifFocalLength] as? Double),
           focal > 0 {
            let formatted = focal.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0fmm", focal)
                : String(format: "%.1fmm", focal)
            parts.append(formatted)
        }
        if let fnum = exif?[kCGImagePropertyExifFNumber] as? Double, fnum > 0 {
            let formatted = (fnum * 10).truncatingRemainder(dividingBy: 10) == 0
                ? String(format: "f/%.0f", fnum)
                : String(format: "f/%.1f", fnum)
            parts.append(formatted)
        }
        if let expTime = exif?[kCGImagePropertyExifExposureTime] as? Double, expTime > 0 {
            if expTime >= 1.0 {
                parts.append(String(format: "%.1fs", expTime))
            } else {
                let denom = Int((1.0 / expTime).rounded())
                parts.append("1/\(max(1, denom))s")
            }
        }
        if let isos = exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int], let iso = isos.first, iso > 0 {
            parts.append("ISO \(iso)")
        } else if let isoNum = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue, isoNum > 0 {
            parts.append("ISO \(isoNum)")
        }
        return parts.joined(separator: " • ")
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

        // Only use 1:1 View::Region when uncropped, unrotated, and untransformed so coordinates match 100.00% pixel-for-pixel,
        // and never while Repair ops/strokes are active.
        let isUncroppedAndUnrotated: Bool = {
            if let crop = extended?.crop {
                let defaultBox = abs(crop.left) < 0.001 && abs(crop.top) < 0.001
                    && abs(crop.right - 1.0) < 0.001 && abs(crop.bottom - 1.0) < 0.001
                let noRot = abs(crop.straighten) < 0.01 && crop.rotation == 0 && !crop.flipX && !crop.flipY
                if !(defaultBox && noRot) { return false }
            }
            let transformZeroControls = [
                "transform_vertical", "transform_horizontal", "transform_rotate",
                "transform_aspect", "transform_offset_x", "transform_offset_y"
            ]
            for cid in transformZeroControls {
                if let c = controls[cid], abs(c.value) > 0.01 { return false }
            }
            if let sc = controls["transform_scale"], abs(sc.value - 1.0) > 0.001 { return false }
            return true
        }()

        if zoomScale <= 1.2 || !appliedRepairOps.isEmpty || !isUncroppedAndUnrotated || hasRepairStrokes || hasActivePostStageFX {
            if isInRegionView || regionBuffer != nil {
                isInRegionView = false
                regionImage = nil
                regionBuffer = nil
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
            // Debounce slightly longer (120ms) so fast pinch-zooming stays 100% silky on the base GPU texture
            // and only sharpens to 1:1 native pixels once the zoom settles.
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self, !Task.isCancelled, self.zoomScale > 1.2 else { return }
            let visible = availRect.intersection(imgRect)
            guard !visible.isNull, visible.width > 4, visible.height > 4 else { return }
            // Normalize visible rect to [0, 1] in image space with 15% overscan for silky micro-pans
            let nx0 = (visible.minX - imgRect.minX) / max(1, imgRect.width)
            let ny0 = (visible.minY - imgRect.minY) / max(1, imgRect.height)
            let nw = visible.width / max(1, imgRect.width)
            let nh = visible.height / max(1, imgRect.height)
            let padX = nw * 0.15
            let padY = nh * 0.15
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
        if currentFilmstripIndex >= 0 && currentFilmstripIndex < filmstrip.count {
            filmstrip[currentFilmstripIndex].rating = rating
        }
        if let xmp = pairedSource?.xmpSidecarURL {
            writeRatingAndFlag(to: xmp)
        }
        recordHistory(rating == 0 ? "Cleared Star Rating" : "Rated \(rating) ★", domain: .metadata)
    }

    func setFlag(_ newFlag: PhotoFlag) {
        flag = (flag == newFlag) ? .none : newFlag
        if currentFilmstripIndex >= 0 && currentFilmstripIndex < filmstrip.count {
            filmstrip[currentFilmstripIndex].flag = flag
        }
        if let xmp = pairedSource?.xmpSidecarURL {
            writeRatingAndFlag(to: xmp)
        }
        let label = flag == .picked ? "Picked" : (flag == .rejected ? "Rejected" : "Unflagged")
        recordHistory("Flag: \(label)", domain: .metadata)
    }

    /// Writes the current rating and flag to `xmp`, telling DuckSort only after a
    /// successful write and surfacing a failure instead of dropping it.
    private func writeRatingAndFlag(to xmp: URL) {
        do {
            try XMPRatingFlagStore.write(rating: rating, flag: flag, to: xmp)
            notifyDuckSortXMPUpdated(xmpURL: xmp)
        } catch {
            statusBanner = "Could not save rating to \(xmp.lastPathComponent): \(error.localizedDescription)"
        }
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

    func revealInFinder(url: URL? = nil) {
        guard let target = url ?? pairedSource?.activeURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    func revealInDuckSort(url: URL? = nil) {
        if let target = url ?? pairedSource?.activeURL {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.ducksort.duckdevelop.reveal"),
                object: nil,
                userInfo: ["photoPath": target.path],
                deliverImmediately: true
            )
        }
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.localizedName == "DuckSort" ||
            $0.bundleIdentifier == "com.oliver.DuckSort" ||
            $0.executableURL?.lastPathComponent == "DuckSort"
        }) {
            running.unhide()
            if let appURL = running.bundleURL, appURL.pathExtension == "app" {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            } else {
                running.activate()
            }
            return
        }

        let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.oliver.DuckSort")
            ?? URL(fileURLWithPath: "/Applications/DuckSort.app")
        if FileManager.default.fileExists(atPath: appURL.path) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        } else {
            statusBanner = "DuckSort app not found."
        }
    }

    // MARK: - Core Sliders, WB, Presets, Profiles, Curve

    private var isInteractiveDraftActive = false
    private var neighborPreloadTask: Task<Void, Never>?

    /// Switches Rust preview rendering to a fast 1280px interactive draft while dragging sliders
    /// (2.6× fewer pixels -> silky 60fps response), and snaps back to crisp 2048px immediately on release.
    private func updateInteractiveRenderQuality(held: Bool) {
        guard let editor, !isInRegionView else { return }
        if held {
            if !isInteractiveDraftActive {
                isInteractiveDraftActive = true
                editor.setView(maxEdge: 1280)
            }
        } else if isInteractiveDraftActive {
            isInteractiveDraftActive = false
            scopeThrottleBox?.resetThrottle()
            editor.setView(maxEdge: 2048)
        }
    }

    /// Quietly warms the OS file buffer cache for the previous & next photos in the filmstrip
    /// so arrow-key culling (← / →) reads RAW files from RAM instead of hitting disk.
    private func preloadFilmstripNeighbors(around idx: Int) {
        neighborPreloadTask?.cancel()
        var urls: [URL] = []
        for offset in [1, -1, 2] {
            let n = idx + offset
            guard n >= 0, n < filmstrip.count else { continue }
            if let u = filmstrip[n].source.activeURL {
                urls.append(u)
            }
            if let sidecar = filmstrip[n].source.recipeSidecarURL {
                urls.append(sidecar)
            }
        }
        guard !urls.isEmpty else { return }
        neighborPreloadTask = Task.detached(priority: .utility) {
            // Brief 150ms head start so the active photo's RAW decode gets full I/O priority first
            try? await Task.sleep(nanoseconds: 150_000_000)
            for url in urls {
                guard !Task.isCancelled else { return }
                if let fd = try? FileHandle(forReadingFrom: url) {
                    var rad = radvisory(ra_offset: 0, ra_count: 64 * 1024 * 1024)
                    _ = fcntl(fd.fileDescriptor, F_RDADVISE, &rad)
                    try? fd.close()
                }
            }
        }
    }

    func setControl(id: String, value: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if isAutoToneApplied {
            clearAutoToneBadge()
        }
        updateInteractiveRenderQuality(held: held)
        if let updated = try? editor.setParameter(key: key, name: id, value: value, held: held) {
            controls[updated.id] = updated
            if Self.isGeometryControl(id) {
                invalidateDepthCaches()
            }
            if !held {
                refreshHistoryAndState(label: "\(updated.label): \(updated.text)")
            }
        }
    }

    func resetControl(id: String) {
        guard let editor, let key = currentKey else { return }
        if let updated = try? editor.resetParameter(key: key, name: id) {
            controls[updated.id] = updated
            if Self.isGeometryControl(id) {
                invalidateDepthCaches()
            }
            refreshHistoryAndState(label: "Reset \(updated.label)")
        }
    }

    private func clearAutoToneBadge() {
        isAutoToneApplied = false
        preAutoToneValues.removeAll()
        if let k = currentAutoToneKey { autoToneAppliedKeys.remove(k) }
    }

    func toggleAutoTone() {
        guard let editor, let key = currentKey else { return }
        if isAutoToneApplied {
            // Turn Auto Tone OFF by restoring the exact control values captured right before Auto Tone
            let saved = preAutoToneValues
            clearAutoToneBadge()
            if !saved.isEmpty {
                let toRestore = saved.filter { id, prevVal in
                    guard let cur = controls[id] else { return false }
                    return abs(cur.value - prevVal) > 1e-4
                }
                var changed = false
                for (idx, pair) in toRestore.enumerated() {
                    let isLast = (idx == toRestore.count - 1)
                    if let updated = try? editor.setParameter(key: key, name: pair.key, value: pair.value, held: !isLast) {
                        controls[updated.id] = updated
                        changed = true
                    }
                }
                if changed {
                    history = editor.history()
                    recordHistory("Auto Tone Off", domain: .engine(steps: 1))
                    scheduleAutoSave()
                    statusBanner = "Auto Enhance off"
                }
            } else if let st = try? editor.undo(key: key) {
                apply(state: st)
                recordHistory("Auto Tone Off", domain: .metadata)
                scheduleAutoSave()
                statusBanner = "Auto Enhance off"
            }
            return
        }
        applyAutoTone()
    }

    func applyAutoTone() {
        guard !isAutoBusy, let editor, let key = currentKey else { return }
        let before = controls.mapValues(\.value)
        isAutoBusy = true
        Task.detached(priority: .userInitiated) {
            let st = try? editor.autoTone(key: key)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isAutoBusy = false
                guard self.currentKey == key, let st else { return }
                self.apply(state: st)
                self.preAutoToneValues = before
                self.isAutoToneApplied = true
                if let k = self.currentAutoToneKey { self.autoToneAppliedKeys.insert(k) }
                self.recordHistory("Auto Tone")
                self.scheduleAutoSave()
            }
        }
    }

    func applyAutoWB() {
        guard !isAutoBusy, let editor, let key = currentKey else { return }
        isAutoBusy = true
        Task.detached(priority: .userInitiated) {
            let st = try? editor.autoWhiteBalance(key: key)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isAutoBusy = false
                guard self.currentKey == key, let st else { return }
                self.wbExplicitlyEdited = true
                self.apply(state: st)
                self.recordHistory("Auto White Balance")
            }
        }
    }

    func applyWBPreset(_ name: String) {
        guard let editor, let key = currentKey else { return }
        if let st = try? editor.applyWbPreset(key: key, preset: name) {
            apply(state: st)
            if name == "As Shot" {
                wbExplicitlyEdited = false
                if let t = controls["temperature"]?.value { asShotWBValues["temperature"] = t }
                if let ti = controls["tint"]?.value { asShotWBValues["tint"] = ti }
            } else {
                wbExplicitlyEdited = true
            }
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
        if on && isAIUpscale {
            statusBanner = "Turned off AI Upscale (not available in HDR mode)"
        }
        if let st = try? editor.setHdr(key: key, enabled: on) {
            apply(state: st)
            recordHistory(on ? "HDR On" : "HDR Off")
        }
    }

    func setAIDenoise(_ on: Bool) {
        guard let editor, let key = currentKey else { return }
        if on && isAIUpscale {
            statusBanner = "Turned off AI Upscale (mutually exclusive with AI Denoise)"
        }
        if let st = try? editor.setAiDenoise(key: key, enabled: on) {
            apply(state: st)
            recordHistory(on ? "AI Denoise On" : "AI Denoise Off")
        }
    }

    func setAIUpscale(_ on: Bool) {
        guard let editor, let key = currentKey else { return }
        if on && isAIDenoise {
            statusBanner = "Turned off AI Denoise (mutually exclusive with AI Upscale)"
        }
        if let st = try? editor.setAiUpscale(key: key, enabled: on) {
            apply(state: st)
            recordHistory(on ? "AI Upscale 2× On" : "AI Upscale 2× Off")
        }
    }

    func exportCubeLUTPanel(gridSize: UInt32 = 33) {
        guard !isAutoBusy, let editor, let key = currentKey else { return }
        let panel = NSSavePanel()
        panel.title = "Export 3D LUT (.cube)"
        panel.nameFieldStringValue = "\(pairedSource?.baseName ?? "DuckDevelop-Grade").cube"
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        let title = dest.deletingPathExtension().lastPathComponent
        isAutoBusy = true
        statusBanner = "Exporting \(dest.lastPathComponent)..."
        Task.detached(priority: .userInitiated) {
            do {
                try editor.exportCubeLut(key: key, path: dest.path, size: gridSize, title: title)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isAutoBusy = false
                    self.statusBanner = "Exported \(dest.lastPathComponent) (\(gridSize)³)"
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isAutoBusy = false
                    self.statusBanner = "LUT export failed: \(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Per-Mask Color Grading & Point Tone Curve

    func setMaskGradingWheel(maskIndex: UInt32, region: UInt8, hue: Float, saturation: Float, luminance: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        updateInteractiveRenderQuality(held: held)
        if let ext = try? editor.setMaskGradingWheel(key: key, maskIndex: maskIndex, region: region, hue: hue, saturation: saturation, luminance: luminance, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Mask Color Grading") }
        }
    }

    func setMaskGradingBlendBalance(maskIndex: UInt32, blending: Float, balance: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        updateInteractiveRenderQuality(held: held)
        if let ext = try? editor.setMaskGradingBlendBalance(key: key, maskIndex: maskIndex, blending: blending, balance: balance, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Mask Grading Blend") }
        }
    }

    func insertMaskCurvePoint(maskIndex: UInt32, x: Float, y: Float) -> UInt32? {
        guard let editor, let key = currentKey else { return nil }
        if let res = try? editor.maskCurveInsert(key: key, maskIndex: maskIndex, x: x, y: y) {
            extended = res.state
            return res.index
        }
        return nil
    }

    func moveMaskCurvePoint(maskIndex: UInt32, index: UInt32, x: Float, y: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        updateInteractiveRenderQuality(held: held)
        if let ext = try? editor.maskCurveMove(key: key, maskIndex: maskIndex, index: index, x: x, y: y, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Mask Tone Curve") }
        }
    }

    func removeMaskCurvePoint(maskIndex: UInt32, index: UInt32) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.maskCurveRemove(key: key, maskIndex: maskIndex, index: index) {
            extended = ext
            refreshHistoryAndState(label: "Remove Mask Curve Point")
        }
    }

    func resetMaskCurve(maskIndex: UInt32) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.maskCurveReset(key: key, maskIndex: maskIndex) {
            extended = ext
            refreshHistoryAndState(label: "Reset Mask Tone Curve")
        }
    }

    func resetAll() {
        guard let editor, let key = currentKey else { return }
        repairStrokes.removeAll()
        repairUndoStack.removeAll()
        appliedRepairOps.removeAll()
        repairRedoOps.removeAll()
        canUndoRepair = false
        cloneSourcePoint = nil
        regionImage = nil
        regionBuffer = nil
        regionRectNormalized = nil
        // Also reset all DuckDevelop post-stage FX (Depth Studio, LUT, JPEG Denoise, Skin Retouch)
        fxTask?.cancel()
        invalidateDepthCaches()
        retouchFXTask?.cancel()
        depthFX = DepthEffectsFX()
        isDepthFocusPickerActive = false
        isDepthRangePreviewActive = false
        isGuidedPerspectiveActive = false
        perspectiveGuides = []
        isSkinRetouchActive = false
        showSkinRetouchMask = false
        isComparingSkinRetouch = false
        skinRetouchStrokes = []
        cachedRetouchFXCG = nil
        cachedRetouchFXRGBA = nil
        activeCubeLUT = nil
        activeCubeLUTPath = nil
        cubeLUTIntensity = 1.0
        jpegDenoiseEnabled = false
        cachedJPEGDenoisedCG = nil
        cachedJPEGDenoisedRGBA = nil
        // Reset All Edits is the one explicit action allowed to remove an FX sidecar,
        // including one that failed to load.
        if let src = pairedSource {
            for u in [src.activeURL, src.rawURL, src.jpegURL].compactMap({ $0 }) {
                fxSidecarLoadFailures.clear(photoURL: u)
            }
        }
        fxSidecarLoadErrorBanner = nil
        saveFXSidecar()
        recompositePreviewFX()
        disabledPanels.removeAll()
        panelControlSnapshots.removeAll()
        panelExtSnapshots.removeAll()
        panelBypassSnapshots.removeAll()
        if let st = try? editor.resetAll(key: key) {
            wbExplicitlyEdited = false
            apply(state: st)
            if let t = controls["temperature"]?.value { asShotWBValues["temperature"] = t }
            if let ti = controls["tint"]?.value { asShotWBValues["tint"] = ti }
            refreshExtended()
            clearAutoToneBadge()
            pendingResetSidecarDeletion = true
            isCurrentPhotoResetToClean = true
            // Remove .duckdevelop and .duckdevelop-fx on disk immediately and sync DuckSort badge
            if let dest = pairedSource?.recipeSidecarURL,
               FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
                notifyDuckSortEdited(sidecarURL: dest, removed: true)
            } else if let dest = pairedSource?.recipeSidecarURL {
                notifyDuckSortEdited(sidecarURL: dest, removed: true)
            }
            refreshCurrentFilmstripSidecarBadge()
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

    func handleTabTransition(from oldTab: DevelopInspectorTab, to newTab: DevelopInspectorTab) {
        guard oldTab != newTab else { return }
        showInspector = true
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        isSpacePanning = false
        if oldTab == .crop, let box = draftCrop, let editor, let key = currentKey {
            let start = preCropSnapshot
            draftCrop = nil
            preCropSnapshot = nil
            let cropChanged = start.map {
                abs(box.l - $0.l) > 1e-4 || abs(box.t - $0.t) > 1e-4
                || abs(box.r - $0.r) > 1e-4 || abs(box.b - $0.b) > 1e-4
            } ?? true
            if cropChanged,
               let ext = try? editor.setCrop(key: key, left: box.l, top: box.t, right: box.r, bottom: box.b, held: false) {
                extended = ext
                invalidateDepthCaches()
                recordHistory("Crop")
            }
        }
        if newTab == .crop {
            previousTab = oldTab
            let cur = extended?.crop
            let box = (l: cur?.left ?? 0, t: cur?.top ?? 0, r: cur?.right ?? 1, b: cur?.bottom ?? 1)
            preCropSnapshot = box
            draftCrop = box
            if let editor, let key = currentKey, (box.l > 0.001 || box.t > 0.001 || box.r < 0.999 || box.b < 0.999) {
                _ = try? editor.setCrop(key: key, left: 0, top: 0, right: 1, bottom: 1, held: true)
            }
        }
        if newTab == .masks { refreshModelStatuses() }
    }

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
                invalidateDepthCaches()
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
            invalidateDepthCaches()
            if !held { refreshHistoryAndState(label: "Crop") }
        }
    }

    func setStraighten(_ angle: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setStraighten(key: key, angle: angle, held: held) {
            extended = ext
            invalidateDepthCaches()
            if !held { refreshHistoryAndState(label: String(format: "Straighten %.1f°", angle)) }
        }
    }

    func autoStraighten() {
        guard !isAutoBusy, let editor, let key = currentKey, let rgba = latestFrameRGBA else { return }
        let w = latestFrameWidth
        let h = latestFrameHeight
        isAutoBusy = true
        Task.detached(priority: .userInitiated) {
            let ext = try? editor.autoStraightenFrame(key: key, rgba: rgba, width: w, height: h)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isAutoBusy = false
                guard self.currentKey == key, let ext else { return }
                self.extended = ext
                self.invalidateDepthCaches()
                self.refreshHistoryAndState(label: String(format: "Auto Straighten (%.1f°)", ext.crop.straighten))
            }
        }
    }

    func rotate90(clockwise: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.rotate90(key: key, clockwise: clockwise) {
            extended = ext
            invalidateDepthCaches()
            refreshHistoryAndState(label: clockwise ? "Rotate 90° CW" : "Rotate 90° CCW")
        }
    }

    func flipAxis(horizontal: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.flipAxis(key: key, horizontal: horizontal) {
            extended = ext
            invalidateDepthCaches()
            refreshHistoryAndState(label: horizontal ? "Flip Horizontal" : "Flip Vertical")
        }
    }

    func setConstrainCrop(_ on: Bool) {
        guard let editor, let key = currentKey else { return }
        if let ext = try? editor.setConstrainCrop(key: key, on: on) {
            extended = ext
            invalidateDepthCaches()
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
            invalidateDepthCaches()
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
        isDraggingMaskHandle = held
        if let ext = try? editor.updateMaskGeometry(key: key, index: index, x0: x0, y0: y0, x1: x1, y1: y1, feather: feather, angle: angle, held: held) {
            extended = ext
            if !held {
                refreshMaskOverlayIfNeeded()
                refreshHistoryAndState(label: "Adjusted Mask")
            }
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
            beforeTask?.cancel()
            beforeGen &+= 1
            beforeImage = nil
            beforeBuffer = nil
            return
        }
        if beforeBuffer == nil && beforeImage == nil {
            refreshBeforeImage()
        }
    }

    func refreshBeforeImage() {
        guard let editor, let key = currentKey else { return }
        let json = customBeforeRecipeJSON
        beforeTask?.cancel()
        beforeGen &+= 1
        let gen = beforeGen
        beforeTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard !Task.isCancelled,
                  let frame = try? editor.renderBeforeFrame(key: key, maxEdge: 1600, beforeJson: json),
                  !Task.isCancelled else { return }
            let img = Self.makeNSImage(from: frame)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.beforeGen == gen, self.currentKey == key, !Task.isCancelled else { return }
                self.beforeImage = img
                self.beforeBuffer = PreviewPixelBuffer(
                    width: Int(frame.width),
                    height: Int(frame.height),
                    rgba: frame.rgba,
                    revision: self.allocateTextureRevision()
                )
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
            if let mask = ext.masks.first(where: { $0.index == colorRangePendingMaskIndex }) {
                selectedMaskIndex = mask.index
                selectedMaskComponentIndex = mask.components.last?.index
            } else if let mask = ext.masks.last {
                selectedMaskIndex = mask.index
                selectedMaskComponentIndex = mask.components.last?.index
            }
            showMaskOverlay = true
            refreshHistoryAndState(label: colorRangePendingMaskIndex == UInt32.max ? "Added Color Range Mask" : "\(colorRangePendingOp) Color Range to Mask")
        }
    }

    func updateColorRangeAmount(maskIndex: UInt32, compIndex: UInt32, amount: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        isDraggingMaskHandle = held
        if let ext = try? editor.updateColorRangeAmount(
            key: key,
            maskIndex: maskIndex,
            compIndex: compIndex,
            amount: amount,
            held: held
        ) {
            extended = ext
            if !held {
                refreshMaskOverlayIfNeeded()
                refreshHistoryAndState(label: "Color Range Refine")
            }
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
        isDraggingMaskHandle = held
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
            if !held {
                refreshMaskOverlayIfNeeded()
                refreshHistoryAndState(label: "Luminance Range")
            }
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

    func maskImagePointsToView(_ pointsXy: [Float]) -> [Float] {
        guard let editor, let key = currentKey else { return pointsXy }
        return (try? editor.maskImagePointsToView(key: key, pointsXy: pointsXy)) ?? pointsXy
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
            if maskOverlayBuffer != nil { maskOverlayBuffer = nil }
            return
        }

        let rev = maskOverlayRevision
        let style = maskOverlayStyle
        let needsCPUFallback = (previewBuffer == nil)
        // Fast 1024px draft mask weights (~9× fewer pixels) while dragging gradient/range handles,
        // snapping immediately to crisp 3072px on mouse release!
        let targetMaxEdge: UInt32 = isDraggingMaskHandle ? 1024 : 3072

        if let cached = cachedMaskOverlay,
           cached.key == key,
           cached.maskIndex == maskIdx,
           cached.rev == rev,
           cached.maxEdge >= targetMaxEdge {
            maskOverlayBuffer = MaskOverlayBuffer(
                width: Int(cached.overlay.width),
                height: Int(cached.overlay.height),
                alpha: cached.overlay.alpha,
                styleCode: style.metalStyleCode,
                revision: allocateTextureRevision()
            )
            if needsCPUFallback {
                let alpha = cached.overlay.alpha
                let w = Int(cached.overlay.width)
                let h = Int(cached.overlay.height)
                maskOverlayTask?.cancel()
                maskOverlayTask = Task.detached(priority: .userInitiated) { [weak self] in
                    let cpuImg = Self.makeMaskOverlayImage(alpha: alpha, width: w, height: h, style: style)
                    guard !Task.isCancelled else { return }
                    await MainActor.run { [weak self] in
                        guard let self,
                              self.currentKey == key,
                              self.selectedMaskIndex == maskIdx,
                              self.maskOverlayRevision == rev,
                              self.maskOverlayStyle == style,
                              self.previewBuffer == nil else { return }
                        self.maskOverlayImage = cpuImg
                    }
                }
            } else {
                maskOverlayImage = nil
            }
            return
        }

        maskOverlayTask?.cancel()
        maskOverlayTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let overlay = try? editor.maskOverlayWeights(key: key, maskIndex: maskIdx, maxEdge: targetMaxEdge) else {
                await MainActor.run { [weak self] in
                    guard let self, self.currentKey == key, self.selectedMaskIndex == maskIdx, self.maskOverlayRevision == rev else { return }
                    self.maskOverlayImage = nil
                    self.maskOverlayBuffer = nil
                }
                return
            }
            if Task.isCancelled { return }
            let cpuImg: NSImage? = needsCPUFallback ? Self.makeMaskOverlayImage(
                alpha: overlay.alpha,
                width: Int(overlay.width),
                height: Int(overlay.height),
                style: style
            ) : nil
            await MainActor.run { [weak self] in
                guard let self,
                      self.currentKey == key,
                      self.selectedMaskIndex == maskIdx,
                      self.maskOverlayRevision == rev else { return }
                self.cachedMaskOverlay = (key: key, maskIndex: maskIdx, rev: rev, maxEdge: targetMaxEdge, overlay: overlay)
                if self.activeTab == .masks && self.showMaskOverlay && !self.isEditingMaskSlider {
                    let curStyle = self.maskOverlayStyle
                    self.maskOverlayBuffer = MaskOverlayBuffer(
                        width: Int(overlay.width),
                        height: Int(overlay.height),
                        alpha: overlay.alpha,
                        styleCode: curStyle.metalStyleCode,
                        revision: self.allocateTextureRevision()
                    )
                    if self.previewBuffer == nil {
                        if curStyle == style, let cpuImg {
                            self.maskOverlayImage = cpuImg
                        } else {
                            let alpha = overlay.alpha
                            let w = Int(overlay.width)
                            let h = Int(overlay.height)
                            self.maskOverlayTask = Task.detached(priority: .userInitiated) { [weak self] in
                                let rebuilt = Self.makeMaskOverlayImage(alpha: alpha, width: w, height: h, style: curStyle)
                                guard !Task.isCancelled else { return }
                                await MainActor.run { [weak self] in
                                    guard let self,
                                          self.currentKey == key,
                                          self.selectedMaskIndex == maskIdx,
                                          self.maskOverlayRevision == rev,
                                          self.maskOverlayStyle == curStyle,
                                          self.previewBuffer == nil else { return }
                                    self.maskOverlayImage = rebuilt
                                }
                            }
                        }
                    } else {
                        self.maskOverlayImage = nil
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
                // Vibrant Photomator-style Ruby Red: rgb(255, 28, 28) at 72% peak alpha (184/255)
                // with a subtle gamma lift so fine translucent hair strands glow clearly.
                var alphaLUT = [Int](repeating: 0, count: 256)
                for v in 1...255 {
                    let lifted = pow(Double(v) / 255.0, 0.85)
                    alphaLUT[v] = min(255, max(1, Int((lifted * 184.0).rounded())))
                }
                rgba.withUnsafeMutableBufferPointer { dstBuf in
                    alphaLUT.withUnsafeBufferPointer { lutBuf in
                        guard let dPtr = dstBuf.baseAddress, let lut = lutBuf.baseAddress else { return }
                        DispatchQueue.concurrentPerform(iterations: height) { y in
                            let row = y * width
                            for x in 0..<width {
                                let i = row + x
                                let rawA = Int(ptr[i])
                                guard rawA > 0 else { continue }
                                let a = lut[rawA]
                                let o = i * 4
                                dPtr[o] = UInt8(a)
                                dPtr[o + 1] = UInt8((a * 28) / 255)
                                dPtr[o + 2] = UInt8((a * 28) / 255)
                                dPtr[o + 3] = UInt8(a)
                            }
                        }
                    }
                }
            case .green:
                rgba.withUnsafeMutableBufferPointer { dstBuf in
                    guard let dPtr = dstBuf.baseAddress else { return }
                    nonisolated(unsafe) let sSafe = ptr
                    nonisolated(unsafe) let dSafe = dPtr
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        let row = y * width
                        for x in 0..<width {
                            let i = row + x
                            let rawA = Int(sSafe[i])
                            guard rawA > 0 else { continue }
                            let a = (rawA * 140) / 255
                            let o = i * 4
                            dSafe[o] = UInt8((a * 38) / 255)
                            dSafe[o + 1] = UInt8((a * 214) / 255)
                            dSafe[o + 2] = UInt8((a * 96) / 255)
                            dSafe[o + 3] = UInt8(a)
                        }
                    }
                }
            case .white:
                rgba.withUnsafeMutableBufferPointer { dstBuf in
                    guard let dPtr = dstBuf.baseAddress else { return }
                    nonisolated(unsafe) let sSafe = ptr
                    nonisolated(unsafe) let dSafe = dPtr
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        let row = y * width
                        for x in 0..<width {
                            let i = row + x
                            let rawA = Int(sSafe[i])
                            guard rawA > 0 else { continue }
                            let a = UInt8((rawA * 166) / 255)
                            let o = i * 4
                            dSafe[o] = a
                            dSafe[o + 1] = a
                            dSafe[o + 2] = a
                            dSafe[o + 3] = a
                        }
                    }
                }
            case .bw:
                rgba.withUnsafeMutableBufferPointer { dstBuf in
                    guard let dPtr = dstBuf.baseAddress else { return }
                    nonisolated(unsafe) let sSafe = ptr
                    nonisolated(unsafe) let dSafe = dPtr
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        let row = y * width
                        for x in 0..<width {
                            let i = row + x
                            let v = sSafe[i]
                            let o = i * 4
                            dSafe[o] = v
                            dSafe[o + 1] = v
                            dSafe[o + 2] = v
                            dSafe[o + 3] = 255
                        }
                    }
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
        isDraggingMaskHandle = held
        if let ext = try? editor.updateComponentGeometry(key: key, maskIndex: maskIndex, compIndex: compIndex, x0: x0, y0: y0, x1: x1, y1: y1, feather: feather, angle: angle, held: held) {
            extended = ext
            if !held {
                refreshMaskOverlayIfNeeded()
                refreshHistoryAndState(label: "Adjusted Mask")
            }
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
            reindexMaskMetadataAfterRemovingComponent(maskIndex: maskIndex, removedCompIndex: compIndex)
            extended = ext
            revalidateMaskSelection()
            syncRefineSlidersForSelection()
            refreshHistoryAndState(label: "Removed Mask Component")
        }
    }

    private func reindexMaskMetadataAfterRemovingMask(removedIndex: UInt32) {
        func shiftDict<V>(_ dict: [MaskComponentKey: V]) -> [MaskComponentKey: V] {
            var out: [MaskComponentKey: V] = [:]
            for (k, v) in dict {
                if k.maskIndex == removedIndex { continue }
                let newM = k.maskIndex > removedIndex ? k.maskIndex - 1 : k.maskIndex
                out[MaskComponentKey(maskIndex: newM, compIndex: k.compIndex)] = v
            }
            return out
        }
        samPointsByComponent = shiftDict(samPointsByComponent)
        portraitPartsByComponent = shiftDict(portraitPartsByComponent)
        refineParamsByComponent = shiftDict(refineParamsByComponent)
        baseBitmapByComponent = shiftDict(baseBitmapByComponent)
    }

    private func reindexMaskMetadataAfterRemovingComponent(maskIndex: UInt32, removedCompIndex: UInt32) {
        func shiftDict<V>(_ dict: [MaskComponentKey: V]) -> [MaskComponentKey: V] {
            var out: [MaskComponentKey: V] = [:]
            for (k, v) in dict {
                if k.maskIndex == maskIndex {
                    if k.compIndex == removedCompIndex { continue }
                    let newC = k.compIndex > removedCompIndex ? k.compIndex - 1 : k.compIndex
                    out[MaskComponentKey(maskIndex: k.maskIndex, compIndex: newC)] = v
                } else {
                    out[k] = v
                }
            }
            return out
        }
        samPointsByComponent = shiftDict(samPointsByComponent)
        portraitPartsByComponent = shiftDict(portraitPartsByComponent)
        refineParamsByComponent = shiftDict(refineParamsByComponent)
        baseBitmapByComponent = shiftDict(baseBitmapByComponent)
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
        updateInteractiveRenderQuality(held: held)
        if let ext = try? editor.setCurveSaturation(key: key, value: value, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Refine Saturation") }
        }
    }

    func setHSL(channel: UInt8, component: UInt8, value: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        updateInteractiveRenderQuality(held: held)
        if let ext = try? editor.setHsl(key: key, channel: channel, component: component, value: value, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Color Mixer") }
        }
    }

    func setGradingWheel(region: UInt8, hue: Float, saturation: Float, luminance: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        updateInteractiveRenderQuality(held: held)
        if let ext = try? editor.setGradingWheel(key: key, region: region, hue: hue, saturation: saturation, luminance: luminance, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Color Grading") }
        }
    }

    func setGradingBlendBalance(blending: Float, balance: Float, held: Bool) {
        guard let editor, let key = currentKey else { return }
        updateInteractiveRenderQuality(held: held)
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
        updateInteractiveRenderQuality(held: held)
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
        updateInteractiveRenderQuality(held: held)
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
        updateInteractiveRenderQuality(held: held)
        if let ext = try? editor.updateMaskAdjust(key: key, index: index, adjust: adjust, held: held) {
            extended = ext
            if !held { refreshHistoryAndState(label: "Adjusted Mask") }
        }
    }

    func resetMaskAdjust(index: UInt32) {
        guard let editor, let key = currentKey else { return }
        isEditingMaskSlider = false
        if let ext = try? editor.resetMaskAdjustments(key: key, index: index) {
            extended = ext
            refreshHistoryAndState(label: "Reset Mask Adjustments")
        }
    }

    func removeMask(index: UInt32) {
        guard let editor, let key = currentKey else { return }
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        if let ext = try? editor.removeMask(key: key, index: index) {
            reindexMaskMetadataAfterRemovingMask(removedIndex: index)
            extended = ext
            revalidateMaskSelection()
            syncRefineSlidersForSelection()
            refreshHistoryAndState(label: "Removed Mask")
        }
    }

    func clearMasks() {
        guard let editor, let key = currentKey else { return }
        isEditingMaskSlider = false
        isColorRangePickerActive = false
        cancelObjectSelectMask()
        samPointsByComponent.removeAll()
        portraitPartsByComponent.removeAll()
        refineParamsByComponent.removeAll()
        baseBitmapByComponent.removeAll()
        cachedMaskOverlay = nil
        maskOverlayImage = nil
        maskOverlayBuffer = nil
        cachedMaskProxy = nil
        maskOverlayTask?.cancel()
        if let ext = try? editor.clearMasks(key: key) {
            extended = ext
            selectedMaskIndex = nil
            selectedMaskComponentIndex = nil
            refreshHistoryAndState(label: "Cleared All Masks")
        }
    }

    // MARK: - Undo / Redo / Save / Export

    var canStepUndo: Bool {
        (history?.canUndo ?? false) || currentHistoryIndex > 0
    }

    var canStepRedo: Bool {
        (history?.canRedo ?? false) || currentHistoryIndex < historyEntries.count - 1
    }

    private func restoreFXSnapshot(_ fx: DevelopFXSidecar?) {
        guard let fx else { return }
        if activeCubeLUTPath != fx.lutPath {
            activeCubeLUTPath = fx.lutPath
            if let path = fx.lutPath, FileManager.default.fileExists(atPath: path) {
                activeCubeLUT = try? CubeLUTParser.parse(url: URL(fileURLWithPath: path))
            } else {
                activeCubeLUT = nil
            }
        }
        cubeLUTIntensity = fx.lutIntensity
        jpegDenoiseEnabled = fx.jpegDenoiseEnabled
        jpegDenoiseStrength = fx.jpegDenoiseStrength
        let nextSkin = fx.skinRetouchStrokes ?? []
        let retouchChanged = (skinRetouchStrokes != nextSkin)
        skinRetouchStrokes = nextSkin
        if retouchChanged {
            scheduleRetouchFXRender()
        }
        let nextDepth = fx.depthEffects ?? DepthEffectsFX()
        let depthChanged = (depthFX != nextDepth)
        depthFX = nextDepth
        if !depthFX.isActive {
            depthEffectsTask?.cancel()
            cachedDepthEffectsCG = nil
            cachedDepthEffectsRGBA = nil
            recompositePreviewFX()
        } else if depthChanged {
            scheduleDepthEffectsRender(held: false)
        } else {
            recompositePreviewFX()
        }
        saveFXSidecar()
    }

    func undo() {
        guard let editor, let key = currentKey else { return }
        guard currentHistoryIndex > 0, historyEntries.indices.contains(currentHistoryIndex) else {
            // Fallback if Rust engine has undo entries outside Swift's history list
            if let st = try? editor.undo(key: key) {
                pendingResetSidecarDeletion = false
                apply(state: st)
                refreshExtended()
                revalidateMaskSelection()
                history = editor.history()
            }
            return
        }
        let steppedEntry = historyEntries[currentHistoryIndex]
        switch steppedEntry.domain {
        case .engine(let steps):
            for _ in 0..<max(1, steps) {
                if let st = try? editor.undo(key: key) {
                    pendingResetSidecarDeletion = false
                    apply(state: st)
                }
            }
            refreshExtended()
            revalidateMaskSelection()
        case .repair:
            let prevImg = repairUndoStack.popLast()
            if let poppedOp = appliedRepairOps.popLast() {
                repairRedoOps.append(poppedOp)
            }
            canUndoRepair = !appliedRepairOps.isEmpty || !repairUndoStack.isEmpty
            saveFXSidecar()
            if let prevImg {
                previewImage = prevImg
                previewBuffer = nil
            } else {
                replayPersistedRepairsOnPreview()
            }
        case .fx, .metadata:
            break
        }
        currentHistoryIndex -= 1
        if steppedEntry.domain == .fx {
            restoreFXSnapshot(historyEntries[currentHistoryIndex].fxSnapshot)
        }
        history = editor.history()
    }

    func redo() {
        guard let editor, let key = currentKey else { return }
        guard currentHistoryIndex < historyEntries.count - 1 else {
            if let st = try? editor.redo(key: key) {
                apply(state: st)
                refreshExtended()
                revalidateMaskSelection()
                history = editor.history()
            }
            return
        }
        currentHistoryIndex += 1
        let steppedEntry = historyEntries[currentHistoryIndex]
        switch steppedEntry.domain {
        case .engine(let steps):
            for _ in 0..<max(1, steps) {
                if let st = try? editor.redo(key: key) {
                    apply(state: st)
                }
            }
            refreshExtended()
            revalidateMaskSelection()
        case .repair:
            if let redoOp = repairRedoOps.popLast() {
                if let curImg = previewImage {
                    repairUndoStack.append(curImg)
                }
                appliedRepairOps.append(redoOp)
                canUndoRepair = !appliedRepairOps.isEmpty || !repairUndoStack.isEmpty
                saveFXSidecar()
                replayPersistedRepairsOnPreview()
            }
        case .fx:
            restoreFXSnapshot(steppedEntry.fxSnapshot)
        case .metadata:
            break
        }
        history = editor.history()
    }

    func jumpToHistoryIndex(_ targetIndex: Int) {
        guard historyEntries.indices.contains(targetIndex),
              targetIndex != currentHistoryIndex else { return }
        let delta = targetIndex - currentHistoryIndex
        if delta < 0 {
            for _ in 0..<(-delta) { undo() }
        } else {
            for _ in 0..<delta { redo() }
        }
    }

    func saveRecipe(silent: Bool = false) {
        guard let editor, let key = currentKey, let dest = pairedSource?.recipeSidecarURL else { return }
        if !disabledPanels.isEmpty {
            // A bypassed section holds zeroed values in the engine; saving now would
            // overwrite the photographer's real settings. Autosave waits until the
            // section is back on; an explicit save turns bypassed sections back on first.
            if silent { return }
            restoreAllBypassedPanels()
        }
        if pendingResetSidecarDeletion {
            pendingResetSidecarDeletion = false
            if silent {
                let fx = currentFXSidecar
                let src = pairedSource
                let fxTargets = allowedFXSidecarURLs(for: src)
                let photoURL = src?.activeURL
                let filmstripIdx = currentFilmstripIndex
                Task.detached(priority: .utility) {
                    var errorBanner: String?
                    var removed = false
                    if FileManager.default.fileExists(atPath: dest.path) {
                        do {
                            try FileManager.default.removeItem(at: dest)
                            removed = true
                        } catch {
                            errorBanner = "Could not remove \(dest.lastPathComponent): \(error.localizedDescription)"
                        }
                    }
                    if errorBanner == nil {
                        for u in fxTargets {
                            do {
                                try fx.save(for: u)
                            } catch {
                                if errorBanner == nil {
                                    let name = DevelopFXSidecar.sidecarURL(for: u).lastPathComponent
                                    errorBanner = "Could not save \(name): \(error.localizedDescription)"
                                }
                            }
                        }
                    }
                    let hasSidecar = src.map { Self.hasEditSidecarOnDisk(for: $0) }
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        if let errorBanner {
                            self.statusBanner = errorBanner
                        }
                        if removed {
                            self.notifyDuckSortEdited(sidecarURL: dest, removed: true, photoURL: photoURL)
                        }
                        if self.currentKey == key {
                            self.history = editor.history()
                        }
                        if let hasSidecar,
                           self.filmstrip.indices.contains(filmstripIdx),
                           self.filmstrip[filmstripIdx].source.activeURL == src?.activeURL {
                            self.filmstrip[filmstripIdx].hasEditSidecar = hasSidecar
                        } else {
                            self.refreshCurrentFilmstripSidecarBadge()
                        }
                    }
                }
                return
            }
            if FileManager.default.fileExists(atPath: dest.path) {
                do {
                    try FileManager.default.removeItem(at: dest)
                    notifyDuckSortEdited(sidecarURL: dest, removed: true)
                } catch {
                    statusBanner = "Could not remove \(dest.lastPathComponent): \(error.localizedDescription)"
                    return
                }
            }
            history = editor.history()
            saveFXSidecar(async: false)
            refreshCurrentFilmstripSidecarBadge()
            statusBanner = "Reverted to original"
            return
        }
        if silent && (history?.unsaved != true || isCurrentPhotoResetToClean) {
            return
        }
        if silent {
            let fx = currentFXSidecar
            let src = pairedSource
            let fxTargets = allowedFXSidecarURLs(for: src)
            let photoURL = src?.activeURL
            let filmstripIdx = currentFilmstripIndex
            Task.detached(priority: .utility) {
                do {
                    try editor.saveEdit(key: key, path: dest.path)
                    var fxError: String?
                    for u in fxTargets {
                        do {
                            try fx.save(for: u)
                        } catch {
                            if fxError == nil {
                                let name = DevelopFXSidecar.sidecarURL(for: u).lastPathComponent
                                fxError = "Could not save \(name): \(error.localizedDescription)"
                            }
                        }
                    }
                    let hasSidecar = src.map { Self.hasEditSidecarOnDisk(for: $0) }
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        if self.currentKey == key {
                            self.history = editor.history()
                        }
                        if let hasSidecar,
                           self.filmstrip.indices.contains(filmstripIdx),
                           self.filmstrip[filmstripIdx].source.activeURL == src?.activeURL {
                            self.filmstrip[filmstripIdx].hasEditSidecar = hasSidecar
                        } else {
                            self.refreshCurrentFilmstripSidecarBadge()
                        }
                        self.notifyDuckSortEdited(sidecarURL: dest, removed: false, photoURL: photoURL)
                        if let fxError {
                            self.statusBanner = fxError
                        }
                    }
                } catch {
                    await MainActor.run { [weak self] in
                        // Report autosave failures too; a silent failure means edits are not on disk.
                        self?.statusBanner = "Save failed: \(error.localizedDescription)"
                    }
                }
            }
            return
        }
        do {
            try editor.saveEdit(key: key, path: dest.path)
            history = editor.history()
            saveFXSidecar(async: false)
            refreshCurrentFilmstripSidecarBadge()
            notifyDuckSortEdited(sidecarURL: dest, removed: false)
            statusBanner = "Saved \(dest.lastPathComponent)"
        } catch {
            // Report autosave failures too; a silent failure means edits are not on disk.
            statusBanner = "Save failed: \(error.localizedDescription)"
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
        if (recipe["ai_upscale"] as? [String: Any])?["enabled"] as? Bool == true { return false }
        if (recipe["ai_denoise"] as? [String: Any])?["enabled"] as? Bool == true { return false }
        if ((recipe["hdr"] as? [String: Any])?["enabled"] as? Bool == true) || (recipe["hdr"] as? Bool) == true { return false }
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

    private func notifyDuckSortEdited(sidecarURL: URL, removed: Bool, photoURL: URL? = nil) {
        var info: [String: Any] = [
            "sidecarPath": sidecarURL.path,
            "removed": removed,
        ]
        if let photoPath = (photoURL ?? pairedSource?.activeURL)?.path {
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
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = "\(pairedSource?.baseName ?? "Export").\(format.fileExtension)"
        panel.message = "Export developed photo as \(format.rawValue)"
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let superRes = exportSuperRes
        let deband = exportDeband
        let repairOps = appliedRepairOps
        let sourcePhotoURL = pairedSource?.activeURL
        let oversizeProxy = activeOversizeProxyInfo
        if oversizeProxy != nil, history?.unsaved == true {
            saveRecipe(silent: true)
        }
        let originalRecipePath: String? = {
            guard oversizeProxy != nil,
                  let sidecar = pairedSource?.recipeSidecarURL,
                  FileManager.default.fileExists(atPath: sidecar.path) else { return nil }
            return sidecar.path
        }()
        let isRAW = (pairedSource?.active == .raw && pairedSource?.rawURL != nil)
        let runJPEGDenoise = !isRAW && jpegDenoiseEnabled && jpegDenoiseStrength > 0.001
        let jpegDenoiseStr = jpegDenoiseStrength
        let exportDepthFX = depthFX
        let runDepth = exportDepthFX.isActive && AIModelPack.depthAnythingV2.onnxModelURL != nil
        let depthModelURL = AIModelPack.depthAnythingV2.onnxModelURL
        let exportDepthParams = Self.makeRustDepthParams(exportDepthFX)
        let exportSkin = skinRetouchStrokes.map {
            SkinRetouchStrokeFfi(radius: $0.radius, strength: $0.strength, texturePreserve: $0.texturePreserve, pointsXy: $0.pointsXY)
        }
        let lut = activeCubeLUT
        let lutStr = cubeLUTIntensity
        let sdrMode = UInt8(clamping: sdrRenditionMode)
        isExporting = true
        statusBanner = "Exporting \(dest.lastPathComponent)..."
        Task.detached(priority: .userInitiated) {
            do {
                let snap = try editor.snapshot(key: key)
                let needsPostPass = format == .heif
                    || !repairOps.isEmpty
                    || !exportSkin.isEmpty
                    || runJPEGDenoise
                    || runDepth
                    || (lut != nil && lutStr > 0.001)
                    || deband != .off
                    || superRes != .off

                // Ensure destination folder exists before writing
                let destDir = dest.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

                if !needsPostPass {
                    // When an oversize photo was opened via a proxy, attempt full-resolution export
                    // from the original file first; fall back to the proxy snapshot with a notice
                    // only if RAWmakase's decode limit rejects the original.
                    var notice: String? = nil
                    if let oversizeProxy, let origURL = sourcePhotoURL {
                        do {
                            notice = try editor.exportPhotoDirect(
                                path: origURL.path,
                                recipePath: originalRecipePath,
                                targetPath: dest.path,
                                quality: quality,
                                sdrRenditionMode: sdrMode
                            )
                        } catch let err as EditorError where Self.friendlyMessage(err).localizedCaseInsensitiveContains("too large") {
                            let snapNotice = try snap.exportWithOptions(path: dest.path, quality: quality, sdrRenditionMode: sdrMode)
                            let proxyFallback = "Exported at \(oversizeProxy.proxyW)×\(oversizeProxy.proxyH) proxy resolution (original \(oversizeProxy.origW)×\(oversizeProxy.origH) exceeds decode limit)"
                            notice = [snapNotice, proxyFallback].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "; ")
                        }
                    } else {
                        // Direct 100% native RAWmakase export reusing `snap.image()` in RAM (zero second RAW demosaic!)
                        notice = try snap.exportWithOptions(path: dest.path, quality: quality, sdrRenditionMode: sdrMode)
                    }
                    guard FileManager.default.fileExists(atPath: dest.path) else {
                        throw NSError(domain: "DuckDevelopExport", code: -4, userInfo: [
                            NSLocalizedDescriptionKey: "Export finished but output file was not found at \(dest.lastPathComponent)."
                        ])
                    }
                    await MainActor.run { [weak self] in
                        self?.isExporting = false
                        let folder = dest.deletingLastPathComponent().lastPathComponent
                        if let notice, !notice.isEmpty {
                            self?.statusBanner = "Exported \(dest.lastPathComponent) — \(notice)"
                        } else {
                            self?.statusBanner = "Exported \(dest.lastPathComponent) → \(folder)"
                        }
                    }
                    return
                }

                // Post-pass FX / HEIF pipeline:
                // Render Pass 1 directly in memory (`snap.renderFullRgba8()`) to skip the 150-360 MB
                // disk TIFF write + read! Use a lossless temp TIFF when AI Denoise, AI Upscale (2×),
                // or Camera Raw HDR-to-SDR Rendition needs native ExportRequest processing.
                var workRGBA: Data
                var workW: Int
                var workH: Int
                var baseMetadata: [CFString: Any]? = nil
                var exportNotice: String? = nil

                let needsExportRequest = snap.usesAiDenoise()
                    || snap.usesAiUpscale()
                    || (snap.usesHdr() && sdrMode == 1)
                if needsExportRequest {
                    let intermediateURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("dd-export-\(UUID().uuidString).tif")
                    defer { try? FileManager.default.removeItem(at: intermediateURL) }
                    if let oversizeProxy, let origURL = sourcePhotoURL {
                        do {
                            exportNotice = try editor.exportPhotoDirect(
                                path: origURL.path,
                                recipePath: originalRecipePath,
                                targetPath: intermediateURL.path,
                                quality: quality,
                                sdrRenditionMode: sdrMode
                            )
                        } catch let err as EditorError where Self.friendlyMessage(err).localizedCaseInsensitiveContains("too large") {
                            let snapNotice = try snap.exportWithOptions(
                                path: intermediateURL.path,
                                quality: quality,
                                sdrRenditionMode: sdrMode
                            )
                            let proxyFallback = "Exported at \(oversizeProxy.proxyW)×\(oversizeProxy.proxyH) proxy resolution (original \(oversizeProxy.origW)×\(oversizeProxy.origH) exceeds decode limit)"
                            exportNotice = [snapNotice, proxyFallback].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "; ")
                        }
                    } else {
                        exportNotice = try snap.exportWithOptions(
                            path: intermediateURL.path,
                            quality: quality,
                            sdrRenditionMode: sdrMode
                        )
                    }
                    guard let srcImg = CGImageSourceCreateWithURL(intermediateURL as CFURL, nil),
                          let decoded = CGImageSourceCreateImageAtIndex(srcImg, 0, nil),
                          let extracted = OnnxImageHelpers.extractRGBA(from: decoded) else {
                        throw NSError(domain: "DuckDevelopExport", code: -1, userInfo: [
                            NSLocalizedDescriptionKey: "Could not read intermediate TIFF image for post-processing."
                        ])
                    }
                    var props = CGImageSourceCopyPropertiesAtIndex(srcImg, 0, nil) as? [CFString: Any]
                    props?.removeValue(forKey: kCGImagePropertyOrientation)
                    baseMetadata = props
                    workRGBA = extracted
                    workW = decoded.width
                    workH = decoded.height
                } else {
                    let rendered: ProcessedRgbaImage
                    if let oversizeProxy, let origURL = sourcePhotoURL {
                        do {
                            rendered = try editor.renderPhotoDirectRgba8(
                                path: origURL.path,
                                recipePath: originalRecipePath
                            )
                        } catch let err as EditorError where Self.friendlyMessage(err).localizedCaseInsensitiveContains("too large") {
                            rendered = try snap.renderFullRgba8()
                            exportNotice = "Exported at \(oversizeProxy.proxyW)×\(oversizeProxy.proxyH) proxy resolution (original \(oversizeProxy.origW)×\(oversizeProxy.origH) exceeds decode limit)"
                        }
                    } else {
                        rendered = try snap.renderFullRgba8()
                    }
                    workRGBA = rendered.rgba
                    workW = Int(rendered.width)
                    workH = Int(rendered.height)
                    baseMetadata = Self.readSourceImageMetadata(from: sourcePhotoURL, targetWidth: workW, targetHeight: workH)
                }

                if !repairOps.isEmpty {
                    await MainActor.run { [weak self] in
                        self?.statusBanner = "Applying \(repairOps.count) repair(s) at full resolution..."
                    }
                    for op in repairOps {
                        switch op.mode {
                        case .aiRemove:
                            try await RepairService.applyLaMaInPlace(
                                rgba: &workRGBA,
                                width: workW,
                                height: workH,
                                strokes: op.strokes,
                                radiusFraction: op.radiusFraction
                            )
                        case .clone:
                            if let src = op.cloneSource {
                                RepairService.applyCloneStampInPlace(
                                    rgba: &workRGBA,
                                    width: workW,
                                    height: workH,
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
                if !exportSkin.isEmpty {
                    await MainActor.run { [weak self] in
                        self?.statusBanner = "Applying Skin Smooth at full resolution..."
                    }
                    try applySkinRetouchStrokes(
                        rgba: &workRGBA,
                        width: UInt32(workW),
                        height: UInt32(workH),
                        strokes: exportSkin
                    )
                }
                if runJPEGDenoise {
                    await MainActor.run { [weak self] in
                        self?.statusBanner = "Running NIND AI Denoise at full resolution..."
                    }
                    workRGBA = try await JPEGDenoiseService.denoiseRGBA(
                        rgba: workRGBA,
                        width: workW,
                        height: workH,
                        strength: jpegDenoiseStr
                    )
                }
                if runDepth, let depthModelURL {
                    await MainActor.run { [weak self] in
                        self?.statusBanner = "Applying 3D Depth Effects at full resolution..."
                    }
                    let depthMap = try estimateDepthMap(
                        modelPath: depthModelURL.path,
                        rgba: workRGBA,
                        width: UInt32(workW),
                        height: UInt32(workH)
                    )
                    try applyDepthEffects(
                        rgba: &workRGBA,
                        depth: depthMap.depth,
                        width: UInt32(workW),
                        height: UInt32(workH),
                        depthWidth: depthMap.width,
                        depthHeight: depthMap.height,
                        params: exportDepthParams
                    )
                }
                if let lut, lutStr > 0.001 {
                    workRGBA = CubeLUTFilter.applyToRGBA(
                        rgba: workRGBA,
                        width: workW,
                        height: workH,
                        lut: lut,
                        intensity: lutStr
                    )
                }
                if deband != .off {
                    await MainActor.run { [weak self] in
                        self?.statusBanner = "Debanding (\(deband.rawValue))..."
                    }
                    workRGBA = DebandFilter.applyToRGBA(
                        rgba: workRGBA,
                        width: workW,
                        height: workH,
                        level: deband
                    )
                }
                if superRes != .off {
                    await MainActor.run { [weak self] in
                        self?.statusBanner = "Upscaling \(superRes.rawValue) with 2× SPAN..."
                    }
                    let sr = try await SuperResolutionService.upscaleRGBA(
                        rgba: workRGBA,
                        width: workW,
                        height: workH,
                        mode: superRes
                    ) { done, total in
                        Task { @MainActor [weak self] in
                            self?.statusBanner = "Upscaling \(superRes.rawValue) with 2× SPAN (pass \(done)/\(total))..."
                        }
                    }
                    workRGBA = sr.rgba
                    workW = sr.width
                    workH = sr.height
                }

                let finalMeta = Self.updatedDimensionsMetadata(baseMetadata, width: workW, height: workH)
                if format == .jxl {
                    try Self.writeJXLWithMetadata(
                        rgba: workRGBA,
                        width: workW,
                        height: workH,
                        to: dest,
                        quality: quality,
                        metadata: finalMeta,
                        sourceURL: sourcePhotoURL
                    )
                } else {
                    guard let finalCG = OnnxImageHelpers.makeCGImage(rgba: workRGBA, width: workW, height: workH) else {
                        throw NSError(domain: "DuckDevelopExport", code: -3, userInfo: [
                            NSLocalizedDescriptionKey: "Failed to construct final export image."
                        ])
                    }
                    try Self.writeCGImage(finalCG, to: dest, format: format, quality: quality, metadata: finalMeta)
                }

                guard FileManager.default.fileExists(atPath: dest.path) else {
                    throw NSError(domain: "DuckDevelopExport", code: -4, userInfo: [
                        NSLocalizedDescriptionKey: "Export finished but output file was not found at \(dest.lastPathComponent)."
                    ])
                }

                let finalW = workW
                let finalH = workH
                let finalNotice = exportNotice
                await MainActor.run { [weak self] in
                    self?.isExporting = false
                    var tags: [String] = []
                    if finalW > 0 && finalH > 0 { tags.append("\(finalW)×\(finalH)") }
                    if deband != .off { tags.append("Deband \(deband.rawValue)") }
                    if superRes != .off { tags.append("SR \(superRes.rawValue)") }
                    let suffix = tags.isEmpty ? "" : " (\(tags.joined(separator: ", ")))"
                    let folder = dest.deletingLastPathComponent().lastPathComponent
                    if let finalNotice, !finalNotice.isEmpty {
                        self?.statusBanner = "Exported \(dest.lastPathComponent)\(suffix) — \(finalNotice)"
                    } else {
                        self?.statusBanner = "Exported \(dest.lastPathComponent) → \(folder)\(suffix)"
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.isExporting = false
                    self?.statusBanner = "Export failed: \(Self.friendlyMessage(error))"
                }
            }
        }
    }

    nonisolated static func writeCGImage(
        _ image: CGImage,
        to url: URL,
        format: ExportFormat,
        quality: UInt8,
        metadata: [CFString: Any]? = nil
    ) throws {
        let utType: UTType = {
            switch format {
            case .jpeg: return .jpeg
            case .heif: return .heic
            case .tiff: return .tiff
            case .jxl: return UTType("public.jpeg-xl") ?? .tiff
            }
        }()
        let fm = FileManager.default
        let destDir = url.deletingLastPathComponent()
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        // Write to a temporary file first, verify non-empty output, then atomically replace `url`
        let tmpURL = fm.temporaryDirectory
            .appendingPathComponent("dd-write-\(UUID().uuidString).\(format.fileExtension)")
        defer { try? fm.removeItem(at: tmpURL) }

        guard let dest = CGImageDestinationCreateWithURL(tmpURL as CFURL, utType.identifier as CFString, 1, nil) else {
            throw NSError(domain: "DuckDevelopExport", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "Could not create image destination for \(format.rawValue)."
            ])
        }
        var opts: [CFString: Any] = metadata ?? [:]
        opts[kCGImageDestinationLossyCompressionQuality] = Double(quality) / 100.0
        opts[kCGImagePropertyOrientation] = 1
        CGImageDestinationAddImage(dest, image, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "DuckDevelopExport", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "Failed to write processed \(format.rawValue) file."
            ])
        }
        let attrs = try? fm.attributesOfItem(atPath: tmpURL.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0 else {
            throw NSError(domain: "DuckDevelopExport", code: -4, userInfo: [
                NSLocalizedDescriptionKey: "Encoded \(format.rawValue) file was empty."
            ])
        }
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tmpURL)
        } else {
            try fm.moveItem(at: tmpURL, to: url)
        }
    }

    /// Encodes an RGBA8 buffer to JPEG XL and wraps the codestream in an ISO/IEC 18181-2
    /// container with `Exif` and `xml ` (XMP) boxes when metadata is present.
    nonisolated static func writeJXLWithMetadata(
        rgba: Data,
        width: Int,
        height: Int,
        to destURL: URL,
        quality: UInt8,
        metadata: [CFString: Any]?,
        sourceURL: URL?
    ) throws {
        let serialized = JXLContainer.serializeMetadata(properties: metadata, sourceURL: sourceURL)
        if serialized.exif == nil && serialized.xmp == nil {
            try encodeRgba8Jxl(
                rgba: rgba,
                width: UInt32(width),
                height: UInt32(height),
                path: destURL.path,
                quality: quality
            )
            return
        }

        let fm = FileManager.default
        let destDir = destURL.deletingLastPathComponent()
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)

        let rawTmp = fm.temporaryDirectory
            .appendingPathComponent("dd-jxl-raw-\(UUID().uuidString).jxl")
        let containerTmp = destDir
            .appendingPathComponent(".\(destURL.lastPathComponent).tmp-\(UUID().uuidString)")
        defer {
            try? fm.removeItem(at: rawTmp)
            try? fm.removeItem(at: containerTmp)
        }

        try encodeRgba8Jxl(
            rgba: rgba,
            width: UInt32(width),
            height: UInt32(height),
            path: rawTmp.path,
            quality: quality
        )
        let codestream = try Data(contentsOf: rawTmp)
        let wrapped = JXLContainer.wrap(
            codestream: codestream,
            exif: serialized.exif,
            xmp: serialized.xmp
        )
        try wrapped.write(to: containerTmp, options: .atomic)
        if fm.fileExists(atPath: destURL.path) {
            _ = try fm.replaceItemAt(destURL, withItemAt: containerTmp)
        } else {
            try fm.moveItem(at: containerTmp, to: destURL)
        }
    }

    func exportAllFilmstrip(
        format: ExportFormat,
        quality: UInt8,
        deband: DebandLevel? = nil,
        superRes: SuperResolutionMode? = nil
    ) {
        guard !filmstrip.isEmpty else { return }
        if history?.unsaved == true { saveRecipe() }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "Choose destination folder for \(filmstrip.count) developed \(format.rawValue) photos"
        guard panel.runModal() == .OK, let outDir = panel.url else { return }

        let items = filmstrip.map { $0.source }
        let sdrMode = UInt8(clamping: sdrRenditionMode)
        let exportDebandLevel = deband ?? exportDeband
        let exportSuperResMode = superRes ?? exportSuperRes
        isExporting = true
        statusBanner = "Batch exporting \(items.count) photos..."
        let onProgress: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                self?.statusBanner = "Exported \(done) / \(total)..."
            }
        }
        let sharedEditor = self.editor
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = await Self.runBatchExport(
                existingEditor: sharedEditor,
                sources: items,
                outDir: outDir,
                format: format,
                quality: quality,
                sdrRenditionMode: sdrMode,
                deband: exportDebandLevel,
                superRes: exportSuperResMode,
                onProgress: onProgress
            )
            await MainActor.run {
                self?.isExporting = false
                if result.failed > 0 {
                    self?.statusBanner = "Batch exported \(result.succeeded) of \(items.count) photos (\(result.failed) failed)"
                } else {
                    self?.statusBanner = "Batch exported \(result.succeeded) of \(items.count) photos to \(outDir.lastPathComponent)"
                }
            }
        }
    }

    private final class BatchNullFrameSink: FrameSink, @unchecked Sendable {
        func frame(frame _: Frame) {}
        func failed(revision _: UInt64, message _: String) {}
    }

    /// Optimal concurrent photo workers for batch & DuckSort headless exports based on unified RAM
    /// (2 on 8-15 GB Macs, 3 on 16-27 GB Macs, 4 on 28 GB+ Macs) so CPU RAW demosaicing overlaps
    /// cleanly with Metal GPU rendering and disk encoding without memory pressure.
    nonisolated static var recommendedBatchExportConcurrency: Int {
        let gb = Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024))
        if gb >= 28 { return 4 }
        if gb >= 16 { return 3 }
        return 2
    }

    /// Reads EXIF / GPS / TIFF / IPTC header metadata directly from `url` without decoding pixels,
    /// stripping orientation (already baked by RAWmakase) and updating output dimensions.
    nonisolated static func readSourceImageMetadata(from url: URL?, targetWidth: Int, targetHeight: Int) -> [CFString: Any]? {
        guard let url, let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return nil
        }
        return updatedDimensionsMetadata(props, width: targetWidth, height: targetHeight)
    }

    nonisolated static func updatedDimensionsMetadata(_ base: [CFString: Any]?, width: Int, height: Int) -> [CFString: Any]? {
        guard var props = base else { return nil }
        props.removeValue(forKey: kCGImagePropertyOrientation)
        props[kCGImagePropertyPixelWidth] = width
        props[kCGImagePropertyPixelHeight] = height
        if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff.removeValue(forKey: kCGImagePropertyTIFFOrientation)
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        if var exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            exif[kCGImagePropertyExifPixelXDimension] = width
            exif[kCGImagePropertyExifPixelYDimension] = height
            props[kCGImagePropertyExifDictionary] = exif
        }
        return props
    }

    /// Shared FX-aware atomic export pipeline used by batch and DuckSort headless exports.
    /// Safe to call concurrently across multiple worker tasks on the same `Editor` instance
    /// because `exportPhotoDirect` and `renderPhotoDirectRgba8` operate directly on `Context` (`Send + Sync`)
    /// without touching `Editor::open` or queueing wasted 2048px preview renders!
    nonisolated static func exportSingleWithSidecarFX(
        editor: Editor,
        photoURL: URL,
        recipePath: String?,
        isRAW: Bool,
        destURL: URL,
        format: ExportFormat,
        quality: UInt8,
        sdrRenditionMode: UInt8 = UInt8(clamping: UserDefaults.standard.integer(forKey: "duckdevelop.sdrRenditionMode")),
        deband: DebandLevel = .off,
        superRes: SuperResolutionMode = .off
    ) async throws {
        // Propagate a damaged .duckdevelop-fx instead of silently exporting without effects.
        let fx = try DevelopFXSidecar.loadThrowing(for: photoURL)
        let lut: ParsedCubeLUT? = {
            guard let path = fx?.effectiveLUTPath, FileManager.default.fileExists(atPath: path) else { return nil }
            return try? CubeLUTParser.parse(url: URL(fileURLWithPath: path))
        }()
        let lutStr = fx?.lutIntensity ?? 1.0
        let runJPEGDenoise = !isRAW && (fx?.jpegDenoiseEnabled == true) && (fx?.jpegDenoiseStrength ?? 0) > 0.001
        let jpegDenoiseStr = fx?.jpegDenoiseStrength ?? 0.75
        let depthFX = fx?.depthEffects ?? DepthEffectsFX()
        let depthModelURL = AIModelPack.depthAnythingV2.onnxModelURL
        let runDepth = depthFX.isActive && depthModelURL != nil
        let skinStrokes = (fx?.skinRetouchStrokes ?? []).map {
            SkinRetouchStrokeFfi(radius: $0.radius, strength: $0.strength, texturePreserve: $0.texturePreserve, pointsXy: $0.pointsXY)
        }
        let repairOps = (fx?.repairOps ?? []).map(Self.makeAppliedRepairOp)

        let needsPostPass = format == .heif
            || !repairOps.isEmpty
            || !skinStrokes.isEmpty
            || runJPEGDenoise
            || runDepth
            || (lut != nil && lutStr > 0.001)
            || deband != .off
            || superRes != .off

        let fm = FileManager.default
        try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        if !needsPostPass {
            // Fast, lock-free native RAWmakase export directly to `destURL` (atomic temp-file + replace inside RAWmakase)
            _ = try editor.exportPhotoDirect(
                path: photoURL.path,
                recipePath: recipePath,
                targetPath: destURL.path,
                quality: quality,
                sdrRenditionMode: sdrRenditionMode
            )
            return
        }

        var workRGBA: Data
        var workW: Int
        var workH: Int
        var baseMetadata: [CFString: Any]? = nil

        let recipeFlags = editor.recipeExportFlags(recipePath: recipePath)
        let needsExportRequest = recipeFlags.usesAiDenoise
            || recipeFlags.usesAiUpscale
            || (recipeFlags.usesHdr && sdrRenditionMode == 1)
        if needsExportRequest {
            let intermediateURL = fm.temporaryDirectory.appendingPathComponent("dd-batch-\(UUID().uuidString).tif")
            defer { try? fm.removeItem(at: intermediateURL) }
            _ = try editor.exportPhotoDirect(
                path: photoURL.path,
                recipePath: recipePath,
                targetPath: intermediateURL.path,
                quality: quality,
                sdrRenditionMode: sdrRenditionMode
            )
            guard let srcImg = CGImageSourceCreateWithURL(intermediateURL as CFURL, nil),
                  let decoded = CGImageSourceCreateImageAtIndex(srcImg, 0, nil),
                  let extracted = OnnxImageHelpers.extractRGBA(from: decoded) else {
                throw NSError(domain: "DuckDevelopExport", code: -1, userInfo: [
                    NSLocalizedDescriptionKey: "Could not read intermediate TIFF for post-processing."
                ])
            }
            var props = CGImageSourceCopyPropertiesAtIndex(srcImg, 0, nil) as? [CFString: Any]
            props?.removeValue(forKey: kCGImagePropertyOrientation)
            baseMetadata = props
            workRGBA = extracted
            workW = decoded.width
            workH = decoded.height
        } else {
            let rendered = try editor.renderPhotoDirectRgba8(
                path: photoURL.path,
                recipePath: recipePath
            )
            workRGBA = rendered.rgba
            workW = Int(rendered.width)
            workH = Int(rendered.height)
            baseMetadata = Self.readSourceImageMetadata(from: photoURL, targetWidth: workW, targetHeight: workH)
        }

        if !repairOps.isEmpty {
            for op in repairOps {
                switch op.mode {
                case .aiRemove:
                    try await RepairService.applyLaMaInPlace(
                        rgba: &workRGBA,
                        width: workW,
                        height: workH,
                        strokes: op.strokes,
                        radiusFraction: op.radiusFraction
                    )
                case .clone:
                    if let src = op.cloneSource {
                        RepairService.applyCloneStampInPlace(
                            rgba: &workRGBA,
                            width: workW,
                            height: workH,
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
        if !skinStrokes.isEmpty {
            try applySkinRetouchStrokes(
                rgba: &workRGBA,
                width: UInt32(workW),
                height: UInt32(workH),
                strokes: skinStrokes
            )
        }
        if runJPEGDenoise {
            workRGBA = try await JPEGDenoiseService.denoiseRGBA(
                rgba: workRGBA,
                width: workW,
                height: workH,
                strength: jpegDenoiseStr
            )
        }
        if runDepth, let depthModelURL {
            let depthMap = try estimateDepthMap(
                modelPath: depthModelURL.path,
                rgba: workRGBA,
                width: UInt32(workW),
                height: UInt32(workH)
            )
            try applyDepthEffects(
                rgba: &workRGBA,
                depth: depthMap.depth,
                width: UInt32(workW),
                height: UInt32(workH),
                depthWidth: depthMap.width,
                depthHeight: depthMap.height,
                params: Self.makeRustDepthParams(depthFX)
            )
        }
        if let lut, lutStr > 0.001 {
            workRGBA = CubeLUTFilter.applyToRGBA(
                rgba: workRGBA,
                width: workW,
                height: workH,
                lut: lut,
                intensity: lutStr
            )
        }
        if deband != .off {
            workRGBA = DebandFilter.applyToRGBA(
                rgba: workRGBA,
                width: workW,
                height: workH,
                level: deband
            )
        }
        if superRes != .off {
            let sr = try await SuperResolutionService.upscaleRGBA(
                rgba: workRGBA,
                width: workW,
                height: workH,
                mode: superRes
            )
            workRGBA = sr.rgba
            workW = sr.width
            workH = sr.height
        }

        let finalMeta = Self.updatedDimensionsMetadata(baseMetadata, width: workW, height: workH)
        if format == .jxl {
            try Self.writeJXLWithMetadata(
                rgba: workRGBA,
                width: workW,
                height: workH,
                to: destURL,
                quality: quality,
                metadata: finalMeta,
                sourceURL: photoURL
            )
        } else {
            guard let finalCG = OnnxImageHelpers.makeCGImage(rgba: workRGBA, width: workW, height: workH) else {
                throw NSError(domain: "DuckDevelopExport", code: -3, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to construct final batch export image."
                ])
            }
            try Self.writeCGImage(finalCG, to: destURL, format: format, quality: quality, metadata: finalMeta)
        }
    }

    private nonisolated static func runBatchExport(
        existingEditor: Editor?,
        sources: [PairedPhotoSource],
        outDir: URL,
        format: ExportFormat,
        quality: UInt8,
        sdrRenditionMode: UInt8,
        deband: DebandLevel = .off,
        superRes: SuperResolutionMode = .off,
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) async -> (succeeded: Int, failed: Int) {
        let batchEditor: Editor
        if let existingEditor {
            // Reuse the interactive Editor's lock-free Context, compiled Metal renderer pool,
            // cached AI Denoise/Upscale services, and shared DecodeCache!
            batchEditor = existingEditor
        } else {
            let fm = FileManager.default
            guard let appSupportBase = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
                  let cachesBase = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
                return (0, sources.count)
            }
            let appSupport = appSupportBase.appendingPathComponent("DuckDevelop", isDirectory: true)
            let caches = cachesBase.appendingPathComponent("DuckDevelop", isDirectory: true)
            try? fm.createDirectory(at: appSupport, withIntermediateDirectories: true)
            try? fm.createDirectory(at: caches, withIntermediateDirectories: true)

            let cfg = Config(
                dataDir: appSupport.path,
                cacheDir: caches.path,
                buildId: "duckdevelop-0.2",
                gpu: true
            )
            guard let created = try? Editor(config: cfg, sink: BatchNullFrameSink()) else {
                return (0, sources.count)
            }
            batchEditor = created
        }

        let maxWorkers = Self.recommendedBatchExportConcurrency
        let total = sources.count

        return await withTaskGroup(of: Bool.self) { group in
            var nextIndex = 0
            var inFlight = 0
            var succeeded = 0
            var failed = 0

            func launchNext() {
                while inFlight < maxWorkers && nextIndex < total {
                    let src = sources[nextIndex]
                    nextIndex += 1
                    inFlight += 1
                    group.addTask {
                        guard let photoURL = src.activeURL else { return false }
                        let sidecar = src.recipeSidecarURL
                        let recipePath = sidecar.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0.path : nil }
                        let destURL = outDir.appendingPathComponent("\(src.baseName).\(format.fileExtension)")
                        let isRAW = (src.active == .raw && src.rawURL != nil)
                        do {
                            try await exportSingleWithSidecarFX(
                                editor: batchEditor,
                                photoURL: photoURL,
                                recipePath: recipePath,
                                isRAW: isRAW,
                                destURL: destURL,
                                format: format,
                                quality: quality,
                                sdrRenditionMode: sdrRenditionMode,
                                deband: deband,
                                superRes: superRes
                            )
                            return true
                        } catch {
                            return false
                        }
                    }
                }
            }

            launchNext()
            while let ok = await group.next() {
                inFlight -= 1
                if ok {
                    succeeded += 1
                    onProgress(succeeded, total)
                } else {
                    failed += 1
                }
                launchNext()
            }
            return (succeeded, failed)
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

    private func recordHistory(_ title: String, domain: HistoryDomain = .engine(steps: 1)) {
        if title != "Reset All Edits" && title != "Undo" && title != "Redo" {
            pendingResetSidecarDeletion = false
            if case .metadata = domain {
                // Rating/flag/source switches don't mark a reset photo as edited
            } else {
                isCurrentPhotoResetToClean = false
            }
        } else if title == "Undo" || title == "Redo" {
            pendingResetSidecarDeletion = false
            isCurrentPhotoResetToClean = false
        }
        // Any real edit after Auto Tone clears the Auto Tone active state (keeping the user's edits)
        let isMetadataOnly: Bool = {
            if case .metadata = domain { return true }
            return false
        }()
        let isNonEditHistory = isMetadataOnly
            || title == "Auto Tone"
            || title == "Auto Tone Off"
            || title == "Crop"
            || title.hasPrefix("Opened ")
            || title.hasPrefix("Switched to ")
            || title.hasPrefix("Rated ")
            || title == "Cleared Star Rating"
            || title.hasPrefix("Flag: ")
        if isAutoToneApplied && !isNonEditHistory {
            clearAutoToneBadge()
        }
        if currentHistoryIndex >= 0 && currentHistoryIndex < historyEntries.count - 1 {
            historyEntries.removeSubrange((currentHistoryIndex + 1)...)
        }
        historyEntries.append(HistoryEntry(title: title, timestamp: Date(), fxSnapshot: currentFXSidecar, domain: domain))
        if historyEntries.count > 100 {
            historyEntries.removeFirst(historyEntries.count - 100)
        }
        currentHistoryIndex = max(0, historyEntries.count - 1)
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
        isAIUpscale = state.aiUpscale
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
