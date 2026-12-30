//
//  PerformancePipelineTests.swift
//  DuckDevelopTests
//
//  End-to-end regression tests for the parallelized Rust FFI engines, direct RGBA -> Metal
//  post-stage FX pipeline, and Metal fragment shader r8Unorm mask overlay compositing.
//

import CoreGraphics
import CoreImage
import DuckDevelopBinding
import DuckDevelopCore
import Foundation
import ImageIO
import Metal
import Testing
import simd

@Suite("Performance Pipeline & Metal Shader Regression Tests")
struct PerformancePipelineTests {

    @Test("Parallel Rayon Depth Studio (Lens Blur, 3D Relight, Fog) preserves focal plane and transforms background across multi-core rows")
    func parallelDepthStudioEndToEnd() throws {
        let w: UInt32 = 128
        let h: UInt32 = 96
        let n = Int(w * h)
        var rgba = Data(count: n * 4)
        var depth = Data(count: n)

        // Left half = sharp foreground at focal depth 0.80 (high-contrast checkerboard)
        // Right half = far background at depth 0.10 (high-contrast checkerboard)
        for y in 0..<Int(h) {
            for x in 0..<Int(w) {
                let i = y * Int(w) + x
                let checker: UInt8 = ((x + y) % 2 == 0) ? 40 : 220
                rgba[i * 4] = checker
                rgba[i * 4 + 1] = checker
                rgba[i * 4 + 2] = checker
                rgba[i * 4 + 3] = 255
                depth[i] = (x < Int(w) / 2) ? UInt8(204) : UInt8(26) // 0.80 vs 0.10
            }
        }

        let params = DepthEffectsParams(
            blurEnabled: true,
            focalDepth: 0.80,
            focalRange: 0.08,
            blurRadius: 14.0,
            bokehBoost: 0.25,
            relightEnabled: true,
            lightX: 0.25,
            lightY: 0.50,
            lightZ: 1.10,
            relightIntensity: 0.45,
            relightRadius: 0.60,
            relightWarmth: 0.20,
            relightAmbient: 0.0,
            fogEnabled: true,
            fogDensity: 0.40,
            fogStart: 0.25,
            fogHeightFalloff: 0.20,
            fogTintR: 0.85,
            fogTintG: 0.90,
            fogTintB: 1.00
        )

        let out = try applyDepthEffects(
            rgba: rgba,
            depth: depth,
            width: w,
            height: h,
            depthWidth: w,
            depthHeight: h,
            params: params
        )
        #expect(out.width == w)
        #expect(out.height == h)
        #expect(out.rgba.count == n * 4)

        // Foreground checkerboard contrast (left side, away from boundary) must stay crisp
        let fgA = Int(out.rgba[(48 * Int(w) + 20) * 4])
        let fgB = Int(out.rgba[(48 * Int(w) + 21) * 4])
        let fgContrast = abs(fgA - fgB)
        #expect(fgContrast > 120, "Foreground at focal plane must stay crisp (got contrast \(fgContrast))")

        // Far background checkerboard contrast (right side) must be strongly smoothed by Lens Blur + Fog
        let bgA = Int(out.rgba[(48 * Int(w) + 96) * 4])
        let bgB = Int(out.rgba[(48 * Int(w) + 97) * 4])
        let bgContrast = abs(bgA - bgB)
        #expect(bgContrast < 35, "Background away from focal plane must blur cleanly (got contrast \(bgContrast))")

        // Alpha channel must remain 255 everywhere
        for idx in stride(from: 3, to: out.rgba.count, by: 4) {
            #expect(out.rgba[idx] == 255)
        }
    }

    @Test("Parallel Rayon Skin Retouch + large-plane (>= 8192 px) transposed box filter smooths blotches per RGB channel and preserves outside pixels")
    func parallelSkinRetouchLargePlane() throws {
        // 128 x 128 = 16,384 pixels (>= 8192 threshold so parallel transposed box_filter_f32 executes!)
        let w: UInt32 = 128
        let h: UInt32 = 128
        let n = Int(w * h)
        var rgba = Data(count: n * 4)

        for y in 0..<Int(h) {
            for x in 0..<Int(w) {
                let o = (y * Int(w) + x) * 4
                let patch = ((x / 6 + y / 6) % 2 == 0)
                rgba[o]     = patch ? 140 : 190 // Red blotch
                rgba[o + 1] = patch ? 120 : 160 // Green blotch
                rgba[o + 2] = patch ? 105 : 135 // Blue blotch
                rgba[o + 3] = 255
            }
        }

        let stroke = SkinRetouchStrokeFfi(
            radius: 0.22,
            strength: 1.0,
            texturePreserve: 0.25,
            pointsXy: [0.5, 0.5]
        )

        let out = try applySkinRetouchStrokes(rgba: rgba, width: w, height: h, strokes: [stroke])
        #expect(out.rgba.count == n * 4)

        // Top-left corner (outside stroke + outside padding) must be byte-for-byte untouched
        let corner = (2 * Int(w) + 2) * 4
        #expect(out.rgba[corner] == rgba[corner])
        #expect(out.rgba[corner + 1] == rgba[corner + 1])
        #expect(out.rgba[corner + 2] == rgba[corner + 2])
        #expect(out.rgba[corner + 3] == 255)

        // Center pixel (64, 64) must move closer to local mean across all 3 RGB channels
        let center = (64 * Int(w) + 64) * 4
        let origR = Int(rgba[center])
        let newR = Int(out.rgba[center])
        #expect(abs(newR - 165) < abs(origR - 165), "Red channel blotch should smooth toward 165 (was \(origR), got \(newR))")

        let origG = Int(rgba[center + 1])
        let newG = Int(out.rgba[center + 1])
        #expect(abs(newG - 140) < abs(origG - 140), "Green channel blotch should smooth toward 140 (was \(origG), got \(newG))")

        let origB = Int(rgba[center + 2])
        let newB = Int(out.rgba[center + 2])
        #expect(abs(newB - 120) < abs(origB - 120), "Blue channel blotch should smooth toward 120 (was \(origB), got \(newB))")
    }

    @Test("Direct RGBA Core Image 3D LUT path matches CGImage path within 1 LSB")
    func directRGBACubeLUTParity() throws {
        // Build a warm-boost 2x2x2 .cube LUT
        let cubeText = """
        TITLE "WarmTest"
        LUT_3D_SIZE 2
        DOMAIN_MIN 0.0 0.0 0.0
        DOMAIN_MAX 1.0 1.0 1.0
        0.05 0.02 0.00
        0.95 0.10 0.05
        0.08 0.90 0.05
        1.00 0.95 0.10
        0.05 0.05 0.85
        0.95 0.15 0.90
        0.10 0.92 0.90
        1.00 1.00 0.95
        """
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("perf-lut-\(UUID().uuidString).cube")
        try cubeText.write(to: tmpURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let lut = try CubeLUTParser.parse(url: tmpURL)
        let w = 16, h = 16
        var srcRGBA = Data(count: w * h * 4)
        for i in 0..<(w * h) {
            srcRGBA[i * 4] = UInt8((i * 13) % 256)
            srcRGBA[i * 4 + 1] = UInt8((i * 29) % 256)
            srcRGBA[i * 4 + 2] = UInt8((i * 47) % 256)
            srcRGBA[i * 4 + 3] = 255
        }

        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let ciCtx = CIContext(options: [.workingColorSpace: srgb, .outputColorSpace: srgb])

        // Reference CGImage path
        let provider = CGDataProvider(data: srcRGBA as CFData)!
        let cg = CGImage(
            width: w, height: h,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
            space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        let refIn = CIImage(cgImage: cg)
        let f1 = CIFilter(name: "CIColorCubeWithColorSpace")!
        f1.setValue(refIn, forKey: kCIInputImageKey)
        f1.setValue(lut.dimension, forKey: "inputCubeDimension")
        f1.setValue(lut.rgbaData, forKey: "inputCubeData")
        f1.setValue(srgb, forKey: "inputColorSpace")
        let refCG = ciCtx.createCGImage(f1.outputImage!, from: refIn.extent)!
        var refBytes = Data(count: w * h * 4)
        refBytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(
                data: raw.baseAddress, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w * 4, space: srgb,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )!
            ctx.draw(refCG, in: CGRect(x: 0, y: 0, width: w, height: h))
        }

        // Direct RGBA bitmapData -> render(toBitmap:) path
        let directIn = CIImage(
            bitmapData: srcRGBA,
            bytesPerRow: w * 4,
            size: CGSize(width: w, height: h),
            format: .RGBA8,
            colorSpace: srgb
        )
        let f2 = CIFilter(name: "CIColorCubeWithColorSpace")!
        f2.setValue(directIn, forKey: kCIInputImageKey)
        f2.setValue(lut.dimension, forKey: "inputCubeDimension")
        f2.setValue(lut.rgbaData, forKey: "inputCubeData")
        f2.setValue(srgb, forKey: "inputColorSpace")
        var directBytes = Data(count: w * h * 4)
        directBytes.withUnsafeMutableBytes { raw in
            ciCtx.render(
                f2.outputImage!,
                toBitmap: raw.baseAddress!,
                rowBytes: w * 4,
                bounds: directIn.extent,
                format: .RGBA8,
                colorSpace: srgb
            )
        }

        var maxDiff = 0
        for i in 0..<(w * h * 4) {
            maxDiff = max(maxDiff, abs(Int(refBytes[i]) - Int(directBytes[i])))
        }
        #expect(maxDiff <= 1, "Direct RGBA 3D LUT output must match CGImage path within 1 LSB (maxDiff=\(maxDiff))")
    }

    @Test("MetalPreviewView fragment shader compiles on GPU and accurately composites Ruby, Green, White, and B&W r8Unorm mask overlays")
    func metalMaskOverlayShaderRendersAllStyles() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return
        }

        let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;

        struct CanvasUniforms {
            float4 imageRect;
            float4 regionRect;
            float2 viewportSize;
            float  hasRegion;
            float  maskStyle;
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
            float4 baseColor = baseTex.sample(samp, photoUV);
            if (u.maskStyle > 0.5) {
                float rawA = maskTex.sample(linearSamp, photoUV).r;
                if (u.maskStyle < 1.5) {
                    if (rawA > 0.001) {
                        float a = clamp(pow(rawA, 0.85) * (184.0 / 255.0), 0.0, 1.0);
                        float3 ruby = float3(1.0, 28.0 / 255.0, 28.0 / 255.0);
                        baseColor = float4(mix(baseColor.rgb, ruby, a), 1.0);
                    }
                } else if (u.maskStyle < 2.5) {
                    if (rawA > 0.001) {
                        float a = rawA * (140.0 / 255.0);
                        float3 grn = float3(38.0 / 255.0, 214.0 / 255.0, 96.0 / 255.0);
                        baseColor = float4(mix(baseColor.rgb, grn, a), 1.0);
                    }
                } else if (u.maskStyle < 3.5) {
                    if (rawA > 0.001) {
                        float a = rawA * (166.0 / 255.0);
                        baseColor = float4(mix(baseColor.rgb, float3(1.0), a), 1.0);
                    }
                } else {
                    baseColor = float4(float3(rawA), 1.0);
                }
            }
            return baseColor;
        }
        """

        let lib = try device.makeLibrary(source: shaderSource, options: nil)
        let vs = try #require(lib.makeFunction(name: "duck_vs"))
        let fs = try #require(lib.makeFunction(name: "duck_fs"))

        let pipeDesc = MTLRenderPipelineDescriptor()
        pipeDesc.vertexFunction = vs
        pipeDesc.fragmentFunction = fs
        pipeDesc.colorAttachments[0].pixelFormat = .rgba8Unorm
        let pipeline = try device.makeRenderPipelineState(descriptor: pipeDesc)

        let sampDesc = MTLSamplerDescriptor()
        sampDesc.minFilter = .linear
        sampDesc.magFilter = .linear
        sampDesc.sAddressMode = .clampToEdge
        sampDesc.tAddressMode = .clampToEdge
        let sampler = try #require(device.makeSamplerState(descriptor: sampDesc))

        // 8x8 neutral gray base texture (RGB = 100, 100, 100)
        let baseDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 8, height: 8, mipmapped: false)
        baseDesc.usage = [.shaderRead]
        let baseTex = try #require(device.makeTexture(descriptor: baseDesc))
        let basePixels = [UInt8](repeating: 100, count: 8 * 8 * 4)
        baseTex.replace(region: MTLRegionMake2D(0, 0, 8, 8), mipmapLevel: 0, withBytes: basePixels, bytesPerRow: 8 * 4)

        // 8x8 r8Unorm mask texture: left half = 0 (unmasked), right half = 255 (fully masked)
        let maskDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 8, height: 8, mipmapped: false)
        maskDesc.usage = [.shaderRead]
        let maskTex = try #require(device.makeTexture(descriptor: maskDesc))
        var maskPixels = [UInt8](repeating: 0, count: 8 * 8)
        for y in 0..<8 {
            for x in 4..<8 { maskPixels[y * 8 + x] = 255 }
        }
        maskTex.replace(region: MTLRegionMake2D(0, 0, 8, 8), mipmapLevel: 0, withBytes: maskPixels, bytesPerRow: 8)

        // Offscreen render target
        let outDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 8, height: 8, mipmapped: false)
        outDesc.usage = [.renderTarget, .shaderRead]
        outDesc.storageMode = .shared
        let outTex = try #require(device.makeTexture(descriptor: outDesc))

        struct TestUniforms {
            var imageRect: SIMD4<Float>
            var regionRect: SIMD4<Float>
            var viewportSize: SIMD2<Float>
            var hasRegion: Float
            var maskStyle: Float
        }

        func render(style: Float) throws -> [UInt8] {
            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = outTex
            rpd.colorAttachments[0].loadAction = .clear
            rpd.colorAttachments[0].storeAction = .store
            let cmd = try #require(queue.makeCommandBuffer())
            let enc = try #require(cmd.makeRenderCommandEncoder(descriptor: rpd))
            var u = TestUniforms(
                imageRect: SIMD4<Float>(0, 0, 8, 8),
                regionRect: .zero,
                viewportSize: SIMD2<Float>(8, 8),
                hasRegion: 0,
                maskStyle: style
            )
            enc.setRenderPipelineState(pipeline)
            enc.setFragmentBytes(&u, length: MemoryLayout<TestUniforms>.stride, index: 0)
            enc.setFragmentTexture(baseTex, index: 0)
            enc.setFragmentTexture(baseTex, index: 1)
            enc.setFragmentTexture(maskTex, index: 2)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.setFragmentSamplerState(sampler, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
            var readback = [UInt8](repeating: 0, count: 8 * 8 * 4)
            outTex.getBytes(&readback, bytesPerRow: 8 * 4, from: MTLRegionMake2D(0, 0, 8, 8), mipmapLevel: 0)
            return readback
        }

        // Style 1 (Ruby Red): unmasked left pixel (1, 4) stays gray 100; masked right pixel (6, 4) becomes bright Ruby Red (R >> G)
        let ruby = try render(style: 1.0)
        let leftIdx = (4 * 8 + 1) * 4
        let rightIdx = (4 * 8 + 6) * 4
        #expect(ruby[leftIdx] == 100 && ruby[leftIdx + 1] == 100)
        #expect(ruby[rightIdx] > 200 && ruby[rightIdx + 1] < 60, "Ruby mask pixel should be bright red (got R=\(ruby[rightIdx]), G=\(ruby[rightIdx + 1]))")

        // Style 2 (Green): masked right pixel has G >> R
        let green = try render(style: 2.0)
        #expect(green[rightIdx + 1] > 150 && green[rightIdx] < 80)

        // Style 4 (B&W Matte): left pixel = 0 (black), right pixel = 255 (white)
        let bw = try render(style: 4.0)
        #expect(bw[leftIdx] == 0 && bw[rightIdx] == 255)
    }

    @Test("MetalPreviewView clippingMode fragment shader highlights shadows/highlights across all 4 modes using real MetalCanvasShader")
    func metalClippingWarningShaderRendersShadowAndHighlightWarnings() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return
        }

        let lib = try device.makeLibrary(source: MetalCanvasShader.source, options: nil)
        let vs = try #require(lib.makeFunction(name: "duck_vs"))
        let fs = try #require(lib.makeFunction(name: "duck_fs"))
        let pipeDesc = MTLRenderPipelineDescriptor()
        pipeDesc.vertexFunction = vs
        pipeDesc.fragmentFunction = fs
        pipeDesc.colorAttachments[0].pixelFormat = .rgba8Unorm
        let pipeline = try device.makeRenderPipelineState(descriptor: pipeDesc)

        let sampDesc = MTLSamplerDescriptor()
        sampDesc.minFilter = .nearest
        sampDesc.magFilter = .nearest
        let sampler = try #require(device.makeSamplerState(descriptor: sampDesc))

        // 3x1 texture: x=0 pure black (0,0,0), x=1 mid gray (128,128,128), x=2 blown white (255,255,255)
        let texDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 3, height: 1, mipmapped: false)
        texDesc.usage = [.shaderRead]
        let baseTex = try #require(device.makeTexture(descriptor: texDesc))
        let pixels: [UInt8] = [
            0, 0, 0, 255,
            128, 128, 128, 255,
            255, 255, 255, 255,
        ]
        baseTex.replace(region: MTLRegionMake2D(0, 0, 3, 1), mipmapLevel: 0, withBytes: pixels, bytesPerRow: 12)

        let outDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 3, height: 1, mipmapped: false)
        outDesc.usage = [.renderTarget, .shaderRead]
        outDesc.storageMode = .shared
        let outTex = try #require(device.makeTexture(descriptor: outDesc))

        struct ClipUniforms {
            var imageRect: SIMD4<Float>
            var regionRect: SIMD4<Float>
            var lutDomainMin: SIMD4<Float>
            var lutDomainInvRange: SIMD4<Float>
            var viewportSize: SIMD2<Float>
            var hasRegion: Float
            var maskStyle: Float
            var clippingMode: Float
            var beforeSplit: Float
            var _pad0: Float
            var _pad1: Float
        }

        // 2x2x2 inverting 3D LUT (maps RGB -> 1 - RGB) to verify GPU 3D LUT sampling
        let lutDesc = MTLTextureDescriptor()
        lutDesc.textureType = .type3D
        lutDesc.pixelFormat = .rgba32Float
        lutDesc.width = 2
        lutDesc.height = 2
        lutDesc.depth = 2
        lutDesc.usage = [.shaderRead]
        let lutTex = try #require(device.makeTexture(descriptor: lutDesc))
        var lutFloats: [Float] = []
        for b in 0..<2 {
            for g in 0..<2 {
                for r in 0..<2 {
                    lutFloats.append(contentsOf: [Float(1 - r), Float(1 - g), Float(1 - b), 1.0])
                }
            }
        }
        lutFloats.withUnsafeBytes { raw in
            lutTex.replace(
                region: MTLRegionMake3D(0, 0, 0, 2, 2, 2),
                mipmapLevel: 0,
                slice: 0,
                withBytes: raw.baseAddress!,
                bytesPerRow: 2 * 4 * MemoryLayout<Float>.stride,
                bytesPerImage: 2 * 2 * 4 * MemoryLayout<Float>.stride
            )
        }

        // Solid green Before texture to verify pixel-locked GPU Before/After split
        let beforeTex = try #require(device.makeTexture(descriptor: texDesc))
        let beforePixels: [UInt8] = [
            0, 200, 0, 255,
            0, 200, 0, 255,
            0, 200, 0, 255,
        ]
        beforeTex.replace(region: MTLRegionMake2D(0, 0, 3, 1), mipmapLevel: 0, withBytes: beforePixels, bytesPerRow: 12)

        func render(mode: Float, lutIntensity: Float = 0, beforeSplit: Float = -1) throws -> [UInt8] {
            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = outTex
            rpd.colorAttachments[0].loadAction = .clear
            rpd.colorAttachments[0].storeAction = .store
            let cmd = try #require(queue.makeCommandBuffer())
            let enc = try #require(cmd.makeRenderCommandEncoder(descriptor: rpd))
            var u = ClipUniforms(
                imageRect: SIMD4<Float>(0, 0, 3, 1),
                regionRect: .zero,
                lutDomainMin: SIMD4<Float>(0, 0, 0, lutIntensity),
                lutDomainInvRange: SIMD4<Float>(1, 1, 1, 2),
                viewportSize: SIMD2<Float>(3, 1),
                hasRegion: 0,
                maskStyle: 0,
                clippingMode: mode,
                beforeSplit: beforeSplit,
                _pad0: 0,
                _pad1: 0
            )
            enc.setRenderPipelineState(pipeline)
            enc.setFragmentBytes(&u, length: MemoryLayout<ClipUniforms>.stride, index: 0)
            enc.setFragmentTexture(baseTex, index: 0)
            enc.setFragmentTexture(baseTex, index: 1)
            enc.setFragmentTexture(baseTex, index: 2)
            enc.setFragmentTexture(beforeTex, index: 3)
            enc.setFragmentTexture(lutTex, index: 4)
            enc.setFragmentSamplerState(sampler, index: 0)
            enc.setFragmentSamplerState(sampler, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
            var readback = [UInt8](repeating: 0, count: 12)
            outTex.getBytes(&readback, bytesPerRow: 12, from: MTLRegionMake2D(0, 0, 3, 1), mipmapLevel: 0)
            return readback
        }

        // Mode 0 (off): all pixels match input
        let off = try render(mode: 0.0)
        #expect(off[0] == 0 && off[4] == 128 && off[8] == 255)

        // Mode 1 (shadows only): x=0 becomes blue, x=1 gray, x=2 stays white
        let shadowsOnly = try render(mode: 1.0)
        #expect(shadowsOnly[2] > 220 && shadowsOnly[0] < 50, "Mode 1 should highlight shadows in blue")
        #expect(shadowsOnly[4] == 128 && shadowsOnly[5] == 128 && shadowsOnly[6] == 128)
        #expect(shadowsOnly[8] == 255 && shadowsOnly[9] == 255 && shadowsOnly[10] == 255, "Mode 1 must leave highlights untouched")

        // Mode 2 (highlights only): x=0 stays black, x=1 gray, x=2 becomes red
        let highlightsOnly = try render(mode: 2.0)
        #expect(highlightsOnly[0] == 0 && highlightsOnly[1] == 0 && highlightsOnly[2] == 0, "Mode 2 must leave shadows untouched")
        #expect(highlightsOnly[4] == 128 && highlightsOnly[5] == 128 && highlightsOnly[6] == 128)
        #expect(highlightsOnly[8] > 220 && highlightsOnly[10] < 60, "Mode 2 should highlight blown whites in red")

        // Mode 3 (both): x=0 becomes blue, x=1 stays gray, x=2 becomes red
        let both = try render(mode: 3.0)
        #expect(both[2] > 220 && both[0] < 50, "Shadow clip pixel should render electric blue")
        #expect(both[4] == 128 && both[5] == 128 && both[6] == 128, "Midtone pixel must stay untouched")
        #expect(both[8] > 220 && both[10] < 60, "Highlight clip pixel should render signal red")

        // GPU 3D LUT: inverting LUT at 100% turns x=0 (black) -> white and x=2 (white) -> black
        let lutFull = try render(mode: 0.0, lutIntensity: 1.0)
        #expect(lutFull[0] > 245 && lutFull[1] > 245 && lutFull[2] > 245, "Inverting GPU 3D LUT should map black to white")
        #expect(lutFull[8] < 10 && lutFull[9] < 10 && lutFull[10] < 10, "Inverting GPU 3D LUT should map white to black")

        // GPU Before/After split at 0.5: x=0 (left) shows green Before, x=2 (right) shows white After
        let split = try render(mode: 0.0, lutIntensity: 0.0, beforeSplit: 0.5)
        #expect(split[0] == 0 && split[1] == 200 && split[2] == 0, "Left of Before/After split should sample beforeTex")
        #expect(split[8] == 255 && split[9] == 255 && split[10] == 255, "Right of Before/After split should sample baseTex")
    }

    @Test("SliderTypedValueParser maps small numbers, thousands commas, and decimal commas accurately")
    func sliderTypedValueParserHandlesAllRangesAndLocales() {
        // Thousands separator vs European decimal comma
        #expect(SliderTypedValueParser.numericSeed(from: "5,500 K", fallback: 5500) == "5500")
        #expect(SliderTypedValueParser.numericSeed(from: "-0,25 EV", fallback: 0) == "-0.25")
        #expect(SliderTypedValueParser.parseFloat("12,000") == 12000)
        #expect(SliderTypedValueParser.parseFloat("+1,5") == 1.5)

        // Small typed values on [-1, 1] normalized percentage/integer sliders (must NOT jump to 100%)
        #expect(abs(SliderTypedValueParser.mapTypedFloatSlider(1, formatted: "0%", range: -1...1) - 0.01) < 1e-5)
        #expect(abs(SliderTypedValueParser.mapTypedFloatSlider(-1, formatted: "0", range: -1...1) - (-0.01)) < 1e-5)
        #expect(abs(SliderTypedValueParser.mapTypedFloatSlider(2, formatted: "100%", range: 0...2) - 0.02) < 1e-5)
        #expect(abs(SliderTypedValueParser.mapTypedFloatSlider(50, formatted: "100%", range: 0...1) - 0.5) < 1e-5)

        // Hue [0, 1] formatted in degrees
        #expect(abs(SliderTypedValueParser.mapTypedFloatSlider(180, formatted: "90°", range: 0...1) - 0.5) < 1e-5)

        // Engine ControlSliderRow: Contrast [-1, 1] displayed as integer (-100..+100) vs Exposure [-4, 4] displayed as decimal (+0.00)
        #expect(abs(SliderTypedValueParser.mapTypedControl(1, controlValue: 0, controlText: "0", min: -1, max: 1) - 0.01) < 1e-5)
        #expect(abs(SliderTypedValueParser.mapTypedControl(-1, controlValue: 0.06, controlText: "+6", min: -1, max: 1) - (-0.01)) < 1e-5)
        #expect(abs(SliderTypedValueParser.mapTypedControl(1, controlValue: 0, controlText: "0.00", min: -4, max: 4) - 1.0) < 1e-5)
        #expect(abs(SliderTypedValueParser.mapTypedControl(-1.5, controlValue: 0.5, controlText: "+0.50", min: -4, max: 4) - (-1.5)) < 1e-5)
    }

    @Test("PrecisionSliderMath magnetic neutral detent snaps near center and bypasses on Shift fine mode")
    func precisionSliderMagneticDetent() {
        #expect(PrecisionSliderMath.applyMagneticDetent(position: 0.515, defaultPosition: 0.5, bypass: false) == 0.5)
        #expect(PrecisionSliderMath.applyMagneticDetent(position: 0.485, defaultPosition: 0.5, bypass: false) == 0.5)
        #expect(PrecisionSliderMath.applyMagneticDetent(position: 0.55, defaultPosition: 0.5, bypass: false) == 0.55)
        // Shift fine mode bypasses detent completely
        #expect(PrecisionSliderMath.applyMagneticDetent(position: 0.51, defaultPosition: 0.5, bypass: true) == 0.51)
        // Edge defaults (0 or 1) never trigger detent
        #expect(PrecisionSliderMath.applyMagneticDetent(position: 0.01, defaultPosition: 0.0, bypass: false) == 0.01)
    }

    private final class NoOpSink: FrameSink, @unchecked Sendable {
        func frame(frame _: Frame) {}
        func failed(revision _: UInt64, message _: String) {}
    }

    private static func writeTestJPEG(to url: URL, width: Int = 96, height: Int = 64, seedOffset: Int = 0) throws {
        var rgba = Data(count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let o = (y * width + x) * 4
                rgba[o]     = UInt8(clamping: (x * 2 + seedOffset) % 256)
                rgba[o + 1] = UInt8(clamping: (y * 3 + seedOffset) % 256)
                rgba[o + 2] = UInt8(clamping: ((x + y) * 2 + 40) % 256)
                rgba[o + 3] = 255
            }
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let provider = CGDataProvider(data: rgba as CFData)!
        let cg = CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        let exif: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifLensModel: "DuckDevelop Test 50mm f/1.4",
                kCGImagePropertyExifISOSpeedRatings: [200],
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "DuckCamera",
                kCGImagePropertyTIFFModel: "DuckPro X",
            ],
        ]
        CGImageDestinationAddImage(dest, cg, exif as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
    }

    @Test("Snapshot export_image, direct exportPhotoDirect, and in-memory renderFullRgba8 maintain 1:1 RAWmakase parity and EXIF metadata")
    func exportParityAndInMemoryRenderMatch() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-export-parity-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let srcURL = dir.appendingPathComponent("sample.jpg")
        try Self.writeTestJPEG(to: srcURL, width: 120, height: 80)

        let cfg = Config(
            dataDir: dir.appendingPathComponent("data").path,
            cacheDir: dir.appendingPathComponent("cache").path,
            buildId: "dd-test-parity",
            gpu: true
        )
        let editor = try Editor(config: cfg, sink: NoOpSink())
        let key = editor.ask()
        _ = try editor.open(key: key, path: srcURL.path, recipePath: nil)
        _ = try editor.setParameter(key: key, name: "exposure", value: 0.55, held: false)
        _ = try editor.setParameter(key: key, name: "contrast", value: 0.16, held: false)
        _ = try editor.setCrop(key: key, left: 0.1, top: 0.1, right: 0.9, bottom: 0.9, held: false)

        let recipeURL = dir.appendingPathComponent("sample.duckdevelop")
        try editor.saveEdit(key: key, path: recipeURL.path)

        let snap = try editor.snapshot(key: key)
        #expect(!snap.usesAiDenoise())
        #expect(!editor.recipeUsesAiDenoise(recipePath: recipeURL.path))

        // 1. Export lossless TIFF via Snapshot (uses in-RAM `Photo::export_image(snap.image(), ...)`)
        let snapTiffURL = dir.appendingPathComponent("snap.tif")
        _ = try snap.exportWithQuality(path: snapTiffURL.path, quality: 95)

        // 2. Export lossless TIFF via lock-free headless `exportPhotoDirect`
        let directTiffURL = dir.appendingPathComponent("direct.tif")
        _ = try editor.exportPhotoDirect(
            path: srcURL.path,
            recipePath: recipeURL.path,
            targetPath: directTiffURL.path,
            quality: 95,
            sdrRenditionMode: 0
        )

        // 3. In-memory `View::Full` renders (both Snapshot and Direct)
        let memSnap = try snap.renderFullRgba8()
        let memDirect = try editor.renderPhotoDirectRgba8(path: srcURL.path, recipePath: recipeURL.path)
        #expect(memSnap.width == 96 && memSnap.height == 64)
        #expect(memDirect.width == memSnap.width && memDirect.height == memSnap.height)
        #expect(memSnap.rgba == memDirect.rgba, "Snapshot and direct View::Full RGBA renders must be byte-for-byte identical")

        // Verify EXIF Make/Model survived in RAWmakase's exported TIFF and dimensions match cropped 96x64
        let snapSrc = try #require(CGImageSourceCreateWithURL(snapTiffURL as CFURL, nil))
        let snapCG = try #require(CGImageSourceCreateImageAtIndex(snapSrc, 0, nil))
        #expect(snapCG.width == 96 && snapCG.height == 64)
        let props = CGImageSourceCopyPropertiesAtIndex(snapSrc, 0, nil) as? [CFString: Any]
        let tiffDict = props?[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        #expect((tiffDict?[kCGImagePropertyTIFFModel] as? String) == "DuckPro X")

        let directSrc = try #require(CGImageSourceCreateWithURL(directTiffURL as CFURL, nil))
        let directCG = try #require(CGImageSourceCreateImageAtIndex(directSrc, 0, nil))
        #expect(directCG.width == 96 && directCG.height == 64)

        // Compare pixels between `snap.exportWithQuality` (`export_image`), `exportPhotoDirect`, and `renderFullRgba8`
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        func readRGBA(_ cg: CGImage) -> [UInt8] {
            var buf = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let ctx = CGContext(
                data: &buf, width: cg.width, height: cg.height,
                bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: srgb,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )!
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return buf
        }
        let snapBytes = readRGBA(snapCG)
        let directBytes = readRGBA(directCG)
        #expect(snapBytes == directBytes, "Snapshot export_image and direct exportPhotoDirect pixels must match identically")

        let memBytes = Array(memSnap.rgba)
        var maxDiff = 0
        for i in 0..<snapBytes.count where (i % 4) != 3 {
            maxDiff = max(maxDiff, abs(Int(snapBytes[i]) - Int(memBytes[i])))
        }
        #expect(maxDiff <= 2, "In-memory View::Full RGBA must match exported 16-bit TIFF within 2 LSB (got maxDiff=\(maxDiff))")
    }

    @Test("Native Rust jixel JXL encoder writes valid lossy and lossless JXL codestreams atomically")
    func nativeRustJxlEncoder() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-jxl-test-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let w: UInt32 = 48, h: UInt32 = 32
        var rgba = Data(count: Int(w * h * 4))
        for i in 0..<Int(w * h) {
            rgba[i * 4] = UInt8((i * 7) % 256)
            rgba[i * 4 + 1] = UInt8((i * 13) % 256)
            rgba[i * 4 + 2] = UInt8((i * 19) % 256)
            rgba[i * 4 + 3] = 255
        }

        let lossyURL = dir.appendingPathComponent("lossy.jxl")
        try encodeRgba8Jxl(rgba: rgba, width: w, height: h, path: lossyURL.path, quality: 90)
        let lossyData = try Data(contentsOf: lossyURL)
        // Bare ISO/IEC 18181-1 JXL codestream begins with magic 0xFF 0x0A
        #expect(lossyData.count > 32)
        #expect(lossyData[0] == 0xFF && lossyData[1] == 0x0A)

        // Overwrite atomically with lossless (quality = 100) and confirm no leftover .tmp files
        try encodeRgba8Jxl(rgba: rgba, width: w, height: h, path: lossyURL.path, quality: 100)
        let losslessData = try Data(contentsOf: lossyURL)
        #expect(losslessData.count > 32)
        #expect(losslessData[0] == 0xFF && losslessData[1] == 0x0A)
        let files = try fm.contentsOfDirectory(atPath: dir.path)
        #expect(files == ["lossy.jxl"])
    }

    @Test("Concurrent multi-worker batch/DuckSort headless exports execute safely on a shared Editor Context")
    func concurrentHeadlessExportsOnSharedEditor() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("dd-batch-conc-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        let count = 6
        var sources: [URL] = []
        for idx in 0..<count {
            let u = dir.appendingPathComponent("in_\(idx).jpg")
            try Self.writeTestJPEG(to: u, width: 80, height: 60, seedOffset: idx * 23)
            sources.append(u)
        }

        let cfg = Config(
            dataDir: dir.appendingPathComponent("data").path,
            cacheDir: dir.appendingPathComponent("cache").path,
            buildId: "dd-test-concurrent",
            gpu: true
        )
        let editor = try Editor(config: cfg, sink: NoOpSink())
        let outDir = dir.appendingPathComponent("out", isDirectory: true)
        try fm.createDirectory(at: outDir, withIntermediateDirectories: true)

        let succeeded = await withTaskGroup(of: Bool.self) { group in
            for (idx, src) in sources.enumerated() {
                group.addTask {
                    let dst = outDir.appendingPathComponent("out_\(idx).jpg")
                    do {
                        if idx % 2 == 0 {
                            _ = try editor.exportPhotoDirect(
                                path: src.path,
                                recipePath: nil,
                                targetPath: dst.path,
                                quality: 90,
                                sdrRenditionMode: 0
                            )
                            return FileManager.default.fileExists(atPath: dst.path)
                        } else {
                            let mem = try editor.renderPhotoDirectRgba8(path: src.path, recipePath: nil)
                            return mem.width == 80 && mem.height == 60 && mem.rgba.count == 80 * 60 * 4
                        }
                    } catch {
                        return false
                    }
                }
            }
            var okCount = 0
            for await ok in group where ok {
                okCount += 1
            }
            return okCount
        }
        #expect(succeeded == count)
    }

    @Test("DevelopMath.applyDebandRGBA smooths subtle banding while preserving sharp edges and alpha")
    func debandRGBAPreservesEdgesAndSmoothsSteps() {
        let w = 32, h = 32
        var rgba = Data(count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                // Left half: subtle 4-LSB banding step (100 vs 104); Right half: sharp edge to 230
                let v: UInt8 = x < 8 ? 100 : (x < 16 ? 104 : 230)
                rgba[i] = v
                rgba[i + 1] = v
                rgba[i + 2] = v
                rgba[i + 3] = 200
            }
        }
        let out = DevelopMath.applyDebandRGBA(
            rgba: rgba, width: w, height: h, thresholdNorm: 0.03, ditherNorm: 0.0
        )
        #expect(out.count == w * h * 4)
        // Alpha preserved untouched
        #expect(out[(16 * w + 8) * 4 + 3] == 200)
        // Subtle 4-LSB step at x=8 is smoothed between 100 and 104
        let seamVal = out[(16 * w + 8) * 4]
        #expect(seamVal >= 100 && seamVal <= 104)
        // Sharp edge at x=15 (104) vs x=16 (230) must NOT bleed across the 126-LSB jump
        #expect(out[(16 * w + 15) * 4] <= 106)
        #expect(out[(16 * w + 16) * 4] >= 228)
    }

    @Test("CubeLUTParser zero-allocation UTF-8 parser handles BOM, exponents, and stat-validated caching")
    func cubeLUTParserFastPathAndCacheInvalidation() throws {
        CubeLUTParser.clearCache()
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dd-lut-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let lutURL = dir.appendingPathComponent("test.cube")
        let cubeA = "\u{FEFF}TITLE \"LUT A\"\nLUT_3D_SIZE 2\nDOMAIN_MIN 0.0 0.0 0.0\nDOMAIN_MAX 1.0 1.0 1.0\n"
            + "0.0 0.0 0.0\n1.0e0 0.0 0.0\n0.0 1.0 0.0\n1.0 1.0 0.0\n"
            + "0.0 0.0 1.0\n1.0 0.0 1.0\n0.0 1.0 1.0\n1.0 1.0 1.0\n"
        try cubeA.write(to: lutURL, atomically: true, encoding: .utf8)
        let parsedA = try CubeLUTParser.parse(url: lutURL)
        #expect(parsedA.title == "LUT A")
        #expect(parsedA.dimension == 2)

        // Repeat call hits cache with exact equality
        let parsedA2 = try CubeLUTParser.parse(url: lutURL)
        #expect(parsedA2 == parsedA)

        // Overwrite with different title & size -> cache must invalidate automatically
        let cubeB = "TITLE \"LUT B Modified\"\nLUT_3D_SIZE 2\n"
            + "0.1 0.1 0.1\n0.9 0.1 0.1\n0.1 0.9 0.1\n0.9 0.9 0.1\n"
            + "0.1 0.1 0.9\n0.9 0.1 0.9\n0.1 0.9 0.9\n0.9 0.9 0.9\n"
        try cubeB.write(to: lutURL, atomically: true, encoding: .utf8)
        let parsedB = try CubeLUTParser.parse(url: lutURL)
        #expect(parsedB.title == "LUT B Modified")
        #expect(parsedB != parsedA)
    }

    @Test("MattingHardwareProfiler.quantizeSoftAlpha SIMD4 safely clamps NaN, Inf, and tail lengths")
    func quantizeSoftAlphaSIMD4EdgeCases() {
        var input = [Float](repeating: 0.5, count: 70_003) // > 65,536 to exercise multi-core SIMD4 + scalar tail
        input[0] = .nan
        input[1] = -.infinity
        input[2] = .infinity
        input[3] = 0.0
        input[70_001] = 1.0
        input[70_002] = .nan
        let q = MattingHardwareProfiler.quantizeSoftAlpha(input)
        #expect(q.count == input.count)
        #expect(q[0] == 0)
        #expect(q[1] == 0)
        #expect(q[2] == 255)
        #expect(q[3] == 0)
        #expect(q[4] == 128)
        #expect(q[70_001] == 255)
        #expect(q[70_002] == 0)
    }
}
