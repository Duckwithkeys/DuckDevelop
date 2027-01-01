//
//  SubjectMattingService.swift
//  DuckDevelop
//
//  macOS 27 Native Hair-Preserving AI Subject Matting:
//  - Protocol-abstracted `SubjectMattingProvider`
//  - Tier 2 (Pro 2048²): MLX `BiRefNet_HR-matting-fp16` (32 GB+ Macs, auto step-down on low Metal budget)
//  - Tier 1 (Standard 1024²): macOS 27 native `CoreAI` (`cutout-birefnet-float16.aimodel`, ~3.5 GB peak GPU)
//  - Tier 0 (Built-In Instant): Apple `Vision` soft foreground/person matte (zero download)
//  - On-demand downloads to `~/Library/Application Support/DuckDevelop/Models/` with SHA-256 verification
//  - Explicit memory unload + `MLX.Memory.clearCache()` after idle timeout or explicit release
//

import Accelerate
import AppKit
import BiRefNet
import CoreGraphics
import CoreImage
import CryptoKit
import DuckDevelopCore
import Foundation
import Metal
import MLX
import SwiftUI
import Vision

#if canImport(CoreAI)
import CoreAI
#endif

// MARK: - Result & Error Types

struct SubjectMatteResult: Sendable {
    let width: Int
    let height: Int
    /// Continuous 8-bit grayscale alpha matte (`0 = background`, `255 = foreground`, `1...254 = semi-transparent hair/edges`).
    let alpha: Data
    let tierUsed: ResolvedMattingTier
    let fallbackNotice: String?
}

enum SubjectMattingError: Error, LocalizedError, Sendable {
    case modelNotInstalled(String)
    case insufficientMemoryForPro(availableGB: Int)
    case coreAIUnavailable
    case invalidImage
    case inferenceFailed(String)
    case downloadFailed(String)
    case checksumMismatch(String)

    var errorDescription: String? {
        switch self {
        case .modelNotInstalled(let name):
            return "\(name) is not downloaded yet."
        case .insufficientMemoryForPro(let gb):
            return "Pro High-Res Hair (2048²) requires 32 GB+ unified memory (detected \(gb) GB)."
        case .coreAIUnavailable:
            return "Apple Core AI is unavailable on this Mac."
        case .invalidImage:
            return "Could not prepare proxy image for subject matting."
        case .inferenceFailed(let msg):
            return "Subject matting failed: \(msg)"
        case .downloadFailed(let msg):
            return "Model download failed: \(msg)"
        case .checksumMismatch(let file):
            return "SHA-256 checksum verification failed for \(file)."
        }
    }
}

// MARK: - Provider Protocol

protocol SubjectMattingProvider: Sendable {
    var tier: ResolvedMattingTier { get }
    func generateSoftMatte(
        from image: CGImage,
        onStatus: (@Sendable (String) -> Void)?
    ) async throws -> SubjectMatteResult
    func unload() async
}

// MARK: - Hair Matting Model Asset Definitions

enum HairMattingModelAsset: String, CaseIterable, Identifiable, Sendable {
    case pro2048MLX
    case standard1024CoreAI
    case sam2CoreAI
    case bigLamaCoreAI

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pro2048MLX:
            return "Pro High-Res Hair (2048²)"
        case .standard1024CoreAI:
            return "Standard Hair & Subject (1024²)"
        case .sam2CoreAI:
            return "Click-to-Select Object (SAM 2.1)"
        case .bigLamaCoreAI:
            return "Big-LaMa Cleanup (Object Removal)"
        }
    }

    var badgeText: String {
        switch self {
        case .pro2048MLX: return "Advanced • 32 GB+ Mac"
        case .standard1024CoreAI: return "Recommended • 8–24 GB Mac"
        case .sam2CoreAI: return "Fast GPU Clicks • 63 MB"
        case .bigLamaCoreAI: return "High-Res 1024² GPU • 54 MB"
        }
    }

    var subtitle: String {
        switch self {
        case .pro2048MLX:
            return "BiRefNet HR Matting (MLX) — finest hair-strand detail at 2048×2048 (~440 MB • MIT)"
        case .standard1024CoreAI:
            return "BiRefNet Core AI (macOS 27 Native) — fast 1024×1024 soft hair matte, low ~3.5 GB GPU memory (~463 MB • MIT)"
        case .sam2CoreAI:
            return "Meta SAM 2.1 Hiera Tiny (Core AI) — ~5 ms GPU click-to-select + automatic BiRefNet hair/edge refinement (~63 MB • Apache-2.0)"
        case .bigLamaCoreAI:
            return "Big-LaMa FFCResNet (Core AI) — 832² & 1024² Fast Fourier Convolution object & blemish removal with zero-seam blending (~54 MB • Apache-2.0)"
        }
    }

    var folderName: String {
        switch self {
        case .pro2048MLX: return "BiRefNet_HR_2048_MLX"
        case .standard1024CoreAI: return "BiRefNet_1024_CoreAI"
        case .sam2CoreAI: return "SAM2_CoreAI"
        case .bigLamaCoreAI: return "BigLaMa_CoreAI"
        }
    }

    var installDirectory: URL {
        AIModelPack.modelsRootDirectory.appendingPathComponent(folderName, isDirectory: true)
    }

    var primaryAssetURL: URL {
        switch self {
        case .pro2048MLX:
            return installDirectory.appendingPathComponent("model.safetensors")
        case .standard1024CoreAI:
            return installDirectory.appendingPathComponent("cutout-birefnet-float16.aimodel", isDirectory: true)
        case .sam2CoreAI:
            return installDirectory.appendingPathComponent("cutout-sam2-tiny-float16.aimodel", isDirectory: true)
        case .bigLamaCoreAI:
            return installDirectory.appendingPathComponent("lama_v2_object_clean_w8_v2_832_1024_optimized.aimodel", isDirectory: true)
        }
    }

    var isInstalled: Bool {
        let fm = FileManager.default
        switch self {
        case .pro2048MLX:
            return fm.fileExists(atPath: primaryAssetURL.path)
        case .standard1024CoreAI, .sam2CoreAI, .bigLamaCoreAI:
            return fm.fileExists(atPath: primaryAssetURL.appendingPathComponent("main.hash").path)
                && fm.fileExists(atPath: primaryAssetURL.appendingPathComponent("main.mlirb").path)
        }
    }

    /// Files to download with pinned, verified SHA-256 checksums.
    var downloadFiles: [(relativePath: String, url: URL, sha256: String)] {
        switch self {
        case .pro2048MLX:
            let rev = "144d31766571e8d4fc82e13a9ffd50eb0778c896"
            return [(
                relativePath: "model.safetensors",
                url: URL(string: "https://huggingface.co/mlx-community/BiRefNet_HR-matting-fp16/resolve/\(rev)/model.safetensors")!,
                sha256: "a54b0a8396f223ad0fe3e725cbd338d93c37c06ad59f5697898158a1dde29625"
            )]
        case .standard1024CoreAI:
            let rev = "5a64a48ca4cedd1b5e689eab5c4450a735d26e0b"
            let base = "https://huggingface.co/arraypress/cutout-birefnet/resolve/\(rev)/cutout-birefnet-float16.aimodel"
            return [
                (
                    relativePath: "cutout-birefnet-float16.aimodel/main.hash",
                    url: URL(string: "\(base)/main.hash")!,
                    sha256: "5c26f264fc54bf5fc23af219cc09914270cd66de0c166125e1cd5decbf6fe244"
                ),
                (
                    relativePath: "cutout-birefnet-float16.aimodel/metadata.json",
                    url: URL(string: "\(base)/metadata.json")!,
                    sha256: "140a5450cde523d3fb777d5e12733f41e863456884f8338e411e5aee924f5e2b"
                ),
                (
                    relativePath: "cutout-birefnet-float16.aimodel/main.mlirb",
                    url: URL(string: "\(base)/main.mlirb")!,
                    sha256: "6aad408d80d9bec58df1e93473605d21169dfe7455bda3532f987708add66677"
                ),
            ]
        case .sam2CoreAI:
            let rev = "a0b4f4d230089c3a389d8d7f087b82a6d2fc113e"
            let base = "https://huggingface.co/arraypress/cutout-sam2-tiny/resolve/\(rev)/cutout-sam2-tiny-float16.aimodel"
            return [
                (
                    relativePath: "cutout-sam2-tiny-float16.aimodel/main.hash",
                    url: URL(string: "\(base)/main.hash")!,
                    sha256: "8f7a2f268d6ee39732563340e4797b616eb03c64c661dad17f26e041f7d3092c"
                ),
                (
                    relativePath: "cutout-sam2-tiny-float16.aimodel/metadata.json",
                    url: URL(string: "\(base)/metadata.json")!,
                    sha256: "00fc7dd5fab511a7e7edec0742a6e92de4dd33811f54aeea177eeaaad27f13a3"
                ),
                (
                    relativePath: "cutout-sam2-tiny-float16.aimodel/main.mlirb",
                    url: URL(string: "\(base)/main.mlirb")!,
                    sha256: "df42c3de6f9ee9c9b870b2a225b4fc0d2b91697c843c318c6bf08c59b13bb940"
                ),
            ]
        case .bigLamaCoreAI:
            let rev = "3c2b1c3309f79fc84487531d2453701602230ca3"
            let folder = "lama_v2_object_clean_w8_v2_832_1024_optimized.aimodel"
            let base = "https://huggingface.co/silv4souz4/big-lama-coreai-w8/resolve/\(rev)/\(folder)"
            return [
                (
                    relativePath: "\(folder)/main.hash",
                    url: URL(string: "\(base)/main.hash")!,
                    sha256: "fdd48c58120751bd5ab3a6430ef485c3c5df2742559df6f7327fb69d54c04288"
                ),
                (
                    relativePath: "\(folder)/metadata.json",
                    url: URL(string: "\(base)/metadata.json")!,
                    sha256: "cb92e71e8c6c20ab1b94bc897a464863a2840f3dcc364807258be7fc4841aab2"
                ),
                (
                    relativePath: "\(folder)/main.mlirb",
                    url: URL(string: "\(base)/main.mlirb")!,
                    sha256: "e4e887f054763ba0f6c8034c1e375df80d3efed190981677c5cd5eb2b268e635"
                ),
            ]
        }
    }
}

// MARK: - Tier 1: macOS 27 Native Core AI Provider (1024×1024, ~3.5 GB Peak GPU)

actor CoreAISubjectMattingProvider: SubjectMattingProvider {
    nonisolated let tier: ResolvedMattingTier = .standard1024CoreAI
    private static let inputSide = 1024

    #if canImport(CoreAI)
    private var loadedFunction: InferenceFunction?
    private var loadedURL: URL?
    #endif

    func prewarm() async {
        #if canImport(CoreAI)
        let modelURL = HairMattingModelAsset.standard1024CoreAI.primaryAssetURL
        guard HairMattingModelAsset.standard1024CoreAI.isInstalled,
              loadedFunction == nil || loadedURL != modelURL else { return }
        do {
            let model = try await AIModel(
                contentsOf: modelURL,
                options: SpecializationOptions(preferredComputeUnitKind: .gpu)
            )
            guard let main = try model.loadFunction(named: "main") else { return }
            loadedFunction = main
            loadedURL = modelURL
        } catch {
            // Best-effort prewarm; real errors are surfaced during generateSoftMatte
        }
        #endif
    }

    func generateSoftMatte(
        from image: CGImage,
        onStatus: (@Sendable (String) -> Void)?
    ) async throws -> SubjectMatteResult {
        try await generateSoftMatte(from: image, singlePass: false, onStatus: onStatus)
    }

    func generateSoftMatte(
        from image: CGImage,
        singlePass: Bool,
        onStatus: (@Sendable (String) -> Void)?
    ) async throws -> SubjectMatteResult {
        try Task.checkCancellation()
        #if canImport(CoreAI)
        let modelURL = HairMattingModelAsset.standard1024CoreAI.primaryAssetURL
        guard HairMattingModelAsset.standard1024CoreAI.isInstalled else {
            throw SubjectMattingError.modelNotInstalled(HairMattingModelAsset.standard1024CoreAI.displayName)
        }

        let function: InferenceFunction
        if let existing = loadedFunction, loadedURL == modelURL {
            function = existing
        } else {
            onStatus?("Optimizing model for your Mac… (first load takes ~15s)")
            let model = try await AIModel(
                contentsOf: modelURL,
                options: SpecializationOptions(preferredComputeUnitKind: .gpu)
            )
            try Task.checkCancellation()
            guard let main = try model.loadFunction(named: "main") else {
                throw SubjectMattingError.inferenceFailed("Core AI model is missing 'main' entry point.")
            }
            loadedFunction = main
            loadedURL = modelURL
            function = main
        }

        onStatus?("Isolating subject & fine hair (Core AI 1024²)…")
        let side = Self.inputSide
        guard let planarRGB = Self.extractPlanarRGB(from: image, side: side) else {
            throw SubjectMattingError.invalidImage
        }
        try Task.checkCancellation()

        var inputArray = NDArray(shape: [1, 3, side, side], scalarType: .float32)
        inputArray.mutableView(as: Float.self).withUnsafeMutablePointer { ptr, _, _ in
            planarRGB.withUnsafeBufferPointer { buf in
                guard let src = buf.baseAddress else { return }
                ptr.update(from: src, count: planarRGB.count)
            }
        }
        var outputArray = NDArray(shape: [1, 1, side, side], scalarType: .float32)
        var views = InferenceFunction.MutableViews()
        views.insert(outputArray.mutableRawView(), for: "alpha")

        _ = try await function.run(
            inputs: ["image": inputArray],
            states: InferenceFunction.MutableViews(),
            outputViews: consume views
        )
        try Task.checkCancellation()

        var alpha1024 = [Float](repeating: 0, count: side * side)
        outputArray.view(as: Float.self).withUnsafePointer { ptr, _, _ in
            alpha1024.withUnsafeMutableBufferPointer { buf in
                guard let dst = buf.baseAddress else { return }
                dst.update(from: ptr, count: side * side)
            }
        }

        let alphaAtSource = Self.bilinearResizeSoftAlpha(
            alpha1024,
            srcW: side,
            srcH: side,
            dstW: image.width,
            dstH: image.height
        )
        let snapped = HairEdgeGuidedRefiner.refine(
            alpha: alphaAtSource,
            guideImage: image,
            radius: 5,
            eps: 1e-4
        )
        return SubjectMatteResult(
            width: image.width,
            height: image.height,
            alpha: Data(snapped),
            tierUsed: .standard1024CoreAI,
            fallbackNotice: nil
        )
        #else
        throw SubjectMattingError.coreAIUnavailable
        #endif
    }

    func unload() async {
        #if canImport(CoreAI)
        loadedFunction = nil
        loadedURL = nil
        #endif
    }

    static func extractPlanarRGB(from image: CGImage, side: Int) -> [Float]? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &rgba,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        let plane = side * side
        var planar = [Float](repeating: 0, count: 3 * plane)
        let rowBytes = side * 4
        let floatRowBytes = side * MemoryLayout<Float>.size

        let vImageOK = rgba.withUnsafeMutableBytes { rgbaRaw -> Bool in
            planar.withUnsafeMutableBytes { pRaw -> Bool in
                guard let rgbaBase = rgbaRaw.baseAddress,
                      let pBase = pRaw.baseAddress else { return false }
                var srcBuf = vImage_Buffer(
                    data: rgbaBase,
                    height: vImagePixelCount(side),
                    width: vImagePixelCount(side),
                    rowBytes: rowBytes
                )
                var r8 = [UInt8](repeating: 0, count: plane)
                var g8 = [UInt8](repeating: 0, count: plane)
                var b8 = [UInt8](repeating: 0, count: plane)
                var a8 = [UInt8](repeating: 0, count: plane)
                let splitErr: vImage_Error = r8.withUnsafeMutableBytes { rb in
                    g8.withUnsafeMutableBytes { gb in
                        b8.withUnsafeMutableBytes { bb in
                            a8.withUnsafeMutableBytes { ab in
                                var rBuf = vImage_Buffer(data: rb.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side)
                                var gBuf = vImage_Buffer(data: gb.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side)
                                var bBuf = vImage_Buffer(data: bb.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side)
                                var aBuf = vImage_Buffer(data: ab.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side)
                                return vImageConvert_ARGB8888toPlanar8(&srcBuf, &rBuf, &gBuf, &bBuf, &aBuf, vImage_Flags(kvImageNoFlags))
                            }
                        }
                    }
                }
                guard splitErr == kvImageNoError else { return false }
                let fp = pBase.assumingMemoryBound(to: Float.self)
                let e0: vImage_Error = r8.withUnsafeMutableBytes { rb in
                    var inB = vImage_Buffer(data: rb.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side)
                    var outB = vImage_Buffer(data: fp, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: floatRowBytes)
                    return vImageConvert_Planar8toPlanarF(&inB, &outB, 1.0, 0.0, vImage_Flags(kvImageNoFlags))
                }
                let e1: vImage_Error = g8.withUnsafeMutableBytes { gb in
                    var inB = vImage_Buffer(data: gb.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side)
                    var outB = vImage_Buffer(data: fp + plane, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: floatRowBytes)
                    return vImageConvert_Planar8toPlanarF(&inB, &outB, 1.0, 0.0, vImage_Flags(kvImageNoFlags))
                }
                let e2: vImage_Error = b8.withUnsafeMutableBytes { bb in
                    var inB = vImage_Buffer(data: bb.baseAddress, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: side)
                    var outB = vImage_Buffer(data: fp + 2 * plane, height: vImagePixelCount(side), width: vImagePixelCount(side), rowBytes: floatRowBytes)
                    return vImageConvert_Planar8toPlanarF(&inB, &outB, 1.0, 0.0, vImage_Flags(kvImageNoFlags))
                }
                return e0 == kvImageNoError && e1 == kvImageNoError && e2 == kvImageNoError
            }
        }
        if vImageOK {
            return planar
        }

        let inv255: Float = 1.0 / 255.0
        rgba.withUnsafeBufferPointer { rBuf in
            planar.withUnsafeMutableBufferPointer { pBuf in
                guard let rBase = rBuf.baseAddress, let pBase = pBuf.baseAddress else { return }
                nonisolated(unsafe) let src = rBase
                nonisolated(unsafe) let dst = pBase
                DispatchQueue.concurrentPerform(iterations: side) { y in
                    let rowStart = y * side
                    for x in 0..<side {
                        let i = rowStart + x
                        let p = i * 4
                        dst[i] = Float(src[p]) * inv255
                        dst[plane + i] = Float(src[p + 1]) * inv255
                        dst[2 * plane + i] = Float(src[p + 2]) * inv255
                    }
                }
            }
        }
        return planar
    }

    static func bilinearResizeSoftAlpha(
        _ src: [Float],
        srcW: Int,
        srcH: Int,
        dstW: Int,
        dstH: Int
    ) -> [UInt8] {
        guard srcW > 0, srcH > 0, dstW > 0, dstH > 0, src.count >= srcW * srcH else {
            return []
        }
        var out = [UInt8](repeating: 0, count: dstW * dstH)
        let scaleX = Float(srcW) / Float(dstW)
        let scaleY = Float(srcH) / Float(dstH)
        let maxSX = Float(srcW - 1)
        let maxSY = Float(srcH - 1)

        src.withUnsafeBufferPointer { srcBuf in
            out.withUnsafeMutableBufferPointer { dstBuf in
                guard let sPtr = srcBuf.baseAddress, let dPtr = dstBuf.baseAddress else { return }
                nonisolated(unsafe) let sSafe = sPtr
                nonisolated(unsafe) let dSafe = dPtr
                DispatchQueue.concurrentPerform(iterations: dstH) { y in
                    let fy = min(maxSY, max(0, (Float(y) + 0.5) * scaleY - 0.5))
                    let y0 = Int(fy)
                    let y1 = min(srcH - 1, y0 + 1)
                    let wy = fy - Float(y0)
                    let row0 = y0 * srcW
                    let row1 = y1 * srcW
                    let dstRow = y * dstW
                    for x in 0..<dstW {
                        let fx = min(maxSX, max(0, (Float(x) + 0.5) * scaleX - 0.5))
                        let x0 = Int(fx)
                        let x1 = min(srcW - 1, x0 + 1)
                        let wx = fx - Float(x0)

                        let v00 = sSafe[row0 + x0]
                        let v10 = sSafe[row0 + x1]
                        let v01 = sSafe[row1 + x0]
                        let v11 = sSafe[row1 + x1]
                        let top = v00 + (v10 - v00) * wx
                        let bot = v01 + (v11 - v01) * wx
                        let val = top + (bot - top) * wy
                        let clamped = val.isFinite ? min(1.0, max(0.0, val)) : 0.0
                        dSafe[dstRow + x] = UInt8((clamped * 255.0).rounded())
                    }
                }
            }
        }
        return out
    }
}

// MARK: - Tier 2: MLX Pro High-Res Hair Provider (2048×2048 BiRefNet_HR-matting)

actor MLXSubjectMattingProvider: SubjectMattingProvider {
    nonisolated let tier: ResolvedMattingTier = .pro2048MLX
    private var pipeline2048: BiRefNetPipeline?
    private var pipeline1024: BiRefNetPipeline?
    private var loadedURL: URL?

    /// Pre-loads model weights into memory ahead of time so the first Subject/Object click is instant.
    func prewarm() async {
        let hw = SubjectMattingManager.currentHardwareProfile()
        guard hw.supportsPro2048, HairMattingModelAsset.pro2048MLX.isInstalled else { return }
        let weightsURL = HairMattingModelAsset.pro2048MLX.primaryAssetURL
        guard pipeline2048 == nil || loadedURL != weightsURL else { return }
        MLX.Memory.cacheLimit = 1_200_000_000
        do {
            let model = BiRefNet(config: .swinLargeDefault)
            try model.loadWeights(url: weightsURL, dtype: .float16, strict: true)
            pipeline2048 = BiRefNetPipeline(model: model, dtype: .float16, inputSize: (2048, 2048))
            pipeline1024 = BiRefNetPipeline(model: model, dtype: .float16, inputSize: (1024, 1024))
            loadedURL = weightsURL
        } catch {
            // Best-effort prewarm; real errors are surfaced during generateSoftMatte
        }
    }

    func generateSoftMatte(
        from image: CGImage,
        onStatus: (@Sendable (String) -> Void)?
    ) async throws -> SubjectMatteResult {
        try await generateSoftMatte(from: image, singlePass: false, onStatus: onStatus)
    }

    func generateSoftMatte(
        from image: CGImage,
        singlePass: Bool,
        onStatus: (@Sendable (String) -> Void)?
    ) async throws -> SubjectMatteResult {
        try Task.checkCancellation()

        // Runtime Metal working-set guard matching `BiRefNetPackage.bestMinWorkingSet` (22 GB)
        let hw = SubjectMattingManager.currentHardwareProfile()
        guard hw.supportsPro2048 else {
            throw SubjectMattingError.insufficientMemoryForPro(availableGB: hw.physicalMemoryGB)
        }

        let weightsURL = HairMattingModelAsset.pro2048MLX.primaryAssetURL
        guard HairMattingModelAsset.pro2048MLX.isInstalled else {
            throw SubjectMattingError.modelNotInstalled(HairMattingModelAsset.pro2048MLX.displayName)
        }

        // Cap MLX buffer pool to keep peak unified memory disciplined (~1.2 GB cache cap)
        MLX.Memory.cacheLimit = 1_200_000_000

        let active2048: BiRefNetPipeline
        let active1024: BiRefNetPipeline
        if let existing2048 = pipeline2048, let existing1024 = pipeline1024, loadedURL == weightsURL {
            active2048 = existing2048
            active1024 = existing1024
        } else {
            onStatus?("Loading Pro High-Res Hair model (2048² MLX)…")
            let model = BiRefNet(config: .swinLargeDefault)
            try model.loadWeights(url: weightsURL, dtype: .float16, strict: true)
            let p2048 = BiRefNetPipeline(model: model, dtype: .float16, inputSize: (2048, 2048))
            let p1024 = BiRefNetPipeline(model: model, dtype: .float16, inputSize: (1024, 1024))
            pipeline2048 = p2048
            pipeline1024 = p1024
            loadedURL = weightsURL
            active2048 = p2048
            active1024 = p1024
        }

        try Task.checkCancellation()
        // For tight cropped objects <= 1400px, running the same BiRefNet_HR-matting weights at
        // 1024² is ~5x faster with near 1:1 native pixel resolution.
        let useFastNativePass = singlePass && max(image.width, image.height) <= 1400
        let pass1Pipeline = useFastNativePass ? active1024 : active2048
        onStatus?(singlePass
            ? "Refining object edges & hair (BiRefNet HR)…"
            : "Isolating subject & hair (Pro 2048² — Pass 1/2)…")

        var refined = Self.runPipelineFast(pass1Pipeline, on: image)
        try Task.checkCancellation()
        guard refined.count >= image.width * image.height else {
            throw SubjectMattingError.inferenceFailed("MLX BiRefNet did not return a source-resolution matte.")
        }

        // Pass 2: Zoomed high-resolution hair-crown refinement using the shared 1024² HR-matting
        // pipeline (~5x faster than upscaling a ~1200px hair crop to 2048², same ~2.5x magnification!).
        if !singlePass, let hairCrop = Self.computeHairRefinementCrop(
            alpha: refined,
            width: image.width,
            height: image.height
        ), let croppedCG = image.cropping(to: hairCrop) {
            try Task.checkCancellation()
            onStatus?("Refining fine flyaway hair strands (Pass 2/2)…")
            let cropPipeline = max(croppedCG.width, croppedCG.height) > 1800 ? active2048 : active1024
            let cropFloats = Self.runPipelineFast(cropPipeline, on: croppedCG)
            try Task.checkCancellation()
            let cw = Int(hairCrop.width)
            let ch = Int(hairCrop.height)
            if cropFloats.count >= cw * ch {
                Self.mergeHairRefinement(
                    base: &refined,
                    baseWidth: image.width,
                    baseHeight: image.height,
                    cropAlpha: cropFloats,
                    cropRect: hairCrop
                )
            }
        }

        var quantized = MattingHardwareProfiler.quantizeSoftAlpha(refined)

        // Pass 3: Full-resolution (up to 4096px) O(N) Guided Filter edge snap against
        // the native RAW luminance so individual 1px hair strands lock pixel-for-pixel
        // with zero stair-stepping when zoomed in.
        try Task.checkCancellation()
        onStatus?("Snapping hair strands to full resolution…")
        quantized = HairEdgeGuidedRefiner.refine(
            alpha: quantized,
            guideImage: image,
            radius: 5,
            eps: 1e-4
        )

        return SubjectMatteResult(
            width: image.width,
            height: image.height,
            alpha: Data(quantized),
            tierUsed: .pro2048MLX,
            fallbackNotice: nil
        )
    }

    /// GPU-accelerated preprocessing replacing `BiRefNetPipeline.cgImageToNHWC`'s single-threaded
    /// scalar Swift pixel loop: draws into RGBA8 via CoreGraphics, uploads raw bytes to MLX,
    /// normalizes `(x/255 - mean)/std` directly on the Metal GPU, and runs `predict`.
    static func fastPreprocessToNHWC(
        _ image: CGImage,
        targetW: Int,
        targetH: Int,
        norm: ImageNorm = .imageNet,
        dtype: DType = .float16
    ) -> MLXArray? {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var rgba = Data(count: targetW * targetH * 4)
        let ok = rgba.withUnsafeMutableBytes { raw -> Bool in
            guard let ptr = raw.baseAddress,
                  let ctx = CGContext(
                    data: ptr,
                    width: targetW,
                    height: targetH,
                    bitsPerComponent: 8,
                    bytesPerRow: targetW * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
                  ) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
            return true
        }
        guard ok else { return nil }
        let rawU8 = MLXArray(rgba, [1, targetH, targetW, 4], type: UInt8.self)
        let rgb = rawU8[0..., 0..., 0..., 0..<3].asType(.float32) * (1.0 / 255.0)
        let mean = MLXArray([norm.mean.0, norm.mean.1, norm.mean.2], [1, 1, 1, 3])
        let invStd = MLXArray([1.0 / norm.std.0, 1.0 / norm.std.1, 1.0 / norm.std.2], [1, 1, 1, 3])
        let normalized = (rgb - mean) * invStd
        return dtype == .float32 ? normalized : normalized.asType(dtype)
    }

    private static func runPipelineFast(_ pipeline: BiRefNetPipeline, on image: CGImage) -> [Float] {
        guard let input = fastPreprocessToNHWC(
            image,
            targetW: pipeline.inputSize.width,
            targetH: pipeline.inputSize.height,
            norm: pipeline.norm,
            dtype: pipeline.dtype
        ) else {
            let pred = pipeline(image)
            guard let maskArray = pred.maskAtSource else { return [] }
            let expected = image.width * image.height
            return Array(maskArray.asArray(Float.self).prefix(expected))
        }
        let outputs = pipeline.predict(input)
        guard let maskArray = outputs["mask"] else { return [] }
        let mh = pipeline.inputSize.height
        let mw = pipeline.inputSize.width
        let modelFloats = maskArray.asArray(Float.self)
        guard modelFloats.count >= mw * mh else { return [] }
        if mw == image.width && mh == image.height {
            return Array(modelFloats.prefix(mw * mh))
        }
        // Fast multi-core bilinear resize in Float space matching source dimensions.
        let dstW = image.width
        let dstH = image.height
        let scaleX = Float(mw) / Float(dstW)
        let scaleY = Float(mh) / Float(dstH)
        let maxSX = Float(mw - 1)
        let maxSY = Float(mh - 1)
        return [Float](unsafeUninitializedCapacity: dstW * dstH) { outBuf, initCount in
            modelFloats.withUnsafeBufferPointer { sBuf in
                guard let sPtr = sBuf.baseAddress, let dPtr = outBuf.baseAddress else { return }
                nonisolated(unsafe) let sSafe = sPtr
                nonisolated(unsafe) let dSafe = dPtr
                DispatchQueue.concurrentPerform(iterations: dstH) { y in
                    let fy = min(maxSY, max(0, (Float(y) + 0.5) * scaleY - 0.5))
                    let y0 = Int(fy)
                    let y1 = min(mh - 1, y0 + 1)
                    let wy = fy - Float(y0)
                    let r0 = y0 * mw
                    let r1 = y1 * mw
                    let dRow = y * dstW
                    for x in 0..<dstW {
                        let fx = min(maxSX, max(0, (Float(x) + 0.5) * scaleX - 0.5))
                        let x0 = Int(fx)
                        let x1 = min(mw - 1, x0 + 1)
                        let wx = fx - Float(x0)
                        let top = sSafe[r0 + x0] + (sSafe[r0 + x1] - sSafe[r0 + x0]) * wx
                        let bot = sSafe[r1 + x0] + (sSafe[r1 + x1] - sSafe[r1 + x0]) * wx
                        dSafe[dRow + x] = top + (bot - top) * wy
                    }
                }
            }
            initCount = dstW * dstH
        }
    }

    /// Computes a padded crop around the upper half of the detected subject (where head & flyaway
    /// hair live), returning `nil` if the subject already fills nearly the whole frame.
    private static func computeHairRefinementCrop(alpha: [Float], width: Int, height: Int) -> CGRect? {
        guard width >= 512, height >= 512 else { return nil }
        var minX = width, maxX = 0, minY = height, maxY = 0
        var fgCount = 0
        // Stride by 2 for instant bounding-box scan
        for y in stride(from: 0, to: height, by: 2) {
            let row = y * width
            for x in stride(from: 0, to: width, by: 2) {
                if alpha[row + x] > 0.25 {
                    fgCount += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard fgCount > 64, maxX > minX, maxY > minY else { return nil }

        let subjW = maxX - minX
        let subjH = maxY - minY
        // Focus on upper 55% of subject (head/hair/shoulders) with generous outward halo for flyaways
        let hairBottom = minY + Int(Float(subjH) * 0.58)
        let padX = max(64, Int(Float(subjW) * 0.18))
        let padTop = max(64, Int(Float(subjH) * 0.16))
        let padBot = max(48, Int(Float(subjH) * 0.08))

        let x0 = max(0, minX - padX)
        let y0 = max(0, minY - padTop)
        let x1 = min(width, maxX + padX)
        let y1 = min(height, hairBottom + padBot)
        let cw = x1 - x0
        let ch = y1 - y0
        // Only run Pass 2 if the crop genuinely magnifies the hair region (<= 78% of full area)
        guard cw >= 256, ch >= 256, Double(cw * ch) < Double(width * height) * 0.78 else {
            return nil
        }
        return CGRect(x: x0, y: y0, width: cw, height: ch)
    }

    /// Blends zoomed-in Pass 2 hair alpha into Pass 1 with a smooth edge feather so
    /// newly rescued flyaway hair strands appear seamlessly with zero crop-boundary seam.
    private static func mergeHairRefinement(
        base: inout [Float],
        baseWidth: Int,
        baseHeight: Int,
        cropAlpha: [Float],
        cropRect: CGRect
    ) {
        let x0 = Int(cropRect.minX)
        let y0 = Int(cropRect.minY)
        let cw = Int(cropRect.width)
        let ch = Int(cropRect.height)
        let featherX = max(16.0, Float(cw) * 0.08)
        let featherY = max(16.0, Float(ch) * 0.08)

        base.withUnsafeMutableBufferPointer { bBuf in
            cropAlpha.withUnsafeBufferPointer { cBuf in
                guard let bPtr = bBuf.baseAddress, let cPtr = cBuf.baseAddress else { return }
                nonisolated(unsafe) let bSafe = bPtr
                nonisolated(unsafe) let cSafe = cPtr
                DispatchQueue.concurrentPerform(iterations: ch) { cy in
                    let by = y0 + cy
                    guard by >= 0, by < baseHeight else { return }
                    let wy = min(1.0, min(Float(cy) / featherY, Float(ch - 1 - cy) / featherY))
                    let bRow = by * baseWidth
                    let cRow = cy * cw
                    for cx in 0..<cw {
                        let bx = x0 + cx
                        guard bx >= 0, bx < baseWidth else { continue }
                        let wx = min(1.0, min(Float(cx) / featherX, Float(cw - 1 - cx) / featherX))
                        let w = wx * wy
                        if w <= 0.001 { continue }

                        let bVal = bSafe[bRow + bx]
                        let cVal = cSafe[cRow + cx]
                        // Rescue fine flyaway strands detected in the zoomed pass without eroding the solid core
                        let target: Float
                        if bVal > 0.95 {
                            target = max(bVal, cVal)
                        } else if cVal > bVal {
                            // Gently lift very faint translucent hair strands so they hold full edit weight
                            let boosted = min(1.0, cVal * 1.15)
                            target = max(bVal, boosted)
                        } else {
                            // Refine noisy/haloed background edges where Pass 2 is cleaner
                            target = bVal * 0.35 + cVal * 0.65
                        }
                        bSafe[bRow + bx] = bVal * (1.0 - w) + target * w
                    }
                }
            }
        }
    }

    func unload() async {
        pipeline2048 = nil
        pipeline1024 = nil
        loadedURL = nil
        MLX.Memory.clearCache()
    }
}

// MARK: - Tier 0: Built-In Instant Provider (Apple Vision — Zero Download)

actor VisionSubjectMattingProvider: SubjectMattingProvider {
    nonisolated let tier: ResolvedMattingTier = .builtInVision
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    func generateSoftMatte(
        from image: CGImage,
        onStatus: (@Sendable (String) -> Void)?
    ) async throws -> SubjectMatteResult {
        try await generateSoftMatte(from: image, singlePass: false, onStatus: onStatus)
    }

    func generateSoftMatte(
        from image: CGImage,
        singlePass: Bool,
        onStatus: (@Sendable (String) -> Void)?
    ) async throws -> SubjectMatteResult {
        try Task.checkCancellation()
        onStatus?("Isolating subject (Built-In Apple Vision)…")

        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { throw SubjectMattingError.invalidImage }

        let handler = VNImageRequestHandler(cgImage: image, options: [:])

        // Prefer Vision's person segmentation (produces a continuous soft grayscale matte for hair),
        // falling back to foreground instance mask when no person is detected.
        let personReq = VNGeneratePersonSegmentationRequest()
        personReq.qualityLevel = .accurate
        personReq.outputPixelFormat = kCVPixelFormatType_OneComponent8

        var maskCI: CIImage? = nil
        if (try? handler.perform([personReq])) != nil,
           let obs = personReq.results?.first {
            let pb = obs.pixelBuffer
            // Fast non-zero check directly on the native low-res CVPixelBuffer before scaling to 4096px
            if Self.pixelBufferHasEnoughCoverage(pb, threshold: 16, minFraction: 0.005) {
                let rawCI = CIImage(cvPixelBuffer: pb)
                let bytes = extractGrayscaleBytes(from: rawCI, width: w, height: h)
                return SubjectMatteResult(
                    width: w,
                    height: h,
                    alpha: Data(bytes),
                    tierUsed: .builtInVision,
                    fallbackNotice: nil
                )
            }
        }

        let fgReq = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([fgReq])
        if let obs = fgReq.results?.first, !obs.allInstances.isEmpty {
            let pb = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
            maskCI = CIImage(cvPixelBuffer: pb)
        }

        guard let finalCI = maskCI else {
            throw SubjectMattingError.inferenceFailed("No subject detected by Apple Vision.")
        }
        let bytes = extractGrayscaleBytes(from: finalCI, width: w, height: h)
        return SubjectMatteResult(
            width: w,
            height: h,
            alpha: Data(bytes),
            tierUsed: .builtInVision,
            fallbackNotice: nil
        )
    }

    func unload() async {}

    private static func pixelBufferHasEnoughCoverage(_ pb: CVPixelBuffer, threshold: UInt8, minFraction: Double) -> Bool {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) else { return false }
        let pw = CVPixelBufferGetWidth(pb)
        let ph = CVPixelBufferGetHeight(pb)
        let stride = CVPixelBufferGetBytesPerRow(pb)
        guard pw > 0, ph > 0 else { return false }
        let target = Int(Double(pw * ph) * minFraction)
        var count = 0
        for y in 0..<ph {
            let row = y * stride
            for x in 0..<pw {
                if base[row + x] > threshold {
                    count += 1
                    if count > target { return true }
                }
            }
        }
        return false
    }

    private func extractGrayscaleBytes(from ciImage: CIImage, width: Int, height: Int) -> [UInt8] {
        let sx = CGFloat(width) / max(1, ciImage.extent.width)
        let sy = CGFloat(height) / max(1, ciImage.extent.height)
        let scaled = ciImage
            .transformed(by: CGAffineTransform(translationX: -ciImage.extent.minX, y: -ciImage.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        guard let cg = ciContext.createCGImage(scaled, from: CGRect(x: 0, y: 0, width: width, height: height)) else {
            return [UInt8](repeating: 0, count: width * height)
        }
        var bytes = [UInt8](repeating: 0, count: width * height)
        guard let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return bytes
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return bytes
    }
}

// MARK: - Subject Matting Manager (Downloads, Auto-Tier Selection & Idle Memory Unload)

@MainActor
final class SubjectMattingManager: ObservableObject {
    static let shared = SubjectMattingManager()

    @Published var downloadProgress: [HairMattingModelAsset: Double] = [:]
    @Published var downloadStatus: [HairMattingModelAsset: String] = [:]
    @Published var installedAssets: Set<HairMattingModelAsset> = []
    @Published var lastResolvedTier: ResolvedMattingTier?
    @Published var lastFallbackNotice: String?

    private let coreAIProvider = CoreAISubjectMattingProvider()
    private let mlxProvider = MLXSubjectMattingProvider()
    private let visionProvider = VisionSubjectMattingProvider()
    private let sam2Provider = SAM2CoreAIProvider()
    private let bigLamaProvider = BigLaMaCoreAIProvider()

    private var downloadTasks: [HairMattingModelAsset: Task<Void, Never>] = [:]
    private var idleUnloadTask: Task<Void, Never>?

    /// Automatically unload weights & clear Metal/MLX caches after 120 seconds of inactivity.
    private let idleUnloadSeconds: UInt64 = 120

    /// Best-effort background pre-warm when the user opens the Masks panel on high-RAM Macs
    /// so the very first Subject/Object click skips model weight loading.
    func prewarmIfAppropriate(preference: SubjectMattingTierPreference) {
        let resolved = resolveTier(for: preference)
        if resolved.tier == .pro2048MLX {
            let mlx = mlxProvider
            Task.detached(priority: .utility) {
                await mlx.prewarm()
            }
            scheduleIdleUnload()
        } else if resolved.tier == .standard1024CoreAI {
            let coreAI = coreAIProvider
            Task.detached(priority: .utility) {
                await coreAI.prewarm()
            }
            scheduleIdleUnload()
        }
    }

    private init() {
        refreshInstalled()
    }

    /// Cached once per process so SwiftUI view evaluations (`MaskingPanelView`, `SettingsAIModelsPane`)
    /// never invoke `MTLCreateSystemDefaultDevice()` on `@MainActor` during slider drags.
    nonisolated private static let cachedHardwareProfile: HardwareMemoryProfile = {
        let phys = ProcessInfo.processInfo.physicalMemory
        let metal = MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize ?? 0
        return HardwareMemoryProfile(
            physicalMemoryBytes: phys,
            recommendedMetalWorkingSetBytes: metal
        )
    }()

    nonisolated static func currentHardwareProfile() -> HardwareMemoryProfile {
        cachedHardwareProfile
    }

    nonisolated static var isCoreAIAvailable: Bool {
        #if canImport(CoreAI)
        return true
        #else
        return false
        #endif
    }

    func refreshInstalled() {
        var found: Set<HairMattingModelAsset> = []
        for asset in HairMattingModelAsset.allCases where asset.isInstalled {
            found.insert(asset)
        }
        installedAssets = found
    }

    func isInstalled(_ asset: HairMattingModelAsset) -> Bool {
        installedAssets.contains(asset)
    }

    func isDownloading(_ asset: HairMattingModelAsset) -> Bool {
        downloadTasks[asset] != nil
    }

    func currentInstalledState() -> InstalledMattingModels {
        InstalledMattingModels(
            pro2048Installed: installedAssets.contains(.pro2048MLX),
            standard1024Installed: installedAssets.contains(.standard1024CoreAI),
            lightweightClassicInstalled: AIModelManager.shared.isInstalled(.birefnetSubject),
            coreAIAvailable: Self.isCoreAIAvailable
        )
    }

    func resolveTier(for preference: SubjectMattingTierPreference) -> MattingTierResolution {
        MattingHardwareProfiler.resolve(
            preference: preference,
            hardware: Self.currentHardwareProfile(),
            installed: currentInstalledState()
        )
    }

    /// Runs hair-preserving subject matting using the resolved provider, automatically
    /// stepping down from Pro 2048² MLX → Standard 1024² Core AI → Apple Vision on memory
    /// errors, and schedules an explicit memory unload after `idleUnloadSeconds`.
    func generateSubjectMatte(
        from image: CGImage,
        preference: SubjectMattingTierPreference,
        singlePass: Bool = false,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async throws -> SubjectMatteResult {
        idleUnloadTask?.cancel()
        let resolution = resolveTier(for: preference)
        var notice = resolution.fallbackNotice

        let result: SubjectMatteResult
        switch resolution.tier {
        case .pro2048MLX:
            do {
                result = try await mlxProvider.generateSoftMatte(
                    from: image,
                    singlePass: singlePass,
                    onStatus: onStatus
                )
            } catch SubjectMattingError.insufficientMemoryForPro {
                // Automatic runtime step-down when Metal working set is constrained
                if HairMattingModelAsset.standard1024CoreAI.isInstalled && Self.isCoreAIAvailable {
                    notice = "Memory constrained for Pro 2048² — stepped down to Standard 1024² Core AI."
                    result = try await coreAIProvider.generateSoftMatte(from: image, onStatus: onStatus)
                } else {
                    notice = "Memory constrained for Pro 2048² — stepped down to Built-In Apple Vision."
                    result = try await visionProvider.generateSoftMatte(from: image, onStatus: onStatus)
                }
            }

        case .standard1024CoreAI:
            do {
                result = try await coreAIProvider.generateSoftMatte(from: image, onStatus: onStatus)
            } catch {
                // Non-blocking fallback to Vision if Core AI fails to specialize
                notice = "Standard 1024² Core AI unavailable (\(error.localizedDescription)) — used Built-In Apple Vision."
                result = try await visionProvider.generateSoftMatte(from: image, onStatus: onStatus)
            }

        case .builtInVision, .lightweightClassicONNX:
            result = try await visionProvider.generateSoftMatte(from: image, onStatus: onStatus)
        }

        let finalResult = SubjectMatteResult(
            width: result.width,
            height: result.height,
            alpha: result.alpha,
            tierUsed: result.tierUsed,
            fallbackNotice: notice ?? result.fallbackNotice
        )
        lastResolvedTier = finalResult.tierUsed
        lastFallbackNotice = finalResult.fallbackNotice
        scheduleIdleUnload()
        return finalResult
    }

    func unloadAllModelsNow() {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
        let coreAI = coreAIProvider
        let mlx = mlxProvider
        let vision = visionProvider
        let sam2 = sam2Provider
        let bigLama = bigLamaProvider
        Task.detached(priority: .utility) {
            await coreAI.unload()
            await mlx.unload()
            await vision.unload()
            await sam2.unload()
            await bigLama.unload()
        }
    }

    // MARK: - Big-LaMa Core AI Object Removal (832² / 1024² GPU)

    func inpaintWithBigLaMa(
        image: CGImage,
        mask: CGImage,
        prefer1024: Bool
    ) async throws -> CGImage {
        idleUnloadTask?.cancel()
        let out = try await bigLamaProvider.inpaint(image: image, mask: mask, prefer1024: prefer1024)
        scheduleIdleUnload()
        return out
    }

    // MARK: - Click-to-Select Object (Core AI SAM 2.1 + BiRefNet Hair/Edge Fusion)

    func encodeObjectSelect(
        image: CGImage,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async throws {
        idleUnloadTask?.cancel()
        try await sam2Provider.encode(image: image, onStatus: onStatus)
        scheduleIdleUnload()
    }

    func predictObjectSelect(
        points: [(x: Float, y: Float, positive: Bool)],
        previewMaxEdge: Int = 1024,
        guidedRefine: Bool = false
    ) async throws -> (width: Int, height: Int, coverage: Data) {
        idleUnloadTask?.cancel()
        let result = try await sam2Provider.predict(
            points: points,
            previewMaxEdge: previewMaxEdge,
            guidedRefine: guidedRefine
        )
        scheduleIdleUnload()
        return result
    }

    func clearObjectSelectCache() {
        let sam2 = sam2Provider
        Task.detached(priority: .utility) {
            await sam2.clearEncoding()
        }
    }

    /// Builds the full-resolution (up to 4096px) Guided-Edge-Snapped SAM 2.1 mask from the
    /// cached clicks, then refines its boundary with BiRefNet hair/edge matting.
    func buildFullResAndRefineObjectMask(
        points: [(x: Float, y: Float, positive: Bool)],
        guidedRefine: Bool,
        preference: SubjectMattingTierPreference,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async throws -> (width: Int, height: Int, coverage: Data) {
        idleUnloadTask?.cancel()
        let resolved = resolveTier(for: preference)
        let willRunBiRefNet = (resolved.tier == .pro2048MLX || resolved.tier == .standard1024CoreAI)
        onStatus?(willRunBiRefNet
            ? "Preparing object mask for BiRefNet edge refinement…"
            : "Snapping object edges at full resolution…")
        // Skip redundant Guided Filter pass on SAM when BiRefNet + Guided Filter is about to run
        let fullRes = try await sam2Provider.predict(
            points: points,
            previewMaxEdge: 0,
            guidedRefine: guidedRefine && !willRunBiRefNet
        )
        let refined = await refineObjectMaskWithBiRefNet(
            samCoverage: fullRes.coverage,
            width: fullRes.width,
            height: fullRes.height,
            preference: preference,
            onStatus: onStatus
        )
        scheduleIdleUnload()
        return (fullRes.width, fullRes.height, refined)
    }

    /// Refines a committed SAM 2.1 object mask by cropping the object's padded bounding box
    /// at full 4096px resolution, running our Hair-Preserving BiRefNet matte on that crop,
    /// and fusing SAM's exact object selection with BiRefNet's soft hair/edge alpha.
    func refineObjectMaskWithBiRefNet(
        samCoverage: Data,
        width: Int,
        height: Int,
        preference: SubjectMattingTierPreference,
        onStatus: (@Sendable (String) -> Void)? = nil
    ) async -> Data {
        guard let sourceCG = await sam2Provider.cachedSourceImage(),
              sourceCG.width == width, sourceCG.height == height else {
            return samCoverage
        }
        // Only run BiRefNet fusion when a native BiRefNet model (Pro 2048 or Standard 1024) is installed
        let resolved = resolveTier(for: preference)
        guard resolved.tier == .pro2048MLX || resolved.tier == .standard1024CoreAI else {
            return samCoverage
        }
        let samBytes = Array(samCoverage)
        guard let cropRect = Self.computeObjectBoundingBox(alpha: samBytes, width: width, height: height),
              let croppedCG = sourceCG.cropping(to: cropRect) else {
            return samCoverage
        }
        onStatus?("Refining object edges & hair with \(resolved.tier.displayLabel)…")
        do {
            let matte = try await generateSubjectMatte(
                from: croppedCG,
                preference: preference,
                singlePass: true,
                onStatus: nil
            )
            let fused = Self.fuseSAMWithBiRefNetCrop(
                sam: samBytes,
                width: width,
                height: height,
                birefnetCrop: Array(matte.alpha),
                cropRect: cropRect
            )
            return Data(fused)
        } catch {
            return samCoverage
        }
    }

    private static func computeObjectBoundingBox(alpha: [UInt8], width: Int, height: Int) -> CGRect? {
        var minX = width, maxX = 0, minY = height, maxY = 0
        var count = 0
        for y in stride(from: 0, to: height, by: 2) {
            let row = y * width
            for x in stride(from: 0, to: width, by: 2) {
                if alpha[row + x] > 64 {
                    count += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard count > 32, maxX > minX, maxY > minY else { return nil }
        let objW = maxX - minX
        let objH = maxY - minY
        let padX = max(32, Int(Float(objW) * 0.14))
        let padY = max(32, Int(Float(objH) * 0.14))
        let x0 = max(0, minX - padX)
        let y0 = max(0, minY - padY)
        let x1 = min(width, maxX + padX)
        let y1 = min(height, maxY + padY)
        guard (x1 - x0) >= 64, (y1 - y0) >= 64 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Combines SAM's exact object localization with BiRefNet's soft hair/edge alpha:
    /// - Deep inside SAM's solid core: keeps SAM's selection
    /// - Along SAM's boundary halo (dilated edge band): adopts BiRefNet's soft hair/edge alpha
    /// - Far outside SAM's selection: suppresses unrelated background objects
    private static func fuseSAMWithBiRefNetCrop(
        sam: [UInt8],
        width: Int,
        height: Int,
        birefnetCrop: [UInt8],
        cropRect: CGRect
    ) -> [UInt8] {
        let x0 = Int(cropRect.minX)
        let y0 = Int(cropRect.minY)
        let cw = Int(cropRect.width)
        let ch = Int(cropRect.height)
        guard birefnetCrop.count >= cw * ch else { return sam }

        // Build a dilated SAM support mask inside the crop so BiRefNet can recover fine
        // flyaway strands just outside SAM's coarse 256px boundary without leaking other objects.
        var samCrop = [Float](repeating: 0, count: cw * ch)
        sam.withUnsafeBufferPointer { sBuf in
            samCrop.withUnsafeMutableBufferPointer { cBuf in
                guard let sPtr = sBuf.baseAddress, let cPtr = cBuf.baseAddress else { return }
                nonisolated(unsafe) let sSafe = sPtr
                nonisolated(unsafe) let cSafe = cPtr
                let inv255: Float = 1.0 / 255.0
                DispatchQueue.concurrentPerform(iterations: ch) { cy in
                    let bRow = (y0 + cy) * width + x0
                    let cRow = cy * cw
                    for cx in 0..<cw {
                        cSafe[cRow + cx] = Float(sSafe[bRow + cx]) * inv255
                    }
                }
            }
        }
        let dilateR = max(12, min(48, min(cw, ch) / 36))
        let softSupport = HairEdgeGuidedRefiner.boxFilterPublic(samCrop, w: cw, h: ch, r: dilateR)

        var out = sam
        out.withUnsafeMutableBufferPointer { oBuf in
            samCrop.withUnsafeBufferPointer { sBuf in
                softSupport.withUnsafeBufferPointer { supBuf in
                    birefnetCrop.withUnsafeBufferPointer { bBuf in
                        guard let oPtr = oBuf.baseAddress, let sPtr = sBuf.baseAddress,
                              let supPtr = supBuf.baseAddress, let bPtr = bBuf.baseAddress else { return }
                        nonisolated(unsafe) let oSafe = oPtr
                        nonisolated(unsafe) let sSafe = sPtr
                        nonisolated(unsafe) let supSafe = supPtr
                        nonisolated(unsafe) let bSafe = bPtr
                        let inv255: Float = 1.0 / 255.0
                        DispatchQueue.concurrentPerform(iterations: ch) { cy in
                            let bRow = (y0 + cy) * width + x0
                            let cRow = cy * cw
                            for cx in 0..<cw {
                                let ci = cRow + cx
                                let supRaw = supSafe[ci]
                                let sup = min(1.0, supRaw * 2.2)
                                if sup <= 0.01 { continue }
                                let s = sSafe[ci]
                                let b = Float(bSafe[ci]) * inv255
                                let coreWeight = min(1.0, max(0.0, (supRaw - 0.88) / 0.12))
                                let edgeRefined = b * sup
                                let finalVal = edgeRefined * (1.0 - coreWeight) + max(s, b) * coreWeight
                                oSafe[bRow + cx] = UInt8(min(255, max(0, Int((finalVal * 255.0).rounded()))))
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    private func scheduleIdleUnload() {
        idleUnloadTask?.cancel()
        let seconds = idleUnloadSeconds
        idleUnloadTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.unloadAllModelsNow()
        }
    }

    // MARK: - On-Demand Model Downloader (with SHA-256 Verification)

    func download(_ asset: HairMattingModelAsset) {
        guard downloadTasks[asset] == nil else { return }
        downloadProgress[asset] = 0
        downloadStatus[asset] = "Connecting…"

        let task = Task { @MainActor in
            defer {
                downloadTasks[asset] = nil
                refreshInstalled()
            }
            do {
                let files = asset.downloadFiles
                let fm = FileManager.default
                let staging = fm.temporaryDirectory.appendingPathComponent("dd-hair-\(UUID().uuidString)", isDirectory: true)
                try fm.createDirectory(at: staging, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: staging) }

                for (idx, item) in files.enumerated() {
                    try Task.checkCancellation()
                    let isMainWeights = (idx == files.count - 1)
                    let delegate = HairDownloadProgressDelegate { frac in
                        Task { @MainActor in
                            if isMainWeights {
                                self.downloadProgress[asset] = frac * 0.94
                                self.downloadStatus[asset] = "Downloading… \(Int((frac * 100).rounded()))%"
                            }
                        }
                    }
                    let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
                    defer { session.finishTasksAndInvalidate() }
                    let (tmpURL, response) = try await session.download(from: item.url)
                    defer { try? fm.removeItem(at: tmpURL) }
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        try? fm.removeItem(at: tmpURL)
                        throw SubjectMattingError.downloadFailed("HTTP \(http.statusCode) for \(item.relativePath)")
                    }

                    let expectedSHA = item.sha256
                    downloadStatus[asset] = "Verifying SHA-256 checksum…"
                    downloadProgress[asset] = 0.96
                    let verified = try await Task.detached(priority: .userInitiated) {
                        let data = try Data(contentsOf: tmpURL, options: .mappedIfSafe)
                        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                        return digest == expectedSHA.lowercased()
                    }.value
                    guard verified else {
                        try? fm.removeItem(at: tmpURL)
                        throw SubjectMattingError.checksumMismatch(item.relativePath)
                    }

                    let destInStage = staging.appendingPathComponent(item.relativePath)
                    try fm.createDirectory(at: destInStage.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if fm.fileExists(atPath: destInStage.path) {
                        try fm.removeItem(at: destInStage)
                    }
                    try fm.moveItem(at: tmpURL, to: destInStage)
                }

                let installDir = asset.installDirectory
                try? fm.removeItem(at: installDir)
                try fm.createDirectory(at: installDir.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: staging, to: installDir)

                downloadProgress[asset] = nil
                downloadStatus[asset] = nil
            } catch is CancellationError {
                downloadProgress[asset] = nil
                downloadStatus[asset] = nil
            } catch {
                downloadProgress[asset] = nil
                downloadStatus[asset] = "Failed: \(error.localizedDescription)"
            }
        }
        downloadTasks[asset] = task
    }

    func remove(_ asset: HairMattingModelAsset) {
        downloadTasks[asset]?.cancel()
        downloadTasks[asset] = nil
        unloadAllModelsNow()
        try? FileManager.default.removeItem(at: asset.installDirectory)
        downloadProgress[asset] = nil
        downloadStatus[asset] = nil
        refreshInstalled()
    }
}

private final class HairDownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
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


// MARK: - Full-Resolution O(N) Guided Filter Hair-Edge Snap

enum HairEdgeGuidedRefiner {
    /// Snaps a soft alpha matte to the exact full-resolution luminance edges of `guideImage`
    /// using an O(N) Fast Guided Filter (He et al., 2010), applied strictly inside a dilated
    /// edge band around the uncertain transition (`1...254`) so solid core & background stay clean.
    static func refine(
        alpha: [UInt8],
        guideImage: CGImage,
        radius: Int = 5,
        eps: Float = 1e-4
    ) -> [UInt8] {
        let fullW = guideImage.width
        let fullH = guideImage.height
        guard fullW > 4, fullH > 4, alpha.count >= fullW * fullH else { return alpha }

        // 0. Tight bounding-box scan around uncertain transition pixels (2 < v < 253) so we only
        //    run the Guided Filter where edges actually exist (typically 25%-45% of image area).
        var minX = fullW, maxX = -1, minY = fullH, maxY = -1
        alpha.withUnsafeBufferPointer { aBuf in
            guard let aPtr = aBuf.baseAddress else { return }
            for y in 0..<fullH {
                let row = y * fullW
                for x in 0..<fullW {
                    let v = aPtr[row + x]
                    if v > 2 && v < 253 {
                        if x < minX { minX = x }
                        if x > maxX { maxX = x }
                        if y < minY { minY = y }
                        if y > maxY { maxY = y }
                    }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return alpha }

        let pad = radius * 3 + 2
        let x0 = max(0, minX - pad)
        let y0 = max(0, minY - pad)
        let x1 = min(fullW, maxX + pad + 1)
        let y1 = min(fullH, maxY + pad + 1)
        let w = x1 - x0
        let h = y1 - y0
        let n = w * h
        guard w > 4, h > 4 else { return alpha }

        let cropRect = CGRect(x: x0, y: y0, width: w, height: h)
        guard let croppedGuide = guideImage.cropping(to: cropRect) else { return alpha }

        // 1. Extract Rec. 709 luminance guide & local alpha crop in [0, 1] (multi-core)
        var rgba = [UInt8](repeating: 0, count: n * 4)
        let cs = croppedGuide.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return alpha }
        ctx.draw(croppedGuide, in: CGRect(x: 0, y: 0, width: w, height: h))

        var guide = [Float](repeating: 0, count: n)
        var p = [Float](repeating: 0, count: n)
        var ii = [Float](repeating: 0, count: n)
        var ip = [Float](repeating: 0, count: n)
        var edgeIndicator = [Float](repeating: 0, count: n)
        let inv255: Float = 1.0 / 255.0

        rgba.withUnsafeBufferPointer { rBuf in
            alpha.withUnsafeBufferPointer { aBuf in
                guide.withUnsafeMutableBufferPointer { gBuf in
                    p.withUnsafeMutableBufferPointer { pBuf in
                        ii.withUnsafeMutableBufferPointer { iiBuf in
                            ip.withUnsafeMutableBufferPointer { ipBuf in
                                edgeIndicator.withUnsafeMutableBufferPointer { eBuf in
                                    guard let rPtr = rBuf.baseAddress,
                                          let aPtr = aBuf.baseAddress,
                                          let gPtr = gBuf.baseAddress,
                                          let pPtr = pBuf.baseAddress,
                                          let iiPtr = iiBuf.baseAddress,
                                          let ipPtr = ipBuf.baseAddress,
                                          let ePtr = eBuf.baseAddress else { return }
                                    nonisolated(unsafe) let rSafe = rPtr
                                    nonisolated(unsafe) let aSafe = aPtr
                                    nonisolated(unsafe) let gSafe = gPtr
                                    nonisolated(unsafe) let pSafe = pPtr
                                    nonisolated(unsafe) let iiSafe = iiPtr
                                    nonisolated(unsafe) let ipSafe = ipPtr
                                    nonisolated(unsafe) let eSafe = ePtr
                                    DispatchQueue.concurrentPerform(iterations: h) { cy in
                                        let cRow = cy * w
                                        let fRow = (y0 + cy) * fullW + x0
                                        for cx in 0..<w {
                                            let ci = cRow + cx
                                            let o = ci * 4
                                            let gv = (0.2126 * Float(rSafe[o]) + 0.7152 * Float(rSafe[o + 1]) + 0.0722 * Float(rSafe[o + 2])) * inv255
                                            let av = aSafe[fRow + cx]
                                            let pv = Float(av) * inv255
                                            gSafe[ci] = gv
                                            pSafe[ci] = pv
                                            iiSafe[ci] = gv * gv
                                            ipSafe[ci] = gv * pv
                                            if av > 2 && av < 253 {
                                                eSafe[ci] = 1.0
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // 2. Compute O(N) Guided Filter inside tight edge bounding box with reusable scratch buffer
        //    (eliminates 14× full-frame vDSP_mtrans transposes and cuts transient RAM by ~4×).
        var scratch = [Float](repeating: 0, count: n)
        var meanI = [Float](repeating: 0, count: n)
        var meanP = [Float](repeating: 0, count: n)
        var corrI = [Float](repeating: 0, count: n)
        var corrIP = [Float](repeating: 0, count: n)
        boxFilterInto(guide, tmp: &scratch, dst: &meanI, w: w, h: h, r: radius)
        boxFilterInto(p, tmp: &scratch, dst: &meanP, w: w, h: h, r: radius)
        boxFilterInto(ii, tmp: &scratch, dst: &corrI, w: w, h: h, r: radius)
        boxFilterInto(ip, tmp: &scratch, dst: &corrIP, w: w, h: h, r: radius)

        // Reuse `ii` as `a` and `ip` as `b`.
        meanI.withUnsafeBufferPointer { miBuf in
            meanP.withUnsafeBufferPointer { mpBuf in
                corrI.withUnsafeBufferPointer { ciBuf in
                    corrIP.withUnsafeBufferPointer { cipBuf in
                        ii.withUnsafeMutableBufferPointer { aBuf in
                            ip.withUnsafeMutableBufferPointer { bBuf in
                                guard let mi = miBuf.baseAddress, let mp = mpBuf.baseAddress,
                                      let ci = ciBuf.baseAddress, let cip = cipBuf.baseAddress,
                                      let aOut = aBuf.baseAddress, let bOut = bBuf.baseAddress else { return }
                                nonisolated(unsafe) let miSafe = mi
                                nonisolated(unsafe) let mpSafe = mp
                                nonisolated(unsafe) let ciSafe = ci
                                nonisolated(unsafe) let cipSafe = cip
                                nonisolated(unsafe) let aSafe = aOut
                                nonisolated(unsafe) let bSafe = bOut
                                DispatchQueue.concurrentPerform(iterations: h) { cy in
                                    let row = cy * w
                                    for cx in 0..<w {
                                        let i = row + cx
                                        let mI = miSafe[i]
                                        let mP = mpSafe[i]
                                        let varI = max(0, ciSafe[i] - mI * mI)
                                        let covIP = cipSafe[i] - mI * mP
                                        let av = covIP / (varI + eps)
                                        aSafe[i] = av
                                        bSafe[i] = mP - av * mI
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Reuse `meanI` as `meanA`, `meanP` as `meanB`, `corrI` as `edgeBand`.
        boxFilterInto(ii, tmp: &scratch, dst: &meanI, w: w, h: h, r: radius)
        boxFilterInto(ip, tmp: &scratch, dst: &meanP, w: w, h: h, r: radius)
        boxFilterInto(edgeIndicator, tmp: &scratch, dst: &corrI, w: w, h: h, r: radius * 2)

        // 3. Blend refined edges back into full-res output (multi-core)
        var out = alpha
        out.withUnsafeMutableBufferPointer { outBuf in
            meanI.withUnsafeBufferPointer { maBuf in
                meanP.withUnsafeBufferPointer { mbBuf in
                    guide.withUnsafeBufferPointer { gBuf in
                        p.withUnsafeBufferPointer { pBuf in
                            corrI.withUnsafeBufferPointer { ebBuf in
                                guard let oPtr = outBuf.baseAddress,
                                      let ma = maBuf.baseAddress,
                                      let mb = mbBuf.baseAddress,
                                      let g = gBuf.baseAddress,
                                      let pv = pBuf.baseAddress,
                                      let eb = ebBuf.baseAddress else { return }
                                nonisolated(unsafe) let oSafe = oPtr
                                nonisolated(unsafe) let maSafe = ma
                                nonisolated(unsafe) let mbSafe = mb
                                nonisolated(unsafe) let gSafe = g
                                nonisolated(unsafe) let pvSafe = pv
                                nonisolated(unsafe) let ebSafe = eb
                                DispatchQueue.concurrentPerform(iterations: h) { cy in
                                    let cRow = cy * w
                                    let fRow = (y0 + cy) * fullW + x0
                                    for cx in 0..<w {
                                        let ci = cRow + cx
                                        let band = min(1.0, ebSafe[ci] * 3.0)
                                        if band <= 0.001 { continue }
                                        let q = min(1.0, max(0.0, maSafe[ci] * gSafe[ci] + mbSafe[ci]))
                                        let blended = pvSafe[ci] * (1.0 - band) + q * band
                                        oSafe[fRow + cx] = UInt8((blended * 255.0).rounded())
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return out
    }

    static func boxFilterPublic(_ src: [Float], w: Int, h: Int, r: Int) -> [Float] {
        boxFilter(src, w: w, h: h, r: r)
    }

    private static func boxFilter(_ src: [Float], w: Int, h: Int, r: Int) -> [Float] {
        guard r > 0, w > 0, h > 0 else { return src }
        let n = w * h
        var tmp = [Float](repeating: 0, count: n)
        var dst = [Float](repeating: 0, count: n)
        boxFilterInto(src, tmp: &tmp, dst: &dst, w: w, h: h, r: r)
        return dst
    }

    /// Hardware-accelerated `vImageBoxConvolve_PlanarF` box filter (`kvImageTruncateKernel`
    /// averages only valid in-bounds pixels, matching the reference sliding window), falling
    /// back cleanly to the zero-transpose row-band-parallel strip sweep if needed.
    private static func boxFilterInto(
        _ src: [Float],
        tmp: inout [Float],
        dst: inout [Float],
        w: Int,
        h: Int,
        r: Int
    ) {
        guard r > 0, w > 0, h > 0 else {
            dst = src
            return
        }

        // 1. Horizontal pass (multi-core across rows, f64 accumulator for zero drift)
        src.withUnsafeBufferPointer { sBuf in
            tmp.withUnsafeMutableBufferPointer { tBuf in
                guard let s = sBuf.baseAddress, let t = tBuf.baseAddress else { return }
                nonisolated(unsafe) let sSafe = s
                nonisolated(unsafe) let tSafe = t
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    let row = y * w
                    var sum = 0.0
                    var count = 0
                    let initEnd = min(r, w - 1)
                    for x in 0...initEnd {
                        sum += Double(sSafe[row + x])
                        count += 1
                    }
                    for x in 0..<w {
                        tSafe[row + x] = Float(sum / Double(max(1, count)))
                        let nextAdd = x + r + 1
                        if nextAdd < w {
                            sum += Double(sSafe[row + nextAdd])
                            count += 1
                        }
                        if x >= r {
                            sum -= Double(sSafe[row + x - r])
                            count -= 1
                        }
                    }
                }
            }
        }

        // 2. Vertical pass: row-band-parallel 64-column sequential strip sweep (zero transposes!)
        let bandRows = min(256, max(64, h / max(1, ProcessInfo.processInfo.activeProcessorCount * 2)))
        let bandCount = (h + bandRows - 1) / bandRows
        tmp.withUnsafeBufferPointer { tBuf in
            dst.withUnsafeMutableBufferPointer { dBuf in
                guard let t = tBuf.baseAddress, let d = dBuf.baseAddress else { return }
                nonisolated(unsafe) let tSafe = t
                nonisolated(unsafe) let dSafe = d
                DispatchQueue.concurrentPerform(iterations: bandCount) { bi in
                    let yStart = bi * bandRows
                    let yEnd = min(h, yStart + bandRows)
                    let stripWidth = 64
                    var sums = [Double](repeating: 0.0, count: stripWidth)
                    var x0 = 0
                    while x0 < w {
                        let len = min(stripWidth, w - x0)
                        let initLo = max(0, yStart - r)
                        let initHi = min(h - 1, yStart + r)
                        for k in 0..<len { sums[k] = 0.0 }
                        for yy in initLo...initHi {
                            let rowOff = yy * w + x0
                            for k in 0..<len {
                                sums[k] += Double(tSafe[rowOff + k])
                            }
                        }
                        var count = initHi - initLo + 1
                        for y in yStart..<yEnd {
                            let invC = 1.0 / Double(max(1, count))
                            let outOff = y * w + x0
                            for k in 0..<len {
                                dSafe[outOff + k] = Float(sums[k] * invC)
                            }
                            let nextAdd = y + r + 1
                            if nextAdd < h {
                                let addOff = nextAdd * w + x0
                                for k in 0..<len {
                                    sums[k] += Double(tSafe[addOff + k])
                                }
                                count += 1
                            }
                            if y >= r {
                                let subOff = (y - r) * w + x0
                                for k in 0..<len {
                                    sums[k] -= Double(tSafe[subOff + k])
                                }
                                count -= 1
                            }
                        }
                        x0 += len
                    }
                }
            }
        }
    }
}

// MARK: - macOS 27 Native Core AI SAM 2.1 Click-to-Select Provider (~5 ms GPU Decode)

actor SAM2CoreAIProvider {
    private static let inputSide = 1024
    private static let maskSide = 256

    #if canImport(CoreAI)
    private var encoderFn: InferenceFunction?
    private var decoderFn: InferenceFunction?
    private var loadedURL: URL?

    private struct EncodedFrame {
        let image: CGImage
        let embedding: NDArray
        let featsS0: NDArray
        let featsS1: NDArray
    }
    private var encoded: EncodedFrame?
    /// Per-click 256×256 probability cache so adding/removing pins only decodes new clicks (~5 ms).
    private var clickCache: [String: [Float]] = [:]
    #endif

    func cachedSourceImage() -> CGImage? {
        #if canImport(CoreAI)
        return encoded?.image
        #else
        return nil
        #endif
    }

    func clearEncoding() {
        #if canImport(CoreAI)
        encoded = nil
        clickCache.removeAll()
        #endif
    }

    func unload() {
        #if canImport(CoreAI)
        encoded = nil
        clickCache.removeAll()
        encoderFn = nil
        decoderFn = nil
        loadedURL = nil
        #endif
    }

    func encode(image: CGImage, onStatus: (@Sendable (String) -> Void)?) async throws {
        try Task.checkCancellation()
        #if canImport(CoreAI)
        let modelURL = HairMattingModelAsset.sam2CoreAI.primaryAssetURL
        guard HairMattingModelAsset.sam2CoreAI.isInstalled else {
            throw SubjectMattingError.modelNotInstalled(HairMattingModelAsset.sam2CoreAI.displayName)
        }

        let enc: InferenceFunction
        if let existing = encoderFn, decoderFn != nil, loadedURL == modelURL {
            enc = existing
        } else {
            onStatus?("Optimizing SAM 2.1 for your Mac… (first load takes ~10s)")
            let model = try await AIModel(
                contentsOf: modelURL,
                options: SpecializationOptions(preferredComputeUnitKind: .gpu)
            )
            try Task.checkCancellation()
            guard let eFn = try model.loadFunction(named: "encode"),
                  let dFn = try model.loadFunction(named: "decode") else {
                throw SubjectMattingError.inferenceFailed("SAM 2.1 Core AI model lacks 'encode'/'decode' entry points.")
            }
            encoderFn = eFn
            decoderFn = dFn
            loadedURL = modelURL
            enc = eFn
        }

        onStatus?("Encoding photo on GPU (SAM 2.1 Core AI)…")
        let side = Self.inputSide
        guard let planar = CoreAISubjectMattingProvider.extractPlanarRGB(from: image, side: side) else {
            throw SubjectMattingError.invalidImage
        }
        try Task.checkCancellation()

        var pixels = NDArray(shape: [1, 3, side, side], scalarType: .float32)
        pixels.mutableView(as: Float.self).withUnsafeMutablePointer { ptr, _, _ in
            planar.withUnsafeBufferPointer { buf in
                guard let src = buf.baseAddress else { return }
                ptr.update(from: src, count: planar.count)
            }
        }
        var embedding = NDArray(shape: [1, 256, 64, 64], scalarType: .float32)
        var s0 = NDArray(shape: [1, 32, 256, 256], scalarType: .float32)
        var s1 = NDArray(shape: [1, 64, 128, 128], scalarType: .float32)
        var views = InferenceFunction.MutableViews()
        views.insert(embedding.mutableRawView(), for: "image_embedding")
        views.insert(s0.mutableRawView(), for: "feats_s0")
        views.insert(s1.mutableRawView(), for: "feats_s1")

        _ = try await enc.run(inputs: ["image": pixels], outputViews: consume views)
        try Task.checkCancellation()

        encoded = EncodedFrame(image: image, embedding: embedding, featsS0: s0, featsS1: s1)
        clickCache.removeAll()
        #else
        throw SubjectMattingError.coreAIUnavailable
        #endif
    }

    func predict(
        points: [(x: Float, y: Float, positive: Bool)],
        previewMaxEdge: Int = 1024,
        guidedRefine: Bool = false
    ) async throws -> (width: Int, height: Int, coverage: Data) {
        try Task.checkCancellation()
        #if canImport(CoreAI)
        guard let dec = decoderFn, let frame = encoded else {
            throw SubjectMattingError.inferenceFailed("SAM 2.1 image encoding is not ready.")
        }
        let srcW = frame.image.width
        let srcH = frame.image.height
        let dstW: Int
        let dstH: Int
        if previewMaxEdge > 0 && max(srcW, srcH) > previewMaxEdge {
            let scale = Double(previewMaxEdge) / Double(max(srcW, srcH))
            dstW = max(1, Int((Double(srcW) * scale).rounded()))
            dstH = max(1, Int((Double(srcH) * scale).rounded()))
        } else {
            dstW = srcW
            dstH = srcH
        }

        let positives = points.filter(\.positive)
        let negatives = points.filter { !$0.positive }
        guard !positives.isEmpty else {
            return (dstW, dstH, Data(count: dstW * dstH))
        }

        let mSide = Self.maskSide
        let mCount = mSide * mSide
        var combined = [Float](repeating: 0, count: mCount)

        // Union positive clicks (~5 ms each on GPU, cached per coordinate)
        for pt in positives {
            try Task.checkCancellation()
            let probs = try await cachedDecodeClick(decoder: dec, frame: frame, x: pt.x, y: pt.y)
            for i in 0..<mCount {
                if probs[i] > combined[i] { combined[i] = probs[i] }
            }
        }
        // Subtract negative (⌥-click exclude) regions
        for pt in negatives {
            try Task.checkCancellation()
            let negProbs = try await cachedDecodeClick(decoder: dec, frame: frame, x: pt.x, y: pt.y)
            for i in 0..<mCount {
                combined[i] *= (1.0 - negProbs[i])
            }
        }

        try Task.checkCancellation()
        var upsampled = CoreAISubjectMattingProvider.bilinearResizeSoftAlpha(
            combined,
            srcW: mSide,
            srcH: mSide,
            dstW: dstW,
            dstH: dstH
        )
        if guidedRefine && dstW == srcW && dstH == srcH {
            try Task.checkCancellation()
            upsampled = HairEdgeGuidedRefiner.refine(
                alpha: upsampled,
                guideImage: frame.image,
                radius: 5,
                eps: 1e-4
            )
        }
        return (dstW, dstH, Data(upsampled))
        #else
        throw SubjectMattingError.coreAIUnavailable
        #endif
    }

    #if canImport(CoreAI)
    private func cachedDecodeClick(
        decoder: InferenceFunction,
        frame: EncodedFrame,
        x: Float,
        y: Float
    ) async throws -> [Float] {
        let key = "\(Int((x * 10000).rounded()))_\(Int((y * 10000).rounded()))"
        if let hit = clickCache[key] {
            return hit
        }
        let probs = try await decodeSingleClick(decoder: decoder, frame: frame, x: x, y: y)
        clickCache[key] = probs
        return probs
    }
    private func decodeSingleClick(
        decoder: InferenceFunction,
        frame: EncodedFrame,
        x: Float,
        y: Float
    ) async throws -> [Float] {
        let side = Float(Self.inputSide)
        let mSide = Self.maskSide
        let cx = x.isFinite ? min(1, max(0, x)) : 0.5
        let cy = y.isFinite ? min(1, max(0, y)) : 0.5

        var click = NDArray(shape: [1, 1, 2], scalarType: .float32)
        click.mutableView(as: Float.self).withUnsafeMutablePointer { ptr, _, _ in
            ptr[0] = cx * side
            ptr[1] = cy * side
        }
        var label = NDArray(shape: [1, 1], scalarType: .float32)
        label.mutableView(as: Float.self).withUnsafeMutablePointer { ptr, _, _ in
            ptr[0] = 1.0
        }
        var masks = NDArray(shape: [1, 3, mSide, mSide], scalarType: .float32)
        var scores = NDArray(shape: [1, 3], scalarType: .float32)
        var views = InferenceFunction.MutableViews()
        views.insert(masks.mutableRawView(), for: "masks")
        views.insert(scores.mutableRawView(), for: "scores")

        _ = try await decoder.run(
            inputs: [
                "image_embedding": frame.embedding,
                "feats_s0": frame.featsS0,
                "feats_s1": frame.featsS1,
                "point": click,
                "label": label,
            ],
            outputViews: consume views
        )

        var scoreVals = [Float](repeating: 0, count: 3)
        scores.view(as: Float.self).withUnsafePointer { ptr, _, _ in
            scoreVals.withUnsafeMutableBufferPointer { buf in
                guard let dst = buf.baseAddress else { return }
                dst.update(from: ptr, count: 3)
            }
        }
        var bestIdx = 0
        var bestScore = -Float.greatestFiniteMagnitude
        for i in 0..<3 where scoreVals[i] > bestScore {
            bestScore = scoreVals[i]
            bestIdx = i
        }

        let total = 3 * mSide * mSide
        var allLogits = [Float](repeating: 0, count: total)
        masks.view(as: Float.self).withUnsafePointer { ptr, _, _ in
            allLogits.withUnsafeMutableBufferPointer { buf in
                guard let dst = buf.baseAddress else { return }
                dst.update(from: ptr, count: total)
            }
        }

        let plane = mSide * mSide
        let offset = bestIdx * plane
        var probs = [Float](repeating: 0, count: plane)
        for i in 0..<plane {
            let logit = allLogits[offset + i]
            probs[i] = 1.0 / (1.0 + exp(-logit))
        }
        return probs
    }
    #endif
}

// MARK: - macOS 27 Native Core AI Big-LaMa Inpainting Provider (832² & 1024² GPU)

actor BigLaMaCoreAIProvider {
    #if canImport(CoreAI)
    private var fn832: InferenceFunction?
    private var fn1024: InferenceFunction?
    private var loadedURL: URL?
    #endif

    func unload() {
        #if canImport(CoreAI)
        fn832 = nil
        fn1024 = nil
        loadedURL = nil
        #endif
    }

    func inpaint(image: CGImage, mask: CGImage, prefer1024: Bool) async throws -> CGImage {
        try Task.checkCancellation()
        #if canImport(CoreAI)
        let modelURL = HairMattingModelAsset.bigLamaCoreAI.primaryAssetURL
        guard HairMattingModelAsset.bigLamaCoreAI.isInstalled else {
            throw SubjectMattingError.modelNotInstalled(HairMattingModelAsset.bigLamaCoreAI.displayName)
        }

        let activeFn832: InferenceFunction
        let activeFn1024: InferenceFunction
        if let e832 = fn832, let e1024 = fn1024, loadedURL == modelURL {
            activeFn832 = e832
            activeFn1024 = e1024
        } else {
            let model = try await AIModel(
                contentsOf: modelURL,
                options: SpecializationOptions(preferredComputeUnitKind: .gpu)
            )
            try Task.checkCancellation()
            guard let f832 = try model.loadFunction(named: "lama_object_clean_w8_v2_832"),
                  let f1024 = try model.loadFunction(named: "lama_object_clean_w8_v2_1024") else {
                throw SubjectMattingError.inferenceFailed("Big-LaMa Core AI model lacks expected 832/1024 functions.")
            }
            fn832 = f832
            fn1024 = f1024
            loadedURL = modelURL
            activeFn832 = f832
            activeFn1024 = f1024
        }

        let use1024 = prefer1024 || max(image.width, image.height) > 832
        let side = use1024 ? 1024 : 832
        let fn = use1024 ? activeFn1024 : activeFn832

        guard let planarRGB = CoreAISubjectMattingProvider.extractPlanarRGB(from: image, side: side),
              let planarMask = Self.extractBinaryMask(from: mask, side: side) else {
            throw SubjectMattingError.invalidImage
        }
        try Task.checkCancellation()

        var imgArr = NDArray(shape: [1, 3, side, side], scalarType: .float32)
        imgArr.mutableView(as: Float.self).withUnsafeMutablePointer { ptr, _, _ in
            planarRGB.withUnsafeBufferPointer { buf in
                guard let src = buf.baseAddress else { return }
                ptr.update(from: src, count: planarRGB.count)
            }
        }
        var maskArr = NDArray(shape: [1, 1, side, side], scalarType: .float32)
        maskArr.mutableView(as: Float.self).withUnsafeMutablePointer { ptr, _, _ in
            planarMask.withUnsafeBufferPointer { buf in
                guard let src = buf.baseAddress else { return }
                ptr.update(from: src, count: planarMask.count)
            }
        }

        var outArr = NDArray(shape: [1, 3, side, side], scalarType: .float32)
        var views = InferenceFunction.MutableViews()
        views.insert(outArr.mutableRawView(), for: "inpainted")

        _ = try await fn.run(
            inputs: [
                "image": imgArr,
                "mask": maskArr,
            ],
            outputViews: consume views
        )
        try Task.checkCancellation()

        let plane = side * side
        var planarOut = [Float](repeating: 0, count: 3 * plane)
        outArr.view(as: Float.self).withUnsafePointer { ptr, _, _ in
            planarOut.withUnsafeMutableBufferPointer { buf in
                guard let dst = buf.baseAddress else { return }
                dst.update(from: ptr, count: 3 * plane)
            }
        }

        guard let cg = Self.makeCGImage(fromPlanarRGB: planarOut, side: side) else {
            throw SubjectMattingError.inferenceFailed("Failed to decode Big-LaMa output image.")
        }
        return cg
        #else
        throw SubjectMattingError.coreAIUnavailable
        #endif
    }

    private static func extractBinaryMask(from mask: CGImage, side: Int) -> [Float]? {
        let count = side * side
        var gray = [UInt8](repeating: 0, count: count)
        guard let ctx = CGContext(
            data: &gray, width: side, height: side,
            bitsPerComponent: 8, bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(mask, in: CGRect(x: 0, y: 0, width: side, height: side))

        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            out[i] = gray[i] >= 128 ? 1.0 : 0.0
        }
        return out
    }

    private static func makeCGImage(fromPlanarRGB planar: [Float], side: Int) -> CGImage? {
        let plane = side * side
        guard planar.count >= 3 * plane else { return nil }
        var rgba = Data(count: plane * 4)
        planar.withUnsafeBufferPointer { sBuf in
            rgba.withUnsafeMutableBytes { dRaw in
                guard let sBase = sBuf.baseAddress,
                      let dBase = dRaw.bindMemory(to: UInt8.self).baseAddress else { return }
                nonisolated(unsafe) let s = sBase
                nonisolated(unsafe) let d = dBase
                DispatchQueue.concurrentPerform(iterations: side) { y in
                    let rowStart = y * side
                    for x in 0..<side {
                        let i = rowStart + x
                        let r = s[i]
                        let g = s[plane + i]
                        let b = s[2 * plane + i]
                        let o = i * 4
                        d[o] = UInt8((min(1.0, max(0.0, r.isFinite ? r : 0)) * 255.0).rounded())
                        d[o + 1] = UInt8((min(1.0, max(0.0, g.isFinite ? g : 0)) * 255.0).rounded())
                        d[o + 2] = UInt8((min(1.0, max(0.0, b.isFinite ? b : 0)) * 255.0).rounded())
                        d[o + 3] = 255
                    }
                }
            }
        }
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: rgba as CFData) else { return nil }
        return CGImage(
            width: side, height: side,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
            space: cs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }
}

// MARK: - Inline Hair Matting Model Download Row (Masks Panel)

struct HairMattingDownloadRow: View {
    let asset: HairMattingModelAsset
    @ObservedObject private var manager = SubjectMattingManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: manager.isInstalled(asset) ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                    .foregroundStyle(manager.isInstalled(asset) ? Color.green : Color.accentColor)
                    .font(.system(size: 13))

                VStack(alignment: .leading, spacing: 1) {
                    Text(asset.displayName)
                        .font(.system(size: 11, weight: .semibold))
                    Text(asset.badgeText)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if manager.isInstalled(asset) {
                    Button("Remove") {
                        manager.remove(asset)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else if manager.isDownloading(asset) {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Button("Download") {
                        manager.download(asset)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }

            if let progress = manager.downloadProgress[asset] {
                ProgressView(value: progress)
                    .controlSize(.small)
            }
            if let status = manager.downloadStatus[asset] {
                Text(status)
                    .font(.system(size: 9.5))
                    .foregroundStyle(status.hasPrefix("Failed") ? Color.red : Color.secondary)
            }
        }
        .padding(8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
