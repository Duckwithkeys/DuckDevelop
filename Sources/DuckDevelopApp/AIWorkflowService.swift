//
//  AIWorkflowService.swift
//  DuckDevelop
//
//  Local on-device AI & image enhancement workflow:
//  - On-demand Core ML model manager (verified HTTP 200 Hugging Face downloads,
//    automatic unzip + MLModel compilation, plus manual .mlpackage/.mlmodelc import)
//  - Tiled Super Resolution (Real-ESRGAN x4, 2× supersampled or 4×) on Apple Neural Engine
//  - Native edge-preserving Debanding + 4×4 Bayer ordered dither (zero download)
//  - Local LaMa AI Object Removal + instant classic Clone Stamp
//

import AppKit
import CoreGraphics
import CoreImage
import CoreML
import CryptoKit
import DuckDevelopBinding
import DuckDevelopCore
import Foundation
import SwiftUI

// MARK: - On-Demand AI Model Registry (Core ML + ONNX Runtime)

enum AIModelPack: String, CaseIterable, Identifiable, Sendable {
    case superResolution
    case lamaRepair
    case jpegDenoise
    case birefnetSubject
    case samEncoder
    case samDecoder
    case mediapipePortrait
    case depthAnythingV2

    var id: String { rawValue }

    var isONNX: Bool {
        switch self {
        case .lamaRepair: return false
        case .superResolution, .jpegDenoise,
             .birefnetSubject, .samEncoder, .samDecoder, .mediapipePortrait, .depthAnythingV2:
            return true
        }
    }

    var displayName: String {
        switch self {
        case .superResolution: return "2× SPAN (Super Resolution)"
        case .lamaRepair: return "LaMa (AI Object Removal)"
        case .jpegDenoise: return "NIND UTNet (JPEG/HEIF AI Denoise)"
        case .birefnetSubject: return "Lightweight Classic (BiRefNet Lite)"
        case .samEncoder: return "SAM ViT-B Encoder (Click-to-Select)"
        case .samDecoder: return "SAM ViT-B Decoder (Click-to-Select)"
        case .mediapipePortrait: return "MediaPipe Selfie (Portrait Parts)"
        case .depthAnythingV2: return "Depth Anything V2 Small (Depth Engine)"
        }
    }

    var shortName: String {
        switch self {
        case .superResolution: return "2× SPAN"
        case .lamaRepair: return "LaMa"
        case .jpegDenoise: return "NIND Denoise"
        case .birefnetSubject: return "BiRefNet Lite"
        case .samEncoder: return "SAM Encoder"
        case .samDecoder: return "SAM Decoder"
        case .mediapipePortrait: return "Portrait Parts"
        case .depthAnythingV2: return "Depth Anything V2"
        }
    }

    var sizeLabel: String {
        switch self {
        case .superResolution: return "~2 MB"
        case .lamaRepair: return "187 MB"
        case .jpegDenoise: return "~13 MB"
        case .birefnetSubject: return "~88 MB"
        case .samEncoder: return "~96 MB"
        case .samDecoder: return "~8 MB"
        case .mediapipePortrait: return "~16 MB"
        case .depthAnythingV2: return "~50 MB"
        }
    }

    var licenseLabel: String {
        switch self {
        case .superResolution: return "Apache-2.0 • ONNX Runtime"
        case .lamaRepair: return "Apache-2.0 • Apple Neural Engine"
        case .jpegDenoise: return "MIT • ONNX Runtime"
        case .birefnetSubject: return "MIT • ONNX Runtime"
        case .samEncoder, .samDecoder: return "Apache-2.0 • ONNX Runtime"
        case .mediapipePortrait: return "Apache-2.0 • ONNX Runtime"
        case .depthAnythingV2: return "Apache-2.0 • ONNX Runtime"
        }
    }

    var downloadURL: URL {
        switch self {
        case .superResolution:
            return URL(string: "https://huggingface.co/CyberTimon/RapidRAW-Models/resolve/main/2xBHI_small_span_rapidraw_v4.onnx?download=true")!
        case .lamaRepair:
            return URL(string: "https://huggingface.co/mlboydaisuke/coreml-zoo/resolve/main/lama/LaMa.mlpackage.zip")!
        case .jpegDenoise:
            return URL(string: "https://huggingface.co/CyberTimon/RapidRAW-Models/resolve/main/nind_denoise_utnet_684.onnx?download=true")!
        case .birefnetSubject:
            return URL(string: "https://huggingface.co/CyberTimon/RapidRAW-Models/resolve/main/birefnet_general_lite_rapidraw_fp16.onnx?download=true")!
        case .samEncoder:
            return URL(string: "https://huggingface.co/CyberTimon/RapidRAW-Models/resolve/main/sam_vit_b_01ec64_encoder.onnx?download=true")!
        case .samDecoder:
            return URL(string: "https://huggingface.co/CyberTimon/RapidRAW-Models/resolve/main/sam_vit_b_01ec64_decoder.onnx?download=true")!
        case .mediapipePortrait:
            return URL(string: "https://huggingface.co/CyberTimon/RapidRAW-Models/resolve/main/mediapipe_selfie_multiclass.onnx?download=true")!
        case .depthAnythingV2:
            return URL(string: "https://huggingface.co/onnx-community/depth-anything-v2-small/resolve/main/onnx/model_fp16.onnx?download=true")!
        }
    }

    var expectedSHA256: String? {
        switch self {
        case .superResolution:
            return "9a635d77f101558d696da18cfa2b1821cf6d8f4c547e0ba699e6008eb3945c70"
        case .jpegDenoise:
            return "ee3586279d514df557ff3f7dec6df37fafc51ba5d3a3435b2cc9ac2d9017e7fe"
        case .birefnetSubject:
            return "99fe118092e9f17f47f52dcd5bd3581fc444e826bf85b6e2facdbbc032ad0bd6"
        case .samEncoder:
            return "16ab73d9c824886f0de2938c19df22fb9ec3deebfd0de58e65177e479213d7d1"
        case .samDecoder:
            return "85d0d672cf5b7fe763edcde429e5533e62f674af4b15c7d688b7673b0ef00bf7"
        case .mediapipePortrait:
            return "a198470a4edec350a33b8182c149e417effc5e61c0506b947f226e7a81b9a08e"
        case .depthAnythingV2:
            return "2df6223f206b5164e21f664ace61dabeb9bb6a49b8b5a3e00510b4807d0f5b04"
        case .lamaRepair:
            // Pin once verified against the upstream zip archive
            return nil
        }
    }

    var onnxFilename: String? {
        switch self {
        case .superResolution: return "2xBHI_small_span_rapidraw_v4.onnx"
        case .jpegDenoise: return "nind_denoise_utnet_684.onnx"
        case .birefnetSubject: return "birefnet_general_lite_rapidraw_fp16.onnx"
        case .samEncoder: return "sam_vit_b_01ec64_encoder.onnx"
        case .samDecoder: return "sam_vit_b_01ec64_decoder.onnx"
        case .mediapipePortrait: return "mediapipe_selfie_multiclass.onnx"
        case .depthAnythingV2: return "depth_anything_v2_vits_fp16.onnx"
        case .lamaRepair: return nil
        }
    }

    var folderName: String {
        switch self {
        case .superResolution: return "SPAN_2x"
        case .lamaRepair: return "LaMa"
        case .jpegDenoise: return "NIND_Denoise"
        case .birefnetSubject: return "BiRefNet_Lite"
        case .samEncoder: return "SAM_Encoder"
        case .samDecoder: return "SAM_Decoder"
        case .mediapipePortrait: return "MediaPipe_Portrait"
        case .depthAnythingV2: return "Depth_Anything_V2"
        }
    }

    static var modelsRootDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport
            .appendingPathComponent("DuckDevelop", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    var installDirectory: URL {
        Self.modelsRootDirectory.appendingPathComponent(folderName, isDirectory: true)
    }

    var onnxModelURL: URL? {
        guard isONNX else { return nil }
        if let name = onnxFilename {
            let exact = installDirectory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: exact.path) { return exact }
        }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: installDirectory,
            includingPropertiesForKeys: nil
        ) else { return nil }
        return items.first { $0.pathExtension.lowercased() == "onnx" }
    }

    var compiledModelURL: URL? {
        guard !isONNX else { return nil }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: installDirectory,
            includingPropertiesForKeys: nil
        ) else { return nil }
        return items.first { $0.pathExtension == "mlmodelc" }
    }

    var packageModelURL: URL? {
        guard !isONNX else { return nil }
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: installDirectory,
            includingPropertiesForKeys: nil
        ) else { return nil }
        return items.first { $0.pathExtension == "mlpackage" }
    }

    var isInstalled: Bool {
        if isONNX {
            return onnxModelURL != nil
        }
        return compiledModelURL != nil || packageModelURL != nil
    }
}

@MainActor
final class AIModelManager: ObservableObject {
    static let shared = AIModelManager()

    @Published var downloadProgress: [AIModelPack: Double] = [:]
    @Published var downloadStatus: [AIModelPack: String] = [:]
    @Published var installedPacks: Set<AIModelPack> = []

    private var activeTasks: [AIModelPack: Task<Void, Never>] = [:]

    private init() {
        refreshInstalled()
    }

    func refreshInstalled() {
        var found: Set<AIModelPack> = []
        for pack in AIModelPack.allCases where pack.isInstalled {
            found.insert(pack)
        }
        installedPacks = found
    }

    func isInstalled(_ pack: AIModelPack) -> Bool {
        installedPacks.contains(pack)
    }

    func isDownloading(_ pack: AIModelPack) -> Bool {
        activeTasks[pack] != nil
    }

    func download(_ pack: AIModelPack) {
        guard activeTasks[pack] == nil else { return }
        downloadProgress[pack] = 0
        downloadStatus[pack] = "Connecting…"

        let task = Task { @MainActor in
            defer {
                activeTasks[pack] = nil
                refreshInstalled()
            }
            do {
                let delegate = DownloadProgressDelegate { frac in
                    Task { @MainActor in
                        self.downloadProgress[pack] = frac
                        self.downloadStatus[pack] = "Downloading… \(Int((frac * 100).rounded()))%"
                    }
                }
                let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
                defer { session.finishTasksAndInvalidate() }
                let (tmpZip, response) = try await session.download(from: pack.downloadURL)

                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NSError(domain: "AIModelManager", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "Download failed (HTTP \(http.statusCode))"
                    ])
                }

                let installDir = pack.installDirectory
                if pack.isONNX {
                    downloadStatus[pack] = "Verifying checksum…"
                    downloadProgress[pack] = 0.94
                    let filename = pack.onnxFilename ?? "model.onnx"
                    let expected = pack.expectedSHA256
                    try await Task.detached(priority: .userInitiated) {
                        let fm = FileManager.default
                        let data = try Data(contentsOf: tmpZip, options: .mappedIfSafe)
                        if let expected {
                            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                            guard digest == expected.lowercased() else {
                                throw NSError(domain: "AIModelManager", code: -2, userInfo: [
                                    NSLocalizedDescriptionKey: "Downloaded model failed SHA-256 verification."
                                ])
                            }
                        }
                        try? fm.removeItem(at: installDir)
                        try fm.createDirectory(at: installDir, withIntermediateDirectories: true)
                        try fm.moveItem(at: tmpZip, to: installDir.appendingPathComponent(filename))
                    }.value
                } else {
                    downloadStatus[pack] = "Verifying & extracting…"
                    downloadProgress[pack] = 0.92
                    let expectedZipHash = pack.expectedSHA256
                    try await Task.detached(priority: .userInitiated) {
                        let fm = FileManager.default
                        let staging = fm.temporaryDirectory.appendingPathComponent("dd-model-\(UUID().uuidString)", isDirectory: true)
                        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                        defer { try? fm.removeItem(at: staging) }

                        let zipDest = staging.appendingPathComponent("model.zip")
                        try fm.moveItem(at: tmpZip, to: zipDest)

                        if let expectedZipHash {
                            let zipData = try Data(contentsOf: zipDest, options: .mappedIfSafe)
                            let digest = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
                            guard digest == expectedZipHash.lowercased() else {
                                throw NSError(domain: "AIModelManager", code: -2, userInfo: [
                                    NSLocalizedDescriptionKey: "Downloaded archive failed SHA-256 verification."
                                ])
                            }
                        }

                        let unzip = Process()
                        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                        unzip.arguments = ["-q", "-o", zipDest.path, "-d", staging.path]
                        try unzip.run()
                        unzip.waitUntilExit()
                        guard unzip.terminationStatus == 0 else {
                            throw NSError(domain: "AIModelManager", code: Int(unzip.terminationStatus), userInfo: [
                                NSLocalizedDescriptionKey: "Could not unzip downloaded model archive."
                            ])
                        }

                        guard let foundURL = Self.findCoreMLModel(inside: staging) else {
                            throw NSError(domain: "AIModelManager", code: -1, userInfo: [
                                NSLocalizedDescriptionKey: "Archive did not contain an .mlpackage or .mlmodelc."
                            ])
                        }

                        try? fm.removeItem(at: installDir)
                        try fm.createDirectory(at: installDir, withIntermediateDirectories: true)

                        let destModel = installDir.appendingPathComponent(foundURL.lastPathComponent)
                        try fm.moveItem(at: foundURL, to: destModel)
                    }.value

                    downloadStatus[pack] = "Compiling for Neural Engine…"
                    downloadProgress[pack] = 0.97
                    _ = try await Self.ensureCompiled(pack)
                }

                downloadProgress[pack] = nil
                downloadStatus[pack] = nil
            } catch {
                downloadProgress[pack] = nil
                downloadStatus[pack] = "Failed: \(error.localizedDescription)"
            }
        }
        activeTasks[pack] = task
    }

    func importModelPanel(for pack: AIModelPack) {
        let panel = NSOpenPanel()
        panel.message = pack.isONNX
            ? "Select a \(pack.shortName) .onnx model file"
            : "Select a \(pack.shortName) .mlpackage or .mlmodelc bundle"
        panel.canChooseFiles = true
        panel.canChooseDirectories = !pack.isONNX
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ext = url.pathExtension.lowercased()
        if pack.isONNX {
            guard ext == "onnx" else {
                downloadStatus[pack] = "Please select a .onnx file."
                return
            }
            do {
                let fm = FileManager.default
                try? fm.removeItem(at: pack.installDirectory)
                try fm.createDirectory(at: pack.installDirectory, withIntermediateDirectories: true)
                let target = pack.installDirectory.appendingPathComponent(pack.onnxFilename ?? url.lastPathComponent)
                try fm.copyItem(at: url, to: target)
                downloadStatus[pack] = nil
                refreshInstalled()
            } catch {
                downloadStatus[pack] = "Import failed: \(error.localizedDescription)"
            }
            return
        }
        guard ext == "mlpackage" || ext == "mlmodelc" else {
            downloadStatus[pack] = "Please select an .mlpackage or .mlmodelc."
            return
        }
        Task { @MainActor in
            do {
                let fm = FileManager.default
                try? fm.removeItem(at: pack.installDirectory)
                try fm.createDirectory(at: pack.installDirectory, withIntermediateDirectories: true)
                let dest = pack.installDirectory.appendingPathComponent(url.lastPathComponent)
                try fm.copyItem(at: url, to: dest)
                _ = try await Self.ensureCompiled(pack)
                downloadStatus[pack] = nil
                refreshInstalled()
            } catch {
                downloadStatus[pack] = "Import failed: \(error.localizedDescription)"
            }
        }
    }

    func remove(_ pack: AIModelPack) {
        activeTasks[pack]?.cancel()
        activeTasks[pack] = nil
        try? FileManager.default.removeItem(at: pack.installDirectory)
        downloadProgress[pack] = nil
        downloadStatus[pack] = nil
        refreshInstalled()
    }

    nonisolated static func ensureCompiled(_ pack: AIModelPack) async throws -> URL {
        if let compiled = pack.compiledModelURL {
            return compiled
        }
        guard let pkg = pack.packageModelURL else {
            throw NSError(domain: "AIModelManager", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "\(pack.shortName) is not installed."
            ])
        }
        return try await Task.detached(priority: .userInitiated) {
            let compiledTemp = try MLModel.compileModel(at: pkg)
            let dest = pack.installDirectory.appendingPathComponent(pkg.deletingPathExtension().lastPathComponent + ".mlmodelc")
            let fm = FileManager.default
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: compiledTemp, to: dest)
            return dest
        }.value
    }

    nonisolated private static func findCoreMLModel(inside dir: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return nil }
        for case let url as URL in enumerator {
            let ext = url.pathExtension.lowercased()
            if ext == "mlpackage" || ext == "mlmodelc" {
                return url
            }
        }
        return nil
    }
}

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let onProgress: @Sendable (Double) -> Void

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

// MARK: - Native Edge-Preserving Deband + Ordered Dither (Zero Download)

enum DebandFilter {
    static func apply(to image: CGImage, level: DebandLevel) -> CGImage {
        guard level != .off else { return image }
        let w = image.width
        let h = image.height
        guard w > 2, h > 2 else { return image }

        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bytesPerRow = w * 4
        var src = [UInt8](repeating: 0, count: h * bytesPerRow)
        var dst = src
        guard let ctx = CGContext(
            data: &src, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let threshold = level.threshold * 255.0
        let dither = level.ditherAmount * 255.0
        let offsets: [(Int, Int)] = [(-2, 0), (2, 0), (0, -2), (0, 2), (-1, -1), (1, -1), (-1, 1), (1, 1)]

        src.withUnsafeBufferPointer { srcBuf in
            dst.withUnsafeMutableBufferPointer { dstBuf in
                guard let srcBase = srcBuf.baseAddress, let dstBase = dstBuf.baseAddress else { return }
                nonisolated(unsafe) let srcPtr = srcBase
                nonisolated(unsafe) let dstPtr = dstBase
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    let rowOff = y * bytesPerRow
                    for x in 0..<w {
                        let i = rowOff + x * 4
                        let r0 = Float(srcPtr[i])
                        let g0 = Float(srcPtr[i + 1])
                        let b0 = Float(srcPtr[i + 2])

                        var sumR = r0
                        var sumG = g0
                        var sumB = b0
                        var weight: Float = 1.0

                        for (dx, dy) in offsets {
                            let nx = min(w - 1, max(0, x + dx))
                            let ny = min(h - 1, max(0, y + dy))
                            let j = ny * bytesPerRow + nx * 4
                            let nr = Float(srcPtr[j])
                            let ng = Float(srcPtr[j + 1])
                            let nb = Float(srcPtr[j + 2])
                            let diff = max(abs(nr - r0), max(abs(ng - g0), abs(nb - b0)))
                            if diff <= threshold {
                                let wgt = 1.0 - (diff / max(1.0, threshold))
                                sumR += nr * wgt
                                sumG += ng * wgt
                                sumB += nb * wgt
                                weight += wgt
                            }
                        }

                        let d = DevelopMath.bayer4x4(x: x, y: y) * dither
                        dstPtr[i]     = UInt8(min(255, max(0, Int((sumR / weight + d).rounded()))))
                        dstPtr[i + 1] = UInt8(min(255, max(0, Int((sumG / weight + d).rounded()))))
                        dstPtr[i + 2] = UInt8(min(255, max(0, Int((sumB / weight + d).rounded()))))
                        dstPtr[i + 3] = srcPtr[i + 3]
                    }
                }
            }
        }

        guard let outCtx = CGContext(
            data: &dst, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let outImg = outCtx.makeImage() else { return image }
        return outImg
    }

    /// Direct multi-core RGBA-to-RGBA edge-preserving deband + 4x4 Bayer ordered dither
    /// with zero CGContext/CGImage copies (used by full-res exports).
    static func applyToRGBA(rgba: Data, width w: Int, height h: Int, level: DebandLevel) -> Data {
        let total = w * h * 4
        guard level != .off, w > 2, h > 2, rgba.count >= total else { return rgba }
        var dst = Data(count: total)
        let bytesPerRow = w * 4
        let threshold = level.threshold * 255.0
        let dither = level.ditherAmount * 255.0
        let offsets: [(Int, Int)] = [(-2, 0), (2, 0), (0, -2), (0, 2), (-1, -1), (1, -1), (-1, 1), (1, 1)]

        rgba.withUnsafeBytes { srcRaw in
            dst.withUnsafeMutableBytes { dstRaw in
                guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress,
                      let dstBase = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return }
                nonisolated(unsafe) let srcPtr = srcBase
                nonisolated(unsafe) let dstPtr = dstBase
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    let rowOff = y * bytesPerRow
                    for x in 0..<w {
                        let i = rowOff + x * 4
                        let r0 = Float(srcPtr[i])
                        let g0 = Float(srcPtr[i + 1])
                        let b0 = Float(srcPtr[i + 2])

                        var sumR = r0
                        var sumG = g0
                        var sumB = b0
                        var weight: Float = 1.0

                        for (dx, dy) in offsets {
                            let nx = min(w - 1, max(0, x + dx))
                            let ny = min(h - 1, max(0, y + dy))
                            let j = ny * bytesPerRow + nx * 4
                            let nr = Float(srcPtr[j])
                            let ng = Float(srcPtr[j + 1])
                            let nb = Float(srcPtr[j + 2])
                            let diff = max(abs(nr - r0), max(abs(ng - g0), abs(nb - b0)))
                            if diff <= threshold {
                                let wgt = 1.0 - (diff / max(1.0, threshold))
                                sumR += nr * wgt
                                sumG += ng * wgt
                                sumB += nb * wgt
                                weight += wgt
                            }
                        }

                        let d = DevelopMath.bayer4x4(x: x, y: y) * dither
                        dstPtr[i]     = UInt8(min(255, max(0, Int((sumR / weight + d).rounded()))))
                        dstPtr[i + 1] = UInt8(min(255, max(0, Int((sumG / weight + d).rounded()))))
                        dstPtr[i + 2] = UInt8(min(255, max(0, Int((sumB / weight + d).rounded()))))
                        dstPtr[i + 3] = srcPtr[i + 3]
                    }
                }
            }
        }
        return dst
    }
}

// MARK: - Tiled ONNX Image Helpers (2× SPAN, NIND JPEG/HEIF Denoise)

enum OnnxImageHelpers {
    private static let defaultColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static func extractRGBA(from image: CGImage) -> Data? {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return nil }
        let colorSpace = image.colorSpace ?? defaultColorSpace
        var data = Data(count: w * h * 4)
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard let ptr = raw.baseAddress,
                  let ctx = CGContext(
                    data: ptr, width: w, height: h,
                    bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? data : nil
    }

    static func makeCGImage(rgba: Data, width: Int, height: Int, colorSpace: CGColorSpace? = nil) -> CGImage? {
        guard width > 0, height > 0, rgba.count >= width * height * 4,
              let provider = CGDataProvider(data: rgba as CFData) else { return nil }
        return CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: colorSpace ?? defaultColorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    static func blend(original: CGImage, processed: CGImage, strength: Float) -> CGImage {
        let t = min(1.0, max(0.0, strength))
        if t >= 0.999 { return processed }
        if t <= 0.001 { return original }
        let w = original.width
        let h = original.height
        guard processed.width == w, processed.height == h,
              let a = extractRGBA(from: original),
              let b = extractRGBA(from: processed) else { return processed }
        var out = Data(count: w * h * 4)
        let inv = 1.0 - t
        a.withUnsafeBytes { aBuf in
            b.withUnsafeBytes { bBuf in
                out.withUnsafeMutableBytes { oBuf in
                    let ap = aBuf.bindMemory(to: UInt8.self)
                    let bp = bBuf.bindMemory(to: UInt8.self)
                    let op = oBuf.bindMemory(to: UInt8.self)
                    let count = w * h * 4
                    var i = 0
                    while i < count {
                        op[i]     = UInt8(min(255, max(0, Int((Float(ap[i]) * inv + Float(bp[i]) * t).rounded()))))
                        op[i + 1] = UInt8(min(255, max(0, Int((Float(ap[i + 1]) * inv + Float(bp[i + 1]) * t).rounded()))))
                        op[i + 2] = UInt8(min(255, max(0, Int((Float(ap[i + 2]) * inv + Float(bp[i + 2]) * t).rounded()))))
                        op[i + 3] = 255
                        i += 4
                    }
                }
            }
        }
        return makeCGImage(rgba: out, width: w, height: h) ?? processed
    }

    static func blendRGBA(original: Data, processed: Data, width: Int, height: Int, strength: Float) -> Data {
        let t = min(1.0, max(0.0, strength))
        if t >= 0.999 { return processed }
        if t <= 0.001 { return original }
        let total = width * height * 4
        guard width > 0, height > 0, original.count >= total, processed.count >= total else {
            return processed
        }
        var out = Data(count: total)
        let inv = 1.0 - t
        original.withUnsafeBytes { aBuf in
            processed.withUnsafeBytes { bBuf in
                out.withUnsafeMutableBytes { oBuf in
                    guard let ap = aBuf.bindMemory(to: UInt8.self).baseAddress,
                          let bp = bBuf.bindMemory(to: UInt8.self).baseAddress,
                          let op = oBuf.bindMemory(to: UInt8.self).baseAddress else { return }
                    DispatchQueue.concurrentPerform(iterations: height) { y in
                        let row = y * width * 4
                        var i = row
                        let end = row + width * 4
                        while i < end {
                            op[i]     = UInt8(min(255, max(0, Int((Float(ap[i]) * inv + Float(bp[i]) * t).rounded()))))
                            op[i + 1] = UInt8(min(255, max(0, Int((Float(ap[i + 1]) * inv + Float(bp[i + 1]) * t).rounded()))))
                            op[i + 2] = UInt8(min(255, max(0, Int((Float(ap[i + 2]) * inv + Float(bp[i + 2]) * t).rounded()))))
                            op[i + 3] = 255
                            i += 4
                        }
                    }
                }
            }
        }
        return out
    }
}

// MARK: - Tiled 2× SPAN Super Resolution (2× single pass or 4× chained passes)

enum SuperResolutionService {
    static func upscale(
        image: CGImage,
        mode: SuperResolutionMode,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> CGImage {
        guard mode != .off else { return image }
        guard let rgba = OnnxImageHelpers.extractRGBA(from: image) else {
            throw NSError(domain: "SuperResolutionService", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "Could not read pixels for 2× SPAN upscaling."
            ])
        }
        let upscaled = try await upscaleRGBA(
            rgba: rgba,
            width: image.width,
            height: image.height,
            mode: mode,
            onProgress: onProgress
        )
        guard let outCG = OnnxImageHelpers.makeCGImage(
            rgba: upscaled.rgba,
            width: upscaled.width,
            height: upscaled.height,
            colorSpace: image.colorSpace
        ) else {
            throw NSError(domain: "SuperResolutionService", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "Failed to create upscaled image."
            ])
        }
        return outCG
    }

    /// Direct RGBA-to-RGBA 2× / 4× SPAN Super Resolution using 512×512 tiles (4× fewer GPU/ANE
    /// kernel dispatches than 256×256) with zero intermediate CGImage round-trips between passes.
    static func upscaleRGBA(
        rgba: Data,
        width: Int,
        height: Int,
        mode: SuperResolutionMode,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> (rgba: Data, width: Int, height: Int) {
        guard mode != .off else { return (rgba, width, height) }
        guard let modelURL = AIModelPack.superResolution.onnxModelURL else {
            throw NSError(domain: "SuperResolutionService", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "2× SPAN Super Resolution model is not installed. Download it in Tools → Super Resolution."
            ])
        }

        let passes = mode == .x4 ? 2 : 1
        return try await Task.detached(priority: .userInitiated) {
            var curRGBA = rgba
            var curW = UInt32(width)
            var curH = UInt32(height)
            for pass in 0..<passes {
                onProgress?(pass, passes)
                let result = try runOnnxTiledRgbModel(
                    modelPath: modelURL.path,
                    rgba: curRGBA,
                    width: curW,
                    height: curH,
                    tileSize: 512,
                    overlap: 24,
                    scale: 2,
                    padMultiple: 1
                )
                curRGBA = result.rgba
                curW = result.width
                curH = result.height
                onProgress?(pass + 1, passes)
            }
            return (curRGBA, Int(curW), Int(curH))
        }.value
    }
}

// MARK: - JPEG / HEIF AI Denoise (NIND UTNet — non-RAW only)

enum JPEGDenoiseService {
    static func denoise(image: CGImage, strength: Float = 1.0) async throws -> CGImage {
        guard let rgba = OnnxImageHelpers.extractRGBA(from: image) else {
            throw NSError(domain: "JPEGDenoiseService", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "Could not read image pixels for AI Denoise."
            ])
        }
        let outRGBA = try await denoiseRGBA(rgba: rgba, width: image.width, height: image.height, strength: strength)
        guard let denoised = OnnxImageHelpers.makeCGImage(
            rgba: outRGBA,
            width: image.width,
            height: image.height,
            colorSpace: image.colorSpace
        ) else {
            throw NSError(domain: "JPEGDenoiseService", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "Failed to build denoised image."
            ])
        }
        return denoised
    }

    static func denoiseRGBA(rgba: Data, width: Int, height: Int, strength: Float = 1.0) async throws -> Data {
        guard let modelURL = AIModelPack.jpegDenoise.onnxModelURL else {
            throw NSError(domain: "JPEGDenoiseService", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "NIND JPEG/HEIF AI Denoise model is not installed."
            ])
        }
        return try await Task.detached(priority: .userInitiated) {
            let result = try runOnnxTiledRgbModel(
                modelPath: modelURL.path,
                rgba: rgba,
                width: UInt32(width),
                height: UInt32(height),
                tileSize: 512,
                overlap: 32,
                scale: 1,
                padMultiple: 16
            )
            return OnnxImageHelpers.blendRGBA(
                original: rgba,
                processed: result.rgba,
                width: width,
                height: height,
                strength: strength
            )
        }.value
    }
}

// MARK: - GPU .cube 3D LUT Filter (Core Image CIColorCubeWithColorSpace)

private let sharedGPUCIContext = CIContext(options: [.useSoftwareRenderer: false])

enum CubeLUTFilter {
    static func apply(to image: CGImage, lut: ParsedCubeLUT, intensity: Float) -> CGImage {
        let t = min(1.0, max(0.0, intensity))
        guard t > 0.001 else { return image }
        let inputCI = CIImage(cgImage: image)

        // Remap non-default DOMAIN_MIN / DOMAIN_MAX into [0, 1] before LUT lookup
        var cubeInputCI = inputCI
        let (minR, minG, minB) = lut.domainMin
        let (maxR, maxG, maxB) = lut.domainMax
        let needsDomainRemap = abs(minR) > 1e-5 || abs(minG) > 1e-5 || abs(minB) > 1e-5
            || abs(maxR - 1.0) > 1e-5 || abs(maxG - 1.0) > 1e-5 || abs(maxB - 1.0) > 1e-5
        if needsDomainRemap, let matrix = CIFilter(name: "CIColorMatrix") {
            let sr = CGFloat(1.0 / max(1e-5, maxR - minR))
            let sg = CGFloat(1.0 / max(1e-5, maxG - minG))
            let sb = CGFloat(1.0 / max(1e-5, maxB - minB))
            matrix.setValue(inputCI, forKey: kCIInputImageKey)
            matrix.setValue(CIVector(x: sr, y: 0, z: 0, w: 0), forKey: "inputRVector")
            matrix.setValue(CIVector(x: 0, y: sg, z: 0, w: 0), forKey: "inputGVector")
            matrix.setValue(CIVector(x: 0, y: 0, z: sb, w: 0), forKey: "inputBVector")
            matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
            matrix.setValue(CIVector(x: -CGFloat(minR) * sr, y: -CGFloat(minG) * sg, z: -CGFloat(minB) * sb, w: 0), forKey: "inputBiasVector")
            if let remapped = matrix.outputImage {
                cubeInputCI = remapped
            }
        }

        guard let cubeFilter = CIFilter(name: "CIColorCubeWithColorSpace") else { return image }
        cubeFilter.setValue(cubeInputCI, forKey: kCIInputImageKey)
        cubeFilter.setValue(lut.dimension, forKey: "inputCubeDimension")
        cubeFilter.setValue(lut.rgbaData, forKey: "inputCubeData")
        cubeFilter.setValue(CGColorSpace(name: CGColorSpace.sRGB), forKey: "inputColorSpace")
        guard let lutCI = cubeFilter.outputImage else { return image }

        let finalCI: CIImage
        if t < 0.999, let dissolve = CIFilter(name: "CIDissolveTransition") {
            dissolve.setValue(inputCI, forKey: kCIInputImageKey)
            dissolve.setValue(lutCI, forKey: kCIInputTargetImageKey)
            dissolve.setValue(t, forKey: kCIInputTimeKey)
            finalCI = dissolve.outputImage ?? lutCI
        } else {
            finalCI = lutCI
        }
        return sharedGPUCIContext.createCGImage(finalCI, from: inputCI.extent) ?? image
    }

    /// Direct RGBA-to-RGBA GPU 3D LUT evaluation with zero intermediate CGImage allocations.
    static func applyToRGBA(rgba: Data, width: Int, height: Int, lut: ParsedCubeLUT, intensity: Float) -> Data {
        let t = min(1.0, max(0.0, intensity))
        let total = width * height * 4
        guard t > 0.001, width > 0, height > 0, rgba.count >= total else { return rgba }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let inputCI = CIImage(
            bitmapData: rgba.prefix(total),
            bytesPerRow: width * 4,
            size: CGSize(width: width, height: height),
            format: .RGBA8,
            colorSpace: srgb
        )

        var cubeInputCI = inputCI
        let (minR, minG, minB) = lut.domainMin
        let (maxR, maxG, maxB) = lut.domainMax
        let needsDomainRemap = abs(minR) > 1e-5 || abs(minG) > 1e-5 || abs(minB) > 1e-5
            || abs(maxR - 1.0) > 1e-5 || abs(maxG - 1.0) > 1e-5 || abs(maxB - 1.0) > 1e-5
        if needsDomainRemap, let matrix = CIFilter(name: "CIColorMatrix") {
            let sr = CGFloat(1.0 / max(1e-5, maxR - minR))
            let sg = CGFloat(1.0 / max(1e-5, maxG - minG))
            let sb = CGFloat(1.0 / max(1e-5, maxB - minB))
            matrix.setValue(inputCI, forKey: kCIInputImageKey)
            matrix.setValue(CIVector(x: sr, y: 0, z: 0, w: 0), forKey: "inputRVector")
            matrix.setValue(CIVector(x: 0, y: sg, z: 0, w: 0), forKey: "inputGVector")
            matrix.setValue(CIVector(x: 0, y: 0, z: sb, w: 0), forKey: "inputBVector")
            matrix.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
            matrix.setValue(CIVector(x: -CGFloat(minR) * sr, y: -CGFloat(minG) * sg, z: -CGFloat(minB) * sb, w: 0), forKey: "inputBiasVector")
            if let remapped = matrix.outputImage {
                cubeInputCI = remapped
            }
        }

        guard let cubeFilter = CIFilter(name: "CIColorCubeWithColorSpace") else { return rgba }
        cubeFilter.setValue(cubeInputCI, forKey: kCIInputImageKey)
        cubeFilter.setValue(lut.dimension, forKey: "inputCubeDimension")
        cubeFilter.setValue(lut.rgbaData, forKey: "inputCubeData")
        cubeFilter.setValue(srgb, forKey: "inputColorSpace")
        guard let lutCI = cubeFilter.outputImage else { return rgba }

        let finalCI: CIImage
        if t < 0.999, let dissolve = CIFilter(name: "CIDissolveTransition") {
            dissolve.setValue(inputCI, forKey: kCIInputImageKey)
            dissolve.setValue(lutCI, forKey: kCIInputTargetImageKey)
            dissolve.setValue(t, forKey: kCIInputTimeKey)
            finalCI = dissolve.outputImage ?? lutCI
        } else {
            finalCI = lutCI
        }

        var out = Data(count: total)
        out.withUnsafeMutableBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            sharedGPUCIContext.render(
                finalCI,
                toBitmap: ptr,
                rowBytes: width * 4,
                bounds: inputCI.extent,
                format: .RGBA8,
                colorSpace: srgb
            )
        }
        return out
    }
}

// MARK: - Local Repair Service (LaMa AI Object Removal + Instant Clone Stamp)

struct RepairStroke: Sendable {
    var points: [CGPoint]
    var erase: Bool
    var radiusFraction: CGFloat
}

enum RepairService {
    /// Classic soft-brush Clone Stamp copying from `sourcePoint` along smooth `strokes` (normalized `0...1`),
    /// honoring per-stroke radius and erase strokes via a feathered grayscale mask.
    static func applyCloneStamp(
        to image: CGImage,
        sourceNormalized: CGPoint,
        strokes: [RepairStroke],
        radiusFraction: CGFloat,
        feather: CGFloat,
        opacity: CGFloat
    ) -> CGImage {
        guard let firstPt = strokes.first(where: { !$0.erase && !$0.points.isEmpty })?.points.first else {
            return image
        }
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return image }

        let minDim = CGFloat(min(w, h))
        let defaultRadius = max(1.0, radiusFraction * minDim)
        guard let maskCtx = CGContext(
            data: nil, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return image }
        maskCtx.setFillColor(gray: 0, alpha: 1)
        maskCtx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        maskCtx.setLineCap(.round)
        maskCtx.setLineJoin(.round)

        for stroke in strokes where !stroke.points.isEmpty {
            let gray: CGFloat = stroke.erase ? 0.0 : 1.0
            maskCtx.setStrokeColor(gray: gray, alpha: 1)
            maskCtx.setFillColor(gray: gray, alpha: 1)
            let r = stroke.radiusFraction > 0 ? max(1.0, stroke.radiusFraction * minDim) : defaultRadius
            maskCtx.setLineWidth(r * 2)
            let mapped = stroke.points.map { CGPoint(x: $0.x * CGFloat(w), y: CGFloat(h) - $0.y * CGFloat(h)) }
            if mapped.count == 1 {
                let p = mapped[0]
                maskCtx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            } else {
                maskCtx.move(to: mapped[0])
                for p in mapped.dropFirst() { maskCtx.addLine(to: p) }
                maskCtx.strokePath()
            }
        }
        guard let rawMask = maskCtx.makeImage() else { return image }

        // Feather mask with Gaussian blur proportional to `feather * defaultRadius`
        let blurSigma = max(0.0, Double(feather) * Double(defaultRadius) * 0.45)
        var maskCI = CIImage(cgImage: rawMask)
        if blurSigma > 0.25 {
            maskCI = maskCI
                .clampedToExtent()
                .applyingGaussianBlur(sigma: blurSigma)
                .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        }
        guard let featheredMaskCG = sharedGPUCIContext.createCGImage(maskCI, from: CGRect(x: 0, y: 0, width: w, height: h)) else {
            return image
        }

        // Extract grayscale mask bytes
        var maskBytes = [UInt8](repeating: 0, count: w * h)
        guard let mReadCtx = CGContext(
            data: &maskBytes, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return image }
        mReadCtx.draw(featheredMaskCG, in: CGRect(x: 0, y: 0, width: w, height: h))

        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bytesPerRow = w * 4
        var src = [UInt8](repeating: 0, count: h * bytesPerRow)
        guard let ctx = CGContext(
            data: &src, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var dst = src

        let offX = Int(((sourceNormalized.x - firstPt.x) * CGFloat(w)).rounded())
        let offY = Int(((sourceNormalized.y - firstPt.y) * CGFloat(h)).rounded())
        let clampedOpacity = Float(min(1.0, max(0.0, opacity)))

        // Restrict Clone Stamp scan to the padded stroke bounding box and parallelize rows across cores.
        var maxR = CGFloat(defaultRadius)
        var minPX = w
        var maxPX = 0
        var minPY = h
        var maxPY = 0
        for s in strokes {
            let sr = s.radiusFraction > 0 ? max(2.0, s.radiusFraction * minDim) : CGFloat(defaultRadius)
            if sr > maxR { maxR = sr }
            for pt in s.points {
                let px = Int((pt.x * CGFloat(w)).rounded())
                let py = Int((pt.y * CGFloat(h)).rounded())
                if px < minPX { minPX = px }
                if px > maxPX { maxPX = px }
                if py < minPY { minPY = py }
                if py > maxPY { maxPY = py }
            }
        }
        let padPx = Int(ceil(Double(maxR) + blurSigma * 3.0 + 4.0))
        let yStart = max(0, minPY - padPx)
        let yEnd = min(h, maxPY + padPx + 1)
        let xStart = max(0, minPX - padPx)
        let xEnd = min(w, maxPX + padPx + 1)

        if yStart < yEnd && xStart < xEnd {
            let rowCount = yEnd - yStart
            src.withUnsafeBufferPointer { sBuf in
                maskBytes.withUnsafeBufferPointer { mBuf in
                    dst.withUnsafeMutableBufferPointer { dBuf in
                        guard let sPtr = sBuf.baseAddress, let mPtr = mBuf.baseAddress, let dPtr = dBuf.baseAddress else { return }
                        nonisolated(unsafe) let sSafe = sPtr
                        nonisolated(unsafe) let mSafe = mPtr
                        nonisolated(unsafe) let dSafe = dPtr
                        DispatchQueue.concurrentPerform(iterations: rowCount) { dy in
                            let py = yStart + dy
                            let sy = py + offY
                            guard sy >= 0, sy < h else { return }
                            let mRow = py * w
                            let dRow = py * bytesPerRow
                            let sRow = sy * bytesPerRow
                            for px in xStart..<xEnd {
                                let m = mSafe[mRow + px]
                                if m == 0 { continue }
                                let sx = px + offX
                                guard sx >= 0, sx < w else { continue }
                                let alpha = (Float(m) / 255.0) * clampedOpacity
                                let inv = 1.0 - alpha
                                let di = dRow + px * 4
                                let si = sRow + sx * 4
                                dSafe[di]     = UInt8(min(255, max(0, Int((Float(sSafe[di]) * inv + Float(sSafe[si]) * alpha).rounded()))))
                                dSafe[di + 1] = UInt8(min(255, max(0, Int((Float(sSafe[di + 1]) * inv + Float(sSafe[si + 1]) * alpha).rounded()))))
                                dSafe[di + 2] = UInt8(min(255, max(0, Int((Float(sSafe[di + 2]) * inv + Float(sSafe[si + 2]) * alpha).rounded()))))
                            }
                        }
                    }
                }
            }
        }

        guard let outCtx = CGContext(
            data: &dst, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let outImg = outCtx.makeImage() else { return image }
        return outImg
    }

    /// Direct multi-core RGBA-to-RGBA edge-preserving deband + 4x4 Bayer ordered dither
    /// with zero CGContext/CGImage copies (used by full-res exports).
    static func applyToRGBA(rgba: Data, width w: Int, height h: Int, level: DebandLevel) -> Data {
        let total = w * h * 4
        guard level != .off, w > 2, h > 2, rgba.count >= total else { return rgba }
        var dst = Data(count: total)
        let bytesPerRow = w * 4
        let threshold = level.threshold * 255.0
        let dither = level.ditherAmount * 255.0
        let offsets: [(Int, Int)] = [(-2, 0), (2, 0), (0, -2), (0, 2), (-1, -1), (1, -1), (-1, 1), (1, 1)]

        rgba.withUnsafeBytes { srcRaw in
            dst.withUnsafeMutableBytes { dstRaw in
                guard let srcBase = srcRaw.bindMemory(to: UInt8.self).baseAddress,
                      let dstBase = dstRaw.bindMemory(to: UInt8.self).baseAddress else { return }
                nonisolated(unsafe) let srcPtr = srcBase
                nonisolated(unsafe) let dstPtr = dstBase
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    let rowOff = y * bytesPerRow
                    for x in 0..<w {
                        let i = rowOff + x * 4
                        let r0 = Float(srcPtr[i])
                        let g0 = Float(srcPtr[i + 1])
                        let b0 = Float(srcPtr[i + 2])

                        var sumR = r0
                        var sumG = g0
                        var sumB = b0
                        var weight: Float = 1.0

                        for (dx, dy) in offsets {
                            let nx = min(w - 1, max(0, x + dx))
                            let ny = min(h - 1, max(0, y + dy))
                            let j = ny * bytesPerRow + nx * 4
                            let nr = Float(srcPtr[j])
                            let ng = Float(srcPtr[j + 1])
                            let nb = Float(srcPtr[j + 2])
                            let diff = max(abs(nr - r0), max(abs(ng - g0), abs(nb - b0)))
                            if diff <= threshold {
                                let wgt = 1.0 - (diff / max(1.0, threshold))
                                sumR += nr * wgt
                                sumG += ng * wgt
                                sumB += nb * wgt
                                weight += wgt
                            }
                        }

                        let d = DevelopMath.bayer4x4(x: x, y: y) * dither
                        dstPtr[i]     = UInt8(min(255, max(0, Int((sumR / weight + d).rounded()))))
                        dstPtr[i + 1] = UInt8(min(255, max(0, Int((sumG / weight + d).rounded()))))
                        dstPtr[i + 2] = UInt8(min(255, max(0, Int((sumB / weight + d).rounded()))))
                        dstPtr[i + 3] = srcPtr[i + 3]
                    }
                }
            }
        }
        return dst
    }

    /// Runs local AI object removal: prefers macOS 27 Native Core AI **Big-LaMa** (832²/1024² GPU)
    /// when installed, and seamlessly falls back to Core ML LaMa otherwise.
    static func applyLaMa(
        to image: CGImage,
        strokes: [RepairStroke],
        radiusFraction: CGFloat
    ) async throws -> CGImage {
        let allPoints = strokes.filter { !$0.erase }.flatMap(\.points)
        guard !allPoints.isEmpty else { return image }

        // Prefer macOS 27 Native Core AI Big-LaMa (832² / 1024² GPU) when installed
        if HairMattingModelAsset.bigLamaCoreAI.isInstalled {
            let w = image.width
            let h = image.height
            let radius = max(2, Int((radiusFraction * CGFloat(min(w, h))).rounded()))
            let xs = allPoints.map { Int($0.x * CGFloat(w)) }
            let ys = allPoints.map { Int($0.y * CGFloat(h)) }
            let rawSpan = max(
                ((xs.max() ?? 0) - (xs.min() ?? 0)) + radius * 2,
                ((ys.max() ?? 0) - (ys.min() ?? 0)) + radius * 2
            )
            let use1024 = rawSpan > 480
            let targetSide = use1024 ? 1024 : 832
            let box = DevelopMath.repairCropBox(
                maskMinX: (xs.min() ?? 0) - radius,
                maskMinY: (ys.min() ?? 0) - radius,
                maskMaxX: (xs.max() ?? 0) + radius,
                maskMaxY: (ys.max() ?? 0) + radius,
                imageWidth: w, imageHeight: h,
                targetSize: targetSide, padding: max(128, targetSide / 5)
            )
            let cropRect = CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
            guard let cropped = image.cropping(to: cropRect),
                  let maskCG = makeStrokeMaskCGImage(
                    strokes: strokes, cropBox: box,
                    imageWidth: w, imageHeight: h,
                    radius: radius, outWidth: targetSide, outHeight: targetSide
                  ) else {
                return image
            }
            let healedPatch = try await SubjectMattingManager.shared.inpaintWithBigLaMa(
                image: cropped,
                mask: maskCG,
                prefer1024: use1024
            )
            return compositeMaskedPatch(
                original: image,
                patch: healedPatch,
                cropBox: box,
                strokes: strokes,
                radius: radius
            )
        }

        let compiledURL = try await AIModelManager.ensureCompiled(.lamaRepair)
        let (mW, mH) = try await CoreMLLaMaCache.shared.inputSize(at: compiledURL)

        let w = image.width
        let h = image.height
        let radius = max(2, Int((radiusFraction * CGFloat(min(w, h))).rounded()))
        let xs = allPoints.map { Int($0.x * CGFloat(w)) }
        let ys = allPoints.map { Int($0.y * CGFloat(h)) }
        let box = DevelopMath.repairCropBox(
            maskMinX: (xs.min() ?? 0) - radius,
            maskMinY: (ys.min() ?? 0) - radius,
            maskMaxX: (xs.max() ?? 0) + radius,
            maskMaxY: (ys.max() ?? 0) + radius,
            imageWidth: w, imageHeight: h,
            targetSize: mW, padding: max(96, mW / 6)
        )
        let cropRect = CGRect(x: box.x, y: box.y, width: box.width, height: box.height)
        guard let cropped = image.cropping(to: cropRect),
              let healedPatch = try await CoreMLLaMaCache.shared.inpaint(
                at: compiledURL,
                cropped: cropped,
                strokes: strokes,
                cropBox: box,
                imageWidth: w,
                imageHeight: h,
                radius: radius,
                modelWidth: mW,
                modelHeight: mH
              ) else {
            return image
        }

        return compositeMaskedPatch(
            original: image,
            patch: healedPatch,
            cropBox: box,
            strokes: strokes,
            radius: radius
        )
    }

    /// In-place full-resolution RGBA AI object removal: crops ONLY the small `cropBox` region
    /// out of `rgba`, runs Big-LaMa / cached Core ML LaMa, feathers the patch, and copies
    /// strictly the healed `cropBox` rows back into `rgba` (eliminates 180 MB `CGContext`
    /// full-image redraws per op on 45 MP exports!).
    static func applyLaMaInPlace(
        rgba: inout Data,
        width w: Int,
        height h: Int,
        strokes: [RepairStroke],
        radiusFraction: CGFloat
    ) async throws {
        let allPoints = strokes.filter { !$0.erase }.flatMap(\.points)
        guard !allPoints.isEmpty, w > 0, h > 0, rgba.count >= w * h * 4 else { return }

        let radius = max(2, Int((radiusFraction * CGFloat(min(w, h))).rounded()))
        let xs = allPoints.map { Int($0.x * CGFloat(w)) }
        let ys = allPoints.map { Int($0.y * CGFloat(h)) }

        let box: (x: Int, y: Int, width: Int, height: Int)
        let origCropCG: CGImage
        let healedPatch: CGImage

        if HairMattingModelAsset.bigLamaCoreAI.isInstalled {
            let rawSpan = max(
                ((xs.max() ?? 0) - (xs.min() ?? 0)) + radius * 2,
                ((ys.max() ?? 0) - (ys.min() ?? 0)) + radius * 2
            )
            let use1024 = rawSpan > 480
            let targetSide = use1024 ? 1024 : 832
            box = DevelopMath.repairCropBox(
                maskMinX: (xs.min() ?? 0) - radius,
                maskMinY: (ys.min() ?? 0) - radius,
                maskMaxX: (xs.max() ?? 0) + radius,
                maskMaxY: (ys.max() ?? 0) + radius,
                imageWidth: w, imageHeight: h,
                targetSize: targetSide, padding: max(128, targetSide / 5)
            )
            guard let crop = makeCroppedCGImage(from: rgba, width: w, height: h, cropBox: box),
                  let maskCG = makeStrokeMaskCGImage(
                    strokes: strokes, cropBox: box,
                    imageWidth: w, imageHeight: h,
                    radius: radius, outWidth: targetSide, outHeight: targetSide
                  ) else { return }
            origCropCG = crop
            healedPatch = try await SubjectMattingManager.shared.inpaintWithBigLaMa(
                image: crop,
                mask: maskCG,
                prefer1024: use1024
            )
        } else {
            let compiledURL = try await AIModelManager.ensureCompiled(.lamaRepair)
            let (mW, mH) = try await CoreMLLaMaCache.shared.inputSize(at: compiledURL)
            box = DevelopMath.repairCropBox(
                maskMinX: (xs.min() ?? 0) - radius,
                maskMinY: (ys.min() ?? 0) - radius,
                maskMaxX: (xs.max() ?? 0) + radius,
                maskMaxY: (ys.max() ?? 0) + radius,
                imageWidth: w, imageHeight: h,
                targetSize: mW, padding: max(96, mW / 6)
            )
            guard let crop = makeCroppedCGImage(from: rgba, width: w, height: h, cropBox: box),
                  let patch = try await CoreMLLaMaCache.shared.inpaint(
                    at: compiledURL,
                    cropped: crop,
                    strokes: strokes,
                    cropBox: box,
                    imageWidth: w,
                    imageHeight: h,
                    radius: radius,
                    modelWidth: mW,
                    modelHeight: mH
                  ) else { return }
            origCropCG = crop
            healedPatch = patch
        }

        guard let blendedCrop = blendMaskedPatchCrop(
            origCrop: origCropCG,
            patch: healedPatch,
            cropBox: box,
            imageWidth: w,
            imageHeight: h,
            strokes: strokes,
            radius: radius
        ),
        let patchRGBA = OnnxImageHelpers.extractRGBA(from: blendedCrop) else { return }

        let bw = box.width
        let bh = box.height
        guard patchRGBA.count >= bw * bh * 4 else { return }
        rgba.withUnsafeMutableBytes { dstRaw in
            patchRGBA.withUnsafeBytes { srcRaw in
                guard let dstBase = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let srcBase = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                let copyBytes = bw * 4
                for row in 0..<bh {
                    let dy = box.y + row
                    guard dy >= 0, dy < h else { continue }
                    let dstOff = (dy * w + box.x) * 4
                    let srcOff = row * copyBytes
                    memcpy(dstBase + dstOff, srcBase + srcOff, copyBytes)
                }
            }
        }
    }
}

/// Caches compiled Core ML LaMa `MLModel` in memory across repair operations (avoiding
/// 187 MB reloads per stroke) with automatic 60-second idle unload.
private actor CoreMLLaMaCache {
    static let shared = CoreMLLaMaCache()
    private var cachedURL: URL?
    private var cachedModel: MLModel?
    private var idleTask: Task<Void, Never>?

    private func loadModel(at compiledURL: URL) throws -> MLModel {
        scheduleIdleUnload()
        if cachedURL == compiledURL, let m = cachedModel {
            return m
        }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let m = try MLModel(contentsOf: compiledURL, configuration: config)
        cachedURL = compiledURL
        cachedModel = m
        return m
    }

    func inputSize(at compiledURL: URL) throws -> (Int, Int) {
        let model = try loadModel(at: compiledURL)
        let inputs = model.modelDescription.inputDescriptionsByName
        let imageInput = inputs.first(where: { $0.key.lowercased().contains("image") }) ?? inputs.first
        let mW = imageInput?.value.imageConstraint?.pixelsWide ?? 800
        let mH = imageInput?.value.imageConstraint?.pixelsHigh ?? 800
        return (mW, mH)
    }

    func inpaint(
        at compiledURL: URL,
        cropped: CGImage,
        strokes: [RepairStroke],
        cropBox: (x: Int, y: Int, width: Int, height: Int),
        imageWidth w: Int,
        imageHeight h: Int,
        radius: Int,
        modelWidth mW: Int,
        modelHeight mH: Int
    ) throws -> CGImage? {
        let model = try loadModel(at: compiledURL)
        let inputs = model.modelDescription.inputDescriptionsByName
        let imageInput = inputs.first(where: { $0.key.lowercased().contains("image") }) ?? inputs.first
        let maskInput = inputs.first(where: { $0.key.lowercased().contains("mask") })
        guard let imgKey = imageInput?.key,
              let maskKey = maskInput?.key,
              let outKey = model.modelDescription.outputDescriptionsByName.keys.first else {
            throw NSError(domain: "RepairService", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Unexpected LaMa Core ML model signature."
            ])
        }
        guard let imgBuf = makePixelBuffer(from: cropped, width: mW, height: mH),
              let maskBuf = makeMaskPixelBuffer(
                strokes: strokes, cropBox: cropBox,
                imageWidth: w, imageHeight: h,
                radius: radius, outWidth: mW, outHeight: mH
              ) else {
            return nil
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: [
            imgKey: MLFeatureValue(pixelBuffer: imgBuf),
            maskKey: MLFeatureValue(pixelBuffer: maskBuf),
        ])
        let output = try model.prediction(from: provider)
        guard let outBuf = output.featureValue(for: outKey)?.imageBufferValue else {
            return nil
        }
        return cgImage(from: outBuf)
    }

    private func scheduleIdleUnload() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    func unload() {
        cachedModel = nil
        cachedURL = nil
    }
}

private func makeCroppedCGImage(
    from rgba: Data,
    width w: Int,
    height h: Int,
    cropBox: (x: Int, y: Int, width: Int, height: Int)
) -> CGImage? {
    let bw = cropBox.width
    let bh = cropBox.height
    guard bw > 0, bh > 0, cropBox.x >= 0, cropBox.y >= 0,
          cropBox.x + bw <= w, cropBox.y + bh <= h else { return nil }
    var cropBytes = Data(count: bw * bh * 4)
    rgba.withUnsafeBytes { srcRaw in
        cropBytes.withUnsafeMutableBytes { dstRaw in
            guard let srcBase = srcRaw.baseAddress?.assumingMemoryBound(to: UInt8.self),
                  let dstBase = dstRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let rowBytes = bw * 4
            for row in 0..<bh {
                let srcOff = ((cropBox.y + row) * w + cropBox.x) * 4
                memcpy(dstBase + row * rowBytes, srcBase + srcOff, rowBytes)
            }
        }
    }
    return OnnxImageHelpers.makeCGImage(rgba: cropBytes, width: bw, height: bh)
}

private func blendMaskedPatchCrop(
    origCrop: CGImage,
    patch: CGImage,
    cropBox: (x: Int, y: Int, width: Int, height: Int),
    imageWidth w: Int,
    imageHeight h: Int,
    strokes: [RepairStroke],
    radius: Int
) -> CGImage? {
    let bw = cropBox.width
    let bh = cropBox.height
    guard bw > 0, bh > 0 else { return nil }
    guard let maskCtx = CGContext(
        data: nil, width: bw, height: bh,
        bitsPerComponent: 8, bytesPerRow: bw,
        space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue
    ) else { return nil }
    maskCtx.setFillColor(gray: 0, alpha: 1)
    maskCtx.fill(CGRect(x: 0, y: 0, width: bw, height: bh))
    let minDim = CGFloat(min(w, h))
    maskCtx.setLineCap(.round)
    maskCtx.setLineJoin(.round)
    for stroke in strokes where !stroke.points.isEmpty {
        let gray: CGFloat = stroke.erase ? 0.0 : 1.0
        maskCtx.setStrokeColor(gray: gray, alpha: 1)
        maskCtx.setFillColor(gray: gray, alpha: 1)
        let baseR = stroke.radiusFraction > 0 ? max(2.0, stroke.radiusFraction * minDim) : CGFloat(radius)
        let r = stroke.erase ? baseR : max(2.0, baseR * 1.15)
        maskCtx.setLineWidth(r * 2)
        let mapped = stroke.points.map { pt -> CGPoint in
            CGPoint(
                x: pt.x * CGFloat(w) - CGFloat(cropBox.x),
                y: CGFloat(bh) - (pt.y * CGFloat(h) - CGFloat(cropBox.y))
            )
        }
        if mapped.count == 1 {
            let p = mapped[0]
            maskCtx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        } else {
            maskCtx.move(to: mapped[0])
            for p in mapped.dropFirst() { maskCtx.addLine(to: p) }
            maskCtx.strokePath()
        }
    }
    guard let rawMask = maskCtx.makeImage() else { return nil }
    let maskCI = CIImage(cgImage: rawMask)
        .clampedToExtent()
        .applyingGaussianBlur(sigma: max(2.0, Double(radius) * 0.25))
        .cropped(to: CGRect(x: 0, y: 0, width: bw, height: bh))
    let origCI = CIImage(cgImage: origCrop)
    let patchCI = CIImage(cgImage: patch)
        .transformed(by: CGAffineTransform(
            scaleX: CGFloat(bw) / max(1, CGFloat(patch.width)),
            y: CGFloat(bh) / max(1, CGFloat(patch.height))
        ))
    guard let blend = CIFilter(name: "CIBlendWithMask") else { return nil }
    blend.setValue(patchCI, forKey: kCIInputImageKey)
    blend.setValue(origCI, forKey: kCIInputBackgroundImageKey)
    blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
    guard let blendedCI = blend.outputImage else { return nil }
    return sharedGPUCIContext.createCGImage(blendedCI, from: CGRect(x: 0, y: 0, width: bw, height: bh))
}

// MARK: - CoreVideo PixelBuffer Helpers

private func makeStrokeMaskCGImage(
    strokes: [RepairStroke],
    cropBox: (x: Int, y: Int, width: Int, height: Int),
    imageWidth: Int,
    imageHeight: Int,
    radius: Int,
    outWidth: Int,
    outHeight: Int
) -> CGImage? {
    guard cropBox.width > 0, cropBox.height > 0 else { return nil }
    guard let ctx = CGContext(
        data: nil, width: outWidth, height: outHeight,
        bitsPerComponent: 8, bytesPerRow: outWidth,
        space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue
    ) else { return nil }
    ctx.setFillColor(gray: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: outWidth, height: outHeight))
    let scaleX = CGFloat(outWidth) / CGFloat(cropBox.width)
    let scaleY = CGFloat(outHeight) / CGFloat(cropBox.height)
    let minDim = CGFloat(min(imageWidth, imageHeight))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    for stroke in strokes where !stroke.points.isEmpty {
        let gray: CGFloat = stroke.erase ? 0.0 : 1.0
        ctx.setStrokeColor(gray: gray, alpha: 1)
        ctx.setFillColor(gray: gray, alpha: 1)
        let baseR = stroke.radiusFraction > 0 ? max(2.0, stroke.radiusFraction * minDim) : CGFloat(radius)
        // Slight 1.12x dilation so Big-LaMa sees clean context just outside painted edges
        let r = (stroke.erase ? baseR : max(2.0, baseR * 1.12)) * (scaleX + scaleY) * 0.5
        ctx.setLineWidth(r * 2)
        let mapped = stroke.points.map { pt -> CGPoint in
            let px = (pt.x * CGFloat(imageWidth) - CGFloat(cropBox.x)) * scaleX
            let py = CGFloat(outHeight) - (pt.y * CGFloat(imageHeight) - CGFloat(cropBox.y)) * scaleY
            return CGPoint(x: px, y: py)
        }
        if mapped.count == 1 {
            let p = mapped[0]
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        } else {
            ctx.move(to: mapped[0])
            for p in mapped.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()
        }
    }
    return ctx.makeImage()
}

private func compositeMaskedPatch(
    original: CGImage,
    patch: CGImage,
    cropBox: (x: Int, y: Int, width: Int, height: Int),
    strokes: [RepairStroke],
    radius: Int
) -> CGImage {
    let w = original.width
    let h = original.height
    let bw = cropBox.width
    let bh = cropBox.height
    guard bw > 0, bh > 0 else { return original }

    // 1. Render stroke mask in cropBox coordinates (slightly dilated + feathered via Gaussian blur)
    guard let maskCtx = CGContext(
        data: nil, width: bw, height: bh,
        bitsPerComponent: 8, bytesPerRow: bw,
        space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue
    ) else { return original }
    maskCtx.setFillColor(gray: 0, alpha: 1)
    maskCtx.fill(CGRect(x: 0, y: 0, width: bw, height: bh))
    let minDim = CGFloat(min(w, h))
    maskCtx.setLineCap(.round)
    maskCtx.setLineJoin(.round)
    for stroke in strokes where !stroke.points.isEmpty {
        let gray: CGFloat = stroke.erase ? 0.0 : 1.0
        maskCtx.setStrokeColor(gray: gray, alpha: 1)
        maskCtx.setFillColor(gray: gray, alpha: 1)
        let baseR = stroke.radiusFraction > 0 ? max(2.0, stroke.radiusFraction * minDim) : CGFloat(radius)
        let r = stroke.erase ? baseR : max(2.0, baseR * 1.15)
        maskCtx.setLineWidth(r * 2)
        let mapped = stroke.points.map { pt -> CGPoint in
            CGPoint(
                x: pt.x * CGFloat(w) - CGFloat(cropBox.x),
                y: CGFloat(bh) - (pt.y * CGFloat(h) - CGFloat(cropBox.y))
            )
        }
        if mapped.count == 1 {
            let p = mapped[0]
            maskCtx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        } else {
            maskCtx.move(to: mapped[0])
            for p in mapped.dropFirst() { maskCtx.addLine(to: p) }
            maskCtx.strokePath()
        }
    }
    guard let rawMask = maskCtx.makeImage() else { return original }

    // Feather mask edges smoothly with Core Image Gaussian blur + blend with CIBlendWithMask
    let maskCI = CIImage(cgImage: rawMask)
        .clampedToExtent()
        .applyingGaussianBlur(sigma: max(2.0, Double(radius) * 0.25))
        .cropped(to: CGRect(x: 0, y: 0, width: bw, height: bh))

    let origCropRect = CGRect(x: cropBox.x, y: cropBox.y, width: bw, height: bh)
    guard let origCrop = original.cropping(to: origCropRect) else { return original }
    let origCI = CIImage(cgImage: origCrop)
    let patchCI = CIImage(cgImage: patch)
        .transformed(by: CGAffineTransform(
            scaleX: CGFloat(bw) / max(1, CGFloat(patch.width)),
            y: CGFloat(bh) / max(1, CGFloat(patch.height))
        ))

    guard let blend = CIFilter(name: "CIBlendWithMask") else { return original }
    blend.setValue(patchCI, forKey: kCIInputImageKey)
    blend.setValue(origCI, forKey: kCIInputBackgroundImageKey)
    blend.setValue(maskCI, forKey: kCIInputMaskImageKey)
    guard let blendedCI = blend.outputImage,
          let blendedCrop = sharedGPUCIContext.createCGImage(blendedCI, from: CGRect(x: 0, y: 0, width: bw, height: bh)) else {
        return original
    }

    let colorSpace = original.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let canvas = CGContext(
        data: nil, width: w, height: h,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return original }
    canvas.draw(original, in: CGRect(x: 0, y: 0, width: w, height: h))
    let destY = h - (cropBox.y + bh)
    canvas.draw(blendedCrop, in: CGRect(x: cropBox.x, y: destY, width: bw, height: bh))
    return canvas.makeImage() ?? original
}

private func makePixelBuffer(from image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [
        kCVPixelBufferCGImageCompatibilityKey: true,
        kCVPixelBufferCGBitmapContextCompatibilityKey: true,
    ]
    guard CVPixelBufferCreate(
        kCFAllocatorDefault, width, height,
        kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer
    ) == kCVReturnSuccess, let pb = buffer else { return nil }

    CVPixelBufferLockBaseAddress(pb, [])
    defer { CVPixelBufferUnlockBaseAddress(pb, []) }
    guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
    let ctx = CGContext(
        data: base, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    )
    ctx?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return pb
}

private func interpolateStrokes(_ strokes: [[CGPoint]], imageWidth: Int, imageHeight: Int, radiusFraction: CGFloat) -> [CGPoint] {
    let step = max(0.0005, radiusFraction * 0.25)
    var out: [CGPoint] = []
    for stroke in strokes where !stroke.isEmpty {
        out.append(stroke[0])
        for i in 1..<stroke.count {
            let a = stroke[i - 1]
            let b = stroke[i]
            let dist = hypot(b.x - a.x, b.y - a.y)
            let n = max(1, Int(ceil(dist / step)))
            for s in 1...n {
                let t = CGFloat(s) / CGFloat(n)
                out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
    }
    return out
}

private func makeMaskPixelBuffer(
    strokes: [RepairStroke],
    cropBox: (x: Int, y: Int, width: Int, height: Int),
    imageWidth: Int, imageHeight: Int,
    radius: Int, outWidth: Int, outHeight: Int
) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    guard CVPixelBufferCreate(
        kCFAllocatorDefault, outWidth, outHeight,
        kCVPixelFormatType_OneComponent8, nil, &buffer
    ) == kCVReturnSuccess, let pb = buffer else { return nil }

    CVPixelBufferLockBaseAddress(pb, [])
    defer { CVPixelBufferUnlockBaseAddress(pb, []) }
    guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
    let bpr = CVPixelBufferGetBytesPerRow(pb)
    memset(base, 0, bpr * outHeight)
    guard let ctx = CGContext(
        data: base, width: outWidth, height: outHeight,
        bitsPerComponent: 8, bytesPerRow: bpr,
        space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue
    ) else { return nil }
    let sx = CGFloat(outWidth) / max(1, CGFloat(cropBox.width))
    let sy = CGFloat(outHeight) / max(1, CGFloat(cropBox.height))
    let minDim = CGFloat(min(imageWidth, imageHeight))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    for stroke in strokes where !stroke.points.isEmpty {
        let gray: CGFloat = stroke.erase ? 0.0 : 1.0
        ctx.setStrokeColor(gray: gray, alpha: 1.0)
        ctx.setFillColor(gray: gray, alpha: 1.0)
        let strokeRadiusPx = stroke.radiusFraction > 0
            ? max(2.0, stroke.radiusFraction * minDim)
            : CGFloat(radius)
        let r = max(1.0, strokeRadiusPx * min(sx, sy))
        ctx.setLineWidth(r * 2)

        let mapped = stroke.points.map { pt -> CGPoint in
            CGPoint(
                x: (pt.x * CGFloat(imageWidth) - CGFloat(cropBox.x)) * sx,
                y: (CGFloat(cropBox.height) - (pt.y * CGFloat(imageHeight) - CGFloat(cropBox.y))) * sy
            )
        }
        if mapped.count == 1 {
            let p = mapped[0]
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        } else {
            ctx.move(to: mapped[0])
            for p in mapped.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()
        }
    }
    return pb
}

private func cgImage(from pixelBuffer: CVPixelBuffer) -> CGImage? {
    let ci = CIImage(cvPixelBuffer: pixelBuffer)
    return sharedGPUCIContext.createCGImage(ci, from: ci.extent)
}

// MARK: - Reusable On-Demand AI Model Download Prompt View

struct AIModelDownloadRow: View {
    let pack: AIModelPack
    @ObservedObject private var manager = AIModelManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: manager.isInstalled(pack) ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(manager.isInstalled(pack) ? Color.green : Color.accentColor)
                    .font(.system(size: 13))

                VStack(alignment: .leading, spacing: 1) {
                    Text(pack.shortName)
                        .font(.system(size: 11, weight: .semibold))
                    Text("\(pack.sizeLabel) • \(pack.licenseLabel)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if manager.isInstalled(pack) {
                    Button("Remove") {
                        manager.remove(pack)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else if manager.isDownloading(pack) {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Button("Download") {
                        manager.download(pack)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    Button("Import…") {
                        manager.importModelPanel(for: pack)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(pack.isONNX ? "Import a local .onnx model" : "Import a local .mlpackage or .mlmodelc")
                }
            }

            if let progress = manager.downloadProgress[pack] {
                ProgressView(value: progress)
                    .controlSize(.small)
            }
            if let status = manager.downloadStatus[pack] {
                Text(status)
                    .font(.system(size: 10))
                    .foregroundStyle(status.hasPrefix("Failed") ? Color.red : Color.secondary)
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
