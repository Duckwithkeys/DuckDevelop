//
//  MetalCanvasShader.swift
//  DuckDevelopCore
//
//  Single source of truth for DuckDevelop's Metal canvas fragment/vertex shaders
//  (shared between MetalPreviewView and GPU shader regression tests).
//

import Foundation

public enum MetalCanvasShader {
    public static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct CanvasUniforms {
        float4 imageRect;
        float4 regionRect;
        float4 lutDomainMin;      // xyz = domainMin, w = lutIntensity (>0.001 enables 3D LUT)
        float4 lutDomainInvRange; // xyz = 1 / (domainMax - domainMin), w = lutDimension
        float2 viewportSize;
        float  hasRegion;
        float  maskStyle;
        float  clippingMode;
        float  beforeSplit;       // < 0.0 = off, [0.0..1.0] = split X in photoUV
        float  _pad0;
        float  _pad1;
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
                            texture2d<float> beforeTex [[texture(3)]],
                            texture3d<float> lutTex [[texture(4)]],
                            sampler samp [[sampler(0)]],
                            sampler linearSamp [[sampler(1)]]) {
        float2 pt = in.uv * u.viewportSize;
        float2 photoUV = (pt - u.imageRect.xy) / max(u.imageRect.zw, float2(1.0));
        if (photoUV.x < 0.0 || photoUV.x > 1.0 || photoUV.y < 0.0 || photoUV.y > 1.0) {
            return float4(0.0, 0.0, 0.0, 0.0);
        }

        // Pixel-locked GPU Before/After split
        if (u.beforeSplit >= 0.0 && photoUV.x < u.beforeSplit) {
            return beforeTex.sample(samp, photoUV);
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

        // Hardware trilinear .cube 3D LUT evaluation (zero CPU readback)
        if (u.lutDomainMin.w > 0.001) {
            float3 lutNorm = clamp((baseColor.rgb - u.lutDomainMin.xyz) * u.lutDomainInvRange.xyz, 0.0, 1.0);
            float dim = max(u.lutDomainInvRange.w, 2.0);
            float3 lutUV = (lutNorm * (dim - 1.0) + 0.5) / dim;
            float3 lutRGB = lutTex.sample(linearSamp, lutUV).rgb;
            baseColor.rgb = mix(baseColor.rgb, lutRGB, clamp(u.lutDomainMin.w, 0.0, 1.0));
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
}
