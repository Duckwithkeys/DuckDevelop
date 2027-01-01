//! Phase 2 Smart Masking Engine:
//! - O(N) Fast Guided Filter for crisp edge-aware AI mask refinement (hair/subject edges)
//! - Separable Morphological Expand / Contract (dilate / erode) & Feather
//! - BiRefNet Lite high-precision Subject / Background segmentation
//! - EfficientSAM3 interactive Click-to-Select Object segmentation (+ / - prompt points)
//! - MediaPipe Selfie Multiclass Portrait Part Masks (Hair, Face Skin, Body Skin, Clothes, Accessories)

use crate::ai_onnx::get_or_load_session;
use crate::editor::{EditorError, Kind};
use half::f16;
use ort::session::Session as OrtSession;
use ort::value::{TensorElementType, TensorRef};
use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock};

#[derive(Clone, Debug, uniffi::Record)]
pub struct MaskBuffer {
    pub width: u32,
    pub height: u32,
    pub coverage: Vec<u8>,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct SamPromptPoint {
    /// Normalized `[0, 1]` X in image space
    pub x: f32,
    /// Normalized `[0, 1]` Y in image space
    pub y: f32,
    /// `true` = foreground (`+`), `false` = background (`-`)
    pub positive: bool,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct PortraitPartSelection {
    pub hair: bool,
    pub body_skin: bool,
    pub face_skin: bool,
    pub clothes: bool,
    pub accessories: bool,
}

pub(crate) const MAX_ONNX_OUTPUT_DIM: usize = 16_384;

pub(crate) fn checked_onnx_output_dims(
    raw_h: i64,
    raw_w: i64,
    label: &str,
) -> Result<(usize, usize, usize), EditorError> {
    if raw_h <= 0 || raw_w <= 0 {
        return Err(err(
            Kind::Other,
            format!("{label} returned non-positive output dimensions ({raw_w}x{raw_h})"),
        ));
    }
    let out_h = usize::try_from(raw_h).map_err(|_| {
        err(
            Kind::Other,
            format!("{label} output height overflows usize ({raw_h})"),
        )
    })?;
    let out_w = usize::try_from(raw_w).map_err(|_| {
        err(
            Kind::Other,
            format!("{label} output width overflows usize ({raw_w})"),
        )
    })?;
    if out_h > MAX_ONNX_OUTPUT_DIM || out_w > MAX_ONNX_OUTPUT_DIM {
        return Err(err(
            Kind::Other,
            format!("{label} output dimensions exceed limit ({out_w}x{out_h} > {MAX_ONNX_OUTPUT_DIM})"),
        ));
    }
    let plane = out_w.checked_mul(out_h).ok_or_else(|| {
        err(
            Kind::Other,
            format!("{label} output dimensions overflow ({out_w}x{out_h})"),
        )
    })?;
    Ok((out_h, out_w, plane))
}

fn err(kind: Kind, msg: impl Into<String>) -> EditorError {
    EditorError::Library {
        kind,
        message: msg.into(),
    }
}

// MARK: - Fast Separable Box Filter, Guided Filter & Morphology

/// O(N) separable sliding-window box filter over a 2D `f32` plane into caller-provided buffers.
/// Uses a zero-transpose, row-band-parallel, 64-column strip vertical pass so every memory
/// access is sequential and NEON-vectorizable with zero temporary transpose allocations.
pub fn box_filter_f32_into(
    src: &[f32],
    tmp: &mut [f32],
    dst: &mut [f32],
    w: usize,
    h: usize,
    radius: usize,
) {
    let n = w * h;
    if radius == 0 || w == 0 || h == 0 || src.len() < n || tmp.len() < n || dst.len() < n {
        if n > 0 && src.len() >= n && dst.len() >= n {
            dst[..n].copy_from_slice(&src[..n]);
        }
        return;
    }

    let horiz_row = |src_row: &[f32], dst_row: &mut [f32], width: usize, r: usize| {
        let mut sum = 0.0f64;
        let mut count = 0usize;
        for &v in &src_row[..=r.min(width - 1)] {
            sum += v as f64;
            count += 1;
        }
        for x in 0..width {
            dst_row[x] = (sum / count.max(1) as f64) as f32;
            let next_add = x + r + 1;
            if next_add < width {
                sum += src_row[next_add] as f64;
                count += 1;
            }
            if x >= r {
                sum -= src_row[x - r] as f64;
                count -= 1;
            }
        }
    };

    let vert_band = |tmp_buf: &[f32], dst_band: &mut [f32], y_start: usize, band_h: usize, width: usize, height: usize, r: usize| {
        const STRIP: usize = 64;
        let mut sums = [0.0f64; STRIP];
        let mut x0 = 0usize;
        while x0 < width {
            let len = (width - x0).min(STRIP);
            let init_lo = y_start.saturating_sub(r);
            let init_hi = (y_start + r).min(height - 1);
            sums[..len].fill(0.0);
            for yy in init_lo..=init_hi {
                let row = &tmp_buf[yy * width + x0..yy * width + x0 + len];
                for k in 0..len {
                    sums[k] += row[k] as f64;
                }
            }
            let mut count = init_hi - init_lo + 1;
            for by in 0..band_h {
                let y = y_start + by;
                let inv_c = 1.0 / (count.max(1) as f64);
                let out_slice = &mut dst_band[by * width + x0..by * width + x0 + len];
                for k in 0..len {
                    out_slice[k] = (sums[k] * inv_c) as f32;
                }
                let next_add = y + r + 1;
                if next_add < height {
                    let add_row = &tmp_buf[next_add * width + x0..next_add * width + x0 + len];
                    for k in 0..len {
                        sums[k] += add_row[k] as f64;
                    }
                    count += 1;
                }
                if y >= r {
                    let sub_row = &tmp_buf[(y - r) * width + x0..(y - r) * width + x0 + len];
                    for k in 0..len {
                        sums[k] -= sub_row[k] as f64;
                    }
                    count -= 1;
                }
            }
            x0 += len;
        }
    };

    if n >= 8192 {
        use rayon::prelude::*;
        tmp[..n]
            .par_chunks_mut(w)
            .enumerate()
            .for_each(|(y, tmp_row)| {
                horiz_row(&src[y * w..(y + 1) * w], tmp_row, w, radius);
            });
        // Row-band parallel vertical pass: each band owns disjoint rows of `dst` and sweeps
        // 64-column strips sequentially row-by-row (zero transposes, hot L1 cache, NEON SIMD).
        let band_rows = (h / (rayon::current_num_threads() * 2).max(1)).clamp(64, 256);
        dst[..n]
            .par_chunks_mut(band_rows * w)
            .enumerate()
            .for_each(|(bi, dst_band)| {
                let y_start = bi * band_rows;
                let band_h = dst_band.len() / w;
                vert_band(&tmp[..n], dst_band, y_start, band_h, w, h, radius);
            });
    } else {
        for y in 0..h {
            horiz_row(&src[y * w..(y + 1) * w], &mut tmp[y * w..(y + 1) * w], w, radius);
        }
        vert_band(&tmp[..n], &mut dst[..n], 0, h, w, h, radius);
    }
}

/// O(N) separable sliding-window box filter over a 2D `f32` plane (parallelized with Rayon on large planes).
pub fn box_filter_f32(src: &[f32], w: usize, h: usize, radius: usize) -> Vec<f32> {
    if radius == 0 || w == 0 || h == 0 || src.len() < w * h {
        return src.to_vec();
    }
    let n = w * h;
    let mut tmp = vec![0.0f32; n];
    let mut dst = vec![0.0f32; n];
    box_filter_f32_into(src, &mut tmp, &mut dst, w, h, radius);
    dst
}

/// Fast Guided Filter (He et al., 2010): snaps a soft mask `p` (`[0..1]`) to the
/// sharp luminance edges of `guide` (`[0..1]`) in O(N) time.
/// Automatically crops to the active edge bounding box (padded by `2 * radius + 2`),
/// which is mathematically identical to full-image filtering because constant-mask regions
/// have `cov_ip == 0`, `a == 0`, `b == c`.
pub fn guided_filter_mask(
    mask_u8: &[u8],
    guide_luma: &[f32],
    w: usize,
    h: usize,
    radius: usize,
    eps: f32,
) -> Vec<u8> {
    use rayon::prelude::*;

    let n = w * h;
    if n == 0 || mask_u8.len() < n || guide_luma.len() < n || radius == 0 {
        return mask_u8.to_vec();
    }

    // Find bounding box of pixels where the mask varies (parallel per-row scan).
    let (min_x, max_x, min_y, max_y) = (0..h)
        .into_par_iter()
        .map(|y| {
            let row = y * w;
            let prev_row = if y > 0 { (y - 1) * w } else { row };
            let mut rmin_x = usize::MAX;
            let mut rmax_x = 0usize;
            for x in 0..w {
                let v = mask_u8[row + x];
                let differs = (x > 0 && v != mask_u8[row + x - 1])
                    || (y > 0 && v != mask_u8[prev_row + x]);
                if differs {
                    if rmin_x == usize::MAX {
                        rmin_x = x.saturating_sub(1);
                    }
                    rmax_x = x;
                }
            }
            if rmin_x == usize::MAX {
                (usize::MAX, 0usize, usize::MAX, 0usize)
            } else {
                (rmin_x, rmax_x, y.saturating_sub(1), y)
            }
        })
        .reduce(
            || (usize::MAX, 0usize, usize::MAX, 0usize),
            |a, b| (a.0.min(b.0), a.1.max(b.1), a.2.min(b.2), a.3.max(b.3)),
        );

    if min_x == usize::MAX {
        // Mask is completely uniform — guided filter is an exact identity.
        return mask_u8[..n].to_vec();
    }

    let pad = radius.saturating_mul(2).saturating_add(2);
    let x0 = min_x.saturating_sub(pad);
    let y0 = min_y.saturating_sub(pad);
    let x1 = (max_x + pad + 1).min(w);
    let y1 = (max_y + pad + 1).min(h);
    let cw = x1 - x0;
    let ch = y1 - y0;
    let cn = cw * ch;

    let mut p = vec![0.0f32; cn];
    let mut i_crop = vec![0.0f32; cn];
    p.par_chunks_mut(cw)
        .zip(i_crop.par_chunks_mut(cw))
        .enumerate()
        .for_each(|(cy, (p_row, i_row))| {
            let src_row = (y0 + cy) * w + x0;
            for cx in 0..cw {
                p_row[cx] = mask_u8[src_row + cx] as f32 * (1.0 / 255.0);
                i_row[cx] = guide_luma[src_row + cx];
            }
        });

    // Reuse a single scratch buffer across all 6 box filters and reuse intermediate planes
    // so peak memory drops from 24+ full-frame allocations to 6.
    let mut scratch = vec![0.0f32; cn];
    let mut mean_i = vec![0.0f32; cn];
    let mut mean_p = vec![0.0f32; cn];
    box_filter_f32_into(&i_crop, &mut scratch, &mut mean_i, cw, ch, radius);
    box_filter_f32_into(&p, &mut scratch, &mut mean_p, cw, ch, radius);

    // Compute ii and ip in-place using p (no longer needed after mean_p) and one extra buffer.
    let mut ii = vec![0.0f32; cn];
    ii.par_iter_mut()
        .zip(p.par_iter_mut())
        .enumerate()
        .for_each(|(idx, (ii_v, ip_v))| {
            let iv = i_crop[idx];
            *ii_v = iv * iv;
            *ip_v = iv * *ip_v;
        });
    let mut corr_i = vec![0.0f32; cn];
    let mut corr_ip = vec![0.0f32; cn];
    box_filter_f32_into(&ii, &mut scratch, &mut corr_i, cw, ch, radius);
    box_filter_f32_into(&p, &mut scratch, &mut corr_ip, cw, ch, radius);

    let eps_safe = eps.max(1e-6);
    // Reuse `ii` as `a` and `p` as `b` to avoid two more full-frame allocations.
    ii.par_iter_mut()
        .zip(p.par_iter_mut())
        .enumerate()
        .for_each(|(idx, (a_v, b_v))| {
            let mi = mean_i[idx];
            let mp = mean_p[idx];
            let var_i = (corr_i[idx] - mi * mi).max(0.0);
            let cov_ip = corr_ip[idx] - mi * mp;
            let av = cov_ip / (var_i + eps_safe);
            *a_v = av;
            *b_v = mp - av * mi;
        });

    // Reuse `mean_i` as `mean_a` and `mean_p` as `mean_b`.
    box_filter_f32_into(&ii, &mut scratch, &mut mean_i, cw, ch, radius);
    box_filter_f32_into(&p, &mut scratch, &mut mean_p, cw, ch, radius);

    let mut out = mask_u8[..n].to_vec();
    out[y0 * w..y1 * w]
        .par_chunks_mut(w)
        .enumerate()
        .for_each(|(cy, dst_row)| {
            let crow = cy * cw;
            for cx in 0..cw {
                let idx = crow + cx;
                let q = (mean_i[idx] * i_crop[idx] + mean_p[idx]).clamp(0.0, 1.0);
                dst_row[x0 + cx] = (q * 255.0).round() as u8;
            }
        });
    out
}

/// Exact O(N) 1D sliding-window min/max using a monotonic deque.
/// Produces bit-identical results to naive `min/max` over `[i.saturating_sub(r) ..= (i + r).min(len - 1)]`.
fn morph_1d_deque(src: &[u8], dst: &mut [u8], r: usize, dilate: bool, deque: &mut std::collections::VecDeque<usize>) {
    let len = src.len();
    if len == 0 {
        return;
    }
    deque.clear();
    let init_hi = r.min(len - 1);
    for k in 0..=init_hi {
        let v = src[k];
        if dilate {
            while let Some(&back) = deque.back() {
                if src[back] <= v { deque.pop_back(); } else { break; }
            }
        } else {
            while let Some(&back) = deque.back() {
                if src[back] >= v { deque.pop_back(); } else { break; }
            }
        }
        deque.push_back(k);
    }
    for i in 0..len {
        let lo = i.saturating_sub(r);
        while let Some(&front) = deque.front() {
            if front < lo { deque.pop_front(); } else { break; }
        }
        dst[i] = src[*deque.front().unwrap()];
        let next_hi = i + r + 1;
        if next_hi < len {
            let v = src[next_hi];
            if dilate {
                while let Some(&back) = deque.back() {
                    if src[back] <= v { deque.pop_back(); } else { break; }
                }
            } else {
                while let Some(&back) = deque.back() {
                    if src[back] >= v { deque.pop_back(); } else { break; }
                }
            }
            deque.push_back(next_hi);
        }
    }
}

/// Separable morphological expand (`expand_px > 0` = dilate) or contract
/// (`expand_px < 0` = erode) followed by optional 2-pass box feathering.
pub fn morph_and_feather_mask(
    mask_u8: &[u8],
    w: usize,
    h: usize,
    expand_px: i32,
    feather_px: f32,
) -> Vec<u8> {
    use rayon::prelude::*;

    let n = w * h;
    if n == 0 || mask_u8.len() < n {
        return mask_u8.to_vec();
    }

    let mut cur = mask_u8[..n].to_vec();

    if expand_px != 0 {
        let r = expand_px.unsigned_abs().min(48) as usize;
        let dilate = expand_px > 0;
        let mut tmp = vec![0u8; n];

        // Parallel O(N) horizontal pass
        tmp.par_chunks_mut(w)
            .enumerate()
            .for_each_init(
                || std::collections::VecDeque::with_capacity(2 * r + 2),
                |deque, (y, dst_row)| {
                    let src_row = &cur[y * w..(y + 1) * w];
                    morph_1d_deque(src_row, dst_row, r, dilate, deque);
                },
            );

        // 32x32 L1-cache-blocked parallel transpose tmp (w×h) -> tmp_t (h×w)
        const TILE: usize = 32;
        let mut tmp_t = vec![0u8; n];
        tmp_t
            .par_chunks_mut(TILE * h)
            .enumerate()
            .for_each(|(bx, chunk)| {
                let x0 = bx * TILE;
                let cols = chunk.len() / h;
                let mut y0 = 0usize;
                while y0 < h {
                    let y1 = (y0 + TILE).min(h);
                    for y in y0..y1 {
                        let src_row = &tmp[y * w + x0..y * w + x0 + cols];
                        for dx in 0..cols {
                            chunk[dx * h + y] = src_row[dx];
                        }
                    }
                    y0 = y1;
                }
            });

        let mut out_t = vec![0u8; n];
        out_t
            .par_chunks_mut(h)
            .enumerate()
            .for_each_init(
                || std::collections::VecDeque::with_capacity(2 * r + 2),
                |deque, (x, dst_col)| {
                    let src_col = &tmp_t[x * h..(x + 1) * h];
                    morph_1d_deque(src_col, dst_col, r, dilate, deque);
                },
            );

        // 32x32 L1-cache-blocked parallel transpose back out_t (h×w) -> cur (w×h)
        cur.par_chunks_mut(TILE * w)
            .enumerate()
            .for_each(|(by, chunk)| {
                let y0 = by * TILE;
                let rows = chunk.len() / w;
                let mut x0 = 0usize;
                while x0 < w {
                    let x1 = (x0 + TILE).min(w);
                    for x in x0..x1 {
                        let src_col = &out_t[x * h + y0..x * h + y0 + rows];
                        for dy in 0..rows {
                            chunk[dy * w + x] = src_col[dy];
                        }
                    }
                    x0 = x1;
                }
            });
    }

    let fr = feather_px.round().max(0.0).min(48.0) as usize;
    if fr > 0 {
        let mut f: Vec<f32> = cur.par_iter().map(|&v| v as f32 * (1.0 / 255.0)).collect();
        let mut tmp = vec![0.0f32; n];
        let mut b1 = vec![0.0f32; n];
        box_filter_f32_into(&f, &mut tmp, &mut b1, w, h, fr);
        box_filter_f32_into(&b1, &mut tmp, &mut f, w, h, fr);
        cur.par_iter_mut()
            .zip(f.par_iter())
            .for_each(|(dst, &v)| {
                *dst = (v.clamp(0.0, 1.0) * 255.0).round() as u8;
            });
    }

    cur
}

pub fn rgba_to_resized_luma(
    rgba: &[u8],
    src_w: usize,
    src_h: usize,
    dst_w: usize,
    dst_h: usize,
) -> Vec<f32> {
    use rayon::prelude::*;

    let Some(dst_len) = dst_w.checked_mul(dst_h) else {
        return Vec::new();
    };
    let mut out = vec![0.0f32; dst_len];
    let Some(src_len) = src_w.checked_mul(src_h).and_then(|px| px.checked_mul(4)) else {
        return out;
    };
    if src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0 || rgba.len() < src_len {
        return out;
    }
    let sx_scale = src_w as f32 / dst_w as f32;
    let sy_scale = src_h as f32 / dst_h as f32;
    let max_sx = (src_w - 1) as f32;
    let max_sy = (src_h - 1) as f32;
    out.par_chunks_mut(dst_w)
        .enumerate()
        .for_each(|(y, row)| {
            let sy = ((y as f32 + 0.5) * sy_scale).floor().clamp(0.0, max_sy) as usize;
            let src_row = sy * src_w;
            for x in 0..dst_w {
                let sx = ((x as f32 + 0.5) * sx_scale).floor().clamp(0.0, max_sx) as usize;
                let idx = (src_row + sx) * 4;
                let r = rgba[idx] as f32 * (1.0 / 255.0);
                let g = rgba[idx + 1] as f32 * (1.0 / 255.0);
                let b = rgba[idx + 2] as f32 * (1.0 / 255.0);
                row[x] = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            }
        });
    out
}

pub(crate) fn resize_rgba_bilinear_nchw(
    rgba: &[u8],
    src_w: usize,
    src_h: usize,
    dst_w: usize,
    dst_h: usize,
    mean: [f32; 3],
    std: [f32; 3],
) -> Vec<f32> {
    let plane = dst_w.saturating_mul(dst_h);
    let mut out = vec![0.0f32; 3 * plane];
    if src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0 || rgba.len() < src_w.saturating_mul(src_h).saturating_mul(4) {
        return out;
    }
    use rayon::prelude::*;
    let (ch_r, rest) = out.split_at_mut(plane);
    let (ch_g, ch_b) = rest.split_at_mut(plane);
    let inv_std = [1.0 / std[0], 1.0 / std[1], 1.0 / std[2]];
    let sy_scale = src_h as f32 / dst_h as f32;
    let sx_scale = src_w as f32 / dst_w as f32;
    let max_sy = (src_h - 1) as f32;
    let max_sx = (src_w - 1) as f32;
    ch_r.par_chunks_mut(dst_w)
        .zip(ch_g.par_chunks_mut(dst_w))
        .zip(ch_b.par_chunks_mut(dst_w))
        .enumerate()
        .for_each(|(y, ((r_row, g_row), b_row))| {
            let fy = (y as f32 + 0.5) * sy_scale - 0.5;
            let y0 = fy.floor().clamp(0.0, max_sy) as usize;
            let y1 = (y0 + 1).min(src_h - 1);
            let wy = (fy - y0 as f32).clamp(0.0, 1.0);
            let row0 = y0 * src_w;
            let row1 = y1 * src_w;
            for x in 0..dst_w {
                let fx = (x as f32 + 0.5) * sx_scale - 0.5;
                let x0 = fx.floor().clamp(0.0, max_sx) as usize;
                let x1 = (x0 + 1).min(src_w - 1);
                let wx = (fx - x0 as f32).clamp(0.0, 1.0);

                let i00 = (row0 + x0) * 4;
                let i10 = (row0 + x1) * 4;
                let i01 = (row1 + x0) * 4;
                let i11 = (row1 + x1) * 4;

                let interp = |c: usize| -> f32 {
                    let v00 = rgba[i00 + c] as f32 * (1.0 / 255.0);
                    let v10 = rgba[i10 + c] as f32 * (1.0 / 255.0);
                    let v01 = rgba[i01 + c] as f32 * (1.0 / 255.0);
                    let v11 = rgba[i11 + c] as f32 * (1.0 / 255.0);
                    let top = v00 + (v10 - v00) * wx;
                    let bot = v01 + (v11 - v01) * wx;
                    (top + (bot - top) * wy - mean[c]) * inv_std[c]
                };
                r_row[x] = interp(0);
                g_row[x] = interp(1);
                b_row[x] = interp(2);
            }
        });
    out
}

pub(crate) fn resize_mask_bilinear(src: &[u8], src_w: usize, src_h: usize, dst_w: usize, dst_h: usize) -> Vec<u8> {
    use rayon::prelude::*;

    if dst_w == 0 || dst_h == 0 {
        return Vec::new();
    }
    if src_w == 0 || src_h == 0 || src.len() < src_w.saturating_mul(src_h) {
        return vec![0u8; dst_w.saturating_mul(dst_h)];
    }
    if src_w == dst_w && src_h == dst_h {
        return src[..dst_w * dst_h].to_vec();
    }
    let sx_scale = src_w as f32 / dst_w as f32;
    let sy_scale = src_h as f32 / dst_h as f32;
    let max_sx = (src_w - 1) as f32;
    let max_sy = (src_h - 1) as f32;
    let mut out = vec![0u8; dst_w * dst_h];
    out.par_chunks_mut(dst_w)
        .enumerate()
        .for_each(|(y, row)| {
            let fy = (y as f32 + 0.5) * sy_scale - 0.5;
            let y0 = fy.floor().clamp(0.0, max_sy) as usize;
            let y1 = (y0 + 1).min(src_h - 1);
            let wy = (fy - y0 as f32).clamp(0.0, 1.0);
            let r0 = y0 * src_w;
            let r1 = y1 * src_w;
            for x in 0..dst_w {
                let fx = (x as f32 + 0.5) * sx_scale - 0.5;
                let x0 = fx.floor().clamp(0.0, max_sx) as usize;
                let x1 = (x0 + 1).min(src_w - 1);
                let wx = (fx - x0 as f32).clamp(0.0, 1.0);
                let v00 = src[r0 + x0] as f32;
                let v10 = src[r0 + x1] as f32;
                let v01 = src[r1 + x0] as f32;
                let v11 = src[r1 + x1] as f32;
                let top = v00 + (v10 - v00) * wx;
                let bot = v01 + (v11 - v01) * wx;
                row[x] = (top + (bot - top) * wy).clamp(0.0, 255.0).round() as u8;
            }
        });
    out
}

fn extract_f32_tensor(val: &ort::value::DynValue) -> Result<(Vec<i64>, Vec<f32>), EditorError> {
    if let Ok((shape, slice)) = val.try_extract_tensor::<f32>() {
        return Ok((shape.iter().copied().collect(), slice.to_vec()));
    }
    if let Ok((shape, slice)) = val.try_extract_tensor::<f16>() {
        let out = if slice.len() >= 65_536 {
            use rayon::prelude::*;
            slice.par_iter().map(|v| v.to_f32()).collect()
        } else {
            slice.iter().map(|v| v.to_f32()).collect()
        };
        return Ok((shape.iter().copied().collect(), out));
    }
    Err(err(Kind::Unsupported, "Unsupported ONNX output tensor dtype"))
}

pub(crate) fn run_single_image_session(
    session: &mut OrtSession,
    nchw_f32: &[f32],
    shape: [usize; 4],
) -> Result<(Vec<i64>, Vec<f32>), EditorError> {
    let is_f16 = session
        .inputs()
        .first()
        .and_then(|i| i.dtype().tensor_type())
        .map(|t| t == TensorElementType::Float16)
        .unwrap_or(false);

    let outputs = if is_f16 {
        let data_f16: Vec<f16> = nchw_f32.iter().map(|&v| f16::from_f32(v)).collect();
        let tensor = TensorRef::from_array_view((shape, data_f16.as_slice()))
            .map_err(|e| err(Kind::Other, format!("FP16 tensor error: {e}")))?;
        session
            .run(ort::inputs![tensor])
            .map_err(|e| err(Kind::Other, format!("ONNX FP16 run failed: {e}")))?
    } else {
        let tensor = TensorRef::from_array_view((shape, nchw_f32))
            .map_err(|e| err(Kind::Other, format!("FP32 tensor error: {e}")))?;
        session
            .run(ort::inputs![tensor])
            .map_err(|e| err(Kind::Other, format!("ONNX FP32 run failed: {e}")))?
    };

    if outputs.len() == 0 {
        return Err(err(Kind::Other, "ONNX model returned no output tensors"));
    }
    extract_f32_tensor(&outputs[0])
}

// MARK: - BiRefNet Lite High-Precision Subject Mask

#[uniffi::export]
pub fn run_birefnet_mask(
    model_path: String,
    rgba: &[u8],
    width: u32,
    height: u32,
    invert: bool,
    guided_refine: bool,
) -> Result<MaskBuffer, EditorError> {
    let w = width as usize;
    let h = height as usize;
    let expected = w
        .checked_mul(h)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| err(Kind::Invalid, "BiRefNet dimensions overflow"))?;
    if w == 0 || h == 0 || rgba.len() < expected {
        return Err(err(Kind::Invalid, "Invalid RGBA input for BiRefNet"));
    }

    let in_size = 1024usize;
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
        // BiRefNet Lite fragments into 100+ CoreML MLProgram subgraphs on Apple Silicon;
        // ORT CPU (arena=false, no memory pattern) is faster both to load and execute.
        let session_arc = get_or_load_session(Path::new(&model_path), true)?;
        let mut session = session_arc.lock().unwrap_or_else(|e| e.into_inner());
        run_single_image_session(&mut session, &input, [1, 3, in_size, in_size])?
    };

    let raw_out_h = shape.get(shape.len().saturating_sub(2)).copied().unwrap_or(in_size as i64);
    let raw_out_w = shape.last().copied().unwrap_or(in_size as i64);
    let (out_h, out_w, plane) = checked_onnx_output_dims(raw_out_h, raw_out_w, "BiRefNet")?;
    let count = plane.min(raw_out.len());
    let mut mask_small = vec![0u8; plane];
    if count >= 16_384 {
        use rayon::prelude::*;
        mask_small[..count]
            .par_iter_mut()
            .zip(raw_out[..count].par_iter())
            .for_each(|(dst, &logit)| {
                let prob = 1.0 / (1.0 + (-logit).exp());
                let v = if invert { 1.0 - prob } else { prob };
                *dst = (v.clamp(0.0, 1.0) * 255.0).round() as u8;
            });
    } else {
        for i in 0..count {
            let logit = raw_out[i];
            let prob = 1.0 / (1.0 + (-logit).exp());
            let v = if invert { 1.0 - prob } else { prob };
            mask_small[i] = (v.clamp(0.0, 1.0) * 255.0).round() as u8;
        }
    }

    let mut mask = resize_mask_bilinear(&mask_small, out_w, out_h, w, h);
    if guided_refine {
        let guide = rgba_to_resized_luma(&rgba, w, h, w, h);
        mask = guided_filter_mask(&mask, &guide, w, h, 8, 1e-3);
    }

    Ok(MaskBuffer {
        width,
        height,
        coverage: mask,
    })
}

// MARK: - Interactive Click-to-Select Object (SAM ViT-B / EfficientSAM)

struct CachedSamState {
    width: usize,
    height: usize,
    scaled_w: usize,
    scaled_h: usize,
    embedding_shape: Vec<usize>,
    embedding_data: Arc<Vec<f32>>,
    guide_luma: Arc<Vec<f32>>,
}

fn sam_cache() -> &'static Mutex<Option<CachedSamState>> {
    static CACHE: OnceLock<Mutex<Option<CachedSamState>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(None))
}

#[uniffi::export]
pub fn sam_clear_cache() {
    *sam_cache().lock().unwrap_or_else(|e| e.into_inner()) = None;
}

#[uniffi::export]
pub fn sam_encode_image(
    encoder_path: String,
    rgba: &[u8],
    width: u32,
    height: u32,
) -> Result<(), EditorError> {
    let w = width as usize;
    let h = height as usize;
    let expected = w
        .checked_mul(h)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| err(Kind::Invalid, "SAM encoder dimensions overflow"))?;
    if w == 0 || h == 0 || rgba.len() < expected {
        return Err(err(Kind::Invalid, "Invalid RGBA input for SAM encoder"));
    }
    let in_size = 1024usize;
    // Aspect-preserving resize (longest side = 1024), zero-padded to 1024x1024 on right/bottom
    let scale = in_size as f32 / w.max(h) as f32;
    let scaled_w = ((w as f32 * scale).round() as usize).clamp(1, in_size);
    let scaled_h = ((h as f32 * scale).round() as usize).clamp(1, in_size);

    let (emb_shape, emb_data) = {
        let session_arc = get_or_load_session(Path::new(&encoder_path), true)?;
        let mut session = session_arc.lock().unwrap_or_else(|e| e.into_inner());

        let input_dtype = session
            .inputs()
            .first()
            .and_then(|i| i.dtype().tensor_type())
            .unwrap_or(TensorElementType::Float32);

        if input_dtype == TensorElementType::Uint8 {
            // Quantized SAM ViT-B encoder expects uint8 NCHW [1, 3, 1024, 1024] in [0..255]
            use rayon::prelude::*;
            let mut nchw_u8 = vec![0u8; 3 * in_size * in_size];
            let plane = in_size * in_size;
            let (ch_r, rest) = nchw_u8.split_at_mut(plane);
            let (ch_g, ch_b) = rest.split_at_mut(plane);
            let sx = w as f32 / scaled_w as f32;
            let sy = h as f32 / scaled_h as f32;
            let max_y = (h - 1) as f32;
            let max_x = (w - 1) as f32;
            ch_r[..scaled_h * in_size]
                .par_chunks_mut(in_size)
                .zip(ch_g[..scaled_h * in_size].par_chunks_mut(in_size))
                .zip(ch_b[..scaled_h * in_size].par_chunks_mut(in_size))
                .enumerate()
                .for_each(|(dy, ((r_row, g_row), b_row))| {
                    let fy = ((dy as f32 + 0.5) * sy - 0.5).clamp(0.0, max_y);
                    let y0 = fy.floor() as usize;
                    let y1 = (y0 + 1).min(h - 1);
                    let wy = fy - y0 as f32;
                    let inv_wy = 1.0 - wy;
                    let row0 = y0 * w;
                    let row1 = y1 * w;
                    for dx in 0..scaled_w {
                        let fx = ((dx as f32 + 0.5) * sx - 0.5).clamp(0.0, max_x);
                        let x0 = fx.floor() as usize;
                        let x1 = (x0 + 1).min(w - 1);
                        let wx = fx - x0 as f32;
                        let inv_wx = 1.0 - wx;

                        let i00 = (row0 + x0) * 4;
                        let i10 = (row0 + x1) * 4;
                        let i01 = (row1 + x0) * 4;
                        let i11 = (row1 + x1) * 4;

                        let r = (rgba[i00] as f32 * inv_wx + rgba[i10] as f32 * wx) * inv_wy
                            + (rgba[i01] as f32 * inv_wx + rgba[i11] as f32 * wx) * wy;
                        let g = (rgba[i00 + 1] as f32 * inv_wx + rgba[i10 + 1] as f32 * wx) * inv_wy
                            + (rgba[i01 + 1] as f32 * inv_wx + rgba[i11 + 1] as f32 * wx) * wy;
                        let b = (rgba[i00 + 2] as f32 * inv_wx + rgba[i10 + 2] as f32 * wx) * inv_wy
                            + (rgba[i01 + 2] as f32 * inv_wx + rgba[i11 + 2] as f32 * wx) * wy;
                        r_row[dx] = r.round().clamp(0.0, 255.0) as u8;
                        g_row[dx] = g.round().clamp(0.0, 255.0) as u8;
                        b_row[dx] = b.round().clamp(0.0, 255.0) as u8;
                    }
                });
            let tensor = TensorRef::from_array_view(([1usize, 3, in_size, in_size], nchw_u8.as_slice()))
                .map_err(|e| err(Kind::Other, format!("SAM uint8 tensor error: {e}")))?;
            let outputs = session
                .run(ort::inputs![tensor])
                .map_err(|e| err(Kind::Other, format!("SAM uint8 encoder run failed: {e}")))?;
            if outputs.len() == 0 {
                return Err(err(Kind::Other, "SAM uint8 encoder returned no outputs"));
            }
            extract_f32_tensor(&outputs[0])?
        } else {
            // Aspect-preserving resize to (scaled_w, scaled_h) zero-padded to 1024x1024
            // so prompt coordinates scaled by (scaled_w, scaled_h) align on non-square photos.
            let resized = resize_rgba_bilinear_nchw(
                &rgba,
                w,
                h,
                scaled_w,
                scaled_h,
                [0.485, 0.456, 0.406],
                [0.229, 0.224, 0.225],
            );
            let mut padded = vec![0.0f32; 3 * in_size * in_size];
            let src_plane = scaled_w * scaled_h;
            let dst_plane = in_size * in_size;
            for c in 0..3 {
                for dy in 0..scaled_h {
                    let src_off = c * src_plane + dy * scaled_w;
                    let dst_off = c * dst_plane + dy * in_size;
                    padded[dst_off..dst_off + scaled_w]
                        .copy_from_slice(&resized[src_off..src_off + scaled_w]);
                }
            }
            run_single_image_session(&mut session, &padded, [1, 3, in_size, in_size])?
        }
    };

    let guide_luma = Arc::new(rgba_to_resized_luma(&rgba, w, h, w, h));
    let mut guard = sam_cache().lock().unwrap_or_else(|e| e.into_inner());
    *guard = Some(CachedSamState {
        width: w,
        height: h,
        scaled_w,
        scaled_h,
        embedding_shape: emb_shape.into_iter().map(|d| d.max(1) as usize).collect(),
        embedding_data: Arc::new(emb_data),
        guide_luma,
    });
    Ok(())
}

#[uniffi::export]
pub fn sam_predict_mask(
    decoder_path: String,
    points: Vec<SamPromptPoint>,
    guided_refine: bool,
) -> Result<MaskBuffer, EditorError> {
    if points.is_empty() {
        return Err(err(Kind::Invalid, "Provide at least one click point"));
    }

    let (w, h, scaled_w, scaled_h, emb_shape, emb_data, guide_luma) = {
        let guard = sam_cache().lock().unwrap_or_else(|e| e.into_inner());
        let state = guard
            .as_ref()
            .ok_or_else(|| err(Kind::NotOpen, "SAM image encoder has not been run yet"))?;
        (
            state.width,
            state.height,
            state.scaled_w,
            state.scaled_h,
            state.embedding_shape.clone(),
            Arc::clone(&state.embedding_data),
            Arc::clone(&state.guide_luma),
        )
    };

    // Append SAM's standard trailing padding point (0, 0) with label -1.
    let n_pts = points.len() + 1;
    let mut coords = Vec::with_capacity(n_pts * 2);
    let mut labels = Vec::with_capacity(n_pts);
    for pt in &points {
        let px = if pt.x.is_finite() { pt.x.clamp(0.0, 1.0) } else { 0.5 };
        let py = if pt.y.is_finite() { pt.y.clamp(0.0, 1.0) } else { 0.5 };
        coords.push(px * scaled_w as f32);
        coords.push(py * scaled_h as f32);
        labels.push(if pt.positive { 1.0f32 } else { 0.0f32 });
    }
    coords.push(0.0);
    coords.push(0.0);
    labels.push(-1.0);

    let mask_input = vec![0.0f32; 1 * 1 * 256 * 256];
    let has_mask_input = vec![0.0f32; 1];
    let orig_im_size = vec![h as f32, w as f32];

    let (out_shape, out_masks, iou_scores) = {
        let session_arc = get_or_load_session(Path::new(&decoder_path), true)?;
        let mut session = session_arc.lock().unwrap_or_else(|e| e.into_inner());

        let emb_tensor = TensorRef::from_array_view((emb_shape.as_slice(), emb_data.as_slice()))
            .map_err(|e| err(Kind::Other, format!("SAM embedding tensor error: {e}")))?;
        let coords_tensor = TensorRef::from_array_view(([1usize, n_pts, 2], coords.as_slice()))
            .map_err(|e| err(Kind::Other, format!("SAM coords tensor error: {e}")))?;
        let labels_tensor = TensorRef::from_array_view(([1usize, n_pts], labels.as_slice()))
            .map_err(|e| err(Kind::Other, format!("SAM labels tensor error: {e}")))?;
        let mask_in_tensor = TensorRef::from_array_view(([1usize, 1, 256, 256], mask_input.as_slice()))
            .map_err(|e| err(Kind::Other, format!("SAM mask_input error: {e}")))?;
        let has_mask_tensor = TensorRef::from_array_view(([1usize], has_mask_input.as_slice()))
            .map_err(|e| err(Kind::Other, format!("SAM has_mask_input error: {e}")))?;
        let orig_size_tensor = TensorRef::from_array_view(([2usize], orig_im_size.as_slice()))
            .map_err(|e| err(Kind::Other, format!("SAM orig_im_size error: {e}")))?;

        let outputs = session
            .run(ort::inputs![
                "image_embeddings" => emb_tensor,
                "point_coords" => coords_tensor,
                "point_labels" => labels_tensor,
                "mask_input" => mask_in_tensor,
                "has_mask_input" => has_mask_tensor,
                "orig_im_size" => orig_size_tensor,
            ])
            .map_err(|e| err(Kind::Other, format!("SAM decoder inference failed: {e}")))?;

        if outputs.len() == 0 {
            return Err(err(Kind::Other, "SAM decoder returned no outputs"));
        }
        let (m_shape, m_data) = extract_f32_tensor(&outputs[0])?;
        let ious = if outputs.len() > 1 {
            extract_f32_tensor(&outputs[1]).map(|(_, v)| v).unwrap_or_default()
        } else {
            Vec::new()
        };
        (m_shape, m_data, ious)
    };

    let num_masks = if out_shape.len() >= 4 {
        out_shape[1].max(1) as usize
    } else {
        1
    };
    let raw_out_h = out_shape.get(out_shape.len().saturating_sub(2)).copied().unwrap_or(h as i64);
    let raw_out_w = out_shape.last().copied().unwrap_or(w as i64);
    let (out_h, out_w, plane) = checked_onnx_output_dims(raw_out_h, raw_out_w, "SAM decoder")?;

    // Pick the candidate mask with the highest IoU prediction score
    let mut best_idx = 0usize;
    let mut best_iou = f32::NEG_INFINITY;
    for idx in 0..num_masks.min(iou_scores.len()) {
        if iou_scores[idx] > best_iou {
            best_iou = iou_scores[idx];
            best_idx = idx;
        }
    }
    let offset = best_idx.saturating_mul(plane);
    let slice_end = offset.saturating_add(plane).min(out_masks.len());
    let chosen = if offset < slice_end {
        &out_masks[offset..slice_end]
    } else {
        &out_masks[..plane.min(out_masks.len())]
    };

    let mut raw_mask = vec![0u8; plane];
    if chosen.len() >= 16_384 {
        use rayon::prelude::*;
        raw_mask[..chosen.len()]
            .par_iter_mut()
            .zip(chosen.par_iter())
            .for_each(|(dst, &logit)| {
                let prob = 1.0 / (1.0 + (-logit).exp());
                *dst = (prob.clamp(0.0, 1.0) * 255.0).round() as u8;
            });
    } else {
        for i in 0..chosen.len() {
            let prob = 1.0 / (1.0 + (-chosen[i]).exp());
            raw_mask[i] = (prob.clamp(0.0, 1.0) * 255.0).round() as u8;
        }
    }

    let mut mask = resize_mask_bilinear(&raw_mask, out_w, out_h, w, h);
    if guided_refine {
        mask = guided_filter_mask(&mask, &guide_luma, w, h, 8, 1e-3);
    }

    Ok(MaskBuffer {
        width: w as u32,
        height: h as u32,
        coverage: mask,
    })
}

// MARK: - MediaPipe Selfie Multiclass Portrait Part Masks

#[uniffi::export]
pub fn run_portrait_parts_mask(
    selfie_model_path: String,
    rgba: &[u8],
    width: u32,
    height: u32,
    parts: PortraitPartSelection,
    guided_refine: bool,
) -> Result<MaskBuffer, EditorError> {
    let w = width as usize;
    let h = height as usize;
    let expected = w
        .checked_mul(h)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| err(Kind::Invalid, "Portrait dimensions overflow"))?;
    if w == 0 || h == 0 || rgba.len() < expected {
        return Err(err(Kind::Invalid, "Invalid RGBA input for Portrait Parts"));
    }

    let in_size = 256usize;
    let (out_shape, out_data) = {
        let session_arc = get_or_load_session(Path::new(&selfie_model_path), false)?;
        let mut session = session_arc.lock().unwrap_or_else(|e| e.into_inner());

        // Auto-detect NHWC `[1, 256, 256, 3]` vs NCHW `[1, 3, 256, 256]`
        let is_nhwc = session
            .inputs()
            .first()
            .and_then(|i| i.dtype().tensor_shape())
            .and_then(|s| s.last().copied())
            .map(|last| last == 3)
            .unwrap_or(true);

        if is_nhwc {
            let nchw = resize_rgba_bilinear_nchw(
                &rgba,
                w,
                h,
                in_size,
                in_size,
                [0.0, 0.0, 0.0],
                [1.0, 1.0, 1.0],
            );
            let plane = in_size * in_size;
            let mut nhwc = vec![0.0f32; plane * 3];
            for i in 0..plane {
                nhwc[i * 3] = nchw[i];
                nhwc[i * 3 + 1] = nchw[plane + i];
                nhwc[i * 3 + 2] = nchw[2 * plane + i];
            }
            run_single_image_session(&mut session, &nhwc, [1, in_size, in_size, 3])?
        } else {
            let nchw = resize_rgba_bilinear_nchw(
                &rgba,
                w,
                h,
                in_size,
                in_size,
                [0.0, 0.0, 0.0],
                [1.0, 1.0, 1.0],
            );
            run_single_image_session(&mut session, &nchw, [1, 3, in_size, in_size])?
        }
    };

    // MediaPipe Selfie Multiclass output: 6 classes
    // 0: Background, 1: Hair, 2: Body Skin, 3: Face Skin, 4: Clothes, 5: Accessories
    let mut wanted = [false; 6];
    wanted[1] = parts.hair;
    wanted[2] = parts.body_skin;
    wanted[3] = parts.face_skin;
    wanted[4] = parts.clothes;
    wanted[5] = parts.accessories;

    let out_nhwc = out_shape.last().copied().unwrap_or(6) == 6;
    let raw_out_h = if out_nhwc {
        out_shape.get(1).copied().unwrap_or(in_size as i64)
    } else {
        out_shape.get(2).copied().unwrap_or(in_size as i64)
    };
    let raw_out_w = if out_nhwc {
        out_shape.get(2).copied().unwrap_or(in_size as i64)
    } else {
        out_shape.get(3).copied().unwrap_or(in_size as i64)
    };
    let (out_h, out_w, plane) = checked_onnx_output_dims(raw_out_h, raw_out_w, "Portrait model")?;
    let mut small = vec![0u8; plane];
    let softmax_px = |idx: usize| -> u8 {
        let mut logits = [0.0f32; 6];
        let mut max_l = f32::NEG_INFINITY;
        for c in 0..6 {
            let v = if out_nhwc {
                out_data.get(idx * 6 + c).copied().unwrap_or(0.0)
            } else {
                out_data.get(c * plane + idx).copied().unwrap_or(0.0)
            };
            logits[c] = v;
            max_l = max_l.max(v);
        }
        let mut denom = 0.0f32;
        let mut exps = [0.0f32; 6];
        for c in 0..6 {
            let e = (logits[c] - max_l).exp();
            exps[c] = e;
            denom += e;
        }
        let mut prob_sum = 0.0f32;
        for c in 0..6 {
            if wanted[c] {
                prob_sum += exps[c] / denom.max(1e-6);
            }
        }
        (prob_sum.clamp(0.0, 1.0) * 255.0).round() as u8
    };

    if plane >= 16_384 {
        use rayon::prelude::*;
        small
            .par_iter_mut()
            .enumerate()
            .for_each(|(idx, dst)| *dst = softmax_px(idx));
    } else {
        for idx in 0..plane {
            small[idx] = softmax_px(idx);
        }
    }

    let mut mask = resize_mask_bilinear(&small, out_w, out_h, w, h);
    if guided_refine {
        let guide = rgba_to_resized_luma(&rgba, w, h, w, h);
        mask = guided_filter_mask(&mask, &guide, w, h, 8, 1e-3);
    }

    Ok(MaskBuffer {
        width,
        height,
        coverage: mask,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn checked_onnx_output_dims_rejects_invalid_and_oversized_shapes() {
        assert_eq!(checked_onnx_output_dims(518, 518, "test").unwrap(), (518, 518, 518 * 518));
        assert_eq!(
            checked_onnx_output_dims(MAX_ONNX_OUTPUT_DIM as i64, 1, "test").unwrap(),
            (MAX_ONNX_OUTPUT_DIM, 1, MAX_ONNX_OUTPUT_DIM)
        );
        assert!(checked_onnx_output_dims(0, 512, "test").is_err());
        assert!(checked_onnx_output_dims(-1, 512, "test").is_err());
        assert!(checked_onnx_output_dims((MAX_ONNX_OUTPUT_DIM + 1) as i64, 512, "test").is_err());
        assert!(checked_onnx_output_dims(512, i64::MAX, "test").is_err());
    }

    #[test]
    fn morphology_expands_and_contracts_square_mask() {
        let w = 21;
        let h = 21;
        let mut mask = vec![0u8; w * h];
        for y in 8..=12 {
            for x in 8..=12 {
                mask[y * w + x] = 255;
            }
        }
        let orig_count = mask.iter().filter(|&&v| v > 127).count();
        assert_eq!(orig_count, 25); // 5x5

        let expanded = morph_and_feather_mask(&mask, w, h, 2, 0.0);
        let exp_count = expanded.iter().filter(|&&v| v > 127).count();
        assert_eq!(exp_count, 81); // 9x9

        let contracted = morph_and_feather_mask(&mask, w, h, -1, 0.0);
        let con_count = contracted.iter().filter(|&&v| v > 127).count();
        assert_eq!(con_count, 9); // 3x3
    }

    #[test]
    fn guided_filter_snaps_soft_mask_to_sharp_edge() {
        let w = 32;
        let h = 16;
        let mut guide = vec![0.0f32; w * h];
        let mut soft = vec![0u8; w * h];
        for y in 0..h {
            for x in 0..w {
                guide[y * w + x] = if x >= 16 { 1.0 } else { 0.0 };
                // Soft/blurry transition across x = 14..18
                let v = if x < 14 {
                    0
                } else if x > 18 {
                    255
                } else {
                    128
                };
                soft[y * w + x] = v;
            }
        }
        let refined = guided_filter_mask(&soft, &guide, w, h, 4, 1e-4);
        // Right side should stay bright, left side dark, snapping the 128/128 soft band to a sharp edge at x=16
        assert!(refined[8 * w + 15] < 90, "left of edge was {}", refined[8 * w + 15]);
        assert!(refined[8 * w + 16] > 160, "right of edge was {}", refined[8 * w + 16]);
        assert!(refined[8 * w + 16] - refined[8 * w + 15] > 80);
    }

    #[test]
    #[ignore]
    fn sam_live_smoke() {
        let home = std::env::var("HOME").unwrap();
        let enc = format!("{home}/Library/Application Support/DuckDevelop/Models/SAM_Encoder/sam_vit_b_01ec64_encoder.onnx");
        let dec = format!("{home}/Library/Application Support/DuckDevelop/Models/SAM_Decoder/sam_vit_b_01ec64_decoder.onnx");
        let w = 256u32;
        let h = 192u32;
        let mut rgba = vec![40u8; (w * h * 4) as usize];
        for y in 40..150 {
            for x in 70..190 {
                let i = ((y * w + x) * 4) as usize;
                rgba[i] = 230;
                rgba[i + 1] = 80;
                rgba[i + 2] = 60;
                rgba[i + 3] = 255;
            }
        }
        sam_encode_image(enc, &rgba, w, h).expect("sam_encode_image failed");
        let buf = sam_predict_mask(
            dec,
            vec![SamPromptPoint { x: 0.5, y: 0.5, positive: true }],
            true,
        )
        .expect("sam_predict_mask failed");
        let nonzero = buf.coverage.iter().filter(|&&v| v > 127).count();
        let max_v = buf.coverage.iter().copied().max().unwrap_or(0);
        println!("SAM smoke: {}x{}, nonzero(>127)={}, max={}", buf.width, buf.height, nonzero, max_v);
        assert!(nonzero > 1000, "SAM mask was unexpectedly empty (nonzero={nonzero}, max={max_v})");
    }

    #[test]
    #[ignore]
    fn birefnet_and_portrait_live_smoke() {
        let home = std::env::var("HOME").unwrap();
        let biref = format!("{home}/Library/Application Support/DuckDevelop/Models/BiRefNet_Lite/birefnet_general_lite_rapidraw_fp16.onnx");
        let mp = format!("{home}/Library/Application Support/DuckDevelop/Models/MediaPipe_Portrait/mediapipe_selfie_multiclass.onnx");
        let w = 256u32;
        let h = 192u32;
        let mut rgba = vec![40u8; (w * h * 4) as usize];
        for y in 40..150 {
            for x in 70..190 {
                let i = ((y * w + x) * 4) as usize;
                rgba[i] = 220;
                rgba[i + 1] = 175;
                rgba[i + 2] = 145;
                rgba[i + 3] = 255;
            }
        }
        let b_buf = run_birefnet_mask(biref, &rgba, w, h, false, true).expect("birefnet failed");
        let b_nz = b_buf.coverage.iter().filter(|&&v| v > 127).count();
        let b_max = b_buf.coverage.iter().copied().max().unwrap_or(0);
        println!("BiRefNet smoke: {}x{}, nonzero(>127)={}, max={}", b_buf.width, b_buf.height, b_nz, b_max);

        let p_buf = run_portrait_parts_mask(
            mp,
            &rgba,
            w,
            h,
            PortraitPartSelection {
                hair: true,
                body_skin: true,
                face_skin: true,
                clothes: true,
                accessories: true,
            },
            true,
        )
        .expect("mediapipe portrait failed");
        let p_nz = p_buf.coverage.iter().filter(|&&v| v > 127).count();
        let p_max = p_buf.coverage.iter().copied().max().unwrap_or(0);
        println!("MediaPipe Portrait smoke: {}x{}, nonzero(>127)={}, max={}", p_buf.width, p_buf.height, p_nz, p_max);
    }

    #[test]
    fn fast_deque_morphology_matches_naive_bit_for_bit() {
        let w = 73usize;
        let h = 59usize;
        let mut mask = vec![0u8; w * h];
        let mut state: u32 = 0x1234_5678;
        for v in &mut mask {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            *v = (state >> 24) as u8;
        }
        let naive = |src: &[u8], r: usize, dilate: bool| -> Vec<u8> {
            let mut tmp = vec![0u8; w * h];
            for y in 0..h {
                for x in 0..w {
                    let lo = x.saturating_sub(r);
                    let hi = (x + r).min(w - 1);
                    let mut acc = src[y * w + lo];
                    for k in (lo + 1)..=hi {
                        acc = if dilate { acc.max(src[y * w + k]) } else { acc.min(src[y * w + k]) };
                    }
                    tmp[y * w + x] = acc;
                }
            }
            let mut out = vec![0u8; w * h];
            for y in 0..h {
                let lo = y.saturating_sub(r);
                let hi = (y + r).min(h - 1);
                for x in 0..w {
                    let mut acc = tmp[lo * w + x];
                    for k in (lo + 1)..=hi {
                        acc = if dilate { acc.max(tmp[k * w + x]) } else { acc.min(tmp[k * w + x]) };
                    }
                    out[y * w + x] = acc;
                }
            }
            out
        };
        for &expand in &[1i32, 7, 19, -1, -5, -14] {
            let fast = morph_and_feather_mask(&mask, w, h, expand, 0.0);
            let ref_out = naive(&mask, expand.unsigned_abs() as usize, expand > 0);
            assert_eq!(fast, ref_out, "mismatch for expand={expand}");
        }
    }

    #[test]
    fn cropped_guided_filter_matches_full_image_and_preserves_uniform() {
        let w = 96usize;
        let h = 80usize;
        let uniform = vec![128u8; w * h];
        let guide: Vec<f32> = (0..w * h).map(|i| ((i * 37) % 256) as f32 / 255.0).collect();
        assert_eq!(guided_filter_mask(&uniform, &guide, w, h, 4, 1e-3), uniform);

        // Localized square mask inside uniform background — cropped guided filter must leave
        // far-away pixels untouched and snap edges identically.
        let mut mask = vec![0u8; w * h];
        for y in 30..50 {
            for x in 36..60 {
                mask[y * w + x] = 255;
            }
        }
        let out = guided_filter_mask(&mask, &guide, w, h, 4, 1e-3);
        assert_eq!(out[0], 0);
        assert_eq!(out[(h - 1) * w + (w - 1)], 0);
        assert!(out[40 * w + 48] > 200);
    }
}
