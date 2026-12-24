//
//  Phase1Tests.swift
//  DuckDevelopTests
//
//  Automated tests for Phase 1: CubeLUTParser, DevelopFXSidecar, and HEIF export.
//

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DuckDevelopCore

@Suite("DuckDevelop Phase 1 Tests")
struct Phase1Tests {
    @Test("CubeLUTParser parses valid 2x2x2 identity .cube LUT and rejects malformed input")
    func cubeLUTParsing() throws {
        let identityCube = """
        # Test identity 3D LUT
        TITLE "Identity 2"
        LUT_3D_SIZE 2
        DOMAIN_MIN 0.0 0.0 0.0
        DOMAIN_MAX 1.0 1.0 1.0
        0.0 0.0 0.0
        1.0 0.0 0.0
        0.0 1.0 0.0
        1.0 1.0 0.0
        0.0 0.0 1.0
        1.0 0.0 1.0
        0.0 1.0 1.0
        1.0 1.0 1.0
        """
        let parsed = try CubeLUTParser.parse(text: identityCube)
        #expect(parsed.title == "Identity 2")
        #expect(parsed.dimension == 2)
        // 2^3 entries * 4 floats * 4 bytes = 128 bytes
        #expect(parsed.rgbaData.count == 8 * 4 * MemoryLayout<Float>.size)

        #expect(throws: CubeLUTError.missingSize) {
            try CubeLUTParser.parse(text: "0.0 0.0 0.0\n")
        }
        #expect(throws: CubeLUTError.invalidEntryCount(expected: 8, actual: 2)) {
            try CubeLUTParser.parse(text: "LUT_3D_SIZE 2\n0 0 0\n1 1 1\n")
        }
        // UTF-8 BOM prefix should parse cleanly
        let bomCube = "\u{FEFF}" + identityCube
        let bomParsed = try CubeLUTParser.parse(text: bomCube)
        #expect(bomParsed == parsed)
        // 1D LUTs should be explicitly rejected
        #expect(throws: CubeLUTError.unsupported1DLUT) {
            try CubeLUTParser.parse(text: "LUT_1D_SIZE 2\n0 0 0\n1 1 1\n")
        }
    }

    @Test("DevelopFXSidecar saves, loads, and auto-cleans when empty without touching .duckdevelop")
    func fxSidecarRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuckDevelopFXTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let photo = dir.appendingPathComponent("DSCF0142.RAF")
        let fxURL = DevelopFXSidecar.sidecarURL(for: photo)
        #expect(fxURL.lastPathComponent == "DSCF0142.duckdevelop-fx")

        let fx = DevelopFXSidecar(
            lutPath: "/tmp/film.cube",
            lutIntensity: 0.65,
            jpegDenoiseEnabled: true,
            jpegDenoiseStrength: 0.8
        )
        #expect(!fx.isEmpty)
        try fx.save(for: photo)
        #expect(FileManager.default.fileExists(atPath: fxURL.path))

        let loaded = try #require(DevelopFXSidecar.load(for: photo))
        #expect(loaded == fx)

        // Saving an empty sidecar removes the .duckdevelop-fx file cleanly
        let empty = DevelopFXSidecar()
        #expect(empty.isEmpty)
        try empty.save(for: photo)
        #expect(!FileManager.default.fileExists(atPath: fxURL.path))
    }

    @Test("ImageIO encodes a valid HEIF (.heic) image on macOS")
    func heifEncodingWorks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuckDevelopHEIF-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ctx = try #require(CGContext(
            data: nil, width: 64, height: 64,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let cg = try #require(ctx.makeImage())

        let outURL = dir.appendingPathComponent("sample.heic")
        let dest = try #require(CGImageDestinationCreateWithURL(
            outURL as CFURL, UTType.heic.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))

        let src = try #require(CGImageSourceCreateWithURL(outURL as CFURL, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil))
        #expect(decoded.width == 64 && decoded.height == 64)
    }

    @Test("DevelopFXSidecar round-trips Phase 3 DepthEffectsFX (Lens Blur, 3D Relight, Atmospheric Fog)")
    func depthFXSidecarRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuckDevelopDepthFX-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let photo = dir.appendingPathComponent("DSCF0200.RAF")
        let depth = DepthEffectsFX(
            blurEnabled: true,
            focalDepth: 0.62,
            focalRange: 0.15,
            blurRadius: 14.0,
            bokehBoost: 0.5,
            relightEnabled: true,
            lightX: 0.35,
            lightY: 0.25,
            lightZ: 1.1,
            relightIntensity: 0.8,
            relightRadius: 0.6,
            relightWarmth: 0.4,
            relightAmbient: 0.05,
            fogEnabled: true,
            fogDensity: 0.55,
            fogStart: 0.25,
            fogHeightFalloff: 0.4,
            fogTintR: 0.98,
            fogTintG: 0.88,
            fogTintB: 0.72
        )
        let fx = DevelopFXSidecar(depthEffects: depth)
        #expect(!fx.isEmpty)
        try fx.save(for: photo)

        let loaded = try #require(DevelopFXSidecar.load(for: photo))
        #expect(loaded.depthEffects == depth)
    }

    @Test("GuidedPerspectiveSolver solves vertical keystone convergence and tilt cleanly")
    func guidedPerspectiveSolverWorks() throws {
        // Two vertical building edges leaning inward toward the top -> positive vertical keystone
        let leftEdge = PerspectiveGuideLine(x0: 0.25, y0: 0.1, x1: 0.20, y1: 0.9)
        let rightEdge = PerspectiveGuideLine(x0: 0.75, y0: 0.1, x1: 0.80, y1: 0.9)
        let sol = try #require(GuidedPerspectiveSolver.solve(guides: [leftEdge, rightEdge], aspectRatio: 1.5))
        #expect(sol.vertical > 2.0)
        #expect(abs(sol.rotate) < 0.5)
        #expect(sol.scale >= 1.0 && sol.scale <= 1.35)

        // Fewer than 2 valid guides returns nil
        #expect(GuidedPerspectiveSolver.solve(guides: [leftEdge], aspectRatio: 1.5) == nil)
        // Adding a 3rd centered upright guide preserves positive convergence without panicking
        let centerEdge = PerspectiveGuideLine(x0: 0.50, y0: 0.1, x1: 0.50, y1: 0.9)
        let sol3 = try #require(GuidedPerspectiveSolver.solve(guides: [leftEdge, centerEdge, rightEdge], aspectRatio: 1.5))
        #expect(sol3.vertical > 2.0)
    }

    @Test("DevelopFXSidecar round-trips Phase 4 Skin Retouch strokes")
    func retouchFXSidecarRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuckDevelopRetouchFX-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let photo = dir.appendingPathComponent("DSCF0300.RAF")
        let fx = DevelopFXSidecar(
            skinRetouchStrokes: [SkinRetouchStrokeFX(radius: 0.04, strength: 0.55, texturePreserve: 0.6, pointsXY: [0.5, 0.4])]
        )
        #expect(!fx.isEmpty)
        try fx.save(for: photo)
        let loaded = try #require(DevelopFXSidecar.load(for: photo))
        #expect(loaded == fx)
    }
}
