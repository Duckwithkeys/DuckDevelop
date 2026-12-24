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
}

public struct DevelopFXSidecar: Codable, Equatable, Sendable {
    public var version: Int = 1

    // Phase 1: .cube 3D LUT
    public var lutPath: String? = nil
    public var lutIntensity: Float = 1.0

    // Phase 1: JPEG / HEIF AI Denoise (NIND UTNet; RAW uses RAWmakase AI Denoise)
    public var jpegDenoiseEnabled: Bool = false
    public var jpegDenoiseStrength: Float = 0.75

    // Phase 3: Depth Engine (Lens Blur, 3D Relight, Atmospheric Fog)
    public var depthEffects: DepthEffectsFX? = nil

    // Phase 4: Frequency-Separation Skin Retouch
    public var skinRetouchStrokes: [SkinRetouchStrokeFX]? = nil

    public init(
        version: Int = 1,
        lutPath: String? = nil,
        lutIntensity: Float = 1.0,
        jpegDenoiseEnabled: Bool = false,
        jpegDenoiseStrength: Float = 0.75,
        depthEffects: DepthEffectsFX? = nil,
        skinRetouchStrokes: [SkinRetouchStrokeFX]? = nil
    ) {
        self.version = version
        self.lutPath = lutPath
        self.lutIntensity = lutIntensity
        self.jpegDenoiseEnabled = jpegDenoiseEnabled
        self.jpegDenoiseStrength = jpegDenoiseStrength
        self.depthEffects = depthEffects
        self.skinRetouchStrokes = skinRetouchStrokes
    }

    /// True when no DuckDevelop-only extra effect is active (so no `.duckdevelop-fx`
    /// file needs to be kept on disk).
    public var isEmpty: Bool {
        let hasLUT = (lutPath?.isEmpty == false) && lutIntensity > 0.001
        let hasDepth = depthEffects?.isActive == true
        let hasSkin = !(skinRetouchStrokes?.isEmpty ?? true)
        return !hasLUT && !jpegDenoiseEnabled && !hasDepth && !hasSkin
    }

    public static func sidecarURL(for photoURL: URL) -> URL {
        photoURL.deletingPathExtension().appendingPathExtension("duckdevelop-fx")
    }

    public static func load(for photoURL: URL) -> DevelopFXSidecar? {
        let url = sidecarURL(for: photoURL)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DevelopFXSidecar.self, from: data)
    }

    public func save(for photoURL: URL) throws {
        let url = Self.sidecarURL(for: photoURL)
        if isEmpty {
            if FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
            }
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: url, options: .atomic)
    }
}
