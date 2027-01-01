//
//  AppUpdateCore.swift
//  DuckDevelopCore
//
//  Pure, testable semantic-version parsing, GitHub Release model decoding,
//  DMG asset selection, filename sanitization, and SHA-256 verification helpers.
//

import CryptoKit
import Foundation

public struct AppVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public var description: String { "\(major).\(minor).\(patch)" }

    public init?(_ raw: String) {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        // Reject strings starting with pre-release/build/sign delimiters (e.g. "-1.0.0").
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-"), !trimmed.hasPrefix("+") else { return nil }
        // Strip optional pre-release or build metadata (-beta.1, +123).
        let core = trimmed.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? trimmed
        let rawParts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard !rawParts.isEmpty, rawParts.count <= 3 else { return nil }
        var nums: [Int] = []
        nums.reserveCapacity(rawParts.count)
        for part in rawParts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(part), value >= 0 else {
                return nil
            }
            nums.append(value)
        }
        self.major = nums[0]
        self.minor = nums.count > 1 ? nums[1] : 0
        self.patch = nums.count > 2 ? nums[2] : 0
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }
}

public struct GitHubRelease: Decodable, Equatable, Sendable {
    public struct Asset: Decodable, Equatable, Sendable {
        public let name: String
        public let browserDownloadURL: URL
        public let size: Int64
        public let digest: String?

        public enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case size
            case digest
        }

        public init(name: String, browserDownloadURL: URL, size: Int64, digest: String? = nil) {
            self.name = name
            self.browserDownloadURL = browserDownloadURL
            self.size = size
            self.digest = digest
        }
    }

    public let tagName: String
    public let name: String
    public let body: String
    public let htmlURL: URL
    public let publishedAt: String?
    public let assets: [Asset]

    public enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case assets
    }

    public init(
        tagName: String,
        name: String,
        body: String,
        htmlURL: URL,
        publishedAt: String? = nil,
        assets: [Asset]
    ) {
        self.tagName = tagName
        self.name = name
        self.body = body
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
        self.assets = assets
    }

    /// Selects the preferred `.dmg` asset (preferring one named after DuckDevelop).
    public var dmgAsset: Asset? {
        let dmgs = assets.filter { $0.name.lowercased().hasSuffix(".dmg") }
        return dmgs.first(where: { $0.name.lowercased().contains("duckdevelop") }) ?? dmgs.first
    }
}

public enum AppUpdateValidationError: Error, LocalizedError, Equatable, Sendable {
    case missingOrMalformedDigest
    case unreadableInfoPlist
    case missingBundleIdentifier
    case bundleIdentifierMismatch(expected: String, actual: String)
    case missingOrInvalidStagedVersion(String?)
    case invalidCurrentVersion(String)
    case versionNotNewer(staged: String, current: String)
    case versionDoesNotMatchReleaseTag(staged: String, releaseTag: String)

    public var errorDescription: String? {
        switch self {
        case .missingOrMalformedDigest:
            return "This release is missing a valid SHA-256 digest. Please verify and download it manually from GitHub Releases."
        case .unreadableInfoPlist:
            return "The downloaded update bundle is missing a readable Info.plist."
        case .missingBundleIdentifier:
            return "The downloaded update bundle is missing CFBundleIdentifier."
        case .bundleIdentifierMismatch(let expected, let actual):
            return "Update bundle identifier mismatch (expected \(expected), got \(actual))."
        case .missingOrInvalidStagedVersion(let raw):
            return "The downloaded update has an invalid version (\(raw ?? "missing"))."
        case .invalidCurrentVersion(let raw):
            return "Could not parse installed app version (\(raw))."
        case .versionNotNewer(let staged, let current):
            return "Update version \(staged) is not newer than installed version \(current)."
        case .versionDoesNotMatchReleaseTag(let staged, let releaseTag):
            return "Update version \(staged) does not match release tag \(releaseTag)."
        }
    }
}

public enum AppUpdateHelpers {
    public static func isNewer(releaseTag: String, than installedVersion: String) -> Bool {
        guard let latest = AppVersion(releaseTag),
              let current = AppVersion(installedVersion) else {
            return false
        }
        return latest > current
    }

    public static func canInstallInPlace(bundleURL: URL) -> Bool {
        guard bundleURL.pathExtension.lowercased() == "app" else { return false }
        let fm = FileManager.default
        let parent = bundleURL.deletingLastPathComponent()
        return fm.isWritableFile(atPath: parent.path) && fm.isWritableFile(atPath: bundleURL.path)
    }

    public static func sanitizedDMGFilename(tagName: String) -> String {
        var safe = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        safe = safe.replacingOccurrences(of: "/", with: "-")
        safe = safe.replacingOccurrences(of: "\\", with: "-")
        while safe.contains("..") {
            safe = safe.replacingOccurrences(of: "..", with: "-")
        }
        if safe.isEmpty {
            safe = "latest"
        }
        return "DuckDevelop-\(safe).dmg"
    }

    /// Extracts a lowercase 64-char hex digest from GitHub's `"sha256:<hex>"` asset field.
    public static func expectedSHA256Hex(fromDigest digest: String?) -> String? {
        guard let raw = digest?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        let prefix = "sha256:"
        guard lower.hasPrefix(prefix) else { return nil }
        let hex = String(lower.dropFirst(prefix.count))
        guard hex.count == 64,
              hex.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
            return nil
        }
        return hex
    }

    /// Fails closed when a release asset digest is missing or malformed.
    public static func requireSHA256Hex(fromDigest digest: String?) throws -> String {
        guard let hex = expectedSHA256Hex(fromDigest: digest) else {
            throw AppUpdateValidationError.missingOrMalformedDigest
        }
        return hex
    }

    /// Validates a staged `.app` bundle's `Contents/Info.plist` before swapping it into place.
    /// Rejects bundle ID mismatches, downgrades/same-version installs, and tag-vs-plist mismatches.
    public static func validateStagedBundle(
        infoPlistURL: URL,
        expectedBundleID: String,
        currentVersion: String,
        releaseTag: String
    ) throws {
        let data: Data
        let plistObject: Any
        do {
            data = try Data(contentsOf: infoPlistURL)
            plistObject = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw AppUpdateValidationError.unreadableInfoPlist
        }
        guard let plist = plistObject as? [String: Any] else {
            throw AppUpdateValidationError.unreadableInfoPlist
        }

        guard let actualBundleID = plist["CFBundleIdentifier"] as? String, !actualBundleID.isEmpty else {
            throw AppUpdateValidationError.missingBundleIdentifier
        }
        guard actualBundleID == expectedBundleID else {
            throw AppUpdateValidationError.bundleIdentifierMismatch(expected: expectedBundleID, actual: actualBundleID)
        }

        let rawStagedVersion = plist["CFBundleShortVersionString"] as? String
        guard let stagedVersionString = rawStagedVersion,
              let stagedVersion = AppVersion(stagedVersionString) else {
            throw AppUpdateValidationError.missingOrInvalidStagedVersion(rawStagedVersion)
        }
        guard let installedVersion = AppVersion(currentVersion) else {
            throw AppUpdateValidationError.invalidCurrentVersion(currentVersion)
        }
        guard stagedVersion > installedVersion else {
            throw AppUpdateValidationError.versionNotNewer(
                staged: stagedVersion.description,
                current: installedVersion.description
            )
        }
        if let tagVersion = AppVersion(releaseTag), stagedVersion != tagVersion {
            throw AppUpdateValidationError.versionDoesNotMatchReleaseTag(
                staged: stagedVersion.description,
                releaseTag: releaseTag
            )
        }
    }

    /// Streams `fileURL` in 1 MiB chunks through CryptoKit SHA-256 and compares to `expectedHex`.
    public static func verifySHA256(fileURL: URL, expectedHex: String) throws -> Bool {
        let normalizedExpected = expectedHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedExpected.count == 64 else { return false }
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        let chunkSize = 1_048_576
        while true {
            guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                break
            }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        let actualHex = digest.map { String(format: "%02x", $0) }.joined()
        return actualHex == normalizedExpected
    }
}
