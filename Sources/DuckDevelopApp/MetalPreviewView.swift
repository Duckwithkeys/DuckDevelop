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

private struct CanvasUniforms {
    var imageRect: SIMD4<Float>    // (minX, minY, width, height) in viewport points
    var regionRect: SIMD4<Float>   // (minX, minY, width, height) in normalized [0, 1] photo UV
    var viewportSize: SIMD2<Float> // (width, height) in points
    var hasRegion: Float           // 1.0 if regionTexture is active, else 0.0
    var maskStyle: Float = 0       // 0 = none, 1 = ruby, 2 = green, 3 = white, 4 = bw
    var clippingMode: Float = 0    // 0 = off, 1 = shadows, 2 = highlights, 3 = both
    var _pad0: Float = 0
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

        private var regionTexture: MTLTexture?
        private var regionTexWidth = 0
        private var regionTexHeight = 0

        private var maskTexture: MTLTexture?
        private var maskTexWidth = 0
        private var maskTexHeight = 0

        var lastBaseRevision: UInt64 = .max
        var lastRegionRevision: UInt64 = .max
        var lastMaskRevision: UInt64 = .max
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
                return
            }
            let source = """
            #include <metal_stdlib>
            using namespace metal;

            struct CanvasUniforms {
                float4 imageRect;
                float4 regionRect;
                float2 viewportSize;
                float  hasRegion;
                float  maskStyle;
                float  clippingMode;
                float  _pad0;
            };

            struct VSOut {
                float4 pos [[position]];
                float2 uv;
            };

            vertex VSOut duck_vs(uint vid [[vertex_id]]) {
                float2 positions[4] = {
                    float2(-1.0, -1.0),
                    float2( 1.0, -1.0),
                    float2(-1.0,  1.0),
                    float2( 1.0,  1.0)
                };
                float2 uvs[4] = {
                    float2(0.0, 1.0),
                    float2(1.0, 1.0),
                    float2(0.0, 0.0),
                    float2(1.0, 0.0)
                };
                VSOut out;
                out.pos = float4(positions[vid], 0.0, 1.0);
                out.uv = uvs[vid];
                return out;
            }

            fragment float4 duck_fs(VSOut in [[stage_in]],
                                    constant CanvasUniforms &u [[buffer(0)]],
                                    texture2d<float> baseTex [[texture(0)]],
                                    texture2d<float> regionTex [[texture(1)]],
                                    texture2d<float> maskTex [[texture(2)]],
                                    sampler samp [[sampler(0)]],
                                    sampler linearSamp [[sampler(1)]]) {
                float2 pt = in.uv * u.viewportSize;
                float2 photoUV = (pt - u.imageRect.xy) / max(u.imageRect.zw, float2(1.0));
                if (photoUV.x < 0.0 || photoUV.x > 1.0 || photoUV.y < 0.0 || photoUV.y > 1.0) {
                    return float4(0.0, 0.0, 0.0, 0.0);
                }
                float4 baseColor;
                if (u.hasRegion > 0.5) {
                    float2 rMin = u.regionRect.xy;
                    float2 rSize = max(u.regionRect.zw, float2(1e-5));
                    float2 rMax = rMin + rSize;
                    if (photoUV.x >= rMin.x && photoUV.x <= rMax.x &&
                        photoUV.y >= rMin.y && photoUV.y <= rMax.y) {
                        float2 ruv = (photoUV - rMin) / rSize;
                        baseColor = regionTex.sample(samp, ruv);
                    } else {
                        baseColor = baseTex.sample(samp, photoUV);
                    }
                } else {
                    baseColor = baseTex.sample(samp, photoUV);
                }

                if (u.clippingMode > 0.5 && u.maskStyle < 0.5) {
                    float peak = max(baseColor.r, max(baseColor.g, baseColor.b));
                    float trough = min(baseColor.r, min(baseColor.g, baseColor.b));
                    bool showShadows = (u.clippingMode > 0.5 && u.clippingMode < 1.5) || (u.clippingMode > 2.5);
                    bool showHighlights = (u.clippingMode > 1.5);
                    if (showHighlights && peak >= (253.0 / 255.0)) {
                        baseColor = float4(1.0, 0.12, 0.14, 1.0);
                    } else if (showShadows && peak <= (2.0 / 255.0) && trough <= (1.0 / 255.0)) {
                        baseColor = float4(0.08, 0.52, 1.0, 1.0);
                    }
                }

                if (u.maskStyle > 0.5) {
                    float rawA = maskTex.sample(linearSamp, photoUV).r;
                    if (u.maskStyle < 1.5) {
                        // 1: Photomator-style Ruby Red rgb(255, 28, 28) at 72% peak alpha with 0.85 gamma lift
                        if (rawA > 0.001) {
                            float a = clamp(pow(rawA, 0.85) * (184.0 / 255.0), 0.0, 1.0);
                            float3 ruby = float3(1.0, 28.0 / 255.0, 28.0 / 255.0);
                            baseColor = float4(mix(baseColor.rgb, ruby, a), 1.0);
                        }
                    } else if (u.maskStyle < 2.5) {
                        // 2: Emerald Green
                        if (rawA > 0.001) {
                            float a = rawA * (140.0 / 255.0);
                            float3 grn = float3(38.0 / 255.0, 214.0 / 255.0, 96.0 / 255.0);
                            baseColor = float4(mix(baseColor.rgb, grn, a), 1.0);
                        }
                    } else if (u.maskStyle < 3.5) {
                        // 3: Pure White
                        if (rawA > 0.001) {
                            float a = rawA * (166.0 / 255.0);
                            baseColor = float4(mix(baseColor.rgb, float3(1.0), a), 1.0);
                        }
                    } else {
                        // 4: Black & White Matte
                        baseColor = float4(float3(rawA), 1.0);
                    }
                }
                return baseColor;
            }
            """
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
            linearSampler = device.makeSamplerState(descriptor: lin)

            let near = MTLSamplerDescriptor()
            near.minFilter = .nearest
            near.magFilter = .nearest
            near.sAddressMode = .clampToEdge
            near.tAddressMode = .clampToEdge
            nearestSampler = device.makeSamplerState(descriptor: near)

            if let pipeline, let linearSampler, let nearestSampler {
                Self.resourceCache[device.registryID] = CachedResources(
                    pipeline: pipeline,
                    linearSampler: linearSampler,
                    nearestSampler: nearestSampler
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
            upload(buffer: buffer, into: &baseTexture, width: &baseTexWidth, height: &baseTexHeight)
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
                viewportSize: SIMD2<Float>(
                    Float(max(1, effectiveViewport.width)),
                    Float(max(1, effectiveViewport.height))
                ),
                hasRegion: useRegion ? 1.0 : 0.0,
                maskStyle: useMask ? Float(maskStyleCode) : 0.0,
                clippingMode: Float(clippingModeCode)
            )

            enc.setRenderPipelineState(pipeline)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<CanvasUniforms>.stride, index: 0)
            enc.setFragmentTexture(baseTex, index: 0)
            enc.setFragmentTexture(useRegion ? regionTexture : baseTex, index: 1)
            enc.setFragmentTexture(useMask ? maskTexture : baseTex, index: 2)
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
            drawableSize = CGSize(width: targetW, height: targetH)
            if bounds.width > 0 && bounds.height > 0 {
                draw()
            }
        }
    }
}
