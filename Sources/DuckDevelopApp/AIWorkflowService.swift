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
import DuckDevelopCore
import Foundation
import SwiftUI

// MARK: - On-Demand Core ML Model Registry

enum AIModelPack: String, CaseIterable, Identifiable, Sendable {
    case superResolution
    case lamaRepair

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .superResolution: return "Real-ESRGAN x4 (Super Resolution)"
        case .lamaRepair: return "LaMa (AI Object Removal)"
        }
    }

    var shortName: String {
        switch self {
        case .superResolution: return "Real-ESRGAN x4"
        case .lamaRepair: return "LaMa"
        }
    }

    var sizeLabel: String {
        switch self {
        case .superResolution: return "59 MB"
        case .lamaRepair: return "187 MB"
        }
    }

    var licenseLabel: String {
        switch self {
        case .superResolution: return "BSD-3 • Apple Neural Engine"
        case .lamaRepair: return "Apache-2.0 • Apple Neural Engine"
        }
    }

    /// Verified HTTP 200 direct `.mlpackage.zip` download URLs.
    var downloadURL: URL {
        switch self {
        case .superResolution:
            return URL(string: "https://huggingface.co/mlboydaisuke/coreml-zoo/resolve/main/realesrgan/RealESRGAN_x4.mlpackage.zip")!
        case .lamaRepair:
            return URL(string: "https://huggingface.co/mlboydaisuke/coreml-zoo/resolve/main/lama/LaMa.mlpackage.zip")!
        }
    }

    var folderName: String {
        switch self {
        case .superResolution: return "RealESRGAN_x4"
        case .lamaRepair: return "LaMa"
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

    var compiledModelURL: URL? {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: installDirectory,
            includingPropertiesForKeys: nil
        ) else { return nil }
        return items.first { $0.pathExtension == "mlmodelc" }
    }

    var packageModelURL: URL? {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: installDirectory,
            includingPropertiesForKeys: nil
        ) else { return nil }
        return items.first { $0.pathExtension == "mlpackage" }
    }

    var isInstalled: Bool {
        compiledModelURL != nil || packageModelURL != nil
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
                let (tmpZip, response) = try await session.download(from: pack.downloadURL)
                session.finishTasksAndInvalidate()

                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw NSError(domain: "AIModelManager", code: http.statusCode, userInfo: [
                        NSLocalizedDescriptionKey: "Download failed (HTTP \(http.statusCode))"
                    ])
                }

                downloadStatus[pack] = "Extracting…"
                downloadProgress[pack] = 0.92
                let installDir = pack.installDirectory
                try await Task.detached(priority: .userInitiated) {
                    let fm = FileManager.default
                    let staging = fm.temporaryDirectory.appendingPathComponent("dd-model-\(UUID().uuidString)", isDirectory: true)
                    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                    defer { try? fm.removeItem(at: staging) }

                    let zipDest = staging.appendingPathComponent("model.zip")
                    try fm.moveItem(at: tmpZip, to: zipDest)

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
        panel.message = "Select a \(pack.shortName) .mlpackage or .mlmodelc bundle"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ext = url.pathExtension.lowercased()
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

        let bytesPerRow = w * 4
        var src = [UInt8](repeating: 0, count: h * bytesPerRow)
        var dst = src
        guard let ctx = CGContext(
            data: &src, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let threshold = level.threshold * 255.0
        let dither = level.ditherAmount * 255.0
        let offsets: [(Int, Int)] = [(-2, 0), (2, 0), (0, -2), (0, 2), (-1, -1), (1, -1), (-1, 1), (1, 1)]

        for y in 0..<h {
            let rowOff = y * bytesPerRow
            for x in 0..<w {
                let i = rowOff + x * 4
                let r0 = Float(src[i])
                let g0 = Float(src[i + 1])
                let b0 = Float(src[i + 2])

                var sumR = r0
                var sumG = g0
                var sumB = b0
                var weight: Float = 1.0

                for (dx, dy) in offsets {
                    let nx = min(w - 1, max(0, x + dx))
                    let ny = min(h - 1, max(0, y + dy))
                    let j = ny * bytesPerRow + nx * 4
                    let nr = Float(src[j])
                    let ng = Float(src[j + 1])
                    let nb = Float(src[j + 2])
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
                dst[i]     = UInt8(min(255, max(0, Int((sumR / weight + d).rounded()))))
                dst[i + 1] = UInt8(min(255, max(0, Int((sumG / weight + d).rounded()))))
                dst[i + 2] = UInt8(min(255, max(0, Int((sumB / weight + d).rounded()))))
                dst[i + 3] = src[i + 3]
            }
        }

        guard let outCtx = CGContext(
            data: &dst, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let outImg = outCtx.makeImage() else { return image }
        return outImg
    }
}

// MARK: - Tiled Core ML Super Resolution (Real-ESRGAN x4 -> 2× or 4×)

enum SuperResolutionService {
    static func upscale(
        image: CGImage,
        mode: SuperResolutionMode,
        onProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> CGImage {
        guard mode != .off else { return image }
        let compiledURL = try await AIModelManager.ensureCompiled(.superResolution)

        return try await Task.detached(priority: .userInitiated) {
            let config = MLModelConfiguration()
            config.computeUnits = .all
            let model = try MLModel(contentsOf: compiledURL, configuration: config)
            let desc = model.modelDescription
            guard let inDesc = desc.inputDescriptionsByName.first,
                  let outName = desc.outputDescriptionsByName.keys.first else {
                throw NSError(domain: "SuperResolutionService", code: -1, userInfo: [
                    NSLocalizedDescriptionKey: "Unexpected Core ML model signature."
                ])
            }

            let tileInW = inDesc.value.imageConstraint?.pixelsWide ?? 512
            let tileInH = inDesc.value.imageConstraint?.pixelsHigh ?? 512
            let inputName = inDesc.key

            let srcW = image.width
            let srcH = image.height
            let modelScale = 4 // Real-ESRGAN x4 native scale
            let outScale = mode.scale // 2 or 4
            let outW = srcW * outScale
            let outH = srcH * outScale

            // Allocate directly at target resolution (2× = 4× less RAM and safely within 16K limits!)
            guard let canvas = CGContext(
                data: nil, width: outW, height: outH,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw NSError(domain: "SuperResolutionService", code: -2, userInfo: [
                    NSLocalizedDescriptionKey: "Could not allocate \(outW)×\(outH) output buffer for Super Resolution."
                ])
            }
            canvas.interpolationQuality = .high

            let xRanges = DevelopMath.tileRanges(length: srcW, tileSize: tileInW, overlap: min(24, tileInW / 8))
            let yRanges = DevelopMath.tileRanges(length: srcH, tileSize: tileInH, overlap: min(24, tileInH / 8))
            let totalTiles = xRanges.count * yRanges.count
            let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
            var doneTiles = 0

            for yr in yRanges {
                for xr in xRanges {
                    try autoreleasepool {
                        let cropRect = CGRect(x: xr.lowerBound, y: yr.lowerBound, width: xr.count, height: yr.count)
                        guard let tile = image.cropping(to: cropRect),
                              let paddedBuf = makeUnstretchedPixelBuffer(from: tile, width: tileInW, height: tileInH) else {
                            return
                        }
                        let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(pixelBuffer: paddedBuf)])
                        let output = try model.prediction(from: provider)
                        guard let outBuf = output.featureValue(for: outName)?.imageBufferValue else { return }

                        let ci = CIImage(cvPixelBuffer: outBuf)
                        guard let outTile = ciCtx.createCGImage(ci, from: ci.extent) else { return }

                        let validModelW = min(xr.count * modelScale, outTile.width)
                        let validModelH = min(yr.count * modelScale, outTile.height)
                        let validCrop = CGRect(x: 0, y: 0, width: validModelW, height: validModelH)
                        guard let trimmed = outTile.cropping(to: validCrop) else { return }

                        // Draw directly at target 2× (supersampled) or 4× scale into canvas!
                        let destW = xr.count * outScale
                        let destH = yr.count * outScale
                        let destY = outH - (yr.lowerBound * outScale + destH)
                        canvas.draw(trimmed, in: CGRect(
                            x: xr.lowerBound * outScale,
                            y: destY,
                            width: destW,
                            height: destH
                        ))
                    }
                    doneTiles += 1
                    onProgress?(doneTiles, totalTiles)
                }
            }

            guard let result = canvas.makeImage() else {
                throw NSError(domain: "SuperResolutionService", code: -3, userInfo: [
                    NSLocalizedDescriptionKey: "Failed to finalize \(outW)×\(outH) upscaled image."
                ])
            }
            return result
        }.value
    }
}

// MARK: - Local Repair Service (LaMa AI Object Removal + Instant Clone Stamp)

struct RepairStroke: Sendable {
    var points: [CGPoint]
    var erase: Bool
    var radiusFraction: CGFloat
}

enum RepairService {
    /// Classic soft-brush Clone Stamp copying from `sourcePoint` along smooth `strokes` (normalized `0...1`).
    static func applyCloneStamp(
        to image: CGImage,
        sourceNormalized: CGPoint,
        strokes: [RepairStroke],
        radiusFraction: CGFloat,
        feather: CGFloat,
        opacity: CGFloat
    ) -> CGImage {
        let paintStrokes = strokes.filter { !$0.erase && !$0.points.isEmpty }.map(\.points)
        let w = image.width
        let h = image.height
        let targetsNormalized = interpolateStrokes(paintStrokes, imageWidth: w, imageHeight: h, radiusFraction: radiusFraction)
        guard w > 0, h > 0, !targetsNormalized.isEmpty else { return image }
        let radius = max(1, Int((radiusFraction * CGFloat(min(w, h))).rounded()))
        let bytesPerRow = w * 4
        var src = [UInt8](repeating: 0, count: h * bytesPerRow)
        guard let ctx = CGContext(
            data: &src, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var dst = src

        guard let firstPt = paintStrokes.first?.first else { return image }
        // True aligned Clone Stamp offset: as you paint at `t`, sample from `t + offset`
        let offX = Int(((sourceNormalized.x - firstPt.x) * CGFloat(w)).rounded())
        let offY = Int(((sourceNormalized.y - firstPt.y) * CGFloat(h)).rounded())
        let innerR = CGFloat(radius) * (1.0 - min(0.95, max(0.0, feather)))

        for t in targetsNormalized {
            let tx0 = Int((t.x * CGFloat(w)).rounded())
            let ty0 = Int((t.y * CGFloat(h)).rounded())
            let sx0 = tx0 + offX
            let sy0 = ty0 + offY
            for dy in -radius...radius {
                let py = ty0 + dy
                let sy = sy0 + dy
                guard py >= 0, py < h, sy >= 0, sy < h else { continue }
                for dx in -radius...radius {
                    let px = tx0 + dx
                    let sx = sx0 + dx
                    guard px >= 0, px < w, sx >= 0, sx < w else { continue }
                    let dist = hypot(CGFloat(dx), CGFloat(dy))
                    guard dist <= CGFloat(radius) else { continue }
                    let edge: CGFloat = dist <= innerR ? 1.0 : max(0.0, 1.0 - (dist - innerR) / max(1.0, CGFloat(radius) - innerR))
                    let alpha = edge * min(1.0, max(0.0, opacity))
                    let di = py * bytesPerRow + px * 4
                    let si = sy * bytesPerRow + sx * 4
                    for c in 0..<3 {
                        let blended = Float(dst[di + c]) * Float(1.0 - alpha) + Float(src[si + c]) * Float(alpha)
                        dst[di + c] = UInt8(min(255, max(0, Int(blended.rounded()))))
                    }
                }
            }
        }

        guard let outCtx = CGContext(
            data: &dst, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let outImg = outCtx.makeImage() else { return image }
        return outImg
    }

    /// Runs local LaMa Core ML inpainting on a cropped context patch around continuous `strokes` (normalized `0...1`).
    static func applyLaMa(
        to image: CGImage,
        strokes: [RepairStroke],
        radiusFraction: CGFloat
    ) async throws -> CGImage {
        let allPoints = strokes.filter { !$0.erase }.flatMap(\.points)
        guard !allPoints.isEmpty else { return image }
        let compiledURL = try await AIModelManager.ensureCompiled(.lamaRepair)

        return try await Task.detached(priority: .userInitiated) {
            let config = MLModelConfiguration()
            config.computeUnits = .all
            let model = try MLModel(contentsOf: compiledURL, configuration: config)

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

            let mW = imageInput?.value.imageConstraint?.pixelsWide ?? 800
            let mH = imageInput?.value.imageConstraint?.pixelsHigh ?? 800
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
                  let imgBuf = makePixelBuffer(from: cropped, width: mW, height: mH),
                  let maskBuf = makeMaskPixelBuffer(
                    strokes: strokes, cropBox: box,
                    imageWidth: w, imageHeight: h,
                    radius: radius, outWidth: mW, outHeight: mH
                  ) else {
                return image
            }

            let provider = try MLDictionaryFeatureProvider(dictionary: [
                imgKey: MLFeatureValue(pixelBuffer: imgBuf),
                maskKey: MLFeatureValue(pixelBuffer: maskBuf),
            ])
            let output = try model.prediction(from: provider)
            guard let outBuf = output.featureValue(for: outKey)?.imageBufferValue,
                  let healedPatch = cgImage(from: outBuf) else {
                return image
            }

            // Composite healed patch ONLY inside the feathered brush mask so untouched pixels stay 100% sharp!
            return compositeMaskedPatch(
                original: image,
                patch: healedPatch,
                cropBox: box,
                strokes: strokes,
                radius: radius
            )
        }.value
    }
}

// MARK: - CoreVideo PixelBuffer Helpers

private func makeUnstretchedPixelBuffer(from image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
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
    let bpr = CVPixelBufferGetBytesPerRow(pb)
    memset(base, 0, bpr * height)
    let ctx = CGContext(
        data: base, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: bpr,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    )
    // Anchor at top-left in CoreGraphics bottom-left coordinates, at true 1:1 pixel size
    let drawW = min(width, image.width)
    let drawH = min(height, image.height)
    ctx?.draw(image, in: CGRect(x: 0, y: height - drawH, width: drawW, height: drawH))
    return pb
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
    let ciCtx = CIContext(options: [.useSoftwareRenderer: false])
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
          let blendedCrop = ciCtx.createCGImage(blendedCI, from: CGRect(x: 0, y: 0, width: bw, height: bh)) else {
        return original
    }

    guard let canvas = CGContext(
        data: nil, width: w, height: h,
        bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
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
    let ctx = CIContext(options: [.useSoftwareRenderer: false])
    return ctx.createCGImage(ci, from: ci.extent)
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
                    .help("Import a local .mlpackage or .mlmodelc")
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
