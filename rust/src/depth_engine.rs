//! Phase 3 Depth Engine — clean-room original Rust implementation.
//!
//! - **Depth Anything V2 Small (ONNX FP16/FP32, Apache-2.0)** relative depth estimation
//!   with O(N) Fast Guided Filter edge snapping.
//! - **Depth Range Mask** (`build_depth_range_mask`) for native RAWmakase `BitmapMask`.
//! - **Lens Blur (Depth of Field)** with golden-angle Vogel disc bokeh, foreground
//!   occlusion protection, and specular highlight boost.
//! - **3D Relight** using depth-derived surface normals and a movable 3D point light.
//! - **Atmospheric Fog** using exponential Beer-Lambert distance haze + height falloff.

use crate::ai_onnx::get_or_load_session;
use crate::editor::{EditorError, Kind};
use crate::smart_masks::{
    checked_onnx_output_dims, guided_filter_mask, resize_mask_bilinear, resize_rgba_bilinear_nchw,
    rgba_to_resized_luma, run_single_image_session, MaskBuffer,
};
use std::borrow::Cow;
use std::path::Path;

fn err(kind: Kind, msg: impl Into<String>) -> EditorError {
    EditorError::Library {
        kind,
        message: msg.into(),
    }
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct DepthMapBuffer {
    pub width: u32,
    pub height: u32,
    /// Normalized depth `[0..255]` where `255` = nearest (foreground) and `0` = farthest (background).
    pub depth: Vec<u8>,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct DepthEffectsParams {
    // Lens Blur (Depth of Field)
    pub blur_enabled: bool,
    /// `0.0` (far) .. `1.0` (near)
    pub focal_depth: f32,
    /// Depth-of-field band around `focal_depth` that stays sharp (`0.0..0.5`)
    pub focal_range: f32,
    /// Maximum bokeh disc radius in pixels at 1000px reference edge (`0.0..32.0`)
    pub blur_radius: f32,
    /// Specular highlight bokeh boost (`0.0..1.0`)
    pub bokeh_boost: f32,

    // 3D Relight
    pub relight_enabled: bool,
    /// Normalized 2D light position (`0.0..1.0`)
    pub light_x: f32,
    pub light_y: f32,
    /// Light depth elevation (`0.1..1.5`, higher = closer to camera)
    pub light_z: f32,
    /// Light intensity (`-1.0..2.0`)
    pub relight_intensity: f32,
    /// Falloff radius (`0.1..1.5`)
    pub relight_radius: f32,
    /// Warmth (`-1.0` cool blue .. `+1.0` warm golden)
    pub relight_warmth: f32,
    /// Ambient shadow lift (`-0.5..0.5`)
    pub relight_ambient: f32,

    // Atmospheric Fog
    pub fog_enabled: bool,
    /// Fog density (`0.0..1.0`)
    pub fog_density: f32,
    /// Distance threshold (`0.0..1.0`) where fog begins (0 = right at camera, 1 = only farthest horizon)
    pub fog_start: f32,
    /// Vertical height falloff (`0.0` uniform .. `1.0` hugs lower ground)
    pub fog_height_falloff: f32,
    /// Haze tint RGB (`0.0..1.0`)
    pub fog_tint_r: f32,
    pub fog_tint_g: f32,
    pub fog_tint_b: f32,
}

/// Runs **Depth Anything V2 Small** (`518×518`) on `rgba` and returns an edge-snapped
/// `[0..255]` depth map (`255 = near`, `0 = far`) at `(width, height)`.
#[uniffi::export]
pub fn estimate_depth_map(
    model_path: String,
    rgba: &[u8],
    width: u32,
    height: u32,
) -> Result<DepthMapBuffer, EditorError> {
    let w = width as usize;
    let h = height as usize;
    let expected = w
        .checked_mul(h)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| err(Kind::Invalid, "Depth input dimensions overflow"))?;
    if w == 0 || h == 0 || rgba.len() < expected {
        return Err(err(Kind::Invalid, "Invalid RGBA input for Depth Anything V2"));
    }

    let in_size = 518usize;
    let input = resize_rgba_bilinear_nchw(
        &rgba,
        w,
        h,
        in_size,
        in_size,
        [0.485, 0.456, 0.406],
        [0.229, 0.224, 0.225],
    );

    let (shape, raw_out) = {
        let session_arc = get_or_load_session(Path::new(&model_path), false)?;
        let mut session = session_arc.lock().unwrap_or_else(|e| e.into_inner());
        run_single_image_session(&mut session, &input, [1, 3, in_size, in_size])?
    };

    let raw_out_h = shape
        .get(shape.len().saturating_sub(2))
        .copied()
        .unwrap_or(in_size as i64);
    let raw_out_w = shape.last().copied().unwrap_or(in_size as i64);
    let (out_h, out_w, plane) = checked_onnx_output_dims(raw_out_h, raw_out_w, "Depth model")?;
    let n = plane.min(raw_out.len());
    if n == 0 {
        return Err(err(Kind::Other, "Depth model returned empty output"));
    }

    // Robust 1st..99th percentile normalization using O(N) quickselect instead of O(N log N) sort.
    let mut vals: Vec<f32> = raw_out[..n].iter().copied().filter(|v| v.is_finite()).collect();
    if vals.is_empty() {
        return Err(err(Kind::Other, "Depth model returned non-finite output"));
    }
    let lo_idx = ((vals.len() as f32) * 0.01) as usize;
    let hi_idx = (((vals.len() - 1) as f32) * 0.99) as usize;
    let cmp = |a: &f32, b: &f32| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal);
    let lo = *vals.select_nth_unstable_by(lo_idx, cmp).1;
    let hi = *vals.select_nth_unstable_by(hi_idx, cmp).1;
    let span = (hi - lo).max(1e-5);

    let mut depth_small = vec![0u8; plane];
    for i in 0..n {
        let v = ((raw_out[i] - lo) / span).clamp(0.0, 1.0);
        depth_small[i] = (v * 255.0).round() as u8;
    }

    // Cap Guided Filter refinement resolution at 2048px max edge so 45-61 MP full-res exports
    // don't waste 50M-pixel box filters on a 518x518 depth map (`apply_depth_effects` upsamples smoothly).
    let max_depth_edge = 2048usize;
    let (out_dw, out_dh) = if w.max(h) > max_depth_edge {
        let scale = max_depth_edge as f64 / (w.max(h) as f64);
        (
            ((w as f64 * scale).round() as usize).max(1),
            ((h as f64 * scale).round() as usize).max(1),
        )
    } else {
        (w, h)
    };

    let resized = resize_mask_bilinear(&depth_small, out_w, out_h, out_dw, out_dh);
    let guide = rgba_to_resized_luma(&rgba, w, h, out_dw, out_dh);
    let refined = guided_filter_mask(&resized, &guide, out_dw, out_dh, 6, 1e-3);

    Ok(DepthMapBuffer {
        width: out_dw as u32,
        height: out_dh as u32,
        depth: refined,
    })
}

/// Builds a smooth `[0..255]` depth-band mask (`far_bound..near_bound`, where `0 = far`, `1 = near`)
/// ready to register as a native RAWmakase `BitmapMask`.
#[uniffi::export]
pub fn build_depth_range_mask(
    depth: &[u8],
    width: u32,
    height: u32,
    far_bound: f32,
    near_bound: f32,
    feather: f32,
    invert: bool,
) -> Result<MaskBuffer, EditorError> {
    let w = width as usize;
    let h = height as usize;
    let total = w
        .checked_mul(h)
        .ok_or_else(|| err(Kind::Invalid, "Depth range mask dimensions overflow"))?;
    if w == 0 || h == 0 {
        return Err(err(
            Kind::Invalid,
            "Depth range mask dimensions must be non-zero",
        ));
    }
    let n = total.min(depth.len());
    let far = crate::editor::clamp_finite(far_bound, 0.0, 1.0, 0.0);
    let near = crate::editor::clamp_finite(near_bound, 0.0, 1.0, 1.0);
    let lo = far.min(near);
    let hi = far.max(near);
    let f = crate::editor::clamp_finite(feather, 0.005, 0.5, 0.05);

    let mut coverage = vec![0u8; total];
    use rayon::prelude::*;
    coverage[..n]
        .par_iter_mut()
        .zip(depth[..n].par_iter())
        .for_each(|(dst, &raw)| {
            let d = raw as f32 * (1.0 / 255.0);
            let alpha = if d >= lo && d <= hi {
                1.0
            } else if d < lo {
                let t = ((d - (lo - f)) / f).clamp(0.0, 1.0);
                t * t * (3.0 - 2.0 * t)
            } else {
                let t = (((hi + f) - d) / f).clamp(0.0, 1.0);
                t * t * (3.0 - 2.0 * t)
            };
            let out = if invert { 1.0 - alpha } else { alpha };
            *dst = (out.clamp(0.0, 1.0) * 255.0).round() as u8;
        });

    Ok(MaskBuffer {
        width,
        height,
        coverage,
    })
}

/// Applies Lens Blur, 3D Relight, and Atmospheric Fog in a single fast pipeline pass.
/// Automatically resizes `depth` to `(width, height)` so the same cached depth map
/// powers both live interactive preview and full-resolution export.
#[uniffi::export]
pub fn apply_depth_effects(
    rgba: &mut [u8],
    depth: &[u8],
    width: u32,
    height: u32,
    depth_width: u32,
    depth_height: u32,
    params: DepthEffectsParams,
) -> Result<(), EditorError> {
    let w = width as usize;
    let h = height as usize;
    let dw = depth_width as usize;
    let dh = depth_height as usize;
    let len = w
        .checked_mul(h)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| err(Kind::Invalid, "Depth effects image dimensions overflow"))?;
    let dlen = dw
        .checked_mul(dh)
        .ok_or_else(|| err(Kind::Invalid, "Depth buffer dimensions overflow"))?;
    if w == 0 || h == 0 || rgba.len() < len || dw == 0 || dh == 0 || depth.len() < dlen {
        return Err(err(Kind::Invalid, "Invalid image or depth buffer dimensions"));
    }

    if !params.blur_enabled && !params.relight_enabled && !params.fog_enabled {
        return Ok(());
    }

    let depth_full: Cow<'_, [u8]> = if dw == w && dh == h {
        Cow::Borrowed(&depth[..w * h])
    } else {
        Cow::Owned(resize_mask_bilinear(depth, dw, dh, w, h))
    };

    let work = &mut rgba[..len];

    // 1. Optical Depth-of-Field Lens Blur (Golden-Angle Vogel Disc Bokeh)
    if params.blur_enabled && params.blur_radius > 0.25 {
        let blurred = run_lens_blur(work, &depth_full, w, h, &params);
        work.copy_from_slice(&blurred);
    }

    // 2. 3D Relight (Depth-Derived Surface Normals + Point Light)
    if params.relight_enabled
        && (params.relight_intensity.abs() > 0.005 || params.relight_ambient.abs() > 0.005)
    {
        apply_3d_relight_in_place(work, &depth_full, w, h, &params);
    }

    // 3. Atmospheric Fog (Exponential Beer-Lambert Haze + Height Falloff)
    if params.fog_enabled && params.fog_density > 0.005 {
        apply_atmospheric_fog_in_place(work, &depth_full, w, h, &params);
    }

    Ok(())
}

fn run_lens_blur(
    src: &[u8],
    depth: &[u8],
    w: usize,
    h: usize,
    params: &DepthEffectsParams,
) -> Vec<u8> {
    let focal = params.focal_depth.clamp(0.0, 1.0);
    let band = params.focal_range.clamp(0.02, 0.5);
    // Scale blur radius proportionally to image resolution (referenced to 1000px long edge)
    let res_scale = (w.max(h) as f32) / 1000.0;
    let max_rad = (params.blur_radius.clamp(0.0, 40.0) * res_scale).clamp(1.0, 64.0);
    let bokeh_boost = params.bokeh_boost.clamp(0.0, 1.0);

    // Precompute 24 golden-angle Vogel spiral offsets on the unit disc
    const SAMPLES: usize = 24;
    const GOLDEN_ANGLE: f32 = 2.399_963_2;
    let mut offsets = [(0.0f32, 0.0f32); SAMPLES];
    for i in 0..SAMPLES {
        let r = ((i as f32 + 0.5) / SAMPLES as f32).sqrt();
        let theta = i as f32 * GOLDEN_ANGLE;
        offsets[i] = (r * theta.cos(), r * theta.sin());
    }

    // Precompute 256-entry CoC LUT so the 24-tap inner loop avoids per-sample divisions/clamps.
    let inv_band_span = 1.0 / (1.0 - band).max(0.05);
    let mut coc_lut = [0.0f32; 256];
    for (i, slot) in coc_lut.iter_mut().enumerate() {
        let d = i as f32 * (1.0 / 255.0);
        *slot = (((d - focal).abs() - band) * inv_band_span).clamp(0.0, 1.0);
    }

    let mut out = vec![255u8; w * h * 4];
    let wm1 = (w - 1) as i32;
    let hm1 = (h - 1) as i32;

    use rayon::prelude::*;
    out.par_chunks_mut(w * 4).enumerate().for_each(|(y, out_row)| {
        let row = y * w;
        let yf = y as f32;
        for x in 0..w {
            let idx = row + x;
            let center_d_u8 = depth[idx];
            let coc = coc_lut[center_d_u8 as usize];
            let ro = x * 4;
            let c4 = idx * 4;

            if coc < 0.015 {
                out_row[ro..ro + 4].copy_from_slice(&src[c4..c4 + 4]);
                continue;
            }

            let radius = coc * max_rad;
            let xf = x as f32;
            let guard_d_thresh = center_d_u8.saturating_add(20); // ~0.08 * 255
            let guard_coc_thresh = coc * 0.5;
            let mut r_acc = src[c4] as f32;
            let mut g_acc = src[c4 + 1] as f32;
            let mut b_acc = src[c4 + 2] as f32;
            let mut w_acc = 1.0f32;

            for &(ox, oy) in &offsets {
                let sx = ((xf + ox * radius) as i32).clamp(0, wm1) as usize;
                let sy = ((yf + oy * radius) as i32).clamp(0, hm1) as usize;
                let sidx = sy * w + sx;
                let sample_d_u8 = depth[sidx];

                // Foreground occlusion guard: if sample is much closer & sharper than center, reject bleed
                let mut weight = if sample_d_u8 > guard_d_thresh
                    && coc_lut[sample_d_u8 as usize] < guard_coc_thresh
                {
                    0.08
                } else {
                    1.0
                };

                let s4 = sidx * 4;
                let sr = src[s4] as f32;
                let sg = src[s4 + 1] as f32;
                let sb = src[s4 + 2] as f32;

                if bokeh_boost > 0.01 {
                    let luma = (0.2126 * sr + 0.7152 * sg + 0.0722 * sb) * (1.0 / 255.0);
                    if luma > 0.72 {
                        weight *= 1.0 + bokeh_boost * 4.5 * (luma - 0.72);
                    }
                }

                r_acc += sr * weight;
                g_acc += sg * weight;
                b_acc += sb * weight;
                w_acc += weight;
            }

            let inv_w = 1.0 / w_acc.max(1e-5);
            out_row[ro] = (r_acc * inv_w).clamp(0.0, 255.0).round() as u8;
            out_row[ro + 1] = (g_acc * inv_w).clamp(0.0, 255.0).round() as u8;
            out_row[ro + 2] = (b_acc * inv_w).clamp(0.0, 255.0).round() as u8;
            out_row[ro + 3] = src[c4 + 3];
        }
    });

    out
}

fn apply_3d_relight_in_place(
    rgba: &mut [u8],
    depth: &[u8],
    w: usize,
    h: usize,
    params: &DepthEffectsParams,
) {
    let lx = params.light_x.clamp(0.0, 1.0);
    let ly = params.light_y.clamp(0.0, 1.0);
    let lz = params.light_z.clamp(0.05, 2.0);
    let intensity = params.relight_intensity.clamp(-1.0, 2.5);
    let rad = params.relight_radius.clamp(0.08, 2.0);
    let rad_sq = rad * rad;
    let warmth = params.relight_warmth.clamp(-1.0, 1.0);
    let ambient = params.relight_ambient.clamp(-0.5, 0.5);

    // Warm golden tint for +warmth, cool cyan/blue for -warmth
    let tint_r = 1.0 + warmth * 0.28;
    let tint_g = 1.0 + warmth * 0.06;
    let tint_b = 1.0 - warmth * 0.28;

    let inv_w = 1.0 / (w.max(1) as f32);
    let inv_h = 1.0 / (h.max(1) as f32);
    let aspect = (w as f32) / (h.max(1) as f32);

    use rayon::prelude::*;
    rgba[..w * h * 4].par_chunks_mut(w * 4).enumerate().for_each(|(y, row_rgba)| {
        let ym = y.saturating_sub(1);
        let yp = (y + 1).min(h - 1);
        let py = (y as f32 + 0.5) * inv_h;
        for x in 0..w {
            let xm = x.saturating_sub(1);
            let xp = (x + 1).min(w - 1);
            let px = (x as f32 + 0.5) * inv_w;

            let idx = y * w + x;
            let d = depth[idx] as f32 / 255.0;

            // Smooth surface normal from depth finite differences
            let dx = (depth[y * w + xp] as f32 - depth[y * w + xm] as f32) / 255.0;
            let dy = (depth[yp * w + x] as f32 - depth[ym * w + x] as f32) / 255.0;
            let nx = -dx * 2.2;
            let ny = -dy * 2.2;
            let nz = 0.45f32;
            let nlen = (nx * nx + ny * ny + nz * nz).sqrt().max(1e-5);
            let (nx, ny, nz) = (nx / nlen, ny / nlen, nz / nlen);

            // 3D vector from pixel to light source
            let vx = (lx - px) * aspect;
            let vy = ly - py;
            let vz = lz - d;
            let dist_sq = vx * vx + vy * vy + vz * vz;
            let dist = dist_sq.sqrt().max(1e-4);

            let ndotl = ((nx * vx + ny * vy + nz * vz) / dist).clamp(0.0, 1.0);
            let atten = (-dist_sq / (2.0 * rad_sq)).exp();
            let light_factor = intensity * atten * (0.35 + 0.65 * ndotl);

            let o = x * 4;
            let r = row_rgba[o] as f32 / 255.0;
            let g = row_rgba[o + 1] as f32 / 255.0;
            let b = row_rgba[o + 2] as f32 / 255.0;

            let gain_r = (1.0 + ambient + light_factor * tint_r).max(0.0);
            let gain_g = (1.0 + ambient + light_factor * tint_g).max(0.0);
            let gain_b = (1.0 + ambient + light_factor * tint_b).max(0.0);

            row_rgba[o] = ((r * gain_r).clamp(0.0, 1.0) * 255.0).round() as u8;
            row_rgba[o + 1] = ((g * gain_g).clamp(0.0, 1.0) * 255.0).round() as u8;
            row_rgba[o + 2] = ((b * gain_b).clamp(0.0, 1.0) * 255.0).round() as u8;
        }
    });
}

fn apply_atmospheric_fog_in_place(
    rgba: &mut [u8],
    depth: &[u8],
    w: usize,
    h: usize,
    params: &DepthEffectsParams,
) {
    let density = params.fog_density.clamp(0.0, 1.0);
    let start = params.fog_start.clamp(0.0, 0.98);
    let height_falloff = params.fog_height_falloff.clamp(0.0, 1.0);
    let fr = params.fog_tint_r.clamp(0.0, 1.0);
    let fg = params.fog_tint_g.clamp(0.0, 1.0);
    let fb = params.fog_tint_b.clamp(0.0, 1.0);
    let inv_h = 1.0 / (h.max(1) as f32);

    use rayon::prelude::*;
    rgba[..w * h * 4].par_chunks_mut(w * 4).enumerate().for_each(|(y, row_rgba)| {
        // y_norm = 0 at top of frame (sky), 1 at bottom of frame (ground)
        let y_norm = (y as f32 + 0.5) * inv_h;
        let height_weight = 1.0 - height_falloff * (1.0 - y_norm);
        let row = y * w;
        for x in 0..w {
            let idx = row + x;
            // Distance from camera: 0 = near (foreground), 1 = far (background)
            let dist = 1.0 - (depth[idx] as f32 / 255.0);
            let eff_dist = ((dist - start) / (1.0 - start).max(0.02)).clamp(0.0, 1.0);
            let fog = (1.0 - (-density * 3.2 * eff_dist * height_weight).exp()).clamp(0.0, 0.95);
            if fog <= 0.001 {
                continue;
            }
            let o = x * 4;
            let r = row_rgba[o] as f32 / 255.0;
            let g = row_rgba[o + 1] as f32 / 255.0;
            let b = row_rgba[o + 2] as f32 / 255.0;
            row_rgba[o] = ((r * (1.0 - fog) + fr * fog).clamp(0.0, 1.0) * 255.0).round() as u8;
            row_rgba[o + 1] = ((g * (1.0 - fog) + fg * fog).clamp(0.0, 1.0) * 255.0).round() as u8;
            row_rgba[o + 2] = ((b * (1.0 - fog) + fb * fog).clamp(0.0, 1.0) * 255.0).round() as u8;
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn neutral_params() -> DepthEffectsParams {
        DepthEffectsParams {
            blur_enabled: false,
            focal_depth: 0.8,
            focal_range: 0.1,
            blur_radius: 0.0,
            bokeh_boost: 0.0,
            relight_enabled: false,
            light_x: 0.5,
            light_y: 0.5,
            light_z: 0.9,
            relight_intensity: 0.0,
            relight_radius: 0.5,
            relight_warmth: 0.0,
            relight_ambient: 0.0,
            fog_enabled: false,
            fog_density: 0.0,
            fog_start: 0.1,
            fog_height_falloff: 0.0,
            fog_tint_r: 0.88,
            fog_tint_g: 0.91,
            fog_tint_b: 0.96,
        }
    }

    #[test]
    fn depth_range_mask_selects_band_and_inverts() {
        let w = 10u32;
        let h = 1u32;
        let depth: Vec<u8> = (0..10).map(|i| (i * 28).min(255) as u8).collect();
        let mask = build_depth_range_mask(&depth, w, h, 0.4, 0.8, 0.05, false).unwrap();
        assert!(mask.coverage[0] < 10);
        assert!(mask.coverage[5] > 240);
        assert!(mask.coverage[9] < 20);

        let inv = build_depth_range_mask(&depth, w, h, 0.4, 0.8, 0.05, true).unwrap();
        assert!(inv.coverage[0] > 240);
        assert!(inv.coverage[5] < 15);

        assert!(build_depth_range_mask(&[], 0, 10, 0.2, 0.8, 0.05, false).is_err());
    }

    #[test]
    fn lens_blur_preserves_focal_plane_and_blurs_background() {
        let w = 40u32;
        let h = 20u32;
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        let mut depth = vec![0u8; (w * h) as usize];
        for y in 0..h as usize {
            for x in 0..w as usize {
                let idx = y * w as usize + x;
                // Checkerboard texture
                let v = if (x + y) % 2 == 0 { 240u8 } else { 20u8 };
                rgba[idx * 4] = v;
                rgba[idx * 4 + 1] = v;
                rgba[idx * 4 + 2] = v;
                rgba[idx * 4 + 3] = 255;
                // Left half is near (in focus), right half is far (out of focus)
                depth[idx] = if x < 20 { 220 } else { 20 };
            }
        }
        let mut p = neutral_params();
        p.blur_enabled = true;
        p.focal_depth = 220.0 / 255.0;
        p.focal_range = 0.1;
        p.blur_radius = 12.0;
        let mut out = rgba.clone();
        apply_depth_effects(&mut out, &depth, w, h, w, h, p).unwrap();
        // In-focus pixel on left stays sharp
        assert_eq!(out[(10 * 40 + 5) * 4], rgba[(10 * 40 + 5) * 4]);
        // Out-of-focus checkerboard on right averages toward mid-grey
        let bg_px = out[(10 * 40 + 32) * 4];
        assert!(bg_px > 70 && bg_px < 190, "expected blurred mid-grey, got {bg_px}");
    }

    #[test]
    fn relight_brightens_surface_under_light() {
        let w = 20u32;
        let h = 20u32;
        let mut rgba = vec![100u8; (w * h * 4) as usize];
        for i in 0..(w * h) as usize {
            rgba[i * 4 + 3] = 255;
        }
        let depth = vec![180u8; (w * h) as usize];
        let mut p = neutral_params();
        p.relight_enabled = true;
        p.light_x = 0.5;
        p.light_y = 0.5;
        p.light_z = 0.9;
        p.relight_intensity = 1.0;
        p.relight_radius = 0.4;
        apply_depth_effects(&mut rgba, &depth, w, h, w, h, p).unwrap();
        let center_r = rgba[(10 * 20 + 10) * 4];
        let corner_r = rgba[0];
        assert!(center_r > corner_r + 20, "center={center_r}, corner={corner_r}");
    }

    #[test]
    fn atmospheric_fog_increases_haze_with_distance() {
        let w = 20u32;
        let h = 10u32;
        let mut rgba = vec![30u8; (w * h * 4) as usize];
        let mut depth = vec![0u8; (w * h) as usize];
        for y in 0..h as usize {
            for x in 0..w as usize {
                let idx = y * w as usize + x;
                rgba[idx * 4 + 3] = 255;
                // Left is near (255), right is far (0)
                depth[idx] = if x < 10 { 250 } else { 5 };
            }
        }
        let mut p = neutral_params();
        p.fog_enabled = true;
        p.fog_density = 0.8;
        p.fog_start = 0.1;
        apply_depth_effects(&mut rgba, &depth, w, h, w, h, p).unwrap();
        let near_px = rgba[(5 * 20 + 3) * 4];
        let far_px = rgba[(5 * 20 + 16) * 4];
        assert!(near_px < 45, "near should stay clear, got {near_px}");
        assert!(far_px > 160, "far should be heavily fogged, got {far_px}");
    }
}
