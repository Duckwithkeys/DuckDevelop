//
//  DevelopFXSidecarSafetyTests.swift
//  DuckDevelopTests
//
//  Regression tests for `.duckdevelop-fx` load safety: partial files decode with
//  defaults, damaged files throw instead of being treated as empty, and the write guard
//  keeps autosave from overwriting or deleting a sidecar that failed to load.
//

import Foundation
import Testing
@testable import DuckDevelopCore

@Suite("DevelopFXSidecar load safety")
struct DevelopFXSidecarSafetyTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuckDevelopFXSafety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Partial sidecar missing keys decodes with defaults")
    func partialSidecarDecodesWithDefaults() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = dir.appendingPathComponent("DSCF0001.RAF")
        let json = """
        {
          "lutPath": "/tmp/film.cube",
          "depthEffects": { "blurEnabled": true, "focalDepth": 0.4 },
          "skinRetouchStrokes": [ { "pointsXY": [0.5, 0.5] } ]
        }
        """
        try Data(json.utf8).write(to: DevelopFXSidecar.sidecarURL(for: photo))

        let fx = try #require(try DevelopFXSidecar.loadThrowing(for: photo))
        #expect(fx.version == 1)
        #expect(fx.lutPath == "/tmp/film.cube")
        #expect(fx.lutIntensity == 1.0)
        #expect(fx.jpegDenoiseEnabled == false)
        #expect(fx.jpegDenoiseStrength == 0.75)
        let depth = try #require(fx.depthEffects)
        #expect(depth.blurEnabled)
        #expect(depth.focalDepth == 0.4)
        #expect(depth.focalRange == DepthEffectsFX().focalRange)
        #expect(depth.fogTintB == DepthEffectsFX().fogTintB)
        let stroke = try #require(fx.skinRetouchStrokes?.first)
        #expect(stroke.pointsXY == [0.5, 0.5])
        #expect(stroke.strength == 0.65)
        #expect(!fx.isEmpty)
    }

    @Test("Missing sidecar loads as nil without throwing")
    func missingSidecarIsNil() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = dir.appendingPathComponent("DSCF0002.RAF")
        #expect(try DevelopFXSidecar.loadThrowing(for: photo) == nil)
    }

    @Test("Corrupt sidecar throws and is left on disk")
    func corruptSidecarThrows() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = dir.appendingPathComponent("DSCF0003.RAF")
        let fxURL = DevelopFXSidecar.sidecarURL(for: photo)
        let corrupt = Data("{ \"lutPath\": ".utf8)
        try corrupt.write(to: fxURL)

        #expect(throws: (any Error).self) {
            _ = try DevelopFXSidecar.loadThrowing(for: photo)
        }
        #expect(DevelopFXSidecar.load(for: photo) == nil)
        #expect(try Data(contentsOf: fxURL) == corrupt)
    }

    @Test("Load-failure guard blocks writes so a corrupt sidecar survives autosave")
    func loadFailureGuardProtectsCorruptSidecar() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let raw = dir.appendingPathComponent("DSCF0004.RAF")
        let jpeg = dir.appendingPathComponent("DSCF0004.JPG")
        let fxURL = DevelopFXSidecar.sidecarURL(for: raw)
        let corrupt = Data("not json".utf8)
        try corrupt.write(to: fxURL)

        var failures = FXSidecarLoadFailures()
        do {
            _ = try DevelopFXSidecar.loadThrowing(for: raw)
            Issue.record("Expected corrupt sidecar to throw")
        } catch {
            failures.markFailed(photoURL: raw)
        }
        // The JPEG companion shares the same sidecar file, so it is blocked too.
        #expect(!failures.allowsWrite(for: raw))
        #expect(!failures.allowsWrite(for: jpeg))

        // Mirror the model's autosave: an empty sidecar would delete the file if allowed.
        for u in [raw, jpeg] where failures.allowsWrite(for: u) {
            try DevelopFXSidecar().save(for: u)
        }
        #expect(try Data(contentsOf: fxURL) == corrupt)

        failures.clear(photoURL: raw)
        #expect(failures.allowsWrite(for: jpeg))
        #expect(failures.isEmpty)
    }

    @Test("Bypassed LUT keeps its choice on disk but exports no LUT")
    func bypassedLUTIsKeptButNotExported() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = dir.appendingPathComponent("DSCF0005.RAF")
        let fxURL = DevelopFXSidecar.sidecarURL(for: photo)

        let bypassed = DevelopFXSidecar(lutPath: "/tmp/film.cube", lutIntensity: 0.7, lutEnabled: false)
        #expect(bypassed.effectiveLUTPath == nil)
        // A bypassed LUT alone must not count as empty, or save() would delete the file.
        #expect(!bypassed.isEmpty)
        try bypassed.save(for: photo)
        #expect(FileManager.default.fileExists(atPath: fxURL.path))

        let loaded = try #require(try DevelopFXSidecar.loadThrowing(for: photo))
        #expect(loaded == bypassed)
        #expect(loaded.lutPath == "/tmp/film.cube")
        #expect(loaded.effectiveLUTPath == nil)

        // Turning the section back on restores the LUT for exports.
        var enabled = loaded
        enabled.lutEnabled = true
        #expect(enabled.effectiveLUTPath == "/tmp/film.cube")
    }

    @Test("Enabled LUT sidecars omit lutEnabled and older files default to enabled")
    func enabledLUTEncodingIsUnchanged() throws {
        let fx = DevelopFXSidecar(lutPath: "/tmp/film.cube", lutIntensity: 0.5)
        let json = try #require(String(data: try JSONEncoder().encode(fx), encoding: .utf8))
        #expect(!json.contains("lutEnabled"))

        let legacy = Data(#"{"version":1,"lutPath":"/tmp/film.cube","lutIntensity":0.5}"#.utf8)
        let decoded = try JSONDecoder().decode(DevelopFXSidecar.self, from: legacy)
        #expect(decoded.lutEnabled)
        #expect(decoded.effectiveLUTPath == "/tmp/film.cube")
    }
}
