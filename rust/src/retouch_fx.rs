//! Phase 4 Creative Retouching Engine — clean-room original Rust implementation.
//!
//! - **Skin Retouch (`apply_skin_retouch_strokes`):** Frequency-separation skin smoothing
//!   that evens blotchy low-frequency tone inside painted brush strokes while preserving
//!   natural high-frequency pore/hair texture.

use crate::ai_onnx::ProcessedRgbaImage;
use crate::editor::{EditorError, Kind};
use crate::smart_masks::box_filter_f32;

fn err(kind: Kind, msg: impl Into<String>) -> EditorError {
    EditorError::Library {
        kind,
        message: msg.into(),
    }
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct SkinRetouchStrokeFfi {
    /// Brush radius as fraction of image `min(width, height)` (`0.005..0.2`)
    pub radius: f32,
    /// Smoothing strength (`0.0..1.0`)
    pub strength: f32,
    /// High-frequency texture preservation (`0.0..1.0`, higher preserves more pores)
    pub texture_preserve: f32,
    /// Flattened normalized `[x0, y0, x1, y1, ...]` points in `[0, 1]²`
    pub points_xy: Vec<f32>,
}

/// Applies Frequency-Separation Skin Retouching inside painted brush strokes:
/// smooths low-frequency blotchy tone while preserving natural high-frequency pore texture.
#[uniffi::export]
pub fn apply_skin_retouch_strokes(
    rgba: Vec<u8>,
    width: u32,
    height: u32,
    strokes: Vec<SkinRetouchStrokeFfi>,
) -> Result<ProcessedRgbaImage, EditorError> {
    let w = width as usize;
    let h = height as usize;
    let expected = w
        .checked_mul(h)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| err(Kind::Invalid, "Skin Retouch dimensions overflow"))?;
    if w == 0 || h == 0 || rgba.len() < expected {
        return Err(err(Kind::Invalid, "Invalid RGBA dimensions for Skin Retouch"));
    }
    if strokes.is_empty() {
        return Ok(ProcessedRgbaImage {
            width,
            height,
            rgba,
        });
    }

    let n = w * h;
    let min_dim = w.min(h) as f32;

    // 1. Precompute tight stroke bounding box before allocating any mask buffer
    //    (avoids allocating a 96-240 MB full-frame f32 mask for small local portrait strokes).
    let mut tex_preserve_sum = 0.0f32;
    let mut active_strokes = 0usize;
    let mut bbox_min_x = w;
    let mut bbox_min_y = h;
    let mut bbox_max_x = 0usize;
    let mut bbox_max_y = 0usize;

    for stroke in &strokes {
        let n_pts = stroke.points_xy.len() / 2;
        if n_pts == 0 || !stroke.strength.is_finite() || stroke.strength <= 0.001 {
            continue;
        }
        let rad_frac = if stroke.radius.is_finite() { stroke.radius } else { 0.03 };
        let tex_p = if stroke.texture_preserve.is_finite() { stroke.texture_preserve } else { 0.5 };
        active_strokes += 1;
        tex_preserve_sum += tex_p.clamp(0.0, 1.0);
        let rad = (rad_frac.clamp(0.004, 0.25) * min_dim).max(2.0);
        for p in 0..n_pts {
            let px_n = stroke.points_xy[p * 2];
            let py_n = stroke.points_xy[p * 2 + 1];
            if !px_n.is_finite() || !py_n.is_finite() {
                continue;
            }
            let cx = px_n * w as f32;
            let cy = py_n * h as f32;
            let min_x = (cx - rad).floor().max(0.0).min((w - 1) as f32) as usize;
            let max_x = (cx + rad).ceil().max(0.0).min((w - 1) as f32) as usize;
            let min_y = (cy - rad).floor().max(0.0).min((h - 1) as f32) as usize;
            let max_y = (cy + rad).ceil().max(0.0).min((h - 1) as f32) as usize;
            if min_x <= max_x && min_y <= max_y {
                bbox_min_x = bbox_min_x.min(min_x);
                bbox_min_y = bbox_min_y.min(min_y);
                bbox_max_x = bbox_max_x.max(max_x);
                bbox_max_y = bbox_max_y.max(max_y);
            }
        }
    }

    if active_strokes == 0 || bbox_min_x > bbox_max_x || bbox_min_y > bbox_max_y {
        return Ok(ProcessedRgbaImage {
            width,
            height,
            rgba,
        });
    }

    let active_w = bbox_max_x - bbox_min_x + 1;
    let active_h = bbox_max_y - bbox_min_y + 1;
    let mut mask = vec![0.0f32; active_w * active_h];

    for stroke in &strokes {
        let n_pts = stroke.points_xy.len() / 2;
        if n_pts == 0 || !stroke.strength.is_finite() || stroke.strength <= 0.001 {
            continue;
        }
        let rad_frac = if stroke.radius.is_finite() { stroke.radius } else { 0.03 };
        let rad = (rad_frac.clamp(0.004, 0.25) * min_dim).max(2.0);
        let rad_sq = rad * rad;
        let strength = stroke.strength.clamp(0.0, 1.0);

        for p in 0..n_pts {
            let px_n = stroke.points_xy[p * 2];
            let py_n = stroke.points_xy[p * 2 + 1];
            if !px_n.is_finite() || !py_n.is_finite() {
                continue;
            }
            let cx = px_n * w as f32;
            let cy = py_n * h as f32;
            let min_x = (cx - rad).floor().max(0.0).min((w - 1) as f32) as usize;
            let max_x = (cx + rad).ceil().max(0.0).min((w - 1) as f32) as usize;
            let min_y = (cy - rad).floor().max(0.0).min((h - 1) as f32) as usize;
            let max_y = (cy + rad).ceil().max(0.0).min((h - 1) as f32) as usize;
            if min_x > max_x || min_y > max_y {
                continue;
            }
            for y in min_y..=max_y {
                let dy = y as f32 - cy;
                let m_row = (y - bbox_min_y) * active_w;
                for x in min_x..=max_x {
                    let dx = x as f32 - cx;
                    let d2 = dx * dx + dy * dy;
                    if d2 >= rad_sq {
                        continue;
                    }
                    let t = 1.0 - (d2 / rad_sq).sqrt();
                    let w_dab = t * t * (3.0 - 2.0 * t) * strength;
                    let slot = &mut mask[m_row + (x - bbox_min_x)];
                    if w_dab > *slot {
                        *slot = w_dab;
                    }
                }
            }
        }
    }

    let tex_preserve = (tex_preserve_sum / active_strokes as f32).clamp(0.0, 1.0);

    // 2. Frequency Separation restricted to padded stroke bounding box (2 * broad_r margin)
    let fine_r = ((min_dim * 0.003).round() as usize).clamp(2, 8);
    let broad_r = ((min_dim * 0.018).round() as usize).clamp(6, 36);
    let pad = broad_r * 2;
    let rx0 = bbox_min_x.saturating_sub(pad);
    let ry0 = bbox_min_y.saturating_sub(pad);
    let rx1 = (bbox_max_x + pad).min(w - 1);
    let ry1 = (bbox_max_y + pad).min(h - 1);
    let rw = rx1 - rx0 + 1;
    let rh = ry1 - ry0 + 1;

    use rayon::prelude::*;
    let channel_patches: Vec<Vec<u8>> = (0..3usize)
        .into_par_iter()
        .map(|c| {
            let mut ch = vec![0.0f32; rw * rh];
            for ly in 0..rh {
                let sy = ry0 + ly;
                let dst_row = ly * rw;
                for lx in 0..rw {
                    let sx = rx0 + lx;
                    ch[dst_row + lx] = rgba[(sy * w + sx) * 4 + c] as f32 / 255.0;
                }
            }
            let fine_blur = box_filter_f32(&box_filter_f32(&ch, rw, rh, fine_r), rw, rh, fine_r);
            let broad_blur = box_filter_f32(&box_filter_f32(&ch, rw, rh, broad_r), rw, rh, broad_r);

            let mut patch = vec![0u8; active_w * active_h];
            for sy in bbox_min_y..=bbox_max_y {
                let ly = sy - ry0;
                let local_row = ly * rw;
                let full_row = sy * w;
                let patch_row = (sy - bbox_min_y) * active_w;
                for sx in bbox_min_x..=bbox_max_x {
                    let px = sx - bbox_min_x;
                    let m = mask[patch_row + px];
                    if m <= 0.001 {
                        patch[patch_row + px] = rgba[(full_row + sx) * 4 + c];
                        continue;
                    }
                    let li = local_row + (sx - rx0);
                    let orig = ch[li];
                    let high_freq = orig - fine_blur[li];
                    let edge_diff = (orig - broad_blur[li]).abs();
                    let edge_guard = (-edge_diff * edge_diff * 22.0).exp();
                    let eff_m = m * edge_guard;

                    let smoothed = broad_blur[li] + high_freq * (0.15 + 0.85 * tex_preserve);
                    let blended = orig * (1.0 - eff_m) + smoothed * eff_m;
                    patch[patch_row + px] = (blended.clamp(0.0, 1.0) * 255.0).round() as u8;
                }
            }
            patch
        })
        .collect();

    // Mutate owned `rgba` in-place instead of cloning the full image buffer (~96-240 MB saved).
    let mut out = rgba;
    out.truncate(n * 4);
    for sy in bbox_min_y..=bbox_max_y {
        let full_row = sy * w;
        let patch_row = (sy - bbox_min_y) * active_w;
        for sx in bbox_min_x..=bbox_max_x {
            let px = sx - bbox_min_x;
            let o = (full_row + sx) * 4;
            out[o] = channel_patches[0][patch_row + px];
            out[o + 1] = channel_patches[1][patch_row + px];
            out[o + 2] = channel_patches[2][patch_row + px];
        }
    }

    Ok(ProcessedRgbaImage {
        width,
        height,
        rgba: out,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn skin_retouch_smooths_blotches_inside_stroke_and_leaves_outside_untouched() {
        let w = 64u32;
        let h = 64u32;
        let mut rgba = vec![0u8; (w * h * 4) as usize];
        for y in 0..h as usize {
            for x in 0..w as usize {
                let i = (y * w as usize + x) * 4;
                // Subtle skin blotchiness (150 vs 180)
                let v = if (x / 4 + y / 4) % 2 == 0 { 150u8 } else { 180u8 };
                rgba[i] = v;
                rgba[i + 1] = v;
                rgba[i + 2] = v;
                rgba[i + 3] = 255;
            }
        }
        let strokes = vec![SkinRetouchStrokeFfi {
            radius: 0.25,
            strength: 1.0,
            texture_preserve: 0.2,
            points_xy: vec![0.5, 0.5],
        }];
        let out = apply_skin_retouch_strokes(rgba.clone(), w, h, strokes).unwrap();
        // Outside stroke (corner 2, 2) must remain identical
        assert_eq!(out.rgba[(2 * 64 + 2) * 4], rgba[(2 * 64 + 2) * 4]);
        // Inside stroke (32, 32) variance toward 165 should decrease
        let orig_diff = (rgba[(32 * 64 + 32) * 4] as i32 - 165).abs();
        let new_diff = (out.rgba[(32 * 64 + 32) * 4] as i32 - 165).abs();
        assert!(
            new_diff < orig_diff,
            "expected blotch smoothed: orig_diff={orig_diff}, new_diff={new_diff}"
        );
    }
}
