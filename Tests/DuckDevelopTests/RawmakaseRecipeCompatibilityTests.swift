import CoreGraphics
import DuckDevelopBinding
import DuckDevelopCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

private final class TestFrameSink: FrameSink, @unchecked Sendable {
    func frame(frame _: Frame) {}
    func failed(revision _: UInt64, message _: String) {}
}

/// Verifies that DuckDevelop's `.duckdevelop` sidecar files remain byte-for-byte identical
/// to RAWmakase's native `saved_format` recipe JSON envelope.
///
/// Verified parity baseline:
/// - **DuckDevelop version:** `0.1.1` (branch `feat/ai-workflow` / PR #1)
/// - **RAWmakase version:** `0.14.0` (commit `f3baa37fb`)
/// - **DuckSort companion version:** `2.1.2`
/// - **Saved format:** `rawmakase_model::model::saved_format::to_text` / `from_text`
/// - **Base schema version:** `11` (`SCHEMA = 11`, newest supported = `19`)
/// - **Envelope keys:** `{"schema": <u32>, "pipeline": <u32>, "recipe": { ... }}`
///
/// If a future RAWmakase or DuckDevelop upgrade changes the envelope keys or base schema version,
/// this test will intentionally fail so we can inspect compatibility before upgrading.
@Suite("RAWmakase ↔ DuckDevelop Recipe File Compatibility (DuckDevelop 0.1.1 ↔ RAWmakase 0.14.0 / schema 11)")
struct RawmakaseRecipeCompatibilityTests {
    static let verifiedDuckDevelopVersion = "0.1.1"
    static let verifiedRawmakaseVersion = "0.14.0"
    static let verifiedRawmakaseCommit = "f3baa37fb"
    static let verifiedBaseSchema = 11

    private static func makeTempPhoto(in dir: URL) throws -> URL {
        let w = 64, h = 64
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "Test", code: 1)
        }
        ctx.setFillColor(red: 0.35, green: 0.55, blue: 0.72, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        guard let cg = ctx.makeImage() else {
            throw NSError(domain: "Test", code: 2)
        }
        let url = dir.appendingPathComponent("sample.png")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NSError(domain: "Test", code: 3)
        }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "Test", code: 4)
        }
        return url
    }

    @Test("DuckDevelop .duckdevelop sidecar is byte-for-byte identical to RAWmakase recipe JSON and round-trips cleanly")
    func duckDevelopAndRawmakaseRecipeRoundTrip() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("dd-compat-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let dataDir = tmp.appendingPathComponent("data", isDirectory: true)
        let cacheDir = tmp.appendingPathComponent("cache", isDirectory: true)
        try fm.createDirectory(at: dataDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let photoURL = try Self.makeTempPhoto(in: tmp)
        let cfg = Config(
            dataDir: dataDir.path,
            cacheDir: cacheDir.path,
            buildId: "duckdevelop-compat-test",
            gpu: false
        )
        let editor = try Editor(config: cfg, sink: TestFrameSink())

        // 1. Open photo and apply representative RAWmakase develop edits
        let key1 = editor.ask()
        _ = try editor.open(key: key1, path: photoURL.path, recipePath: nil)
        _ = try editor.setParameter(key: key1, name: "exposure", value: 0.85, held: false)
        _ = try editor.setParameter(key: key1, name: "contrast", value: 0.24, held: false)
        _ = try editor.setParameter(key: key1, name: "highlights", value: -0.35, held: false)
        _ = try editor.setParameter(key: key1, name: "shadows", value: 0.42, held: false)
        _ = try editor.setParameter(key: key1, name: "vibrance", value: 0.18, held: false)
        _ = try editor.setParameter(key: key1, name: "saturation", value: -0.10, held: false)

        // 2. Save as .duckdevelop (DuckDevelop's native sidecar)
        let duckDevelopURL = DevelopMath.sidecarURL(for: photoURL)
        #expect(duckDevelopURL.pathExtension == "duckdevelop")
        try editor.saveEdit(key: key1, path: duckDevelopURL.path)

        let duckText = try String(contentsOf: duckDevelopURL, encoding: .utf8)
        let duckData = Data(duckText.utf8)

        // Verify strict RAWmakase 0.14.0 (commit f3baa37fb) saved_format envelope:
        // { "schema": 11, "pipeline": 11, "recipe": { ... } }
        let parsed = try JSONSerialization.jsonObject(with: duckData) as? [String: Any]
        #expect(parsed != nil, ".duckdevelop must be a valid RAWmakase JSON object")
        #expect(parsed?["schema"] as? Int == Self.verifiedBaseSchema,
                "Expected RAWmakase \(Self.verifiedRawmakaseVersion) base schema \(Self.verifiedBaseSchema)")
        #expect(parsed?["pipeline"] as? Int == Self.verifiedBaseSchema,
                "Expected RAWmakase \(Self.verifiedRawmakaseVersion) pipeline \(Self.verifiedBaseSchema)")
        let recipeObj = parsed?["recipe"] as? [String: Any]
        #expect(recipeObj != nil, "RAWmakase envelope must contain a 'recipe' object")
        #expect(recipeObj?["exposure"] != nil, "RAWmakase recipe object must contain 'exposure'")

        // 3. Copy the exact text to a RAWmakase-named sidecar and reload via RAWmakase's Recipe::load_from
        let rawmakaseURL = tmp.appendingPathComponent("sample.rawmakase")
        try duckText.write(to: rawmakaseURL, atomically: true, encoding: .utf8)

        let key2 = editor.ask()
        let reopened = try editor.open(key: key2, path: photoURL.path, recipePath: rawmakaseURL.path)

        func controlValue(_ id: String) -> Float? {
            reopened.state.controls.first(where: { $0.id == id })?.value
        }

        #expect(abs((controlValue("exposure") ?? 0) - 0.85) < 0.01)
        #expect(abs((controlValue("contrast") ?? 0) - 0.24) < 0.01)
        #expect(abs((controlValue("highlights") ?? 0) - (-0.35)) < 0.01)
        #expect(abs((controlValue("shadows") ?? 0) - 0.42) < 0.01)
        #expect(abs((controlValue("vibrance") ?? 0) - 0.18) < 0.01)
        #expect(abs((controlValue("saturation") ?? 0) - (-0.10)) < 0.01)

        // 4. Re-save from the reloaded RAWmakase session and verify byte-for-byte identical text
        let resavedURL = tmp.appendingPathComponent("sample_resaved.duckdevelop")
        try editor.saveEdit(key: key2, path: resavedURL.path)
        let resavedText = try String(contentsOf: resavedURL, encoding: .utf8)
        #expect(resavedText == duckText, "Re-saved .duckdevelop text must be byte-for-byte identical to RAWmakase recipe text")
    }
}
