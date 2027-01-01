//
//  AppUpdateService.swift
//  DuckDevelop
//
//  Native zero-dependency update checker backed by GitHub Releases.
//  Checks https://api.github.com/repos/Duckwithkeys/DuckDevelop/releases/latest,
//  compares semantic versions, requires verified SHA-256 DMG digests, and
//  installs updates in place with automatic relaunch (or opens the DMG).
//

import AppKit
import DuckDevelopCore
import Foundation

@MainActor
final class AppUpdateService: ObservableObject {
    static let shared = AppUpdateService()

    static let latestReleaseEndpoint = URL(string: "https://api.github.com/repos/Duckwithkeys/DuckDevelop/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/Duckwithkeys/DuckDevelop/releases")!
    static let autoCheckKey = "duckdevelop.autoCheckForUpdates"
    static let fallbackShortVersion = "0.4.6"
    static let fallbackBuildNumber = "48"

    enum State: Equatable {
        case idle
        case checking
        case upToDate(checkedAt: Date)
        case available(release: GitHubRelease, latestVersion: String)
        case downloading(release: GitHubRelease)
        case installing(release: GitHubRelease)
        case downloaded(release: GitHubRelease, dmgURL: URL)
        case failed(message: String)
    }

    @Published private(set) var state: State = .idle
    @Published var autoCheckEnabled: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckEnabled, forKey: Self.autoCheckKey)
        }
    }

    private var hasCheckedOnLaunch = false

    private init() {
        if UserDefaults.standard.object(forKey: Self.autoCheckKey) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = UserDefaults.standard.bool(forKey: Self.autoCheckKey)
        }
    }

    var currentVersionString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? Self.fallbackShortVersion
    }

    var currentBuildString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
            ?? Self.fallbackBuildNumber
    }

    var availableUpdateVersion: String? {
        switch state {
        case .available(_, let version):
            return version
        case .downloading(let release), .installing(let release), .downloaded(let release, _):
            return release.tagName
        default:
            return nil
        }
    }

    /// True when DuckDevelop is running from a writable `.app` bundle (e.g. `/Applications/DuckDevelop.app`)
    /// so updates can swap in place and relaunch automatically without manual DMG dragging.
    var canInstallInPlace: Bool {
        AppUpdateHelpers.canInstallInPlace(bundleURL: Bundle.main.bundleURL)
    }

    func checkOnLaunchIfEnabled() {
        guard autoCheckEnabled, !hasCheckedOnLaunch else { return }
        let env = ProcessInfo.processInfo.environment
        // Never hit the network during unit tests or headless export jobs.
        if env["XCTestConfigurationFilePath"] != nil
            || env["LLVM_PROFILE_FILE"] != nil
            || ProcessInfo.processInfo.processName.contains("swiftpm-testing-helper")
            || CommandLine.arguments.contains(where: { $0.hasPrefix("--export-job=") }) {
            return
        }
        hasCheckedOnLaunch = true
        Task {
            await checkForUpdates(userInitiated: false)
        }
    }

    func checkForUpdates(userInitiated: Bool = true) async {
        if case .checking = state { return }
        if case .downloading = state { return }
        if case .installing = state { return }

        if userInitiated {
            state = .checking
        }

        var request = URLRequest(url: Self.latestReleaseEndpoint)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("DuckDevelop/\(currentVersionString)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
            if let latest = AppVersion(release.tagName),
               AppUpdateHelpers.isNewer(releaseTag: release.tagName, than: currentVersionString) {
                state = .available(release: release, latestVersion: "v\(latest.description)")
            } else {
                state = .upToDate(checkedAt: Date())
            }
        } catch {
            if userInitiated {
                state = .failed(message: "Could not check GitHub for updates. Check your internet connection and try again.")
            }
        }
    }

    /// Downloads the release DMG, requires a verified SHA-256 digest,
    /// extracts & verifies `DuckDevelop.app`, swaps it in place over the running bundle,
    /// and relaunches automatically. Falls back to opening the DMG if not running from a
    /// writable `.app` bundle.
    func installAndRelaunch(for release: GitHubRelease) async {
        guard canInstallInPlace else {
            await downloadAndOpenDMG(for: release)
            return
        }
        guard let asset = release.dmgAsset else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }

        let expectedHex: String
        do {
            expectedHex = try AppUpdateHelpers.requireSHA256Hex(fromDigest: asset.digest)
        } catch {
            state = .failed(message: error.localizedDescription)
            return
        }

        state = .downloading(release: release)

        let targetAppURL = Bundle.main.bundleURL
        let targetParent = targetAppURL.deletingLastPathComponent()
        let expectedBundleID = Bundle.main.bundleIdentifier ?? "com.duckwithkeys.DuckDevelop"
        let installedVersion = currentVersionString
        let releaseTag = release.tagName
        let workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuckDevelopUpdate-\(UUID().uuidString)", isDirectory: true)
        let dmgPath = workDir.appendingPathComponent("DuckDevelop.dmg")
        let mountDir = workDir.appendingPathComponent("mount", isDirectory: true)
        // Stage in the same parent directory as targetAppURL so mv is an atomic same-volume rename.
        let stagedAppURL = targetParent
            .appendingPathComponent(".DuckDevelop.app.update-\(UUID().uuidString)", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
            var request = URLRequest(url: asset.browserDownloadURL)
            request.setValue("DuckDevelop/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
            let (tempURL, response) = try await URLSession.shared.download(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: tempURL, to: dmgPath)

            let valid = try await Task.detached(priority: .userInitiated) {
                try AppUpdateHelpers.verifySHA256(fileURL: dmgPath, expectedHex: expectedHex)
            }.value
            guard valid else {
                throw NSError(domain: "AppUpdateService", code: -2, userInfo: [
                    NSLocalizedDescriptionKey: "Downloaded DMG failed SHA-256 verification."
                ])
            }

            state = .installing(release: release)

            // Mount, extract, and verify off the main actor so UI stays responsive.
            try await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)

                try Self.runTool("/usr/bin/hdiutil", arguments: [
                    "attach", dmgPath.path, "-nobrowse", "-readonly", "-quiet", "-mountpoint", mountDir.path
                ])
                defer {
                    _ = try? Self.runTool("/usr/bin/hdiutil", arguments: [
                        "detach", mountDir.path, "-quiet", "-force"
                    ])
                }

                let mountedApp = mountDir.appendingPathComponent("DuckDevelop.app")
                guard fm.fileExists(atPath: mountedApp.path) else {
                    throw CocoaError(.fileNoSuchFile)
                }
                try Self.runTool("/usr/bin/ditto", arguments: [mountedApp.path, stagedAppURL.path])
                try Self.runTool("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", stagedAppURL.path])
                let stagedInfoPlistURL = stagedAppURL
                    .appendingPathComponent("Contents", isDirectory: true)
                    .appendingPathComponent("Info.plist")
                try AppUpdateHelpers.validateStagedBundle(
                    infoPlistURL: stagedInfoPlistURL,
                    expectedBundleID: expectedBundleID,
                    currentVersion: installedVersion,
                    releaseTag: releaseTag
                )
            }.value

            // Spawn a detached helper that waits for this PID to exit, re-verifies the staged bundle,
            // performs an atomic same-volume swap, and restores the backup if relaunch fails.
            let pid = ProcessInfo.processInfo.processIdentifier
            let script = """
            PID="$1"
            STAGED="$2"
            TARGET="$3"
            WORKDIR="$4"
            BACKUP="${TARGET}.previous.$$"
            FAILED="${TARGET}.failed.$$"

            while kill -0 "$PID" 2>/dev/null; do
                sleep 0.2
            done

            if ! /usr/bin/codesign --verify --deep --strict "$STAGED" >/dev/null 2>&1; then
                rm -rf "$STAGED" "$WORKDIR"
                exit 1
            fi

            if mv "$TARGET" "$BACKUP"; then
                if mv "$STAGED" "$TARGET"; then
                    if open -n "$TARGET"; then
                        rm -rf "$BACKUP" "$WORKDIR"
                        exit 0
                    fi
                    mv "$TARGET" "$FAILED" 2>/dev/null || rm -rf "$TARGET"
                    if [ ! -e "$TARGET" ]; then
                        mv "$BACKUP" "$TARGET"
                    fi
                    rm -rf "$FAILED" "$STAGED" "$WORKDIR"
                    exit 1
                else
                    if [ ! -e "$TARGET" ]; then
                        mv "$BACKUP" "$TARGET"
                    fi
                fi
            fi
            rm -rf "$STAGED" "$WORKDIR"
            exit 1
            """

            let helper = Process()
            helper.executableURL = URL(fileURLWithPath: "/bin/sh")
            helper.arguments = ["-c", script, "duckdevelop-updater", "\(pid)", stagedAppURL.path, targetAppURL.path, workDir.path]
            helper.standardOutput = FileHandle.nullDevice
            helper.standardError = FileHandle.nullDevice
            try helper.run()

            NSApp.terminate(nil)
        } catch let validationError as AppUpdateValidationError {
            try? FileManager.default.removeItem(at: stagedAppURL)
            try? FileManager.default.removeItem(at: workDir)
            state = .failed(message: validationError.localizedDescription)
        } catch {
            try? FileManager.default.removeItem(at: stagedAppURL)
            try? FileManager.default.removeItem(at: workDir)
            state = .failed(message: "Could not install \(release.tagName) automatically. Use Download DMG or GitHub Releases instead.")
        }
    }

    func downloadAndOpenDMG(for release: GitHubRelease) async {
        guard let asset = release.dmgAsset else {
            NSWorkspace.shared.open(release.htmlURL)
            return
        }

        let expectedHex: String
        do {
            expectedHex = try AppUpdateHelpers.requireSHA256Hex(fromDigest: asset.digest)
        } catch {
            state = .failed(message: error.localizedDescription)
            return
        }

        state = .downloading(release: release)

        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let filename = AppUpdateHelpers.sanitizedDMGFilename(tagName: release.tagName)
        let destURL = downloads.appendingPathComponent(filename)
        let tmpDestURL = downloads.appendingPathComponent(".dd-update-\(UUID().uuidString).dmg")

        do {
            var request = URLRequest(url: asset.browserDownloadURL)
            request.setValue("DuckDevelop/\(currentVersionString)", forHTTPHeaderField: "User-Agent")
            let (tempURL, response) = try await URLSession.shared.download(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }

            let valid = try await Task.detached(priority: .userInitiated) {
                try AppUpdateHelpers.verifySHA256(fileURL: tempURL, expectedHex: expectedHex)
            }.value
            guard valid else {
                try? FileManager.default.removeItem(at: tempURL)
                throw NSError(domain: "AppUpdateService", code: -2, userInfo: [
                    NSLocalizedDescriptionKey: "Downloaded DMG failed SHA-256 verification."
                ])
            }

            let fm = FileManager.default
            defer { try? fm.removeItem(at: tmpDestURL) }
            try fm.moveItem(at: tempURL, to: tmpDestURL)
            if fm.fileExists(atPath: destURL.path) {
                _ = try fm.replaceItemAt(destURL, withItemAt: tmpDestURL)
            } else {
                try fm.moveItem(at: tmpDestURL, to: destURL)
            }

            state = .downloaded(release: release, dmgURL: destURL)
            NSWorkspace.shared.open(destURL)
        } catch {
            state = .failed(message: "Could not download \(asset.name). You can download it manually from GitHub Releases.")
        }
    }

    func openReleasesPage() {
        NSWorkspace.shared.open(Self.releasesPageURL)
    }

    nonisolated private static func runTool(_ path: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "AppUpdateService", code: Int(process.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "\(URL(fileURLWithPath: path).lastPathComponent) exited with status \(process.terminationStatus)"
            ])
        }
    }
}
