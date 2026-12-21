//
//  MetalPreviewView.swift
//  DuckDevelop
//
//  Hardware-accelerated MTKView preview canvas backed by a single reused MTLTexture.
//  Eliminates per-frame CGImage / NSImage churn and reduces WindowServer backing-store pressure.
//

import AppKit
import Metal
import MetalKit
import SwiftUI

struct PreviewPixelBuffer: @unchecked Sendable {
    let width: Int
    let height: Int
    let rgba: Data
    let revision: UInt64
}

struct MetalPreviewView: NSViewRepresentable {
    let buffer: PreviewPixelBuffer
    let nearestNeighbor: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = context.coordinator.device
        view.framebufferOnly = true
        view.enableSetNeedsDisplay = true
        view.isPaused = true
        view.colorPixelFormat = .bgra8Unorm
        view.clearColor = MTLClearColor(red: 0.145, green: 0.145, blue: 0.152, alpha: 1.0)
        view.layer?.isOpaque = true
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ nsView: MTKView, context: Context) {
        let coord = context.coordinator
        coord.nearestNeighbor = nearestNeighbor
        if coord.lastRevision != buffer.revision {
            coord.upload(buffer: buffer)
            coord.lastRevision = buffer.revision
            nsView.setNeedsDisplay(nsView.bounds)
        } else {
            nsView.setNeedsDisplay(nsView.bounds)
        }
    }

    final class Coordinator: NSObject, MTKViewDelegate {
        let device: MTLDevice?
        private let commandQueue: MTLCommandQueue?
        private var pipeline: MTLRenderPipelineState?
        private var linearSampler: MTLSamplerState?
        private var nearestSampler: MTLSamplerState?
        private var texture: MTLTexture?
        private var texWidth = 0
        private var texHeight = 0

        var lastRevision: UInt64 = .max
        var nearestNeighbor = false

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
            let source = """
            #include <metal_stdlib>
            using namespace metal;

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
                                    texture2d<float> tex [[texture(0)]],
                                    sampler samp [[sampler(0)]]) {
                return tex.sample(samp, in.uv);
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
        }

        func upload(buffer: PreviewPixelBuffer) {
            guard let device, buffer.width > 0, buffer.height > 0,
                  buffer.rgba.count >= buffer.width * buffer.height * 4 else { return }

            if texture == nil || texWidth != buffer.width || texHeight != buffer.height {
                let desc = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .rgba8Unorm,
                    width: buffer.width,
                    height: buffer.height,
                    mipmapped: false
                )
                desc.usage = [.shaderRead]
                texture = device.makeTexture(descriptor: desc)
                texWidth = buffer.width
                texHeight = buffer.height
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

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let pipeline,
                  let queue = commandQueue,
                  let tex = texture,
                  let rpd = view.currentRenderPassDescriptor,
                  let drawable = view.currentDrawable,
                  let cmd = queue.makeCommandBuffer(),
                  let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { return }

            enc.setRenderPipelineState(pipeline)
            enc.setFragmentTexture(tex, index: 0)
            enc.setFragmentSamplerState(nearestNeighbor ? nearestSampler : linearSampler, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            enc.endEncoding()
            cmd.present(drawable)
            cmd.commit()
        }
    }
}
