//! Generic tiled RGB-to-RGB ONNX inference runner backed by RAWmakase's
//! lazily loaded ONNX Runtime (`rawmakase_inference::runtime`).
//!
//! Powers DuckDevelop's Phase 1 image-to-image models:
//! - 2× SPAN Super Resolution (`scale = 2`)
//! - NIND UTNet JPEG/HEIF AI Denoise (`scale = 1`)
//! - FFTformer Shake Reduction / Deblur (`scale = 1`)
//!
//! Features:
//! - Automatic FP32 and FP16 tensor handling
//! - Seamless linear-feathered overlap blending (zero tile seams)
//! - Process-wide cached sessions per model path
//! - Instant cancellation between tiles via `cancel_onnx_job()`

use crate::ai_models;
use crate::editor::{EditorError, Kind};
use half::f16;
use ort::ep;
use ort::session::Session as OrtSession;
use ort::session::builder::GraphOptimizationLevel;
use ort::value::{TensorElementType, TensorRef};
use rawmakase_inference::runtime::{self, Provider};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

#[derive(Clone, Debug, uniffi::Record)]
pub struct ProcessedRgbaImage {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

static CANCEL_GEN: AtomicU64 = AtomicU64::new(0);
const MAX_CACHED_SESSIONS: usize = 6;
const MAX_SESSIONS_PER_MODEL: usize = 2;

type SessionKey = (PathBuf, bool); // (model_path, cpu_only)

pub(crate) fn session_cache() -> &'static Mutex<HashMap<SessionKey, Vec<Arc<Mutex<OrtSession>>>>> {
    static CACHE: OnceLock<Mutex<HashMap<SessionKey, Vec<Arc<Mutex<OrtSession>>>>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

#[uniffi::export]
pub fn cancel_onnx_job() {
    CANCEL_GEN.fetch_add(1, Ordering::SeqCst);
}

#[uniffi::export]
pub fn onnx_runtime_available() -> bool {
    ai_models::runtime_available()
}

fn err(kind: Kind, msg: impl Into<String>) -> EditorError {
    EditorError::Library {
        kind,
        message: msg.into(),
    }
}

fn build_cpu_session(
    env: &ort::environment::Environment,
    path: &Path,
    threads: usize,
) -> Result<OrtSession, EditorError> {
    let mut builder = OrtSession::builder(env)
        .map_err(|e| err(Kind::Other, format!("ORT session builder error: {e}")))?
        .with_optimization_level(GraphOptimizationLevel::Level3)
        .map_err(|e| err(Kind::Other, format!("ORT opt level error: {e}")))?
        .with_intra_threads(threads)
        .map_err(|e| err(Kind::Other, format!("ORT intra threads error: {e}")))?
        .with_inter_threads(1)
        .map_err(|e| err(Kind::Other, format!("ORT inter threads error: {e}")))?
        .with_intra_op_spinning(false)
        .map_err(|e| err(Kind::Other, format!("ORT spinning error: {e}")))?
        .with_memory_pattern(false)
        .map_err(|e| err(Kind::Other, format!("ORT memory pattern error: {e}")))?
        .with_execution_providers([ep::CPU::default().with_arena_allocator(false).build()])
        .map_err(|e| err(Kind::Other, format!("ORT CPU EP error: {e}")))?;
    builder
        .commit_from_file(path)
        .map_err(|e| err(Kind::Other, format!("Failed to load CPU ONNX model: {e}")))
}

#[cfg(target_vendor = "apple")]
fn try_coreml_session(
    env: &ort::environment::Environment,
    path: &Path,
    threads: usize,
    format: ep::coreml::ModelFormat,
    units: ep::coreml::ComputeUnits,
    static_shapes: bool,
    cache_dir: Option<&Path>,
) -> Result<OrtSession, String> {
    let mut coreml = ep::CoreML::default()
        .with_model_format(format)
        .with_compute_units(units)
        .with_static_input_shapes(static_shapes)
        .with_specialization_strategy(ep::coreml::SpecializationStrategy::FastPrediction);
    if let Some(dir) = cache_dir {
        coreml = coreml.with_model_cache_dir(dir.to_string_lossy().into_owned());
    }
    let providers = [
        coreml.build().error_on_failure(),
        ep::CPU::default().with_arena_allocator(true).build(),
    ];
    let mut builder = OrtSession::builder(env)
        .map_err(|e| e.to_string())?
        .with_optimization_level(GraphOptimizationLevel::Level3)
        .map_err(|e| e.to_string())?
        .with_intra_threads(threads)
        .map_err(|e| e.to_string())?
        .with_inter_threads(1)
        .map_err(|e| e.to_string())?
        .with_intra_op_spinning(false)
        .map_err(|e| e.to_string())?
        .with_memory_pattern(true)
        .map_err(|e| e.to_string())?
        .with_execution_providers(providers)
        .map_err(|e| e.to_string())?;
    builder.commit_from_file(path).map_err(|e| e.to_string())
}

fn build_optimized_session(
    env: &ort::environment::Environment,
    path: &Path,
    threads: usize,
    cpu_only: bool,
    preferred: Option<Provider>,
) -> Result<OrtSession, EditorError> {
    if cpu_only {
        return build_cpu_session(env, path, threads);
    }

    #[cfg(target_vendor = "apple")]
    {
        if matches!(preferred, None | Some(Provider::CoreML) | Some(Provider::NeuralEngine)) {
            let cache_dir = rawmakase_protocol::paths::local_data_dir().join("coreml-cache");
            let cache_opt = std::fs::create_dir_all(&cache_dir)
                .ok()
                .map(|_| cache_dir.as_path());
            let units = if preferred == Some(Provider::NeuralEngine) {
                ep::coreml::ComputeUnits::CPUAndNeuralEngine
            } else {
                ep::coreml::ComputeUnits::CPUAndGPU
            };
            // Prefer MLProgram + static shapes + persistent cache (matching RAWmakase's proven
            // Denoiser/Upscaler configuration), cascading cleanly to dynamic MLProgram,
            // legacy NeuralNetwork, and finally arena-enabled CPU.
            if let Ok(s) = try_coreml_session(
                env,
                path,
                threads,
                ep::coreml::ModelFormat::MLProgram,
                units,
                true,
                cache_opt,
            ) {
                return Ok(s);
            }
            if let Ok(s) = try_coreml_session(
                env,
                path,
                threads,
                ep::coreml::ModelFormat::MLProgram,
                units,
                false,
                cache_opt,
            ) {
                return Ok(s);
            }
            if let Ok(s) = try_coreml_session(
                env,
                path,
                threads,
                ep::coreml::ModelFormat::NeuralNetwork,
                units,
                false,
                cache_opt,
            ) {
                return Ok(s);
            }
            return build_cpu_session(env, path, threads);
        }
    }

    let prov = preferred.unwrap_or(Provider::CoreML);
    runtime::build_session(env, path, threads, GraphOptimizationLevel::Level3, prov)
        .or_else(|_| build_cpu_session(env, path, threads).map_err(|e| e))
}

/// Returns a per-model `Arc<Mutex<OrtSession>>` from a bounded session pool
/// (up to `MAX_SESSIONS_PER_MODEL` concurrent sessions per model so parallel batch
/// workers don't serialize on a single mutex) without holding the global cache lock
/// during inference.
pub(crate) fn get_or_load_session(
    path: &Path,
    cpu_only: bool,
) -> Result<Arc<Mutex<OrtSession>>, EditorError> {
    if !path.exists() {
        return Err(err(
            Kind::Missing,
            format!("ONNX model file not found: {}", path.display()),
        ));
    }
    let key: SessionKey = (path.to_path_buf(), cpu_only);
    {
        let cache = session_cache()
            .lock()
            .map_err(|_| err(Kind::Other, "ONNX session cache lock poisoned"))?;
        if let Some(pool) = cache.get(&key) {
            // Prefer an idle session (only held by the cache itself).
            if let Some(idle) = pool.iter().find(|s| Arc::strong_count(s) == 1) {
                return Ok(Arc::clone(idle));
            }
            // Pool already at per-model cap: pick the least-contended session.
            if pool.len() >= MAX_SESSIONS_PER_MODEL {
                if let Some(least_busy) = pool.iter().min_by_key(|s| Arc::strong_count(s)) {
                    return Ok(Arc::clone(least_busy));
                }
            }
        }
    }

    let opts = ai_models::load_options();
    let env = runtime::load_runtime_with(&opts)
        .map_err(|e| err(Kind::Missing, format!("ONNX Runtime unavailable: {e}")))?;
    let threads = runtime::default_threads();
    let session = build_optimized_session(&env, path, threads, cpu_only, opts.provider)?;

    let arc = Arc::new(Mutex::new(session));
    let mut cache = session_cache()
        .lock()
        .map_err(|_| err(Kind::Other, "ONNX session cache lock poisoned"))?;
    let total_sessions: usize = cache.values().map(|v| v.len()).sum();
    if total_sessions >= MAX_CACHED_SESSIONS {
        let mut evicted = false;
        for (k, pool) in cache.iter_mut() {
            if *k != key {
                if let Some(pos) = pool.iter().position(|s| Arc::strong_count(s) == 1) {
                    pool.remove(pos);
                    evicted = true;
                    break;
                }
            }
        }
        if evicted {
            cache.retain(|_, v| !v.is_empty());
        }
    }
    let pool = cache.entry(key).or_default();
    if pool.len() < MAX_SESSIONS_PER_MODEL {
        pool.push(Arc::clone(&arc));
    }
    Ok(arc)
}

fn tile_starts(length: usize, tile: usize, overlap: usize) -> Vec<usize> {
    if length <= tile {
        return vec![0];
    }
    let step = tile.saturating_sub(overlap).max(1);
    let mut starts = Vec::new();
    let mut pos = 0;
    loop {
        if pos + tile >= length {
            starts.push(length.saturating_sub(tile));
            break;
        }
        starts.push(pos);
        pos += step;
    }
    starts.dedup();
    starts
}

fn pad_up(value: usize, multiple: usize) -> usize {
    if multiple <= 1 {
        return value;
    }
    let rem = value % multiple;
    if rem == 0 {
        value
    } else {
        value + (multiple - rem)
    }
}

fn feather_weight(pos: usize, len: usize, margin: usize, is_start: bool, is_end: bool) -> f32 {
    if margin == 0 {
        return 1.0;
    }
    let mut w = 1.0f32;
    if !is_start && pos < margin {
        w = w.min((pos as f32 + 0.5) / margin as f32);
    }
    let from_end = len.saturating_sub(1).saturating_sub(pos);
    if !is_end && from_end < margin {
        w = w.min((from_end as f32 + 0.5) / margin as f32);
    }
    w.max(1e-4)
}

fn run_single_tile(
    session: &mut OrtSession,
    nchw_f32: &[f32],
    f16_scratch: &mut Vec<f16>,
    out_scratch: &mut Vec<f32>,
    input_is_f16: bool,
    in_h: usize,
    in_w: usize,
    scale: usize,
) -> Result<(usize, usize), EditorError> {
    let outputs = if input_is_f16 {
        f16_scratch.resize(nchw_f32.len(), f16::from_bits(0));
        if nchw_f32.len() >= 65_536 {
            use rayon::prelude::*;
            f16_scratch
                .par_iter_mut()
                .zip(nchw_f32.par_iter())
                .for_each(|(dst, &v)| *dst = f16::from_f32(v));
        } else {
            for (dst, &v) in f16_scratch.iter_mut().zip(nchw_f32.iter()) {
                *dst = f16::from_f32(v);
            }
        }
        let shape = [1usize, 3, in_h, in_w];
        let tensor = TensorRef::from_array_view((shape, f16_scratch.as_slice()))
            .map_err(|e| err(Kind::Other, format!("Failed to build FP16 input tensor: {e}")))?;
        session
            .run(ort::inputs![tensor])
            .map_err(|e| err(Kind::Other, format!("ONNX FP16 inference failed: {e}")))?
    } else {
        let shape = [1usize, 3, in_h, in_w];
        let tensor = TensorRef::from_array_view((shape, nchw_f32))
            .map_err(|e| err(Kind::Other, format!("Failed to build FP32 input tensor: {e}")))?;
        session
            .run(ort::inputs![tensor])
            .map_err(|e| err(Kind::Other, format!("ONNX FP32 inference failed: {e}")))?
    };

    if outputs.len() == 0 {
        return Err(err(Kind::Other, "ONNX model returned no output tensors"));
    }
    let out_val = &outputs[0];
    let expected_h = in_h * scale;
    let expected_w = in_w * scale;

    if let Ok((shape, slice)) = out_val.try_extract_tensor::<f32>() {
        let raw_h = shape.get(2).copied().unwrap_or(expected_h as i64);
        let raw_w = shape.get(3).copied().unwrap_or(expected_w as i64);
        if raw_h <= 0 || raw_w <= 0 {
            return Err(err(Kind::Other, "ONNX model returned non-positive spatial dimensions"));
        }
        out_scratch.clear();
        out_scratch.extend_from_slice(slice);
        return Ok((raw_h as usize, raw_w as usize));
    }
    if let Ok((shape, slice)) = out_val.try_extract_tensor::<f16>() {
        let raw_h = shape.get(2).copied().unwrap_or(expected_h as i64);
        let raw_w = shape.get(3).copied().unwrap_or(expected_w as i64);
        if raw_h <= 0 || raw_w <= 0 {
            return Err(err(Kind::Other, "ONNX model returned non-positive spatial dimensions"));
        }
        out_scratch.clear();
        out_scratch.extend(slice.iter().map(|v| v.to_f32()));
        return Ok((raw_h as usize, raw_w as usize));
    }

    Err(err(
        Kind::Unsupported,
        "Unsupported ONNX output tensor type (expected float32 or float16)",
    ))
}

#[uniffi::export]
pub fn run_onnx_tiled_rgb_model(
    model_path: String,
    rgba: &[u8],
    width: u32,
    height: u32,
    tile_size: u32,
    overlap: u32,
    scale: u32,
    pad_multiple: u32,
) -> Result<ProcessedRgbaImage, EditorError> {
    let start_cancel_gen = CANCEL_GEN.load(Ordering::SeqCst);

    let w = width as usize;
    let h = height as usize;
    let sc = scale.max(1) as usize;
    let tile = (tile_size as usize).max(64);
    let pad_mult = (pad_multiple as usize).max(1);

    let expected_in = w
        .checked_mul(h)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| err(Kind::Invalid, "Input image dimensions overflow"))?;
    if w == 0 || h == 0 || rgba.len() < expected_in {
        return Err(err(Kind::Invalid, "Invalid RGBA input dimensions"));
    }

    let out_w = w
        .checked_mul(sc)
        .ok_or_else(|| err(Kind::Invalid, "Output width overflow"))?;
    let out_h = h
        .checked_mul(sc)
        .ok_or_else(|| err(Kind::Invalid, "Output height overflow"))?;
    let out_w_u32 = u32::try_from(out_w).map_err(|_| err(Kind::Invalid, "Output width exceeds u32"))?;
    let out_h_u32 = u32::try_from(out_h).map_err(|_| err(Kind::Invalid, "Output height exceeds u32"))?;
    let out_px = out_w
        .checked_mul(out_h)
        .ok_or_else(|| err(Kind::Invalid, "Output pixel count overflow"))?;
    let out_rgba_len = out_px
        .checked_mul(4)
        .ok_or_else(|| err(Kind::Invalid, "Output RGBA buffer overflow"))?;

    let session_arc = get_or_load_session(Path::new(&model_path), false)?;
    let mut session = session_arc
        .lock()
        .map_err(|_| err(Kind::Other, "ONNX session lock poisoned"))?;

    // Auto-detect fixed spatial dimensions on the ONNX model's input tensor (e.g. FFTformer [1, 3, 384, 384])
    // so every tile (including border tiles and small images) matches the exact expected shape.
    let (fixed_h, fixed_w): (Option<usize>, Option<usize>) = session
        .inputs()
        .first()
        .and_then(|i| i.dtype().tensor_shape())
        .map(|dims| {
            let fh = dims.get(2).copied().filter(|&d| d > 0).map(|d| d as usize);
            let fw = dims.get(3).copied().filter(|&d| d > 0).map(|d| d as usize);
            (fh, fw)
        })
        .unwrap_or((None, None));

    let tile_h = fixed_h.unwrap_or(tile);
    let tile_w = fixed_w.unwrap_or(tile);
    let ov_h = (overlap as usize).min(tile_h / 3);
    let ov_w = (overlap as usize).min(tile_w / 3);

    let xs = tile_starts(w, tile_w, ov_w);
    let ys = tile_starts(h, tile_h, ov_h);

    let input_is_f16 = session
        .inputs()
        .first()
        .and_then(|i| i.dtype().tensor_type())
        .map(|t| t == TensorElementType::Float16)
        .unwrap_or(false);

    let max_plane = pad_up(tile_h, pad_mult) * pad_up(tile_w, pad_mult);
    let mut input = vec![0.0f32; 3 * max_plane];
    let mut f16_scratch: Vec<f16> = if input_is_f16 {
        Vec::with_capacity(3 * max_plane)
    } else {
        Vec::new()
    };
    let mut out_nchw: Vec<f32> = Vec::with_capacity(3 * max_plane * sc * sc);

    // Strip-buffered f32 accumulation: only allocate one tile-row strip (`tile_h * sc` rows)
    // instead of the entire output image, flushing completed rows directly into `out_rgba`.
    // Cuts SuperRes 2×/4× peak RAM by >10–20× while remaining bit-identical to full-frame f32.
    let strip_h = (tile_h * sc).min(out_h).max(1);
    let strip_px = strip_h
        .checked_mul(out_w)
        .ok_or_else(|| err(Kind::Invalid, "Strip buffer overflow"))?;
    let mut strip_accum = vec![0.0f32; strip_px * 3];
    let mut strip_weights = vec![0.0f32; strip_px];
    let mut out_rgba = vec![255u8; out_rgba_len];
    let mut strip_y: usize = 0;

    use rayon::prelude::*;

    // Pad every tile (including border tiles and small images) to one uniform static shape so
    // CoreML MLProgram with `with_static_input_shapes(true)` never recompiles or falls back.
    let pad_h = fixed_h.unwrap_or_else(|| pad_up(tile_h, pad_mult));
    let pad_w = fixed_w.unwrap_or_else(|| pad_up(tile_w, pad_mult));

    for (yi, &y0) in ys.iter().enumerate() {
        let tw_y = (h - y0).min(tile_h);
        let is_top = yi == 0;
        let is_bottom = y0 + tw_y >= h;
        let mut row_valid_h: usize = 0;

        for (xi, &x0) in xs.iter().enumerate() {
            if CANCEL_GEN.load(Ordering::SeqCst) != start_cancel_gen {
                return Err(err(Kind::Cancelled, "AI processing cancelled"));
            }

            let tw_x = (w - x0).min(tile_w);
            let is_left = xi == 0;
            let is_right = x0 + tw_x >= w;

            // Parallel NCHW [1, 3, pad_h, pad_w] packing in 0..1 with edge-replicate padding
            let plane = pad_h * pad_w;
            if input.len() != 3 * plane {
                input.resize(3 * plane, 0.0);
            }
            let (ch_r, rest) = input.split_at_mut(plane);
            let (ch_g, ch_b) = rest.split_at_mut(plane);
            ch_r.par_chunks_mut(pad_w)
                .zip(ch_g.par_chunks_mut(pad_w))
                .zip(ch_b.par_chunks_mut(pad_w))
                .enumerate()
                .for_each(|(py, ((r_row, g_row), b_row))| {
                    let sy = y0 + py.min(tw_y - 1);
                    let src_row = sy * w;
                    for px in 0..pad_w {
                        let sx = x0 + px.min(tw_x - 1);
                        let src_idx = (src_row + sx) * 4;
                        r_row[px] = rgba[src_idx] as f32 * (1.0 / 255.0);
                        g_row[px] = rgba[src_idx + 1] as f32 * (1.0 / 255.0);
                        b_row[px] = rgba[src_idx + 2] as f32 * (1.0 / 255.0);
                    }
                });

            let (out_tile_h, out_tile_w) = run_single_tile(
                &mut session,
                &input,
                &mut f16_scratch,
                &mut out_nchw,
                input_is_f16,
                pad_h,
                pad_w,
                sc,
            )?;
            let out_plane = out_tile_h * out_tile_w;
            if out_nchw.len() < 3 * out_plane {
                return Err(err(Kind::Other, "ONNX model returned truncated RGB output"));
            }

            let valid_h = (tw_y * sc).min(out_tile_h).min(strip_h);
            let valid_w = (tw_x * sc).min(out_tile_w);
            row_valid_h = row_valid_h.max(valid_h);
            let margin_y = ov_h * sc;
            let margin_x = ov_w * sc;
            let dx0 = x0 * sc;

            // Parallel row accumulation into the strip buffer
            strip_accum[..valid_h * out_w * 3]
                .par_chunks_mut(out_w * 3)
                .zip(strip_weights[..valid_h * out_w].par_chunks_mut(out_w))
                .enumerate()
                .for_each(|(ty, (acc_row, w_row))| {
                    let wy = feather_weight(ty, valid_h, margin_y, is_top, is_bottom);
                    let src_row = ty * out_tile_w;
                    for tx in 0..valid_w {
                        let wx = feather_weight(tx, valid_w, margin_x, is_left, is_right);
                        let weight = wx * wy;
                        let dx = dx0 + tx;
                        let src_i = src_row + tx;
                        let dst_rgb = dx * 3;
                        acc_row[dst_rgb] += out_nchw[src_i].clamp(0.0, 1.0) * weight;
                        acc_row[dst_rgb + 1] += out_nchw[out_plane + src_i].clamp(0.0, 1.0) * weight;
                        acc_row[dst_rgb + 2] += out_nchw[2 * out_plane + src_i].clamp(0.0, 1.0) * weight;
                        w_row[dx] += weight;
                    }
                });
        }

        // Flush rows that no subsequent tile row will touch directly into `out_rgba`.
        let next_strip_y = if yi + 1 < ys.len() {
            (ys[yi + 1] * sc).min(out_h)
        } else {
            out_h
        };
        let flush_rows = next_strip_y.saturating_sub(strip_y).min(strip_h);
        if flush_rows > 0 {
            let dst_start = strip_y * out_w * 4;
            let dst_end = (strip_y + flush_rows) * out_w * 4;
            out_rgba[dst_start..dst_end]
                .par_chunks_mut(out_w * 4)
                .enumerate()
                .for_each(|(ly, out_row)| {
                    let row_px = ly * out_w;
                    for x in 0..out_w {
                        let i = row_px + x;
                        let wsum = strip_weights[i].max(1e-6);
                        let rgb = i * 3;
                        let dst = x * 4;
                        out_row[dst] = ((strip_accum[rgb] / wsum).clamp(0.0, 1.0) * 255.0).round() as u8;
                        out_row[dst + 1] =
                            ((strip_accum[rgb + 1] / wsum).clamp(0.0, 1.0) * 255.0).round() as u8;
                        out_row[dst + 2] =
                            ((strip_accum[rgb + 2] / wsum).clamp(0.0, 1.0) * 255.0).round() as u8;
                        out_row[dst + 3] = 255;
                    }
                });
        }

        if yi + 1 < ys.len() {
            let keep_rows = row_valid_h.saturating_sub(flush_rows);
            if keep_rows > 0 && flush_rows > 0 {
                let src_a = flush_rows * out_w * 3;
                let len_a = keep_rows * out_w * 3;
                strip_accum.copy_within(src_a..src_a + len_a, 0);
                strip_accum[len_a..].fill(0.0);

                let src_w = flush_rows * out_w;
                let len_w = keep_rows * out_w;
                strip_weights.copy_within(src_w..src_w + len_w, 0);
                strip_weights[len_w..].fill(0.0);
            } else if flush_rows > 0 {
                strip_accum.fill(0.0);
                strip_weights.fill(0.0);
            }
            strip_y = next_strip_y;
        }
    }

    Ok(ProcessedRgbaImage {
        width: out_w_u32,
        height: out_h_u32,
        rgba: out_rgba,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pad_up_handles_multiples_and_remainders() {
        assert_eq!(pad_up(256, 1), 256);
        assert_eq!(pad_up(256, 0), 256);
        assert_eq!(pad_up(256, 16), 256);
        assert_eq!(pad_up(257, 16), 272);
        assert_eq!(pad_up(513, 32), 544);
        assert_eq!(pad_up(384, 64), 384);
    }

    #[test]
    fn tile_starts_covers_all_pixels_with_uniform_shape_and_exact_edge_crop() {
        for &(length, tile, overlap, pad_mult) in &[
            (1024, 512, 32, 16),
            (1000, 512, 32, 32),
            (300, 512, 32, 16),
            (1365, 384, 48, 8),
        ] {
            let starts = tile_starts(length, tile, overlap);
            assert!(!starts.is_empty());
            assert_eq!(starts[0], 0);
            let pad_len = pad_up(tile, pad_mult);
            assert!(pad_len >= tile && pad_len % pad_mult == 0);

            let mut covered = vec![false; length];
            for (i, &s) in starts.iter().enumerate() {
                let valid = (length - s).min(tile);
                assert!(valid > 0 && valid <= pad_len);
                // Every tile uses the exact same padded input dimension `pad_len`.
                let crop_end = s + valid;
                assert!(crop_end <= length);
                if i > 0 {
                    // Consecutive tiles must overlap or touch (no gaps).
                    let prev_end = starts[i - 1] + (length - starts[i - 1]).min(tile);
                    assert!(s <= prev_end, "gap between tiles at length={length}, tile={tile}");
                }
                for px in s..crop_end {
                    covered[px] = true;
                }
            }
            assert!(
                covered.iter().all(|&c| c),
                "uncovered pixels for length={length}, tile={tile}, overlap={overlap}"
            );
        }
    }
}
