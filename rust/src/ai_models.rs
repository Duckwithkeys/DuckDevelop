//! Per-model on-demand downloader and ONNX inference for Subject, Background,
//! Sky masks, AI Denoise, and the Lensfun lens database.
//!
//! Uses RAWmakase's standard `<local data>/models` and `<local data>/lensfun`
//! folders so existing RAWmakase installations are automatically detected.

use rawmakase_cancel::Cancel;
use rawmakase_denoise::pack as denoise_pack;
use rawmakase_upscale::pack as upscale_pack;
use rawmakase_inference::LoadOptions;
use rawmakase_inference::runtime::{LOCAL_RUNTIME, runtime_candidates};
use rawmakase_install::lensfun;
use rawmakase_install::models::{Progress as ModelProgress, install as install_models};
use rawmakase_model::storage::bitmaps::Bitmap;
use rawmakase_model::storage::mask_assets;
use rawmakase_pack::{PinnedFile, is_installed};
use rawmakase_selection::manifest::{all_files as subject_files, sky_files};
use rawmakase_selection::{RgbImage, SKY, SUBJECT, Session as SubjectSession, Sky, SkySession, Subject};
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, OnceLock};

#[derive(Clone, Debug, uniffi::Record)]
pub struct ModelPackStatus {
    pub id: String,
    pub title: String,
    pub description: String,
    pub size_mb: u64,
    pub installed: bool,
    pub downloading: bool,
    pub progress: f32,
    pub runtime_available: bool,
}

fn local_data_dir() -> PathBuf {
    rawmakase_protocol::paths::local_data_dir()
}

fn models_dir() -> PathBuf {
    local_data_dir().join("models")
}

fn lensfun_dir() -> PathBuf {
    local_data_dir().join("lensfun")
}

fn pack_dir(id: &str) -> Option<PathBuf> {
    match id {
        "subject" => Some(models_dir().join(format!("{}-v{}", SUBJECT.id, SUBJECT.version))),
        "sky" => Some(models_dir().join(format!("{}-v{}", SKY.id, SKY.version))),
        "denoise" => Some(denoise_pack::dir(&local_data_dir())),
        "upscale" => Some(upscale_pack::dir(&local_data_dir())),
        "lensfun" => Some(lensfun_dir()),
        _ => None,
    }
}

fn pack_files(id: &str) -> Option<Vec<PinnedFile>> {
    match id {
        "subject" => Some(subject_files()),
        "sky" => Some(sky_files()),
        "denoise" => Some(denoise_pack::files()),
        "upscale" => Some(upscale_pack::files()),
        _ => None,
    }
}

pub fn load_options() -> LoadOptions {
    let mut dirs = vec![
        local_data_dir().join(LOCAL_RUNTIME),
        PathBuf::from("/Applications/RAWmakase.app/Contents/Frameworks"),
        PathBuf::from("/Applications/RAWmakase.app/Contents/MacOS"),
        PathBuf::from("/opt/homebrew/lib"),
        PathBuf::from("/usr/local/lib"),
    ];
    if let Ok(exe) = std::env::current_exe() {
        if let Some(parent) = exe.parent() {
            dirs.push(parent.to_path_buf());
        }
    }
    let runtime = runtime_candidates(std::env::var_os(rawmakase_inference::RUNTIME_ENV), &dirs);
    LoadOptions {
        runtime,
        threads: None,
        provider: None,
    }
}

pub fn runtime_available() -> bool {
    load_options().runtime.iter().any(|p| p.exists())
}

struct ActiveDownload {
    total_bytes: u64,
    progress: Arc<ModelProgress>,
}

fn active_downloads() -> &'static Mutex<HashMap<String, ActiveDownload>> {
    static MAP: OnceLock<Mutex<HashMap<String, ActiveDownload>>> = OnceLock::new();
    MAP.get_or_init(|| Mutex::new(HashMap::new()))
}

fn cached_subject_session() -> &'static Mutex<Option<SubjectSession>> {
    static SLOT: OnceLock<Mutex<Option<SubjectSession>>> = OnceLock::new();
    SLOT.get_or_init(|| Mutex::new(None))
}

fn cached_sky_session() -> &'static Mutex<Option<SkySession>> {
    static SLOT: OnceLock<Mutex<Option<SkySession>>> = OnceLock::new();
    SLOT.get_or_init(|| Mutex::new(None))
}

pub fn is_pack_installed(id: &str) -> bool {
    match id {
        "subject" | "sky" => {
            if let (Some(dir), Some(files)) = (pack_dir(id), pack_files(id)) {
                is_installed(&dir, &files)
            } else {
                false
            }
        }
        "denoise" => denoise_pack::is_installed_in(&denoise_pack::dir(&local_data_dir())),
        "upscale" => upscale_pack::is_installed_in(&upscale_pack::dir(&local_data_dir())),
        "lensfun" => lensfun::current(&lensfun_dir()).is_some(),
        _ => false,
    }
}

pub fn all_statuses() -> Vec<ModelPackStatus> {
    let rt = runtime_available();
    let active = active_downloads().lock().unwrap_or_else(|e| e.into_inner());
    let specs: [(&str, &str, &str, u64); 5] = [
        (
            "subject",
            "Subject & Background",
            "ONNX segmentation models for AI Subject & Background masks.",
            subject_files().iter().map(|f| f.size_bytes).sum::<u64>() / 1_000_000,
        ),
        (
            "sky",
            "Sky",
            "ONNX / CoreML sky segmentation model for AI Sky masks.",
            sky_files().iter().map(|f| f.size_bytes).sum::<u64>() / 1_000_000,
        ),
        (
            "denoise",
            "AI Denoise",
            "RAW neural denoiser model pack.",
            denoise_pack::megabytes(),
        ),
        (
            "upscale",
            "AI Upscale (2×)",
            "Apache-2.0 SPAN 2× non-destructive upscaler (spanx2_ch48).",
            upscale_pack::megabytes(),
        ),
        (
            "lensfun",
            "Lensfun Database",
            "Open-source camera & lens distortion/vignette/CA profiles.",
            4,
        ),
    ];

    specs
        .into_iter()
        .map(|(id, title, desc, size_mb)| {
            let (downloading, progress) = match active.get(id) {
                Some(dl) => {
                    let frac = if dl.total_bytes > 0 {
                        (dl.progress.fetched() as f32 / dl.total_bytes as f32).clamp(0.0, 1.0)
                    } else {
                        0.5
                    };
                    (true, frac)
                }
                None => (false, 0.0),
            };
            ModelPackStatus {
                id: id.into(),
                title: title.into(),
                description: desc.into(),
                size_mb,
                installed: is_pack_installed(id),
                downloading,
                progress,
                runtime_available: if id == "lensfun" { true } else { rt },
            }
        })
        .collect()
}

pub fn download_pack(id: &str) -> Result<(), String> {
    if is_pack_installed(id) {
        return Ok(());
    }
    let total: u64 = if id == "lensfun" {
        1
    } else {
        pack_files(id)
            .ok_or_else(|| format!("Unknown model pack: {id}"))?
            .iter()
            .map(|f| f.size_bytes)
            .sum()
    };
    let prog = Arc::new(ModelProgress::default());
    {
        let mut map = active_downloads().lock().unwrap_or_else(|e| e.into_inner());
        if map.contains_key(id) {
            return Err(format!("Download already in progress for {id}"));
        }
        map.insert(
            id.to_string(),
            ActiveDownload {
                total_bytes: total,
                progress: prog.clone(),
            },
        );
    }
    struct ActiveGuard<'a>(&'a str);
    impl Drop for ActiveGuard<'_> {
        fn drop(&mut self) {
            active_downloads()
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .remove(self.0);
        }
    }
    let _guard = ActiveGuard(id);

    if id == "lensfun" {
        let dir = lensfun_dir();
        let lf_prog = lensfun::Progress::default();
        return lensfun::install(&dir, &lensfun::Source::Lensfun, &lf_prog)
            .map(|_| ())
            .map_err(|e| e.to_string());
    }

    let dir = pack_dir(id).ok_or_else(|| format!("Unknown model pack: {id}"))?;
    let files = pack_files(id).ok_or_else(|| format!("Unknown model pack: {id}"))?;
    install_models(&dir, &files, None, &prog).map_err(|e| e.to_string())
}

/// Runs Subject (or inverted Background) or Sky ONNX segmentation on an 8-bit
/// RGBA preview frame, registers the resulting 8-bit coverage raster in
/// `rawmakase_model::storage::mask_assets`, and returns `(bitmap_id, w, h)`.
pub fn generate_mask_bitmap(
    kind: &str,
    rgba: &[u8],
    width: u32,
    height: u32,
    crop: [f32; 4],
) -> Result<(String, u32, u32), String> {
    let expected = (width as usize)
        .checked_mul(height as usize)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| "Frame dimensions overflow".to_string())?;
    if width == 0 || height == 0 || rgba.len() < expected {
        return Err("Invalid frame dimensions for AI mask".into());
    }
    let px_count = (width as usize) * (height as usize);
    let mut rgb_bytes = vec![0u8; px_count * 3];
    {
        use rayon::prelude::*;
        rgb_bytes
            .par_chunks_mut((width as usize) * 3)
            .enumerate()
            .for_each(|(y, dst_row)| {
                let src_row = &rgba[y * (width as usize) * 4..(y + 1) * (width as usize) * 4];
                for x in 0..width as usize {
                    dst_row[x * 3] = src_row[x * 4];
                    dst_row[x * 3 + 1] = src_row[x * 4 + 1];
                    dst_row[x * 3 + 2] = src_row[x * 4 + 2];
                }
            });
    }
    let rgb = RgbImage {
        width: width as usize,
        height: height as usize,
        data: rgb_bytes,
    };
    let opts = load_options();

    let (mut cov_data, cov_w, cov_h) = match kind {
        "subject" | "background" => {
            let dir = pack_dir("subject").ok_or("Missing subject pack path")?;
            if !is_pack_installed("subject") {
                return Err("Subject model is not downloaded yet.".into());
            }
            let mut guard = cached_subject_session()
                .lock()
                .map_err(|_| "Subject session lock poisoned".to_string())?;
            if guard.is_none() {
                let mut coreml_opts = opts.clone();
                coreml_opts.provider = Some(rawmakase_inference::runtime::Provider::CoreML);
                let loaded = Subject::load_with(&dir, &coreml_opts)
                    .or_else(|_| Subject::load_with(&dir, &opts))
                    .map_err(|e| e.to_string())?;
                *guard = Some(loaded);
            }
            let session = guard.as_mut().unwrap();
            let analysis = session
                .analyze(&rgb, Cancel::NEVER)
                .map_err(|e| e.to_string())?;
            let cov = analysis.subject().map_err(|e| e.to_string())?;
            (cov.data, cov.width, cov.height)
        }
        "sky" => {
            let dir = pack_dir("sky").ok_or("Missing sky pack path")?;
            if !is_pack_installed("sky") {
                return Err("Sky model is not downloaded yet.".into());
            }
            let mut guard = cached_sky_session()
                .lock()
                .map_err(|_| "Sky session lock poisoned".to_string())?;
            if guard.is_none() {
                *guard = Some(Sky::load_on_gpu(&dir, &opts).map_err(|e| e.to_string())?);
            }
            let session = guard.as_mut().unwrap();
            let cov = session
                .select(&rgb, Cancel::NEVER)
                .map_err(|e| e.to_string())?;
            (cov.data, cov.width, cov.height)
        }
        _ => return Err(format!("Unsupported AI mask kind: {kind}")),
    };

    let total_px = cov_data.len().max(1);
    let active_px = cov_data.iter().filter(|&&b| b > 16).count();
    let ratio = active_px as f32 / total_px as f32;

    match kind {
        "subject" if ratio < 0.001 => {
            return Err("No subject detected in this photo.".into());
        }
        "background" => {
            if ratio < 0.001 || ratio > 0.995 {
                return Err("No distinct background detected in this photo.".into());
            }
            for b in &mut cov_data {
                *b = 255u8.saturating_sub(*b);
            }
        }
        "sky" if ratio < 0.001 => {
            return Err("No sky detected in this photo.".into());
        }
        _ => {}
    }

    if cov_w == 0 || cov_h == 0 || cov_data.len() < cov_w.saturating_mul(cov_h) {
        return Err("AI mask model returned empty coverage".into());
    }

    let c0 = if crop[0].is_finite() { crop[0] } else { 0.0 };
    let c1 = if crop[1].is_finite() { crop[1] } else { 0.0 };
    let c2 = if crop[2].is_finite() { crop[2] } else { 1.0 };
    let c3 = if crop[3].is_finite() { crop[3] } else { 1.0 };
    let cl = c0.clamp(0.0, 0.99);
    let ct = c1.clamp(0.0, 0.99);
    let cr = c2.clamp(cl + 0.01, 1.0);
    let cb = c3.clamp(ct + 0.01, 1.0);
    let is_cropped = cl > 0.0005 || ct > 0.0005 || cr < 0.9995 || cb < 0.9995;

    let (bw, bh, final_data) = if is_cropped {
        // RAWmakase masks live in full uncropped [0, 1]² image-frame space.
        // Embed the cropped segmentation coverage into the exact [cl..cr, ct..cb] sub-rect.
        let cw = cr - cl;
        let ch = cb - ct;
        let est_w = ((cov_w as f32) / cw).round().max(cov_w as f32);
        let est_h = ((cov_h as f32) / ch).round().max(cov_h as f32);
        let max_dim = est_w.max(est_h);
        let scale = if max_dim > 2048.0 { 2048.0 / max_dim } else { 1.0 };
        let fw = ((est_w * scale).round() as u32).max(16);
        let fh = ((est_h * scale).round() as u32).max(16);

        let mut full = vec![0u8; (fw as usize) * (fh as usize)];
        let x0 = ((cl * fw as f32).floor() as u32).min(fw.saturating_sub(1));
        let x1 = ((cr * fw as f32).ceil() as u32).min(fw).max(x0 + 1);
        let y0 = ((ct * fh as f32).floor() as u32).min(fh.saturating_sub(1));
        let y1 = ((cb * fh as f32).ceil() as u32).min(fh).max(y0 + 1);

        let sub_w = (x1 - x0) as f32;
        let sub_h = (y1 - y0) as f32;
        for y in y0..y1 {
            let v = ((y - y0) as f32 + 0.5) / sub_h;
            let sy = ((v * cov_h as f32) as usize).min(cov_h.saturating_sub(1));
            let dst_row = (y as usize) * (fw as usize);
            let src_row = sy * cov_w;
            for x in x0..x1 {
                let u = ((x - x0) as f32 + 0.5) / sub_w;
                let sx = ((u * cov_w as f32) as usize).min(cov_w.saturating_sub(1));
                full[dst_row + (x as usize)] = cov_data[src_row + sx];
            }
        }
        (fw, fh, full)
    } else {
        (cov_w as u32, cov_h as u32, cov_data)
    };

    let bitmap = Bitmap {
        width: bw,
        height: bh,
        channels: 1,
        depth: 1,
        data: final_data,
    };
    let id = mask_assets::register(bitmap).map_err(|e| e.to_string())?;
    Ok((id, bw, bh))
}
