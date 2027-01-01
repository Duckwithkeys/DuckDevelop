import CryptoKit
import Foundation
import Testing
@testable import DuckDevelopCore

@Suite("GitHub Releases Auto-Updater Core Tests")
struct AppUpdateCoreTests {
    @Test("AppVersion parses prefixes, pre-releases, build metadata, and rejects invalid strings")
    func appVersionParsingAndComparison() throws {
        let v043 = try #require(AppVersion("v0.4.3"))
        let v043NoPrefix = try #require(AppVersion("0.4.3"))
        let v0410 = try #require(AppVersion("V0.4.10"))
        let v05 = try #require(AppVersion("0.5"))
        let v100Beta = try #require(AppVersion("v1.0.0-beta.1+build.42"))

        #expect(v043 == v043NoPrefix)
        #expect(v043 < v0410)
        #expect(v0410 < v05)
        #expect(v05 < v100Beta)
        #expect(v05.description == "0.5.0")
        #expect(v100Beta.description == "1.0.0")
        #expect(AppVersion("") == nil)
        #expect(AppVersion("not-a-version") == nil)
        #expect(AppVersion("1.2.3.4") == nil)
        #expect(AppVersion("1..2") == nil)
        #expect(AppVersion("-1.0.0") == nil)
    }

    @Test("AppUpdateHelpers.isNewer compares release tag against installed version")
    func isNewerComparison() {
        #expect(AppUpdateHelpers.isNewer(releaseTag: "v0.4.5", than: "0.4.4"))
        #expect(!AppUpdateHelpers.isNewer(releaseTag: "v0.4.4", than: "0.4.4"))
        #expect(!AppUpdateHelpers.isNewer(releaseTag: "v0.4.3", than: "0.4.4"))
        #expect(!AppUpdateHelpers.isNewer(releaseTag: "invalid", than: "0.4.4"))
    }

    @Test("GitHubRelease decodes optional digest and prefers DuckDevelop DMG asset")
    func githubReleaseDecodeAndAssetSelection() throws {
        let jsonWithDigest = """
        {
          "tag_name": "v0.4.5",
          "name": "DuckDevelop v0.4.5",
          "body": "Auto-updater release.",
          "html_url": "https://github.com/Duckwithkeys/DuckDevelop/releases/tag/v0.4.5",
          "published_at": "2026-12-31T22:00:00Z",
          "assets": [
            {
              "name": "checksums.txt",
              "browser_download_url": "https://github.com/Duckwithkeys/DuckDevelop/releases/download/v0.4.5/checksums.txt",
              "size": 128
            },
            {
              "name": "OtherTool.dmg",
              "browser_download_url": "https://github.com/Duckwithkeys/DuckDevelop/releases/download/v0.4.5/OtherTool.dmg",
              "size": 1000
            },
            {
              "name": "DuckDevelop-v0.4.5.dmg",
              "browser_download_url": "https://github.com/Duckwithkeys/DuckDevelop/releases/download/v0.4.5/DuckDevelop-v0.4.5.dmg",
              "size": 44407313,
              "digest": "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
            }
          ]
        }
        """
        let release = try JSONDecoder().decode(GitHubRelease.self, from: Data(jsonWithDigest.utf8))
        #expect(release.tagName == "v0.4.5")
        let dmg = try #require(release.dmgAsset)
        #expect(dmg.name == "DuckDevelop-v0.4.5.dmg")
        #expect(dmg.size == 44407313)
        #expect(AppUpdateHelpers.expectedSHA256Hex(fromDigest: dmg.digest) == "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")

        let jsonNoDigest = """
        {
          "tag_name": "v0.4.4",
          "name": "DuckDevelop v0.4.4",
          "body": "",
          "html_url": "https://github.com/Duckwithkeys/DuckDevelop/releases/tag/v0.4.4",
          "assets": [
            {
              "name": "app.dmg",
              "browser_download_url": "https://github.com/Duckwithkeys/DuckDevelop/releases/download/v0.4.4/app.dmg",
              "size": 2048
            }
          ]
        }
        """
        let legacy = try JSONDecoder().decode(GitHubRelease.self, from: Data(jsonNoDigest.utf8))
        #expect(legacy.dmgAsset?.name == "app.dmg")
        #expect(legacy.dmgAsset?.digest == nil)
        #expect(AppUpdateHelpers.expectedSHA256Hex(fromDigest: nil) == nil)
        #expect(AppUpdateHelpers.expectedSHA256Hex(fromDigest: "md5:abc") == nil)
    }

    @Test("sanitizedDMGFilename strips slashes and traversal sequences")
    func sanitizedFilename() {
        #expect(AppUpdateHelpers.sanitizedDMGFilename(tagName: "v0.4.5") == "DuckDevelop-v0.4.5.dmg")
        #expect(AppUpdateHelpers.sanitizedDMGFilename(tagName: "../evil/tag\\1") == "DuckDevelop---evil-tag-1.dmg")
        #expect(AppUpdateHelpers.sanitizedDMGFilename(tagName: "  ") == "DuckDevelop-latest.dmg")
    }

    @Test("canInstallInPlace requires a writable .app bundle")
    func canInstallInPlaceCheck() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-update-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let appBundle = temp.appendingPathComponent("DuckDevelop.app", isDirectory: true)
        try FileManager.default.createDirectory(at: appBundle, withIntermediateDirectories: true)
        #expect(AppUpdateHelpers.canInstallInPlace(bundleURL: appBundle))

        let plainBinary = temp.appendingPathComponent("DuckDevelop")
        try Data().write(to: plainBinary)
        #expect(!AppUpdateHelpers.canInstallInPlace(bundleURL: plainBinary))
    }

    @Test("verifySHA256 streams file and validates matching and mismatched digests")
    func verifySHA256StreamsFile() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-sha256-test-\(UUID().uuidString).dmg")
        defer { try? FileManager.default.removeItem(at: temp) }

        let payload = Data("DuckDevelop DMG verification payload".utf8)
        try payload.write(to: temp)
        let expectedHex = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()

        #expect(try AppUpdateHelpers.verifySHA256(fileURL: temp, expectedHex: expectedHex))
        #expect(try AppUpdateHelpers.verifySHA256(fileURL: temp, expectedHex: expectedHex.uppercased()))
        #expect(try !AppUpdateHelpers.verifySHA256(fileURL: temp, expectedHex: String(repeating: "0", count: 64)))
        #expect(try !AppUpdateHelpers.verifySHA256(fileURL: temp, expectedHex: "short"))
    }

    @Test("requireSHA256Hex fails closed on missing or malformed digests")
    func requireSHA256HexFailsClosed() throws {
        let validUpper = "SHA256:0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
        let hex = try AppUpdateHelpers.requireSHA256Hex(fromDigest: validUpper)
        #expect(hex == "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")

        for bad in [nil, "", "   ", "md5:abc", "sha256:1234", "sha256:" + String(repeating: "g", count: 64)] {
            #expect(throws: AppUpdateValidationError.missingOrMalformedDigest) {
                _ = try AppUpdateHelpers.requireSHA256Hex(fromDigest: bad)
            }
        }
    }

    @Test("validateStagedBundle checks bundle ID, strictly newer version, and release tag match")
    func validateStagedBundleChecks() throws {
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-staged-plist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        func writePlist(_ dict: [String: Any], name: String) throws -> URL {
            let url = temp.appendingPathComponent(name)
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: url)
            return url
        }

        let validURL = try writePlist([
            "CFBundleIdentifier": "com.duckwithkeys.DuckDevelop",
            "CFBundleShortVersionString": "0.4.6",
        ], name: "Valid.plist")
        try AppUpdateHelpers.validateStagedBundle(
            infoPlistURL: validURL,
            expectedBundleID: "com.duckwithkeys.DuckDevelop",
            currentVersion: "0.4.5",
            releaseTag: "v0.4.6"
        )

        let wrongIDURL = try writePlist([
            "CFBundleIdentifier": "com.attacker.FakeApp",
            "CFBundleShortVersionString": "0.4.6",
        ], name: "WrongID.plist")
        #expect(throws: AppUpdateValidationError.bundleIdentifierMismatch(
            expected: "com.duckwithkeys.DuckDevelop",
            actual: "com.attacker.FakeApp"
        )) {
            try AppUpdateHelpers.validateStagedBundle(
                infoPlistURL: wrongIDURL,
                expectedBundleID: "com.duckwithkeys.DuckDevelop",
                currentVersion: "0.4.5",
                releaseTag: "v0.4.6"
            )
        }

        let sameVersionURL = try writePlist([
            "CFBundleIdentifier": "com.duckwithkeys.DuckDevelop",
            "CFBundleShortVersionString": "0.4.5",
        ], name: "SameVersion.plist")
        #expect(throws: AppUpdateValidationError.versionNotNewer(staged: "0.4.5", current: "0.4.5")) {
            try AppUpdateHelpers.validateStagedBundle(
                infoPlistURL: sameVersionURL,
                expectedBundleID: "com.duckwithkeys.DuckDevelop",
                currentVersion: "0.4.5",
                releaseTag: "v0.4.5"
            )
        }

        let downgradeURL = try writePlist([
            "CFBundleIdentifier": "com.duckwithkeys.DuckDevelop",
            "CFBundleShortVersionString": "0.4.4",
        ], name: "Downgrade.plist")
        #expect(throws: AppUpdateValidationError.versionNotNewer(staged: "0.4.4", current: "0.4.5")) {
            try AppUpdateHelpers.validateStagedBundle(
                infoPlistURL: downgradeURL,
                expectedBundleID: "com.duckwithkeys.DuckDevelop",
                currentVersion: "0.4.5",
                releaseTag: "v0.4.4"
            )
        }

        #expect(throws: AppUpdateValidationError.versionDoesNotMatchReleaseTag(
            staged: "0.4.6",
            releaseTag: "v0.4.7"
        )) {
            try AppUpdateHelpers.validateStagedBundle(
                infoPlistURL: validURL,
                expectedBundleID: "com.duckwithkeys.DuckDevelop",
                currentVersion: "0.4.5",
                releaseTag: "v0.4.7"
            )
        }

        let missingURL = temp.appendingPathComponent("Missing.plist")
        #expect(throws: AppUpdateValidationError.unreadableInfoPlist) {
            try AppUpdateHelpers.validateStagedBundle(
                infoPlistURL: missingURL,
                expectedBundleID: "com.duckwithkeys.DuckDevelop",
                currentVersion: "0.4.5",
                releaseTag: "v0.4.6"
            )
        }
    }
}
