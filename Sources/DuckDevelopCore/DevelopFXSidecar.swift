//
//  DevelopFXSidecar.swift
//  DuckDevelopCore
//
//  Companion sidecar (`BASENAME.duckdevelop-fx`) storing DuckDevelop-specific
//  post-stage effects (`.cube` 3D LUT, JPEG/HEIF AI Denoise, Shake Reduction,
//  and Depth / Skin Retouch effects) so `.duckdevelop` remains 100%
//  byte-for-byte compatible with RAWmakase recipe JSON.
//

import Foundation

public struct DepthEffectsFX: Codable, Equatable, Sendable {
    // Lens Blur (Depth of Field)
    public var blurEnabled: Bool = false
    public var focalDepth: Float = 0.75
    public var focalRange: Float = 0.12
    public var blurRadius: Float = 10.0
    public var bokehBoost: Float = 0.35

    // 3D Relight
    public var relightEnabled: Bool = false
    public var lightX: Float = 0.5
    public var lightY: Float = 0.35
    public var lightZ: Float = 0.9
    public var relightIntensity: Float = 0.6
    public var relightRadius: Float = 0.55
    public var relightWarmth: Float = 0.15
    public var relightAmbient: Float = 0.0

    // Atmospheric Fog
    public var fogEnabled: Bool = false
    public var fogDensity: Float = 0.45
    public var fogStart: Float = 0.2
    public var fogHeightFalloff: Float = 0.35
    public var fogTintR: Float = 0.88
    public var fogTintG: Float = 0.91
    public var fogTintB: Float = 0.96

    public var isActive: Bool {
        blurEnabled || relightEnabled || fogEnabled
    }

    public init(
        blurEnabled: Bool = false,
        focalDepth: Float = 0.75,
        focalRange: Float = 0.12,
        blurRadius: Float = 10.0,
        bokehBoost: Float = 0.35,
        relightEnabled: Bool = false,
        lightX: Float = 0.5,
        lightY: Float = 0.35,
        lightZ: Float = 0.9,
        relightIntensity: Float = 0.6,
        relightRadius: Float = 0.55,
        relightWarmth: Float = 0.15,
        relightAmbient: Float = 0.0,
        fogEnabled: Bool = false,
        fogDensity: Float = 0.45,
        fogStart: Float = 0.2,
        fogHeightFalloff: Float = 0.35,
        fogTintR: Float = 0.88,
        fogTintG: Float = 0.91,
        fogTintB: Float = 0.96
    ) {
        self.blurEnabled = blurEnabled
        self.focalDepth = focalDepth
        self.focalRange = focalRange
        self.blurRadius = blurRadius
        self.bokehBoost = bokehBoost
        self.relightEnabled = relightEnabled
        self.lightX = lightX
        self.lightY = lightY
        self.lightZ = lightZ
        self.relightIntensity = relightIntensity
        self.relightRadius = relightRadius
        self.relightWarmth = relightWarmth
        self.relightAmbient = relightAmbient
        self.fogEnabled = fogEnabled
        self.fogDensity = fogDensity
        self.fogStart = fogStart
        self.fogHeightFalloff = fogHeightFalloff
        self.fogTintR = fogTintR
        self.fogTintG = fogTintG
        self.fogTintB = fogTintB
    }

    private enum CodingKeys: String, CodingKey {
        case blurEnabled, focalDepth, focalRange, blurRadius, bokehBoost
        case relightEnabled, lightX, lightY, lightZ, relightIntensity, relightRadius, relightWarmth, relightAmbient
        case fogEnabled, fogDensity, fogStart, fogHeightFalloff, fogTintR, fogTintG, fogTintB
    }

    /// Tolerant decoder: any key missing from an older or partial sidecar falls back to
    /// its default instead of failing the whole `.duckdevelop-fx` file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DepthEffectsFX()
        blurEnabled = try c.decodeIfPresent(Bool.self, forKey: .blurEnabled) ?? d.blurEnabled
        focalDepth = try c.decodeIfPresent(Float.self, forKey: .focalDepth) ?? d.focalDepth
        focalRange = try c.decodeIfPresent(Float.self, forKey: .focalRange) ?? d.focalRange
        blurRadius = try c.decodeIfPresent(Float.self, forKey: .blurRadius) ?? d.blurRadius
        bokehBoost = try c.decodeIfPresent(Float.self, forKey: .bokehBoost) ?? d.bokehBoost
        relightEnabled = try c.decodeIfPresent(Bool.self, forKey: .relightEnabled) ?? d.relightEnabled
        lightX = try c.decodeIfPresent(Float.self, forKey: .lightX) ?? d.lightX
        lightY = try c.decodeIfPresent(Float.self, forKey: .lightY) ?? d.lightY
        lightZ = try c.decodeIfPresent(Float.self, forKey: .lightZ) ?? d.lightZ
        relightIntensity = try c.decodeIfPresent(Float.self, forKey: .relightIntensity) ?? d.relightIntensity
        relightRadius = try c.decodeIfPresent(Float.self, forKey: .relightRadius) ?? d.relightRadius
        relightWarmth = try c.decodeIfPresent(Float.self, forKey: .relightWarmth) ?? d.relightWarmth
        relightAmbient = try c.decodeIfPresent(Float.self, forKey: .relightAmbient) ?? d.relightAmbient
        fogEnabled = try c.decodeIfPresent(Bool.self, forKey: .fogEnabled) ?? d.fogEnabled
        fogDensity = try c.decodeIfPresent(Float.self, forKey: .fogDensity) ?? d.fogDensity
        fogStart = try c.decodeIfPresent(Float.self, forKey: .fogStart) ?? d.fogStart
        fogHeightFalloff = try c.decodeIfPresent(Float.self, forKey: .fogHeightFalloff) ?? d.fogHeightFalloff
        fogTintR = try c.decodeIfPresent(Float.self, forKey: .fogTintR) ?? d.fogTintR
        fogTintG = try c.decodeIfPresent(Float.self, forKey: .fogTintG) ?? d.fogTintG
        fogTintB = try c.decodeIfPresent(Float.self, forKey: .fogTintB) ?? d.fogTintB
    }
}

public struct SkinRetouchStrokeFX: Codable, Equatable, Sendable {
    public var radius: Float
    public var strength: Float
    public var texturePreserve: Float
    public var pointsXY: [Float]

    public init(radius: Float, strength: Float, texturePreserve: Float, pointsXY: [Float]) {
        self.radius = radius
        self.strength = strength
        self.texturePreserve = texturePreserve
        self.pointsXY = pointsXY
    }

    private enum CodingKeys: String, CodingKey {
        case radius, strength, texturePreserve, pointsXY
    }

    /// Tolerant decoder so a stroke missing a tuning key keeps its points.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        radius = try c.decodeIfPresent(Float.self, forKey: .radius) ?? 0.04
        strength = try c.decodeIfPresent(Float.self, forKey: .strength) ?? 0.65
        texturePreserve = try c.decodeIfPresent(Float.self, forKey: .texturePreserve) ?? 0.50
        pointsXY = try c.decodeIfPresent([Float].self, forKey: .pointsXY) ?? []
    }
}

public struct RepairStrokeFX: Codable, Equatable, Sendable {
    /// Interleaved normalized image coordinates `[x0, y0, x1, y1, ...]` in `0...1`.
    public var pointsXY: [Float]
    public var erase: Bool
    public var radiusFraction: Float

    public init(pointsXY: [Float], erase: Bool = false, radiusFraction: Float = 0.012) {
        self.pointsXY = pointsXY
        self.erase = erase
        self.radiusFraction = radiusFraction
    }

    private enum CodingKeys: String, CodingKey {
        case pointsXY, erase, radiusFraction
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pointsXY = try c.decodeIfPresent([Float].self, forKey: .pointsXY) ?? []
        erase = try c.decodeIfPresent(Bool.self, forKey: .erase) ?? false
        radiusFraction = try c.decodeIfPresent(Float.self, forKey: .radiusFraction) ?? 0.012
    }
}

public struct RepairOpFX: Codable, Equatable, Sendable {
    public var mode: RepairMode
    public var strokes: [RepairStrokeFX]
    public var radiusFraction: Float
    public var feather: Float
    public var opacity: Float
    public var cloneSourceX: Float?
    public var cloneSourceY: Float?

    public init(
        mode: RepairMode,
        strokes: [RepairStrokeFX],
        radiusFraction: Float = 0.012,
        feather: Float = 0.45,
        opacity: Float = 1.0,
        cloneSourceX: Float? = nil,
        cloneSourceY: Float? = nil
    ) {
        self.mode = mode
        self.strokes = strokes
        self.radiusFraction = radiusFraction
        self.feather = feather
        self.opacity = opacity
        self.cloneSourceX = cloneSourceX
        self.cloneSourceY = cloneSourceY
    }

    private enum CodingKeys: String, CodingKey {
        case mode, strokes, radiusFraction, feather, opacity, cloneSourceX, cloneSourceY
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(RepairMode.self, forKey: .mode) ?? .aiRemove
        strokes = try c.decodeIfPresent([RepairStrokeFX].self, forKey: .strokes) ?? []
        radiusFraction = try c.decodeIfPresent(Float.self, forKey: .radiusFraction) ?? 0.012
        feather = try c.decodeIfPresent(Float.self, forKey: .feather) ?? 0.45
        opacity = try c.decodeIfPresent(Float.self, forKey: .opacity) ?? 1.0
        cloneSourceX = try c.decodeIfPresent(Float.self, forKey: .cloneSourceX)
        cloneSourceY = try c.decodeIfPresent(Float.self, forKey: .cloneSourceY)
    }
}

public struct DevelopFXSidecar: Codable, Equatable, Sendable {
    public var version: Int = 1

    // Phase 1: .cube 3D LUT
    public var lutPath: String? = nil
    public var lutIntensity: Float = 1.0
    /// `false` while the LUT section is switched off. The LUT choice is kept so it comes
    /// back when the section is turned on, but exports must not apply it.
    public var lutEnabled: Bool = true

    // Phase 1: JPEG / HEIF AI Denoise (NIND UTNet; RAW uses RAWmakase AI Denoise)
    public var jpegDenoiseEnabled: Bool = false
    public var jpegDenoiseStrength: Float = 0.75

    // Phase 3: Depth Engine (Lens Blur, 3D Relight, Atmospheric Fog)
    public var depthEffects: DepthEffectsFX? = nil

    // Phase 4: Frequency-Separation Skin Retouch
    public var skinRetouchStrokes: [SkinRetouchStrokeFX]? = nil

    // Repair (AI Remove / Clone Stamp) operations in normalized image coordinates
    public var repairOps: [RepairOpFX]? = nil

    public init(
        version: Int = 1,
        lutPath: String? = nil,
        lutIntensity: Float = 1.0,
        lutEnabled: Bool = true,
        jpegDenoiseEnabled: Bool = false,
        jpegDenoiseStrength: Float = 0.75,
        depthEffects: DepthEffectsFX? = nil,
        skinRetouchStrokes: [SkinRetouchStrokeFX]? = nil,
        repairOps: [RepairOpFX]? = nil
    ) {
        self.version = version
        self.lutPath = lutPath
        self.lutIntensity = lutIntensity
        self.lutEnabled = lutEnabled
        self.jpegDenoiseEnabled = jpegDenoiseEnabled
        self.jpegDenoiseStrength = jpegDenoiseStrength
        self.depthEffects = depthEffects
        self.skinRetouchStrokes = skinRetouchStrokes
        self.repairOps = repairOps
    }

    private enum CodingKeys: String, CodingKey {
        case version, lutPath, lutIntensity, lutEnabled, jpegDenoiseEnabled, jpegDenoiseStrength
        case depthEffects, skinRetouchStrokes, repairOps
    }

    /// Tolerant decoder: older or partial sidecars (for example written by an earlier
    /// DuckDevelop or by DuckSort) decode with defaults for any missing key instead of
    /// failing the whole file.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        lutPath = try c.decodeIfPresent(String.self, forKey: .lutPath)
        lutIntensity = try c.decodeIfPresent(Float.self, forKey: .lutIntensity) ?? 1.0
        lutEnabled = try c.decodeIfPresent(Bool.self, forKey: .lutEnabled) ?? true
        jpegDenoiseEnabled = try c.decodeIfPresent(Bool.self, forKey: .jpegDenoiseEnabled) ?? false
        jpegDenoiseStrength = try c.decodeIfPresent(Float.self, forKey: .jpegDenoiseStrength) ?? 0.75
        depthEffects = try c.decodeIfPresent(DepthEffectsFX.self, forKey: .depthEffects)
        skinRetouchStrokes = try c.decodeIfPresent([SkinRetouchStrokeFX].self, forKey: .skinRetouchStrokes)
        repairOps = try c.decodeIfPresent([RepairOpFX].self, forKey: .repairOps)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(lutPath, forKey: .lutPath)
        try c.encode(lutIntensity, forKey: .lutIntensity)
        // Only written while bypassed, so files for an enabled LUT stay unchanged.
        if !lutEnabled { try c.encode(lutEnabled, forKey: .lutEnabled) }
        try c.encode(jpegDenoiseEnabled, forKey: .jpegDenoiseEnabled)
        try c.encode(jpegDenoiseStrength, forKey: .jpegDenoiseStrength)
        try c.encodeIfPresent(depthEffects, forKey: .depthEffects)
        try c.encodeIfPresent(skinRetouchStrokes, forKey: .skinRetouchStrokes)
        if let ops = repairOps, !ops.isEmpty {
            try c.encode(ops, forKey: .repairOps)
        }
    }

    /// The LUT an export should apply: `nil` when there is no LUT, its intensity is zero,
    /// or the LUT section is switched off.
    public var effectiveLUTPath: String? {
        guard lutEnabled, let path = lutPath, !path.isEmpty, lutIntensity > 0.001 else { return nil }
        return path
    }

    /// True when no DuckDevelop-only extra effect is active (so no `.duckdevelop-fx`
    /// file needs to be kept on disk). A bypassed LUT still counts, so switching the LUT
    /// section off never deletes the photographer's LUT choice.
    public var isEmpty: Bool {
        let hasLUT = (lutPath?.isEmpty == false) && lutIntensity > 0.001
        let hasDepth = depthEffects?.isActive == true
        let hasSkin = !(skinRetouchStrokes?.isEmpty ?? true)
        let hasRepairs = !(repairOps?.isEmpty ?? true)
        return !hasLUT && !jpegDenoiseEnabled && !hasDepth && !hasSkin && !hasRepairs
    }

    public static func sidecarURL(for photoURL: URL) -> URL {
        photoURL.deletingPathExtension().appendingPathExtension("duckdevelop-fx")
    }

    /// Loads the `.duckdevelop-fx` sidecar for `photoURL`.
    ///
    /// Returns `nil` only when no sidecar exists. A sidecar that exists but cannot be read
    /// or decoded throws, so callers never mistake a damaged file for "no effects" and
    /// overwrite or delete it.
    public static func loadThrowing(for photoURL: URL) throws -> DevelopFXSidecar? {
        let url = sidecarURL(for: photoURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(DevelopFXSidecar.self, from: data)
    }

    /// Convenience loader that treats an unreadable sidecar as absent. Prefer
    /// `loadThrowing(for:)` anywhere the result can lead to a write or an export.
    public static func load(for photoURL: URL) -> DevelopFXSidecar? {
        (try? loadThrowing(for: photoURL)) ?? nil
    }

    public func save(for photoURL: URL) throws {
        let url = Self.sidecarURL(for: photoURL)
        if isEmpty {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }
}

/// Tracks `.duckdevelop-fx` sidecars that exist on disk but failed to load, so autosave
/// never overwrites or deletes a file the editor could not read.
public struct FXSidecarLoadFailures: Equatable, Sendable {
    private var failedSidecars: Set<URL> = []

    public init() {}

    public var isEmpty: Bool { failedSidecars.isEmpty }

    public mutating func markFailed(photoURL: URL) {
        failedSidecars.insert(Self.key(for: photoURL))
    }

    public mutating func clear(photoURL: URL) {
        failedSidecars.remove(Self.key(for: photoURL))
    }

    public func allowsWrite(for photoURL: URL) -> Bool {
        !failedSidecars.contains(Self.key(for: photoURL))
    }

    private static func key(for photoURL: URL) -> URL {
        DevelopFXSidecar.sidecarURL(for: photoURL).standardizedFileURL
    }
}
