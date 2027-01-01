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
        #expect(decoded.repairOps == nil)
    }

    @Test("Repair ops round-trip in .duckdevelop-fx and keep sidecar non-empty")
    func repairOpsRoundTripAndBackwardCompat() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let photo = dir.appendingPathComponent("DSCF0006.RAF")

        let aiOp = RepairOpFX(
            mode: .aiRemove,
            strokes: [
                RepairStrokeFX(pointsXY: [0.1, 0.2, 0.3, 0.4], erase: false, radiusFraction: 0.02),
                RepairStrokeFX(pointsXY: [0.25, 0.35], erase: true, radiusFraction: 0.015)
            ],
            radiusFraction: 0.02,
            feather: 0.45,
            opacity: 1.0
        )
        let cloneOp = RepairOpFX(
            mode: .clone,
            strokes: [
                RepairStrokeFX(pointsXY: [0.6, 0.7, 0.65, 0.72], erase: false, radiusFraction: 0.03)
            ],
            radiusFraction: 0.03,
            feather: 0.5,
            opacity: 0.85,
            cloneSourceX: 0.4,
            cloneSourceY: 0.45
        )
        let fx = DevelopFXSidecar(repairOps: [aiOp, cloneOp])
        #expect(!fx.isEmpty)
        try fx.save(for: photo)

        let loaded = try #require(try DevelopFXSidecar.loadThrowing(for: photo))
        #expect(loaded == fx)
        #expect(loaded.repairOps?.count == 2)
        #expect(loaded.repairOps?[0].mode == .aiRemove)
        #expect(loaded.repairOps?[0].strokes.count == 2)
        #expect(loaded.repairOps?[1].mode == .clone)
        #expect(loaded.repairOps?[1].cloneSourceX == 0.4)
        #expect(loaded.repairOps?[1].cloneSourceY == 0.45)

        // Empty repairOps array counts as empty and removes sidecar on save
        let cleared = DevelopFXSidecar(repairOps: [])
        #expect(cleared.isEmpty)
        try cleared.save(for: photo)
        #expect(!FileManager.default.fileExists(atPath: DevelopFXSidecar.sidecarURL(for: photo).path))

        // Partial repairOp JSON missing optional tuning keys still decodes cleanly
        let partialJSON = Data(#"{"version":1,"repairOps":[{"strokes":[{"pointsXY":[0.5,0.5]}]}]}"#.utf8)
        let partial = try JSONDecoder().decode(DevelopFXSidecar.self, from: partialJSON)
        let op = try #require(partial.repairOps?.first)
        #expect(op.mode == .aiRemove)
        #expect(op.strokes.first?.pointsXY == [0.5, 0.5])
        #expect(op.strokes.first?.erase == false)
        #expect(op.opacity == 1.0)
    }
}
