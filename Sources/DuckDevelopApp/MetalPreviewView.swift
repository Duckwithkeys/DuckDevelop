//
//  MetalPreviewView.swift
//  DuckDevelop
//
//  Single fixed-viewport hardware-accelerated MTKView preview canvas.
//  Composites BOTH the base photo texture and any 1:1 native-pixel zoom region tile
//  in ONE GPU fragment shader pass, synchronized with Core Animation transactions
//  (`presentsWithTransaction = true`) so zoom, pan, Repair strokes, Masks, and Crop
//  overlays are 100% pixel-locked with zero double-layer tearing or jolt.
//

import AppKit
import DuckDevelopCore
import Metal
import MetalKit
import QuartzCore
import SwiftUI
import simd

struct PreviewPixelBuffer: @unchecked Sendable {
    let width: Int
    let height: Int
    let rgba: Data
    let revision: UInt64
}

struct MaskOverlayBuffer: @unchecked Sendable {
    let width: Int
    let height: Int
    let alpha: Data       // 1-channel r8Unorm (0...255)
    let styleCode: Int32  // 1 = ruby, 2 = green, 3 = white, 4 = bw
    let revision: UInt64
}

struct MetalCubeLUTConfig: @unchecked Sendable {
    let id: String
    let dimension: Int
    let domainMin: SIMD3<Float>
    let domainMax: SIMD3<Float>
    let rgbaData: Data
    let intensity: Float
}

private struct CanvasUniforms {
    var imageRect: SIMD4<Float>         // (minX, minY, width, height) in viewport points
    var regionRect: SIMD4<Float>        // (minX, minY, width, height) in normalized [0, 1] photo UV
    var lutDomainMin: SIMD4<Float>      // xyz = domainMin, w = lutIntensity
    var lutDomainInvRange: SIMD4<Float> // xyz = 1 / (domainMax - domainMin), w = lutDimension
    var viewportSize: SIMD2<Float>      // (width, height) in points
    var hasRegion: Float                // 1.0 if regionTexture is active, else 0.0
    var maskStyle: Float = 0            // 0 = none, 1 = ruby, 2 = green, 3 = white, 4 = bw
    var clippingMode: Float = 0         // 0 = off, 1 = shadows, 2 = highlights, 3 = both
    var beforeSplit: Float = -1         // < 0 = off, [0..1] = split X in photoUV
    var _pad0: Float = 0
    var _pad1: Float = 0
}

struct MetalPreviewView: NSViewRepresentable {
    let buffer: PreviewPixelBuffer
    let viewportSize: CGSize
    let imageRect: CGRect
    let regionBuffer: PreviewPixelBuffer?
    let regionNormRect: CGRect?
    let nearestNeighbor: Bool
    var maskOverlay: MaskOverlayBuffer? = nil
    var clippingMode: Int32 = 0
    var lutConfig: MetalCubeLUTConfig? = nil
    var beforeBuffer: PreviewPixelBuffer? = nil
    var beforeSplit: Float? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MTKView {
        let view = SmoothMetalCanvasView()
        view.device = context.coordinator.device
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = false
        view.isPaused = true
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        view.layerContentsRedrawPolicy = .duringViewResize
        view.layerContentsPlacement = .center
        view.layer?.isOpaque = false
        if let metalLayer = view.layer as? CAMetalLayer {
            metalLayer.presentsWithTransaction = true
            metalLayer.isOpaque = false
            metalLayer.contentsGravity = .center
            metalLayer.actions = [
                "bounds": NSNull(),
                "position": NSNull(),
                "frame": NSNull(),
                "contents": NSNull(),
            ]
        }
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        let coord = context.coordinator
        var needsDraw = false
        var geometryChanged = false

        if coord.nearestNeighbor != nearestNeighbor {
            coord.nearestNeighbor = nearestNeighbor
            needsDraw = true
        }
        if coord.viewportSize != viewportSize {
            coord.viewportSize = viewportSize
            needsDraw = true
            geometryChanged = true
        }
        if coord.imageRect != imageRect {
            coord.imageRect = imageRect
            needsDraw = true
            geometryChanged = true
        }

        if coord.lastBaseRevision != buffer.revision {
            coord.uploadBase(buffer: buffer)
            coord.lastBaseRevision = buffer.revision
            needsDraw = true
        }

        if let regBuf = regionBuffer, let regRect = regionNormRect,
           regRect.width > 0.0001, regRect.height > 0.0001 {
            if coord.lastRegionRevision != regBuf.revision {
                coord.uploadRegion(buffer: regBuf)
                coord.lastRegionRevision = regBuf.revision
                needsDraw = true
            }
            if coord.regionNormRect != regRect || !coord.hasRegion {
                coord.regionNormRect = regRect
                coord.hasRegion = true
                needsDraw = true
                geometryChanged = true
            }
        } else if coord.hasRegion {
            coord.clearRegion()
            needsDraw = true
            geometryChanged = true
        }

        if let maskBuf = maskOverlay, maskBuf.width > 0, maskBuf.height > 0 {
            if coord.lastMaskRevision != maskBuf.revision {
                coord.uploadMask(buffer: maskBuf)
                coord.lastMaskRevision = maskBuf.revision
                needsDraw = true
            }
            if coord.maskStyleCode != maskBuf.styleCode {
                coord.maskStyleCode = maskBuf.styleCode
                needsDraw = true
            }
        } else if coord.maskStyleCode != 0 {
            coord.clearMask()
            needsDraw = true
        }

        if coord.clippingModeCode != clippingMode {
            coord.clippingModeCode = clippingMode
            needsDraw = true
        }

        if let lut = lutConfig, lut.intensity > 0.001, lut.dimension >= 2 {
            if coord.lastLutID != lut.id {
                if coord.uploadLUT(lut) {
                    coord.lastLutID = lut.id
                } else {
                    coord.lastLutID = ""
                }
                needsDraw = true
            }
            if abs(coord.lutIntensity - lut.intensity) > 1e-4 {
                coord.lutIntensity = lut.intensity
                needsDraw = true
            }
            if coord.lutDomainMin != lut.domainMin || coord.lutDomainMax != lut.domainMax || coord.lutDimension != lut.dimension {
                coord.lutDomainMin = lut.domainMin
                coord.lutDomainMax = lut.domainMax
                coord.lutDimension = lut.dimension
                needsDraw = true
            }
        } else if coord.lutIntensity > 0 {
            coord.lutIntensity = 0
            needsDraw = true
        }

        if let split = beforeSplit, let beforeBuf = beforeBuffer {
            if coord.lastBeforeRevision != beforeBuf.revision {
                coord.uploadBefore(buffer: beforeBuf)
                coord.lastBeforeRevision = beforeBuf.revision
                needsDraw = true
            }
            if abs(coord.beforeSplit - split) > 1e-5 {
                coord.beforeSplit = split
                needsDraw = true
            }
        } else if coord.beforeSplit >= 0 {
            coord.beforeSplit = -1
            needsDraw = true
        }

        // Ensure drawableSize matches viewportSize before drawing so the very first frame
        // is never rendered at a tiny/stale size in the corner.
        let scale = nsView.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let targetW = max(1, (viewportSize.width * scale).rounded())
        let targetH = max(1, (viewportSize.height * scale).rounded())
        if viewportSize.width > 0 && viewportSize.height > 0 &&
            (abs(nsView.drawableSize.width - targetW) > 0.5 || abs(nsView.drawableSize.height - targetH) > 0.5) {
            nsView.drawableSize = CGSize(width: targetW, height: targetH)
            needsDraw = true
            geometryChanged = true
        }

        // Only draw when frame, mask, region, zoom/pan rect, or viewport actually changed.
        // Use synchronous transaction lockstep ONLY when geometry changed (zoom/pan/resize),
        // and non-blocking async presentation when only pixel colors/masks changed during slider drags!
        if needsDraw && viewportSize.width > 0 && viewportSize.height > 0 {
            coord.syncWithTransaction = geometryChanged
            if let metalLayer = nsView.layer as? CAMetalLayer,
               metalLayer.presentsWithTransaction != geometryChanged {
                metalLayer.presentsWithTransaction = geometryChanged
            }
            nsView.draw()
        }
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let device: MTLDevice?
        private let commandQueue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var linearSampler: MTLSamplerState?
        private var nearestSampler: MTLSamplerState?

        private var baseTexture: MTLTexture?
        private var baseTexWidth = 0
        private var baseTexHeight = 0
        // 2-slot texture pool so toggling 1280px draft <-> 2048px full never reallocates MTLTexture
        private var baseTexturePool: [(w: Int, h: Int, tex: MTLTexture)] = []

        private var regionTexture: MTLTexture?
        private var regionTexWidth = 0
        private var regionTexHeight = 0

        private var maskTexture: MTLTexture?
        private var maskTexWidth = 0
        private var maskTexHeight = 0

        private var beforeTexture: MTLTexture?
        private var beforeTexWidth = 0
        private var beforeTexHeight = 0

        private var lutTexture: MTLTexture?
        private var dummyLutTexture: MTLTexture?

        var lastBaseRevision: UInt64 = .max
        var lastRegionRevision: UInt64 = .max
        var lastMaskRevision: UInt64 = .max
        var lastBeforeRevision: UInt64 = .max
        var lastLutID: String = ""
        var lutIntensity: Float = 0
        var lutDimension: Int = 2
        var lutDomainMin: SIMD3<Float> = .zero
        var lutDomainMax: SIMD3<Float> = SIMD3<Float>(1, 1, 1)
        var beforeSplit: Float = -1
        var maskStyleCode: Int32 = 0
        var clippingModeCode: Int32 = 0
        var syncWithTransaction = true
        var nearestNeighbor = false
        var viewportSize: CGSize = .zero
        var imageRect: CGRect = .zero
        var regionNormRect: CGRect = .zero
        var hasRegion = false

        private struct CachedResources {
            let pipeline: MTLRenderPipelineState
            let linearSampler: MTLSamplerState
            let nearestSampler: MTLSamplerState
            let dummyLutTexture: MTLTexture
        }
        nonisolated(unsafe) private static var resourceCache: [UInt64: CachedResources] = [:]

        override init() {
            let dev = MTLCreateSystemDefaultDevice()
            self.device = dev
            self.commandQueue = dev?.makeCommandQueue()
            super.init()
            if let dev {
                setupPipeline(device: dev)
            }
        }

        private func setupPipeline(device: MTLDevice) {
            if let cached = Self.resourceCache[device.registryID] {
                self.pipeline = cached.pipeline
                self.linearSampler = cached.linearSampler
                self.nearestSampler = cached.nearestSampler
                self.dummyLutTexture = cached.dummyLutTexture
                return
            }
            let source = MetalCanvasShader.source
            guard let lib = try? device.makeLibrary(source: source, options: nil),
                  let vs = lib.makeFunction(name: "duck_vs"),
                  let fs = lib.makeFunction(name: "duck_fs") else { return }

            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vs
            desc.fragmentFunction = fs
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? device.makeRenderPipelineState(descriptor: desc)

            let lin = MTLSamplerDescriptor()
            lin.minFilter = .linear
            lin.magFilter = .linear
            lin.sAddressMode = .clampToEdge
            lin.tAddressMode = .clampToEdge
            lin.rAddressMode = .clampToEdge
            linearSampler = device.makeSamplerState(descriptor: lin)

            let near = MTLSamplerDescriptor()
            near.minFilter = .nearest
            near.magFilter = .nearest
            near.sAddressMode = .clampToEdge
            near.tAddressMode = .clampToEdge
            nearestSampler = device.makeSamplerState(descriptor: near)

            let lutDesc = MTLTextureDescriptor()
            lutDesc.textureType = .type3D
            lutDesc.pixelFormat = .rgba32Float
            lutDesc.width = 1
            lutDesc.height = 1
            lutDesc.depth = 1
            lutDesc.usage = [.shaderRead]
            dummyLutTexture = device.makeTexture(descriptor: lutDesc)

            if let pipeline, let linearSampler, let nearestSampler, let dummyLutTexture {
                Self.resourceCache[device.registryID] = CachedResources(
                    pipeline: pipeline,
                    linearSampler: linearSampler,
                    nearestSampler: nearestSampler,
                    dummyLutTexture: dummyLutTexture
                )
            }
        }

        private func upload(buffer: PreviewPixelBuffer, into texture: inout MTLTexture?, width: inout Int, height: inout Int) {
            guard let device, buffer.width > 0, buffer.height > 0,
                  buffer.rgba.count >= buffer.width * buffer.height * 4 else { return }

            if texture == nil || width != buffer.width || height != buffer.height {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba8Unorm,
                    width: buffer.width,
                    height: buffer.height,
                    mipmapped: false
                )
                desc.usage = [.shaderRead]
                guard let newTex = device.makeTexture(descriptor: desc) else { return }
                texture = newTex
                width = buffer.width
                height = buffer.height
            }

            guard let tex = texture else { return }
            let region = MTLRegionMake2D(0, 0, buffer.width, buffer.height)
            buffer.rgba.withUnsafeBytes { raw in
                guard let ptr = raw.baseAddress else { return }
                tex.replace(
                    region: region,
                    mipmapLevel: 0,
                    withBytes: ptr,
                    bytesPerRow: buffer.width * 4
                )
            }
        }

        func uploadBase(buffer: PreviewPixelBuffer) {
            guard let device, buffer.width > 0, buffer.height > 0,
                  buffer.rgba.count >= buffer.width * buffer.height * 4 else { return }
            // Keep 2 rotating textures per resolution so consecutive async slider frames never
            // overwrite a texture the GPU may still be sampling from the previous command buffer.
            let matchingIndices = baseTexturePool.indices.filter {
                baseTexturePool[$0].w == buffer.width && baseTexturePool[$0].h == buffer.height
            }
            let tex: MTLTexture
            if matchingIndices.count >= 2, let lruIdx = matchingIndices.first {
                let entry = baseTexturePool.remove(at: lruIdx)
                baseTexturePool.append(entry)
                tex = entry.tex
            } else {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba8Unorm,
                    width: buffer.width,
                    height: buffer.height,
                    mipmapped: false
                )
                desc.usage = [.shaderRead]
                guard let newTex = device.makeTexture(descriptor: desc) else { return }
                if baseTexturePool.count >= 4 {
                    baseTexturePool.removeFirst()
                }
                baseTexturePool.append((buffer.width, buffer.height, newTex))
                tex = newTex
            }
            baseTexture = tex
            baseTexWidth = buffer.width
            baseTexHeight = buffer.height
            let region = MTLRegionMake2D(0, 0, buffer.width, buffer.height)
            buffer.rgba.withUnsafeBytes { raw in
                guard let ptr = raw.baseAddress else { return }
                tex.replace(region: region, mipmapLevel: 0, withBytes: ptr, bytesPerRow: buffer.width * 4)
            }
        }

        func uploadBefore(buffer: PreviewPixelBuffer) {
            upload(buffer: buffer, into: &beforeTexture, width: &beforeTexWidth, height: &beforeTexHeight)
        }

        @discardableResult
        func uploadLUT(_ lut: MetalCubeLUTConfig) -> Bool {
            guard let device else {
                lutTexture = nil
                return false
            }
            let dim = lut.dimension
            let expectedBytes = dim * dim * dim * 4 * MemoryLayout<Float>.stride
            guard dim >= 2, lut.rgbaData.count >= expectedBytes else {
                lutTexture = nil
                return false
            }
            let desc = MTLTextureDescriptor()
            desc.textureType = .type3D
            desc.pixelFormat = .rgba32Float
            desc.width = dim
            desc.height = dim
            desc.depth = dim
            desc.usage = [.shaderRead]
            guard let tex = device.makeTexture(descriptor: desc) else {
                lutTexture = nil
                return false
            }
            let region = MTLRegionMake3D(0, 0, 0, dim, dim, dim)
            let bytesPerRow = dim * 4 * MemoryLayout<Float>.stride
            let bytesPerImage = bytesPerRow * dim
            lut.rgbaData.withUnsafeBytes { raw in
                guard let ptr = raw.baseAddress else { return }
                tex.replace(region: region, mipmapLevel: 0, slice: 0, withBytes: ptr, bytesPerRow: bytesPerRow, bytesPerImage: bytesPerImage)
            }
            lutTexture = tex
            return true
        }

        func uploadRegion(buffer: PreviewPixelBuffer) {
            upload(buffer: buffer, into: &regionTexture, width: &regionTexWidth, height: &regionTexHeight)
        }

        func clearRegion() {
            hasRegion = false
            regionTexture = nil
            regionTexWidth = 0
            regionTexHeight = 0
            lastRegionRevision = .max
        }

        func uploadMask(buffer: MaskOverlayBuffer) {
            guard let device, buffer.width > 0, buffer.height > 0,
                  buffer.alpha.count >= buffer.width * buffer.height else { return }

            if maskTexture == nil || maskTexWidth != buffer.width || maskTexHeight != buffer.height {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .r8Unorm,
                    width: buffer.width,
                    height: buffer.height,
                    mipmapped: false
                )
                desc.usage = [.shaderRead]
                guard let newTex = device.makeTexture(descriptor: desc) else { return }
                maskTexture = newTex
                maskTexWidth = buffer.width
                maskTexHeight = buffer.height
            }

            guard let tex = maskTexture else { return }
            let region = MTLRegionMake2D(0, 0, buffer.width, buffer.height)
            buffer.alpha.withUnsafeBytes { raw in
                guard let ptr = raw.baseAddress else { return }
                tex.replace(
                    region: region,
                    mipmapLevel: 0,
                    withBytes: ptr,
                    bytesPerRow: buffer.width
                )
            }
        }

        func clearMask() {
            maskStyleCode = 0
            maskTexture = nil
            maskTexWidth = 0
            maskTexHeight = 0
            lastMaskRevision = .max
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            if view.bounds.width > 0 && view.bounds.height > 0 {
                view.draw()
            }
        }

        func draw(in view: MTKView) {
            guard let pipeline,
                  let queue = commandQueue,
                  let baseTex = baseTexture,
                  view.bounds.width > 0, view.bounds.height > 0,
                  let rpd = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmd = queue.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

            // Always use viewportSize when valid so coordinates match SwiftUI's imageRect 1:1
            let effectiveViewport = (viewportSize.width > 0 && viewportSize.height > 0) ? viewportSize : view.bounds.size
            let useRegion = hasRegion && regionTexture != nil
            let useMask = maskStyleCode > 0 && maskTexture != nil
            let useLut = lutIntensity > 0.001 && lutTexture != nil
            let useBefore = beforeSplit >= 0 && beforeTexture != nil
            let invRange = SIMD3<Float>(
                1.0 / max(1e-5, lutDomainMax.x - lutDomainMin.x),
                1.0 / max(1e-5, lutDomainMax.y - lutDomainMin.y),
                1.0 / max(1e-5, lutDomainMax.z - lutDomainMin.z)
            )
            var uniforms = CanvasUniforms(
                imageRect: SIMD4<Float>(
                    Float(imageRect.minX),
                    Float(imageRect.minY),
                    Float(imageRect.width),
                    Float(imageRect.height)
                ),
                regionRect: SIMD4<Float>(
                    Float(regionNormRect.minX),
                    Float(regionNormRect.minY),
                    Float(regionNormRect.width),
                    Float(regionNormRect.height)
                ),
                lutDomainMin: SIMD4<Float>(lutDomainMin.x, lutDomainMin.y, lutDomainMin.z, useLut ? lutIntensity : 0.0),
                lutDomainInvRange: SIMD4<Float>(invRange.x, invRange.y, invRange.z, Float(lutDimension)),
                viewportSize: SIMD2<Float>(
                    Float(max(1, effectiveViewport.width)),
                    Float(max(1, effectiveViewport.height))
                ),
                hasRegion: useRegion ? 1.0 : 0.0,
                maskStyle: useMask ? Float(maskStyleCode) : 0.0,
                clippingMode: Float(clippingModeCode),
                beforeSplit: useBefore ? beforeSplit : -1.0
            )

            enc.setRenderPipelineState(pipeline)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<CanvasUniforms>.stride, index: 0)
            enc.setFragmentTexture(baseTex, index: 0)
            enc.setFragmentTexture(useRegion ? regionTexture : baseTex, index: 1)
            enc.setFragmentTexture(useMask ? maskTexture : baseTex, index: 2)
            enc.setFragmentTexture(useBefore ? beforeTexture : baseTex, index: 3)
            enc.setFragmentTexture(useLut ? lutTexture : dummyLutTexture, index: 4)
            enc.setFragmentSamplerState(nearestNeighbor ? nearestSampler : linearSampler, index: 0)
            enc.setFragmentSamplerState(linearSampler, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
            if syncWithTransaction {
                cmd.commit()
                cmd.waitUntilScheduled()
                drawable.present()
            } else {
                cmd.present(drawable)
                cmd.commit()
            }
        }
    }
}

private final class SmoothMetalCanvasView: MTKView {
    override func layout() {
        super.layout()
        // Keep Metal drawable size strictly matched to live bounds with zero implicit CA stretch
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        let targetW = max(1, (bounds.width * scale).rounded())
        let targetH = max(1, (bounds.height * scale).rounded())
        if abs(drawableSize.width - targetW) > 0.5 || abs(drawableSize.height - targetH) > 0.5 {
            // Setting `drawableSize` triggers `mtkView(_:drawableSizeWillChange:)` which calls `draw()`,
            // so we avoid issuing a redundant second draw here during window resizes.
            drawableSize = CGSize(width: targetW, height: targetH)
        }
    }
}
