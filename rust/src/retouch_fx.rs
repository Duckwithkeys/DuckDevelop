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
    if w == 0 || h == 0 || rgba.len() < w * h * 4 {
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

    // 1. Rasterize combined soft brush weight mask + average texture preservation
    let mut mask = vec![0.0f32; n];
    let mut tex_preserve_sum = 0.0f32;
    let mut active_strokes = 0usize;

    for stroke in &strokes {
        let n_pts = stroke.points_xy.len() / 2;
        if n_pts == 0 || stroke.strength <= 0.001 {
            continue;
        }
        active_strokes += 1;
        tex_preserve_sum += stroke.texture_preserve.clamp(0.0, 1.0);
        let rad = (stroke.radius.clamp(0.004, 0.25) * min_dim).max(2.0);
        let rad_sq = rad * rad;
        let strength = stroke.strength.clamp(0.0, 1.0);

        for p in 0..n_pts {
            let cx = stroke.points_xy[p * 2] * w as f32;
            let cy = stroke.points_xy[p * 2 + 1] * h as f32;
            let min_x = (cx - rad).floor().max(0.0) as usize;
            let max_x = (cx + rad).ceil().min((w - 1) as f32) as usize;
            let min_y = (cy - rad).floor().max(0.0) as usize;
            let max_y = (cy + rad).ceil().min((h - 1) as f32) as usize;

            for y in min_y..=max_y {
                let dy = y as f32 - cy;
                let row = y * w;
                for x in min_x..=max_x {
                    let dx = x as f32 - cx;
                    let d2 = dx * dx + dy * dy;
                    if d2 >= rad_sq {
                        continue;
                    }
                    let t = 1.0 - (d2 / rad_sq).sqrt();
                    let w_dab = t * t * (3.0 - 2.0 * t) * strength;
                    if w_dab > mask[row + x] {
                        mask[row + x] = w_dab;
                    }
                }
            }
        }
    }

    if active_strokes == 0 {
        return Ok(ProcessedRgbaImage {
            width,
            height,
            rgba,
        });
    }

    let tex_preserve = (tex_preserve_sum / active_strokes as f32).clamp(0.0, 1.0);

    // 2. Frequency Separation:
    //    - Fine radius (~0.3% of min_dim) separates high-frequency pores from mid/low tones.
    //    - Broad radius (~1.8% of min_dim) smooths blotchy low-frequency skin tone cleanly.
    let fine_r = ((min_dim * 0.003).round() as usize).clamp(2, 8);
    let broad_r = ((min_dim * 0.018).round() as usize).clamp(6, 36);

    let mut out = rgba[..n * 4].to_vec();
    for c in 0..3 {
        let mut ch = vec![0.0f32; n];
        for i in 0..n {
            ch[i] = rgba[i * 4 + c] as f32 / 255.0;
        }
        // Two-pass box filter approximates Gaussian cleanly in O(N)
        let fine_blur = box_filter_f32(&box_filter_f32(&ch, w, h, fine_r), w, h, fine_r);
        let broad_blur = box_filter_f32(&box_filter_f32(&ch, w, h, broad_r), w, h, broad_r);

        for i in 0..n {
            let m = mask[i];
            if m <= 0.001 {
                continue;
            }
            let orig = ch[i];
            let high_freq = orig - fine_blur[i];
            // Edge-aware guard: protect strong color/brightness edges (eyes, lips, hair)
            // while letting mid-contrast skin blemishes & uneven tone smooth cleanly.
            let edge_diff = (orig - broad_blur[i]).abs();
            let edge_guard = (-edge_diff * edge_diff * 22.0).exp();
            let eff_m = m * edge_guard;

            let smoothed = broad_blur[i] + high_freq * (0.15 + 0.85 * tex_preserve);
            let blended = orig * (1.0 - eff_m) + smoothed * eff_m;
            out[i * 4 + c] = (blended.clamp(0.0, 1.0) * 255.0).round() as u8;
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
