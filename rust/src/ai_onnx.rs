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
use ort::session::Session as OrtSession;
use ort::session::builder::GraphOptimizationLevel;
use ort::value::{TensorElementType, TensorRef};
use rawmakase_inference::runtime::{self, Provider};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, OnceLock};

#[derive(Clone, Debug, uniffi::Record)]
pub struct ProcessedRgbaImage {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

static CANCEL_FLAG: AtomicBool = AtomicBool::new(false);

pub(crate) fn session_cache() -> &'static Mutex<HashMap<PathBuf, OrtSession>> {
    static CACHE: OnceLock<Mutex<HashMap<PathBuf, OrtSession>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

#[uniffi::export]
pub fn cancel_onnx_job() {
    CANCEL_FLAG.store(true, Ordering::SeqCst);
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

pub(crate) fn ensure_session<'a>(
    cache: &'a mut HashMap<PathBuf, OrtSession>,
    path: &Path,
) -> Result<&'a mut OrtSession, EditorError> {
    if !path.exists() {
        return Err(err(
            Kind::Missing,
            format!("ONNX model file not found: {}", path.display()),
        ));
    }
    if !cache.contains_key(path) {
        let opts = ai_models::load_options();
        let env = runtime::load_runtime_with(&opts)
            .map_err(|e| err(Kind::Missing, format!("ONNX Runtime unavailable: {e}")))?;
        let threads = runtime::default_threads();
        let preferred = opts.provider.unwrap_or(Provider::CoreML);
        let session = runtime::build_session(
            &env,
            path,
            threads,
            GraphOptimizationLevel::Level3,
            preferred,
        )
        .or_else(|_| {
            runtime::build_session(
                &env,
                path,
                threads,
                GraphOptimizationLevel::Level3,
                Provider::Cpu,
            )
        })
        .map_err(|e| err(Kind::Other, format!("Failed to load ONNX model: {e}")))?;
        cache.insert(path.to_path_buf(), session);
    }
    Ok(cache.get_mut(path).expect("session just inserted"))
}

/// Loads an ONNX session explicitly on CPU EP (ARM64 NEON/SDOT). Required for
/// dynamic-quantized models (`DynamicQuantizeLinear` / `MatMulInteger` like SAM-quant)
/// that CoreML EP cannot partition cleanly.
pub(crate) fn ensure_cpu_session<'a>(
    cache: &'a mut HashMap<PathBuf, OrtSession>,
    path: &Path,
) -> Result<&'a mut OrtSession, EditorError> {
    if !path.exists() {
        return Err(err(
            Kind::Missing,
            format!("ONNX model file not found: {}", path.display()),
        ));
    }
    if !cache.contains_key(path) {
        let opts = ai_models::load_options();
        let env = runtime::load_runtime_with(&opts)
            .map_err(|e| err(Kind::Missing, format!("ONNX Runtime unavailable: {e}")))?;
        let threads = runtime::default_threads();
        let session = runtime::build_session(
            &env,
            path,
            threads,
            GraphOptimizationLevel::Level3,
            Provider::Cpu,
        )
        .map_err(|e| err(Kind::Other, format!("Failed to load CPU ONNX model: {e}")))?;
        cache.insert(path.to_path_buf(), session);
    }
    Ok(cache.get_mut(path).expect("session just inserted"))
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
    in_h: usize,
    in_w: usize,
    scale: usize,
) -> Result<(Vec<f32>, usize, usize), EditorError> {
    let input_is_f16 = session
        .inputs()
        .first()
        .and_then(|i| i.dtype().tensor_type())
        .map(|t| t == TensorElementType::Float16)
        .unwrap_or(false);

    let outputs = if input_is_f16 {
        let data_f16: Vec<f16> = nchw_f32.iter().map(|&v| f16::from_f32(v)).collect();
        let shape = [1usize, 3, in_h, in_w];
        let tensor = TensorRef::from_array_view((shape, data_f16.as_slice()))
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

    let out_val = &outputs[0];
    let expected_h = in_h * scale;
    let expected_w = in_w * scale;

    if let Ok((shape, slice)) = out_val.try_extract_tensor::<f32>() {
        let out_h = shape.get(2).copied().unwrap_or(expected_h as i64) as usize;
        let out_w = shape.get(3).copied().unwrap_or(expected_w as i64) as usize;
        return Ok((slice.to_vec(), out_h, out_w));
    }
    if let Ok((shape, slice)) = out_val.try_extract_tensor::<f16>() {
        let out_h = shape.get(2).copied().unwrap_or(expected_h as i64) as usize;
        let out_w = shape.get(3).copied().unwrap_or(expected_w as i64) as usize;
        let f32_vec: Vec<f32> = slice.iter().map(|v| v.to_f32()).collect();
        return Ok((f32_vec, out_h, out_w));
    }

    Err(err(
        Kind::Unsupported,
        "Unsupported ONNX output tensor type (expected float32 or float16)",
    ))
}

#[uniffi::export]
pub fn run_onnx_tiled_rgb_model(
    model_path: String,
    rgba: Vec<u8>,
    width: u32,
    height: u32,
    tile_size: u32,
    overlap: u32,
    scale: u32,
    pad_multiple: u32,
) -> Result<ProcessedRgbaImage, EditorError> {
    CANCEL_FLAG.store(false, Ordering::SeqCst);

    let w = width as usize;
    let h = height as usize;
    let sc = scale.max(1) as usize;
    let tile = (tile_size as usize).max(64);
    let pad_mult = (pad_multiple as usize).max(1);

    if w == 0 || h == 0 || rgba.len() < w * h * 4 {
        return Err(err(Kind::Invalid, "Invalid RGBA input dimensions"));
    }

    let out_w = w * sc;
    let out_h = h * sc;
    let mut accum = vec![0.0f32; out_w * out_h * 3];
    let mut weights = vec![0.0f32; out_w * out_h];

    let mut cache = session_cache()
        .lock()
        .map_err(|_| err(Kind::Other, "ONNX session cache lock poisoned"))?;
    let session = ensure_session(&mut cache, Path::new(&model_path))?;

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

    for (yi, &y0) in ys.iter().enumerate() {
        let tw_y = (h - y0).min(tile_h);
        let pad_h = fixed_h.unwrap_or_else(|| pad_up(tw_y, pad_mult));
        let is_top = yi == 0;
        let is_bottom = y0 + tw_y >= h;

        for (xi, &x0) in xs.iter().enumerate() {
            if CANCEL_FLAG.load(Ordering::SeqCst) {
                return Err(err(Kind::Cancelled, "AI processing cancelled"));
            }

            let tw_x = (w - x0).min(tile_w);
            let pad_w = fixed_w.unwrap_or_else(|| pad_up(tw_x, pad_mult));
            let is_left = xi == 0;
            let is_right = x0 + tw_x >= w;

            // Pack NCHW [1, 3, pad_h, pad_w] in 0..1 with edge-replicate padding
            let plane = pad_h * pad_w;
            let mut input = vec![0.0f32; 3 * plane];
            for py in 0..pad_h {
                let sy = y0 + py.min(tw_y - 1);
                for px in 0..pad_w {
                    let sx = x0 + px.min(tw_x - 1);
                    let src_idx = (sy * w + sx) * 4;
                    let dst_idx = py * pad_w + px;
                    input[dst_idx] = rgba[src_idx] as f32 / 255.0;
                    input[plane + dst_idx] = rgba[src_idx + 1] as f32 / 255.0;
                    input[2 * plane + dst_idx] = rgba[src_idx + 2] as f32 / 255.0;
                }
            }

            let (out_nchw, out_tile_h, out_tile_w) =
                run_single_tile(session, &input, pad_h, pad_w, sc)?;
            let out_plane = out_tile_h * out_tile_w;
            if out_nchw.len() < 3 * out_plane {
                return Err(err(Kind::Other, "ONNX model returned truncated RGB output"));
            }

            let valid_h = (tw_y * sc).min(out_tile_h);
            let valid_w = (tw_x * sc).min(out_tile_w);
            let margin_y = ov_h * sc;
            let margin_x = ov_w * sc;

            for ty in 0..valid_h {
                let wy = feather_weight(ty, valid_h, margin_y, is_top, is_bottom);
                let dy = y0 * sc + ty;
                for tx in 0..valid_w {
                    let wx = feather_weight(tx, valid_w, margin_x, is_left, is_right);
                    let weight = wx * wy;
                    let dx = x0 * sc + tx;
                    let src_i = ty * out_tile_w + tx;
                    let dst_px = dy * out_w + dx;
                    let dst_rgb = dst_px * 3;
                    accum[dst_rgb] += out_nchw[src_i].clamp(0.0, 1.0) * weight;
                    accum[dst_rgb + 1] += out_nchw[out_plane + src_i].clamp(0.0, 1.0) * weight;
                    accum[dst_rgb + 2] += out_nchw[2 * out_plane + src_i].clamp(0.0, 1.0) * weight;
                    weights[dst_px] += weight;
                }
            }
        }
    }

    let mut out_rgba = vec![255u8; out_w * out_h * 4];
    for i in 0..(out_w * out_h) {
        let wsum = weights[i].max(1e-6);
        let rgb = i * 3;
        let dst = i * 4;
        out_rgba[dst] = ((accum[rgb] / wsum).clamp(0.0, 1.0) * 255.0).round() as u8;
        out_rgba[dst + 1] = ((accum[rgb + 1] / wsum).clamp(0.0, 1.0) * 255.0).round() as u8;
        out_rgba[dst + 2] = ((accum[rgb + 2] / wsum).clamp(0.0, 1.0) * 255.0).round() as u8;
        out_rgba[dst + 3] = 255;
    }

    Ok(ProcessedRgbaImage {
        width: out_w as u32,
        height: out_h as u32,
        rgba: out_rgba,
    })
}
