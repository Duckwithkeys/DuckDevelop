use crate::ai_models::{self, ModelPackStatus};
use crate::extended::{
    self, ExtendedBatchUpdate, ExtendedState, MaskLocalAdjust, extract_extended_from_full,
};
use rawmakase_core::{
    CacheLimits, Cancel, Context, Current, Defaults, EditSession, ErrorKind, Existing,
    ExportRequest, Gesture, Gpu, Inserted, Parameter, Photo, PhotoKey, Preset, RawDefaults,
    Recipe, Rendered, Renderer, Scale, ToneCurve, View,
};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Instant;

const CURVE_SAMPLES: usize = 65;

#[derive(uniffi::Record)]
pub struct Config {
    pub data_dir: String,
    pub cache_dir: String,
    pub build_id: String,
    pub gpu: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Kind {
    Cancelled,
    Unsupported,
    Missing,
    Changed,
    Exists,
    Invalid,
    NotOpen,
    Other,
}

impl From<ErrorKind> for Kind {
    fn from(kind: ErrorKind) -> Self {
        match kind {
            ErrorKind::Cancelled => Self::Cancelled,
            ErrorKind::Unsupported => Self::Unsupported,
            ErrorKind::Missing(_) => Self::Missing,
            ErrorKind::Changed => Self::Changed,
            ErrorKind::Exists => Self::Exists,
            ErrorKind::Invalid => Self::Invalid,
            ErrorKind::NotOpen => Self::NotOpen,
            _ => Self::Other,
        }
    }
}

#[derive(Debug, uniffi::Error)]
pub enum EditorError {
    Library { kind: Kind, message: String },
    UnknownControl { name: String },
    UnknownPreset { id: String },
    UnknownProfile { name: String },
    NoSuchPoint { index: u32 },
    Thread { message: String },
}

impl std::fmt::Display for EditorError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Library { message, .. } => f.write_str(message),
            Self::UnknownControl { name } => write!(f, "Unknown control: {name:?}"),
            Self::UnknownPreset { id } => write!(f, "Unknown preset: {id:?}"),
            Self::UnknownProfile { name } => write!(f, "Unknown profile: {name:?}"),
            Self::NoSuchPoint { index } => write!(f, "Curve has no point {index}"),
            Self::Thread { message } => write!(f, "Render thread failed to start: {message}"),
        }
    }
}

impl std::error::Error for EditorError {}

impl From<rawmakase_core::Error> for EditorError {
    fn from(e: rawmakase_core::Error) -> Self {
        Self::Library {
            kind: e.kind().into(),
            message: format!("{e:#}"),
        }
    }
}

pub type Result<T> = std::result::Result<T, EditorError>;

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum SliderScale {
    Linear,
    Reciprocal,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Control {
    pub id: String,
    pub label: String,
    pub min: f32,
    pub max: f32,
    pub step: f32,
    pub scale: SliderScale,
    pub value: f32,
    pub text: String,
}

impl From<rawmakase_core::Control> for Control {
    fn from(c: rawmakase_core::Control) -> Self {
        Self {
            id: c.id.into(),
            label: c.label.into(),
            min: c.min,
            max: c.max,
            step: c.step,
            scale: match c.scale {
                Scale::Reciprocal => SliderScale::Reciprocal,
                _ => SliderScale::Linear,
            },
            value: c.value,
            text: c.text,
        }
    }
}

fn scale(control: &Control) -> Scale {
    match control.scale {
        SliderScale::Linear => Scale::Linear,
        SliderScale::Reciprocal => Scale::Reciprocal,
    }
}

#[inline]
pub(crate) fn sanitize_f32(v: f32, default: f32) -> f32 {
    if v.is_finite() { v } else { default }
}

#[inline]
pub(crate) fn clamp_finite(v: f32, lo: f32, hi: f32, fallback: f32) -> f32 {
    debug_assert!(lo.is_finite() && hi.is_finite() && lo <= hi);
    sanitize_f32(v, fallback).clamp(lo, hi)
}

#[uniffi::export]
pub fn slider_position(control: &Control, value: f32) -> f32 {
    if !control.min.is_finite() || !control.max.is_finite() || control.min > control.max {
        return 0.0;
    }
    let v = sanitize_f32(value, control.min).clamp(control.min, control.max);
    scale(control).position(v, &(control.min..=control.max))
}

#[uniffi::export]
pub fn slider_value(control: &Control, position: f32) -> f32 {
    if !control.min.is_finite() || !control.max.is_finite() || control.min > control.max {
        return sanitize_f32(control.value, 0.0);
    }
    let pos = sanitize_f32(position, 0.0).clamp(0.0, 1.0);
    let value = scale(control).value_at(pos, &(control.min..=control.max));
    let stepped = if control.step.is_finite() && control.step > 0.0 {
        (value / control.step).round() * control.step
    } else {
        value
    };
    sanitize_f32(stepped, control.min).clamp(control.min, control.max)
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct CurvePoint {
    pub x: f32,
    pub y: f32,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct MaskPoint {
    pub x: f32,
    pub y: f32,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MaskOverlay {
    pub width: u32,
    pub height: u32,
    pub alpha: Vec<u8>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Curve {
    pub points: Vec<CurvePoint>,
    pub samples: Vec<CurvePoint>,
}

fn curve(curve: &ToneCurve) -> Curve {
    let point = |[x, y]: [f32; 2]| CurvePoint { x, y };
    Curve {
        points: curve.points.iter().copied().map(point).collect(),
        samples: curve.sampled(CURVE_SAMPLES).into_iter().map(point).collect(),
    }
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct CurveInsert {
    pub index: u32,
    pub added: bool,
    pub curve: Curve,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct PresetInfo {
    pub id: String,
    pub name: String,
    pub group: String,
    pub is_builtin: bool,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ProfileInfo {
    pub name: String,
    pub camera: String,
    pub is_hdr: bool,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct PhotoInfo {
    pub name: String,
    pub path: String,
    pub camera: String,
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct History {
    pub can_undo: bool,
    pub can_redo: bool,
    pub unsaved: bool,
}

impl From<&EditSession> for History {
    fn from(session: &EditSession) -> Self {
        Self {
            can_undo: session.can_undo(),
            can_redo: session.can_redo(),
            unsaved: session.has_unsaved_changes(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct EditorState {
    pub photo: Option<PhotoInfo>,
    pub controls: Vec<Control>,
    pub curve: Option<Curve>,
    pub history: Option<History>,
    pub profiles: Vec<ProfileInfo>,
    pub active_profile: Option<String>,
    pub hdr: bool,
    pub ai_denoise: bool,
    pub ai_upscale: bool,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct Opened {
    pub revision: u64,
    pub state: EditorState,
}

#[derive(Debug, uniffi::Record)]
pub struct Frame {
    pub revision: u64,
    pub draft: bool,
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
    pub gpu: bool,
    pub render_ms: f64,
    pub region: Option<Vec<u32>>,
}

#[uniffi::export(callback_interface)]
pub trait FrameSink: Send + Sync {
    fn frame(&self, frame: Frame);
    fn failed(&self, revision: u64, message: String);
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct RecipeExportFlags {
    pub uses_ai_denoise: bool,
    pub uses_ai_upscale: bool,
    pub uses_hdr: bool,
}

struct RendererPool {
    ctx: Context,
    pool: Mutex<Vec<Renderer>>,
    max_cached: usize,
}

impl RendererPool {
    fn new(ctx: Context, max_cached: usize) -> Self {
        Self {
            ctx,
            pool: Mutex::new(Vec::with_capacity(max_cached)),
            max_cached,
        }
    }

    fn render(
        &self,
        image: &rawmakase_core::Image,
        recipe: &Recipe,
        view: View,
        cancel: Cancel<'_>,
    ) -> rawmakase_core::Result<rawmakase_core::Frame> {
        let mut renderer = {
            let mut guard = self.pool.lock().unwrap_or_else(|e| e.into_inner());
            guard.pop()
        }
        .unwrap_or_else(|| self.ctx.renderer());

        let result = renderer.render(image, recipe, view, cancel);

        if let Ok(mut guard) = self.pool.lock() {
            if guard.len() < self.max_cached {
                guard.push(renderer);
            }
        }
        result
    }
}

struct CachedFullRecipe {
    key: u64,
    core: Recipe,
    full: rawmakase_model::model::recipe::Recipe,
    fast_profile: bool,
}

struct CachedGuideFrame {
    key: u64,
    core: Recipe,
    sel_full: rawmakase_model::model::recipe::Recipe,
    rgba: Arc<Vec<u8>>,
    width: u32,
    height: u32,
}

#[derive(uniffi::Object)]
pub struct Editor {
    ctx: Context,
    editor: rawmakase_core::Editor,
    defaults: Defaults,
    presets: Vec<Preset>,
    ai_denoise: rawmakase_core::AiDenoise,
    ai_upscale: rawmakase_core::AiUpscale,
    render_pool: Arc<RendererPool>,
    export_backend: Arc<rawmakase_engine::develop::ExportBackend>,
    lenses: Arc<rawmakase_decode::photo::LensProfiles>,
    decode_cache: rawmakase_decode::decode_cache::DecodeCache,
    full_recipe_cache: Mutex<Option<CachedFullRecipe>>,
    metadata_cache: Mutex<Option<(u64, Arc<rawmakase_model::camera_data::Metadata>)>>,
    guide_frame_cache: Mutex<Option<CachedGuideFrame>>,
}

#[uniffi::export]
impl Editor {
    #[uniffi::constructor]
    pub fn new(config: Config, sink: Box<dyn FrameSink>) -> Result<Arc<Self>> {
        let local_data = rawmakase_protocol::paths::local_data_dir();
        let ort_candidates = ai_models::load_options().runtime;
        let data_dirs = [PathBuf::from(&config.data_dir), local_data.clone()];
        let decoded_limit = 1536 * 1024 * 1024; // 1.5 GiB so 45-61 MP full-res RAW decodes fit without thrashing
        let ctx = Context::builder()
            .data_dirs(data_dirs.clone())
            .local_data_dir(local_data)
            .onnx_runtimes(ort_candidates)
            .cache(
                &config.cache_dir,
                CacheLimits {
                    decoded: decoded_limit,
                    ai_denoise: 1024 * 1024 * 1024, // 1 GiB (down from 10 GiB default)
                },
                &config.build_id,
            )
            .gpu(if config.gpu { Gpu::default() } else { Gpu::Off })
            .gpu_exports(config.gpu)
            .build()?;
        let (presets, _) = ctx.presets();
        let (editor, renders) = rawmakase_core::Editor::new(&ctx);
        std::thread::Builder::new()
            .name("duckdevelop-render".into())
            .spawn(move || {
                let mut renders = renders;
                renders.run(|rendered| match rendered {
                    Rendered::Frame { tag, frame, took } => {
                        let started = Instant::now();
                        let (draft, gpu) = (frame.is_draft(), frame.on_gpu());
                        let (width, height) = (frame.width(), frame.height());
                        let region = match frame.view() {
                            View::Region(r) => Some(r.to_vec()),
                            _ => None,
                        };
                        let rgba = frame.into_rgba8();
                        sink.frame(Frame {
                            revision: tag,
                            draft,
                            width,
                            height,
                            rgba,
                            gpu,
                            render_ms: (took + started.elapsed()).as_secs_f64() * 1000.,
                            region,
                        });
                    }
                    Rendered::Failed { tag, error } => sink.failed(tag, format!("{error:#}")),
                })
            })
            .map_err(|e| EditorError::Thread {
                message: e.to_string(),
            })?;
        let defaults = ctx.raw_defaults(&RawDefaults::default());
        let ai_denoise = ctx.ai_denoise();
        if rawmakase_core::AiDenoise::neural_engine_available() {
            ai_denoise.set_neural_engine(true);
        }
        let ai_upscale = ctx.ai_upscale();
        let render_pool = Arc::new(RendererPool::new(ctx.clone(), 4));
        let export_backend = Arc::new(if config.gpu {
            rawmakase_engine::develop::ExportBackend::auto()
        } else {
            rawmakase_engine::develop::ExportBackend::cpu_only()
        });
        let lenses = Arc::new(rawmakase_decode::photo::LensProfiles::in_data_dirs(&data_dirs));
        let decode_cache = rawmakase_decode::decode_cache::DecodeCache::under(
            std::path::Path::new(&config.cache_dir),
            decoded_limit,
            &config.build_id,
        );
        Ok(Arc::new(Self {
            ctx,
            editor,
            defaults,
            presets,
            ai_denoise,
            ai_upscale,
            render_pool,
            export_backend,
            lenses,
            decode_cache,
            full_recipe_cache: Mutex::new(None),
            metadata_cache: Mutex::new(None),
            guide_frame_cache: Mutex::new(None),
        }))
    }

    pub fn presets(&self) -> Vec<PresetInfo> {
        self.presets
            .iter()
            .map(|p| PresetInfo {
                id: p.id().to_owned(),
                name: p.name().to_owned(),
                group: p.group().to_owned(),
                is_builtin: p.is_builtin(),
            })
            .collect()
    }

    pub fn set_view_region(&self, x: u32, y: u32, width: u32, height: u32) {
        let _ = self
            .editor
            .set_view(View::Region([x, y, width.max(1), height.max(1)]));
    }

    pub fn ask(&self) -> u64 {
        self.editor.ask().get()
    }

    pub fn open(&self, key: u64, path: String, recipe_path: Option<String>) -> Result<Opened> {
        if let Ok(mut guard) = self.guide_frame_cache.lock() {
            *guard = None;
        }
        if let Ok(mut guard) = self.full_recipe_cache.lock() {
            *guard = None;
        }
        if let Ok(mut guard) = self.metadata_cache.lock() {
            *guard = None;
        }
        let loaded_recipe = match recipe_path {
            Some(ref p) if std::path::Path::new(p).exists() => {
                Some(load_and_prune_recipe(p)?)
            }
            _ => None,
        };
        let opened = self.editor.open(
            PhotoKey::from_u64(key),
            path,
            &self.defaults,
            loaded_recipe,
        )?;
        Ok(Opened {
            revision: opened.revision,
            state: self.read(key, state)?,
        })
    }

    pub fn set_view(&self, max_edge: u32) {
        self.editor.set_view(match max_edge {
            0 => View::Full,
            edge => View::Fit(edge),
        });
    }

    pub fn set_parameter(&self, key: u64, name: String, value: f32, held: bool) -> Result<Control> {
        let id = parameter(name)?;
        self.edit(key, held, |photo, recipe| {
            photo.set(recipe, id, value)?;
            Ok(photo.control(recipe, id).into())
        })
    }

    /// Sets multiple standard develop parameters in a single edit transaction & single render pass.
    pub fn set_parameters_batch(
        &self,
        key: u64,
        names: Vec<String>,
        values: Vec<f32>,
    ) -> Result<EditorState> {
        let count = names.len().min(values.len());
        let mut pairs = Vec::with_capacity(count);
        for i in 0..count {
            if let Ok(id) = parameter(names[i].clone()) {
                pairs.push((id, values[i]));
            }
        }
        if !pairs.is_empty() {
            self.edit(key, false, |photo, recipe| {
                for &(id, val) in &pairs {
                    let _ = photo.set(recipe, id, val);
                }
                Ok(())
            })?;
        }
        self.read(key, state)
    }

    /// Applies an entire batch of extended adjustments (HSL, Grading, Parametric, Gray Mix,
    /// Monochrome, Lens, Vignette, Levels, etc.) in a single transaction, single JSON round-trip,
    /// single undo step, and single render pass.
    pub fn apply_extended_batch(
        &self,
        key: u64,
        batch: ExtendedBatchUpdate,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            extended::apply_extended_batch(full, &batch);
            Ok(())
        })
    }

    pub fn reset_parameter(&self, key: u64, name: String) -> Result<Control> {
        let id = parameter(name)?;
        self.editor.reset(PhotoKey::from_u64(key), id)?;
        self.read(key, |c| c.photo().control(c.session().recipe(), id).into())
    }

    pub fn auto_tone(&self, key: u64) -> Result<EditorState> {
        let snap = self.editor.snapshot(PhotoKey::from_u64(key))?;
        let next = snap
            .photo()
            .auto_tone(snap.recipe(), snap.image(), Cancel::NEVER)?;
        self.edit(key, false, |_, recipe| {
            *recipe = next;
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn auto_white_balance(&self, key: u64) -> Result<EditorState> {
        let snap = self.editor.snapshot(PhotoKey::from_u64(key))?;
        let next = snap
            .photo()
            .auto_white_balance(snap.recipe(), snap.image(), Cancel::NEVER)?;
        self.edit(key, false, |_, recipe| {
            *recipe = next;
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn reset_all(&self, key: u64) -> Result<EditorState> {
        let fresh = self.read(key, |c| c.photo().starting_recipe(&self.defaults))??;
        self.edit(key, false, |_, recipe| {
            *recipe = fresh.recipe;
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn apply_preset(&self, key: u64, preset_id: String) -> Result<EditorState> {
        let preset = self
            .presets
            .iter()
            .find(|p| p.id() == preset_id)
            .cloned()
            .ok_or(EditorError::UnknownPreset { id: preset_id })?;
        let snap = self.editor.snapshot(PhotoKey::from_u64(key))?;
        let applied = snap
            .photo()
            .apply_preset(snap.recipe(), &preset, Some(snap.image()))?;
        self.edit(key, false, |_, recipe| {
            *recipe = applied.recipe;
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn set_profile(&self, key: u64, profile_name: String) -> Result<EditorState> {
        self.edit(key, false, |photo, recipe| {
            let profile = photo
                .profiles()
                .iter()
                .find(|p| p.name() == profile_name)
                .ok_or_else(|| EditorError::UnknownProfile {
                    name: profile_name.clone(),
                })?;
            photo.set_profile(recipe, profile)?;
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn set_hdr(&self, key: u64, enabled: bool) -> Result<EditorState> {
        self.edit(key, false, |_, recipe| {
            if enabled && recipe.ai_upscale() {
                recipe.set_ai_upscale(false);
            }
            recipe.set_hdr(enabled);
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn set_ai_denoise(&self, key: u64, enabled: bool) -> Result<EditorState> {
        self.edit(key, false, |_, recipe| {
            if enabled && recipe.ai_upscale() {
                recipe.set_ai_upscale(false);
            }
            recipe.set_ai_denoise(enabled);
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn set_ai_upscale(&self, key: u64, enabled: bool) -> Result<EditorState> {
        self.edit(key, false, |_, recipe| {
            if enabled && recipe.ai_denoise() {
                recipe.set_ai_denoise(false);
            }
            recipe.set_ai_upscale(enabled);
            Ok(())
        })?;
        self.read(key, state)
    }

    /// Exports the current Develop grade, profile, and look as an Adobe/DaVinci `.cube` 3D LUT.
    pub fn export_cube_lut(&self, key: u64, path: String, size: u32, title: String) -> Result<()> {
        let clamped_size = match size {
            17 | 33 | 65 => size,
            0 => rawmakase_engine::develop::DEFAULT_LUT_SIZE,
            other => other.clamp(2, 65),
        };
        let (full, photo_path) = self.read_full_recipe_and_path(key)?;
        let meta = self.cached_metadata(key, &photo_path)?;
        let text = rawmakase_engine::develop::export_cube_lut(
            &full,
            &meta,
            clamped_size,
            &title,
        )
        .map_err(|e| EditorError::Library {
            kind: Kind::Invalid,
            message: format!("{e}"),
        })?;
        let dest = std::path::PathBuf::from(&path);
        if let Some(parent) = dest.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        std::fs::write(&dest, text.as_bytes()).map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: format!("Could not write .cube LUT to {path}: {e}"),
        })?;
        Ok(())
    }

    pub fn curve_insert(&self, key: u64, x: f32, y: f32) -> Result<CurveInsert> {
        self.edit(key, true, |_, recipe| {
            let inserted = recipe.curve_mut().insert([x, y]);
            Ok(CurveInsert {
                index: inserted.index() as u32,
                added: matches!(inserted, Inserted::Added(_)),
                curve: curve(recipe.curve()),
            })
        })
    }

    pub fn curve_move(&self, key: u64, index: u32, x: f32, y: f32, held: bool) -> Result<Curve> {
        self.edit(key, held, |_, recipe| {
            let mut points = recipe.curve_mut();
            if !points.move_point(index as usize, [x, y]) {
                return Err(EditorError::NoSuchPoint { index });
            }
            Ok(curve(&points))
        })
    }

    pub fn curve_remove(&self, key: u64, index: u32) -> Result<Curve> {
        self.edit(key, false, |_, recipe| {
            recipe.curve_mut().remove(index as usize);
            Ok(curve(recipe.curve()))
        })
    }

    pub fn curve_reset(&self, key: u64) -> Result<Curve> {
        self.edit(key, false, |_, recipe| {
            *recipe.curve_mut() = ToneCurve::default();
            Ok(curve(recipe.curve()))
        })
    }

    pub fn release(&self, key: u64) {
        self.editor.release(PhotoKey::from_u64(key));
    }

    pub fn undo(&self, key: u64) -> Result<EditorState> {
        self.editor.undo(PhotoKey::from_u64(key))?;
        self.read(key, state)
    }

    pub fn redo(&self, key: u64) -> Result<EditorState> {
        self.editor.redo(PhotoKey::from_u64(key))?;
        self.read(key, state)
    }

    pub fn history(&self) -> Option<History> {
        self.editor.read_shown(|c| c.session().into())
    }

    pub fn state(&self) -> EditorState {
        self.editor.read_shown(state).unwrap_or(EditorState {
            photo: None,
            controls: Vec::new(),
            curve: None,
            history: None,
            profiles: Vec::new(),
            active_profile: None,
            hdr: false,
            ai_denoise: false,
            ai_upscale: false,
        })
    }

    pub fn snapshot(&self, key: u64) -> Result<Arc<Snapshot>> {
        Ok(Arc::new(Snapshot {
            snap: self.editor.snapshot(PhotoKey::from_u64(key))?,
            ai_denoise: self.ai_denoise.clone(),
            ai_upscale: self.ai_upscale.clone(),
            render_pool: Arc::clone(&self.render_pool),
            export_backend: Arc::clone(&self.export_backend),
            lenses: Arc::clone(&self.lenses),
            decode_cache: self.decode_cache.clone(),
        }))
    }

    pub fn save_edit(&self, key: u64, path: String) -> Result<()> {
        Ok(self
            .editor
            .save(PhotoKey::from_u64(key), |recipe| recipe.save_to(&path))??)
    }

    // MARK: - Extended Develop State (Crop, HSL, Grading, Lens, Retouch, Red-Eye, Masks)

    pub fn extended_state(&self, key: u64) -> Result<ExtendedState> {
        let full = self.read_full_recipe(key)?;
        Ok(extract_extended_from_full(&full))
    }

    pub fn mask_overlay_weights(
        &self,
        key: u64,
        mask_index: u32,
        max_edge: u32,
    ) -> Result<Option<MaskOverlay>> {
        let snap = self.editor.snapshot(PhotoKey::from_u64(key))?;
        let edge = if max_edge == 0 {
            0
        } else {
            max_edge.clamp(64, 4096)
        };
        match snap
            .image()
            .mask_overlay_weights(snap.recipe(), mask_index as usize, edge)?
        {
            Some((width, height, alpha)) => Ok(Some(MaskOverlay {
                width,
                height,
                alpha,
            })),
            None => Ok(None),
        }
    }

    /// Warps an arbitrary uncropped `[0, 1]²` coverage mask (e.g. live SAM Object
    /// preview or live Depth Range preview) through RAWmakase's EXACT lens distortion,
    /// crop, straighten, transform, rotation, and flip pipeline so the on-canvas preview
    /// aligns 100% pixel-for-pixel with the displayed photo.
    pub fn warp_mask_preview(
        &self,
        key: u64,
        width: u32,
        height: u32,
        coverage: &[u8],
        max_edge: u32,
    ) -> Result<MaskOverlay> {
        let sw = width as usize;
        let sh = height as usize;
        if sw == 0 || sh == 0 || coverage.len() < sw * sh {
            return Err(EditorError::Library {
                kind: Kind::Invalid,
                message: "Invalid mask dimensions for preview warp".into(),
            });
        }
        let snap = self.editor.snapshot(PhotoKey::from_u64(key))?;
        let recipe = snap.recipe();
        let edge = if max_edge == 0 {
            640
        } else {
            max_edge.clamp(64, 2048)
        };
        let (out_w_u32, out_h_u32) = snap
            .image()
            .size_in(recipe, View::Fit(edge))
            .unwrap_or((width, height));
        let ow = (out_w_u32 as usize).max(1);
        let oh = (out_h_u32 as usize).max(1);
        let mut alpha = vec![0u8; ow * oh];
        let inv_ow = 1.0 / ow as f32;
        let inv_oh = 1.0 / oh as f32;
        let sw_f = (sw - 1) as f32;
        let sh_f = (sh - 1) as f32;

        // Batch-map all (u, v) pixel centers in ONE ViewMapping::new() call off-lock instead of
        // reconstructing LensMap on every single pixel (~270k times for a 640px preview).
        let mut points_uv = Vec::with_capacity(ow * oh * 2);
        for oy in 0..oh {
            let v = (oy as f32 + 0.5) * inv_oh;
            for ox in 0..ow {
                let u = (ox as f32 + 0.5) * inv_ow;
                points_uv.push(u);
                points_uv.push(v);
            }
        }
        let mapped = snap.image().view_points_to_image(recipe, &points_uv);

        use rayon::prelude::*;
        alpha
            .par_iter_mut()
            .enumerate()
            .for_each(|(idx, dst)| {
                let ix = mapped[idx * 2];
                let iy = mapped[idx * 2 + 1];
                if !(0.0..=1.0).contains(&ix) || !(0.0..=1.0).contains(&iy) {
                    return;
                }
                let fx = (ix * sw_f).clamp(0.0, sw_f);
                let fy = (iy * sh_f).clamp(0.0, sh_f);
                let x0 = fx.floor() as usize;
                let y0 = fy.floor() as usize;
                let x1 = (x0 + 1).min(sw - 1);
                let y1 = (y0 + 1).min(sh - 1);
                let wx = fx - x0 as f32;
                let wy = fy - y0 as f32;

                let v00 = coverage[y0 * sw + x0] as f32;
                let v10 = coverage[y0 * sw + x1] as f32;
                let v01 = coverage[y1 * sw + x0] as f32;
                let v11 = coverage[y1 * sw + x1] as f32;
                let top = v00 * (1.0 - wx) + v10 * wx;
                let bot = v01 * (1.0 - wx) + v11 * wx;
                *dst = (top * (1.0 - wy) + bot * wy).round().clamp(0.0, 255.0) as u8;
            });
        Ok(MaskOverlay {
            width: ow as u32,
            height: oh as u32,
            alpha,
        })
    }

    pub fn mask_view_to_image(&self, key: u64, u: f32, v: f32) -> Result<MaskPoint> {
        self.read(key, |c| {
            let [x, y] = c.image().view_to_image(c.session().recipe(), u, v);
            MaskPoint { x, y }
        })
    }

    pub fn mask_image_to_view(&self, key: u64, x: f32, y: f32) -> Result<MaskPoint> {
        self.read(key, |c| {
            let [u, v] = c.image().image_to_view(c.session().recipe(), x, y);
            MaskPoint { x: u, y: v }
        })
    }

    /// Batch version of `mask_image_to_view`: maps packed `[x0, y0, x1, y1, ...]`
    /// image-space points to packed `[u0, v0, u1, v1, ...]` view-space coordinates
    /// in ONE `ViewMapping` build instead of constructing `ViewMapping` per point.
    pub fn mask_image_points_to_view(&self, key: u64, points_xy: Vec<f32>) -> Result<Vec<f32>> {
        let pair_count = points_xy.len() / 2;
        if pair_count == 0 {
            return Ok(Vec::new());
        }
        let (full, photo_path) = self.read_full_recipe_and_path(key)?;
        if let Ok(meta) = self.cached_metadata(key, &photo_path) {
            // Use single ViewMapping::for_metadata whenever external Lensfun profile isn't required
            // (or is already present on cached metadata).
            if !full.lens_profile || meta.lens.is_some() {
                let resolved = full.resolved(&meta);
                let mapping =
                    rawmakase_engine::develop::ViewMapping::for_metadata(&meta, &resolved);
                let mut out = Vec::with_capacity(pair_count * 2);
                for chunk in points_xy.chunks_exact(2) {
                    let [u, v] = mapping.to_view([chunk[0], chunk[1]]);
                    out.push(u);
                    out.push(v);
                }
                return Ok(out);
            }
        }
        let snap = self.editor.snapshot(PhotoKey::from_u64(key))?;
        let mut out = Vec::with_capacity(pair_count * 2);
        for chunk in points_xy.chunks_exact(2) {
            let [u, v] = snap.image().image_to_view(snap.recipe(), chunk[0], chunk[1]);
            out.push(u);
            out.push(v);
        }
        Ok(out)
    }

    pub fn mask_view_radius(&self, key: u64, x: f32, y: f32, radius: f32) -> Result<MaskPoint> {
        self.read(key, |c| {
            let [rx, ry] = c.image().view_radius(c.session().recipe(), x, y, radius);
            MaskPoint { x: rx, y: ry }
        })
    }

    pub fn mask_view_points_to_image(&self, key: u64, points_uv: Vec<f32>) -> Result<Vec<f32>> {
        self.read(key, |c| {
            c.image()
                .view_points_to_image(c.session().recipe(), &points_uv)
        })
    }

    pub fn mask_image_aspect(&self, key: u64) -> Result<f32> {
        self.read(key, |c| c.image().image_aspect())
    }

    pub fn apply_wb_preset(&self, key: u64, preset: String) -> Result<EditorState> {
        let (temp, tint) = match preset.as_str() {
            "Daylight" => (5500.0f32, 10.0f32),
            "Cloudy" => (6500.0, 10.0),
            "Shade" => (7500.0, 10.0),
            "Tungsten" => (2850.0, 0.0),
            "Fluorescent" => (3800.0, 21.0),
            "Flash" => (5500.0, 0.0),
            _ => {
                // "As Shot" — reset Temp & Tint to camera's starting recipe values
                let defaults = self.defaults.clone();
                self.edit(key, false, |photo, recipe| {
                    let start = photo.starting_recipe(&defaults)?.recipe;
                    let def_t = photo.control(&start, Parameter::Temperature).value;
                    let def_ti = photo.control(&start, Parameter::Tint).value;
                    photo.set(recipe, Parameter::Temperature, def_t)?;
                    photo.set(recipe, Parameter::Tint, def_ti)?;
                    Ok(())
                })?;
                return self.read(key, state);
            }
        };
        self.edit(key, false, |photo, recipe| {
            let t_ctrl = photo.control(recipe, Parameter::Temperature);
            // RAW uses Kelvin (2000..50000), rendered JPEG uses relative (-100..100)
            if t_ctrl.max > 1000.0 {
                photo.set(recipe, Parameter::Temperature, temp)?;
                photo.set(recipe, Parameter::Tint, tint)?;
            } else {
                let rel_temp = ((temp - 5500.0) / 50.0).clamp(-100.0, 100.0);
                photo.set(recipe, Parameter::Temperature, rel_temp)?;
                photo.set(recipe, Parameter::Tint, tint.clamp(-100.0, 100.0))?;
            }
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn sample_wb_from_rgb(&self, key: u64, r: f32, g: f32, b: f32) -> Result<EditorState> {
        let r = sanitize_f32(r, 0.5).max(0.01);
        let g = sanitize_f32(g, 0.5).max(0.01);
        let b = sanitize_f32(b, 0.5).max(0.01);
        // Compute neutral shift in mireds / green-magenta
        let rb_ratio = (b / r).ln();
        let gm_ratio = (g / (0.5 * (r + b))).ln();
        self.edit(key, false, |photo, recipe| {
            let t_ctrl = photo.control(recipe, Parameter::Temperature);
            let ti_ctrl = photo.control(recipe, Parameter::Tint);
            if t_ctrl.max > 1000.0 {
                let new_temp = (t_ctrl.value * (1.0 + rb_ratio * 0.65)).clamp(t_ctrl.min, t_ctrl.max);
                let new_tint = (ti_ctrl.value + gm_ratio * 90.0).clamp(ti_ctrl.min, ti_ctrl.max);
                photo.set(recipe, Parameter::Temperature, new_temp)?;
                photo.set(recipe, Parameter::Tint, new_tint)?;
            } else {
                let new_temp = (t_ctrl.value + rb_ratio * 55.0).clamp(t_ctrl.min, t_ctrl.max);
                let new_tint = (ti_ctrl.value + gm_ratio * 55.0).clamp(ti_ctrl.min, ti_ctrl.max);
                photo.set(recipe, Parameter::Temperature, new_temp)?;
                photo.set(recipe, Parameter::Tint, new_tint)?;
            }
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn set_crop(
        &self,
        key: u64,
        left: f32,
        top: f32,
        right: f32,
        bottom: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            let l = sanitize_f32(left, 0.0).clamp(0.0, 0.95);
            let t = sanitize_f32(top, 0.0).clamp(0.0, 0.95);
            let r = sanitize_f32(right, 1.0).clamp(l + 0.05, 1.0);
            let b = sanitize_f32(bottom, 1.0).clamp(t + 0.05, 1.0);
            full.crop = [l, t, r, b];
            Ok(())
        })
    }

    pub fn set_straighten(&self, key: u64, angle: f32, held: bool) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            full.straighten = clamp_finite(angle, -45.0, 45.0, 0.0);
            full.straighten_auto = None;
            Ok(())
        })
    }

    pub fn auto_straighten_frame(
        &self,
        key: u64,
        rgba: &[u8],
        width: u32,
        height: u32,
    ) -> Result<ExtendedState> {
        let angle = extended::estimate_straighten_angle(rgba, width, height);
        self.set_straighten(key, angle, false)
    }

    pub fn rotate_90(&self, key: u64, clockwise: bool) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.rotation = if clockwise {
                (full.rotation + 1) % 4
            } else {
                (full.rotation + 3) % 4
            };
            Ok(())
        })
    }

    pub fn flip_axis(&self, key: u64, horizontal: bool) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if horizontal {
                full.flip_x = !full.flip_x;
            } else {
                full.flip_y = !full.flip_y;
            }
            Ok(())
        })
    }

    pub fn set_constrain_crop(&self, key: u64, on: bool) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.constrain_crop = on;
            Ok(())
        })
    }

    pub fn reset_crop(&self, key: u64) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.crop = [0.0, 0.0, 1.0, 1.0];
            full.straighten = 0.0;
            full.straighten_auto = None;
            full.rotation = 0;
            full.flip_x = false;
            full.flip_y = false;
            Ok(())
        })
    }

    pub fn set_parametric(
        &self,
        key: u64,
        index: u8,
        value: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(slot) = full.effects.parametric.get_mut(index as usize) {
                *slot = clamp_finite(value, -1.0, 1.0, 0.0);
            }
            Ok(())
        })
    }

    pub fn set_curve_saturation(&self, key: u64, value: f32, held: bool) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            full.curve_saturation = clamp_finite(value, 0.0, 2.0, 1.0);
            Ok(())
        })
    }

    pub fn set_hsl(
        &self,
        key: u64,
        channel: u8,
        component: u8,
        value: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(row) = full.hsl.get_mut(channel as usize) {
                if let Some(slot) = row.get_mut(component as usize) {
                    *slot = clamp_finite(value, -1.0, 1.0, 0.0);
                }
            }
            Ok(())
        })
    }

    pub fn set_grading_wheel(
        &self,
        key: u64,
        region: u8,
        hue: f32,
        saturation: f32,
        luminance: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            let g = [
                sanitize_f32(hue, 0.0).rem_euclid(1.0),
                clamp_finite(saturation, 0.0, 1.0, 0.0),
                clamp_finite(luminance, -1.0, 1.0, 0.0),
            ];
            match region {
                0 => full.grading[0] = g,
                1 => full.grading[1] = g,
                2 => full.grading[2] = g,
                _ => full.effects.global_grade = g,
            }
            Ok(())
        })
    }

    pub fn set_grading_blend_balance(
        &self,
        key: u64,
        blending: f32,
        balance: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            full.effects.blending = clamp_finite(blending, 0.0, 1.0, 0.5);
            full.effects.balance = clamp_finite(balance, -1.0, 1.0, 0.0);
            Ok(())
        })
    }

    pub fn set_lens_flag(&self, key: u64, flag: String, on: bool) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            match flag.as_str() {
                "builtin" => full.lens_builtin = on,
                "profile" => full.lens_profile = on,
                "ca" => full.lens_ca = on,
                _ => {}
            }
            Ok(())
        })
    }

    pub fn set_lens_slider(
        &self,
        key: u64,
        name: String,
        value: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            match name.as_str() {
                "distortion" => full.lens_distortion = clamp_finite(value, 0.0, 2.0, 1.0),
                "vignetting" => full.lens_vignetting = clamp_finite(value, 0.0, 2.0, 1.0),
                "manual_distortion" => {
                    full.lens_manual_distortion = clamp_finite(value, -1.0, 1.0, 0.0)
                }
                "defringe_purple" => full.effects.defringe[0] = clamp_finite(value, 0.0, 1.0, 0.0),
                "defringe_green" => full.effects.defringe[1] = clamp_finite(value, 0.0, 1.0, 0.0),
                "lens_vignette" => {
                    full.effects.lens_vignette = clamp_finite(value, -1.0, 1.0, 0.0)
                }
                "lens_vignette_midpoint" => {
                    full.effects.lens_vignette_midpoint = clamp_finite(value, 0.0, 1.0, 0.5)
                }
                _ => {}
            }
            Ok(())
        })
    }

    pub fn set_vignette_style(&self, key: u64, style: u8) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.effects.vignette_style = extended::vignette_style_from_code(style);
            Ok(())
        })
    }

    pub fn set_effect_extra(
        &self,
        key: u64,
        name: String,
        value: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            match name.as_str() {
                "vignette_roundness" => full.effects.vignette_roundness = sanitize_f32(value, 0.0).clamp(-1.0, 1.0),
                "vignette_highlights" => full.effects.vignette_highlights = sanitize_f32(value, 0.0).clamp(0.0, 1.0),
                "profile_amount" => full.profile_amount = sanitize_f32(value, 1.0).clamp(0.0, 2.0),
                "defringe_purple_low" => {
                    let hi = sanitize_f32(full.effects.defringe_ranges[0][1], 1.0).clamp(0.01, 1.0);
                    full.effects.defringe_ranges[0][0] = sanitize_f32(value, 0.0).clamp(0.0, hi - 0.01);
                }
                "defringe_purple_high" => {
                    let lo = sanitize_f32(full.effects.defringe_ranges[0][0], 0.0).clamp(0.0, 0.99);
                    full.effects.defringe_ranges[0][1] = sanitize_f32(value, 1.0).clamp(lo + 0.01, 1.0);
                }
                "defringe_green_low" => {
                    let hi = sanitize_f32(full.effects.defringe_ranges[1][1], 1.0).clamp(0.01, 1.0);
                    full.effects.defringe_ranges[1][0] = sanitize_f32(value, 0.0).clamp(0.0, hi - 0.01);
                }
                "defringe_green_high" => {
                    let lo = sanitize_f32(full.effects.defringe_ranges[1][0], 0.0).clamp(0.0, 0.99);
                    full.effects.defringe_ranges[1][1] = sanitize_f32(value, 1.0).clamp(lo + 0.01, 1.0);
                }
                _ => {}
            }
            Ok(())
        })
    }

    pub fn reroll_grain_seed(&self, key: u64) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.effects.grain_seed = full.effects.grain_seed.wrapping_mul(1664525).wrapping_add(1013904223);
            Ok(())
        })
    }

    pub fn set_monochrome(&self, key: u64, on: bool) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.effects.monochrome = on;
            Ok(())
        })
    }

    pub fn set_gray_mix(&self, key: u64, channel: u8, value: f32, held: bool) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            let idx = (channel as usize).min(7);
            full.effects.gray_mix[idx] = clamp_finite(value, -1.0, 1.0, 0.0);
            Ok(())
        })
    }

    pub fn add_point_color_rgb(&self, key: u64, r: f32, g: f32, b: f32) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if extended::can_add_point_color(full.point_colors.len()) {
                full.point_colors.push(extended::make_point_color_from_srgb(r, g, b));
            }
            Ok(())
        })
    }

    pub fn update_point_color(
        &self,
        key: u64,
        index: u32,
        hue_shift: f32,
        sat_shift: f32,
        lum_shift: f32,
        range: f32,
        variance: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(pc) = full.point_colors.get_mut(index as usize) {
                pc.shift = [
                    clamp_finite(hue_shift, -1.0, 1.0, 0.0),
                    clamp_finite(sat_shift, -1.0, 1.0, 0.0),
                    clamp_finite(lum_shift, -1.0, 1.0, 0.0),
                ];
                pc.range = clamp_finite(range, 0.0, 1.0, 0.5);
                pc.variance = clamp_finite(variance, -1.0, 1.0, 0.0);
            }
            Ok(())
        })
    }

    pub fn delete_point_color(&self, key: u64, index: u32) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            let idx = index as usize;
            if idx < full.point_colors.len() {
                full.point_colors.remove(idx);
            }
            Ok(())
        })
    }

    pub fn photo_lens_name(&self, key: u64) -> String {
        self.read(key, |c| c.photo().metadata().lens.clone())
            .unwrap_or_default()
    }

    /// Installs an external lens profile (`.lcp` / `.xml`) into DuckDevelop's local `lens-profiles` folder.
    pub fn import_lens_profile(&self, source_path: String) -> Result<String> {
        let src = PathBuf::from(&source_path);
        let file_name = src
            .file_name()
            .ok_or_else(|| EditorError::Library {
                kind: Kind::Invalid,
                message: "Invalid lens profile path.".into(),
            })?
            .to_owned();
        let dest_dir = rawmakase_protocol::paths::local_data_dir().join("lens-profiles");
        std::fs::create_dir_all(&dest_dir).map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: e.to_string(),
        })?;
        let dest = dest_dir.join(&file_name);
        std::fs::copy(&src, &dest).map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: e.to_string(),
        })?;
        Ok(file_name.to_string_lossy().into_owned())
    }

    // MARK: - Spot Removal (Heal & Clone)

    pub fn add_spot(
        &self,
        key: u64,
        is_clone: bool,
        cx: f32,
        cy: f32,
        sx: f32,
        sy: f32,
        radius: f32,
        feather: f32,
        opacity: f32,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.retouch.push(extended::make_spot_op(
                is_clone, cx, cy, sx, sy, radius, feather, opacity,
            ));
            Ok(())
        })
    }

    pub fn update_spot(
        &self,
        key: u64,
        index: u32,
        is_clone: bool,
        cx: f32,
        cy: f32,
        sx: f32,
        sy: f32,
        radius: f32,
        feather: f32,
        opacity: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(slot) = full.retouch.get_mut(index as usize) {
                *slot = extended::make_spot_op(
                    is_clone, cx, cy, sx, sy, radius, feather, opacity,
                );
            }
            Ok(())
        })
    }

    pub fn remove_spot(&self, key: u64, index: u32) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            let i = index as usize;
            if i < full.retouch.len() {
                full.retouch.remove(i);
            }
            Ok(())
        })
    }

    pub fn clear_spots(&self, key: u64) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.retouch.clear();
            Ok(())
        })
    }

    // MARK: - Red-Eye & Pet-Eye

    pub fn add_red_eye(
        &self,
        key: u64,
        is_pet: bool,
        cx: f32,
        cy: f32,
        rx: f32,
        ry: f32,
        pupil_size: f32,
        darken: f32,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.red_eye.push(extended::make_red_eye_op(
                is_pet, cx, cy, rx, ry, pupil_size, darken,
            ));
            Ok(())
        })
    }

    pub fn update_red_eye(
        &self,
        key: u64,
        index: u32,
        is_pet: bool,
        cx: f32,
        cy: f32,
        rx: f32,
        ry: f32,
        pupil_size: f32,
        darken: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(slot) = full.red_eye.get_mut(index as usize) {
                *slot = extended::make_red_eye_op(
                    is_pet, cx, cy, rx, ry, pupil_size, darken,
                );
            }
            Ok(())
        })
    }

    pub fn remove_red_eye(&self, key: u64, index: u32) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            let i = index as usize;
            if i < full.red_eye.len() {
                full.red_eye.remove(i);
            }
            Ok(())
        })
    }

    pub fn clear_red_eyes(&self, key: u64) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.red_eye.clear();
            Ok(())
        })
    }

    // MARK: - Masks & Per-Model AI Downloads

    pub fn add_shape_mask(
        &self,
        key: u64,
        kind: String,
        name: String,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        radius: f32,
        feather: f32,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            let group = extended::make_shape_mask_group(
                &kind, name, x0, y0, x1, y1, radius, feather,
            )?;
            full.masks.push(group);
            Ok(())
        })
    }

    pub fn add_ai_mask(
        &self,
        key: u64,
        kind: String,
        rgba: &[u8],
        width: u32,
        height: u32,
    ) -> Result<ExtendedState> {
        let (src_rgba, src_w, src_h) = self
            .render_mask_input_frame(key)
            .unwrap_or_else(|_| (Arc::new(rgba.to_vec()), width, height));
        let (bitmap_id, bw, bh) =
            ai_models::generate_mask_bitmap(&kind, &src_rgba, src_w, src_h, [0.0, 0.0, 1.0, 1.0])
                .map_err(|message| EditorError::Library {
                    kind: Kind::Other,
                    message,
                })?;
        let name = match kind.as_str() {
            "subject" => "Subject",
            "background" => "Background",
            "sky" => "Sky",
            _ => "AI Mask",
        }
        .to_string();
        self.mutate_extended(key, false, |full| {
            full.masks.push(extended::make_bitmap_mask_group(
                name, bitmap_id, bw, bh,
            ));
            Ok(())
        })
    }

    /// Renders the uncropped, camera-oriented RGB preview frame in `[0, 1]²`
    /// image space for Phase 2 Smart Masking (BiRefNet, SAM3, MediaPipe).
    pub fn render_mask_source_frame(&self, key: u64) -> Result<crate::ai_onnx::ProcessedRgbaImage> {
        let (rgba, width, height) = self.render_mask_input_frame(key)?;
        Ok(crate::ai_onnx::ProcessedRgbaImage {
            width,
            height,
            rgba: rgba.as_ref().clone(),
        })
    }

    /// Registers an arbitrary `[0..255]` greyscale coverage buffer as a native
    /// RAWmakase `BitmapMask` (either as a new mask group or as an Add/Subtract/Intersect
    /// component on `mask_index`).
    pub fn add_custom_bitmap_mask(
        &self,
        key: u64,
        name: String,
        mask_index: Option<u32>,
        op: String,
        width: u32,
        height: u32,
        coverage: &[u8],
    ) -> Result<ExtendedState> {
        use rawmakase_model::model::masks::{BITMAP_SAMPLING, BitmapMask, MaskComponent, MaskShape};
        use rawmakase_model::storage::bitmaps::Bitmap;
        use rawmakase_model::storage::mask_assets;

        if width == 0 || height == 0 || coverage.len() < (width as usize) * (height as usize) {
            return Err(EditorError::Library {
                kind: Kind::Invalid,
                message: "Invalid custom bitmap mask dimensions".into(),
            });
        }
        let bitmap = Bitmap {
            width,
            height,
            channels: 1,
            depth: 1,
            data: coverage[..(width as usize) * (height as usize)].to_vec(),
        };
        let bitmap_id = mask_assets::register(bitmap).map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: format!("Failed to register bitmap mask: {e}"),
        })?;

        self.mutate_extended(key, false, |full| {
            if let Some(m_idx) = mask_index {
                if let Some(group) = full.masks.get_mut(m_idx as usize) {
                    let shape = MaskShape::Bitmap(BitmapMask {
                        id: bitmap_id,
                        width,
                        height,
                        sampling: BITMAP_SAMPLING,
                        source: None,
                    });
                    let mut comp = MaskComponent::new(shape);
                    comp.op = extended::parse_mask_op(&op);
                    group.components.push(comp);
                    return Ok(());
                }
            }
            full.masks.push(extended::make_bitmap_mask_group(
                name, bitmap_id, width, height,
            ));
            Ok(())
        })
    }

    /// Replaces an existing native `BitmapMask` component's coverage in-place
    /// (preserving the mask group's local adjustments, invert, amount, and other
    /// components so users can re-edit SAM Object / Portrait / Refined masks later).
    pub fn replace_bitmap_mask_component(
        &self,
        key: u64,
        mask_index: u32,
        comp_index: u32,
        name: Option<String>,
        width: u32,
        height: u32,
        coverage: &[u8],
    ) -> Result<ExtendedState> {
        use rawmakase_model::model::masks::MaskShape;
        use rawmakase_model::storage::bitmaps::Bitmap;
        use rawmakase_model::storage::mask_assets;

        if width == 0 || height == 0 || coverage.len() < (width as usize) * (height as usize) {
            return Err(EditorError::Library {
                kind: Kind::Invalid,
                message: "Invalid replacement bitmap mask dimensions".into(),
            });
        }
        let bitmap = Bitmap {
            width,
            height,
            channels: 1,
            depth: 1,
            data: coverage[..(width as usize) * (height as usize)].to_vec(),
        };
        let new_id = mask_assets::register(bitmap).map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: format!("Failed to register replacement bitmap mask: {e}"),
        })?;

        self.mutate_extended(key, false, |full| {
            let Some(group) = full.masks.get_mut(mask_index as usize) else {
                return Ok(());
            };
            if let Some(new_name) = name.clone() {
                group.name = new_name;
            }
            if let Some(comp) = group.components.get_mut(comp_index as usize) {
                if let MaskShape::Bitmap(bm) = &mut comp.shape {
                    bm.id = new_id;
                    bm.width = width;
                    bm.height = height;
                }
            }
            Ok(())
        })
    }

    /// Reads the raw `[0..255]` coverage buffer of an existing `BitmapMask` component
    /// (used to cache the original unrefined mask so edge refinements stay non-destructive).
    pub fn read_bitmap_mask_coverage(
        &self,
        key: u64,
        mask_index: u32,
        comp_index: u32,
    ) -> Result<crate::smart_masks::MaskBuffer> {
        use rawmakase_model::model::masks::MaskShape;
        use rawmakase_model::storage::mask_assets;

        let full = self.read_full_recipe(key)?;
        let group = full.masks.get(mask_index as usize).ok_or_else(|| EditorError::Library {
            kind: Kind::Missing,
            message: "Mask index out of range".into(),
        })?;
        let comp = group.components.get(comp_index as usize).ok_or_else(|| EditorError::Library {
            kind: Kind::Missing,
            message: "Mask component index out of range".into(),
        })?;
        if let MaskShape::Bitmap(bm) = &comp.shape {
            let existing = mask_assets::resolve_coverage(&bm.id).map_err(|e| EditorError::Library {
                kind: Kind::Missing,
                message: format!("Could not resolve bitmap mask: {e}"),
            })?;
            Ok(crate::smart_masks::MaskBuffer {
                width: existing.width,
                height: existing.height,
                coverage: existing.data.clone(),
            })
        } else {
            Err(EditorError::Library {
                kind: Kind::Invalid,
                message: "Component is not a bitmap mask".into(),
            })
        }
    }

    /// Refines an existing native `BitmapMask` component in-place using
    /// Morphological Expand/Contract, Gaussian Feathering, and optional
    /// O(N) Fast Guided Filter edge snapping against the photo's luminance.
    /// If `source_coverage` is provided, refinement runs non-destructively from
    /// that original unrefined mask instead of compounding on the previous output.
    pub fn refine_bitmap_mask(
        &self,
        key: u64,
        mask_index: u32,
        comp_index: u32,
        expand_px: i32,
        feather_px: f32,
        guided_filter: bool,
        source_coverage: &[u8],
        source_width: u32,
        source_height: u32,
    ) -> Result<ExtendedState> {
        use rawmakase_model::model::masks::MaskShape;
        use rawmakase_model::storage::bitmaps::Bitmap;
        use rawmakase_model::storage::mask_assets;

        // Read existing bitmap ID & run all heavy morphology/guided-filter/disk work off-lock.
        let existing_bm_id = {
            let full = self.read_full_recipe(key)?;
            full.masks
                .get(mask_index as usize)
                .and_then(|g| g.components.get(comp_index as usize))
                .and_then(|c| match &c.shape {
                    MaskShape::Bitmap(bm) => Some(bm.id.clone()),
                    _ => None,
                })
        };
        let Some(bm_id) = existing_bm_id else {
            return self.extended_state(key);
        };

        let guide_frame = if guided_filter {
            self.render_mask_input_frame(key).ok()
        } else {
            None
        };

        let (src_w, src_h, src_data) = if !source_coverage.is_empty()
            && source_width > 0
            && source_height > 0
            && source_coverage.len() >= (source_width as usize) * (source_height as usize)
        {
            (
                source_width,
                source_height,
                source_coverage[..(source_width as usize) * (source_height as usize)].to_vec(),
            )
        } else {
            let existing = mask_assets::resolve_coverage(&bm_id).map_err(|e| {
                EditorError::Library {
                    kind: Kind::Missing,
                    message: format!("Could not load bitmap mask for refinement: {e}"),
                }
            })?;
            (existing.width, existing.height, existing.data.clone())
        };

        let w = src_w as usize;
        let h = src_h as usize;
        let mut refined = if expand_px == 0 && feather_px <= 0.01 {
            src_data
        } else {
            crate::smart_masks::morph_and_feather_mask(&src_data, w, h, expand_px, feather_px)
        };
        if let Some((ref rgba, gw, gh)) = guide_frame {
            let guide_luma =
                crate::smart_masks::rgba_to_resized_luma(rgba, gw as usize, gh as usize, w, h);
            refined = crate::smart_masks::guided_filter_mask(&refined, &guide_luma, w, h, 8, 1e-3);
        }
        let new_id = mask_assets::register(Bitmap {
            width: src_w,
            height: src_h,
            channels: 1,
            depth: 1,
            data: refined,
        })
        .map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: format!("Failed to register refined bitmap mask: {e}"),
        })?;

        self.mutate_extended(key, false, |full| {
            if let Some(group) = full.masks.get_mut(mask_index as usize) {
                if let Some(comp) = group.components.get_mut(comp_index as usize) {
                    if let MaskShape::Bitmap(bm) = &mut comp.shape {
                        bm.id = new_id;
                        bm.width = src_w;
                        bm.height = src_h;
                    }
                }
            }
            Ok(())
        })
    }

    pub fn update_mask_meta(
        &self,
        key: u64,
        index: u32,
        hidden: bool,
        invert: bool,
        amount: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(m) = full.masks.get_mut(index as usize) {
                m.hidden = hidden;
                m.invert = invert;
                m.amount = clamp_finite(amount, 0.0, 2.0, 1.0);
            }
            Ok(())
        })
    }

    pub fn update_mask_adjust(
        &self,
        key: u64,
        index: u32,
        adjust: MaskLocalAdjust,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(m) = full.masks.get_mut(index as usize) {
                extended::apply_mask_local_adjust(&mut m.adjust, adjust);
            }
            Ok(())
        })
    }

    pub fn reset_mask_adjustments(&self, key: u64, index: u32) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if let Some(m) = full.masks.get_mut(index as usize) {
                m.amount = 1.0;
                m.adjust = rawmakase_model::model::masks::LocalAdjust::default();
                m.curves = rawmakase_model::model::masks::LocalCurves::default();
            }
            Ok(())
        })
    }

    pub fn set_mask_grading_wheel(
        &self,
        key: u64,
        mask_index: u32,
        region: u8,
        hue: f32,
        saturation: f32,
        luminance: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                let h = sanitize_f32(hue, 0.0).rem_euclid(1.0);
                let s = clamp_finite(saturation, 0.0, 1.0, 0.0);
                let l = clamp_finite(luminance, -1.0, 1.0, 0.0);
                match region {
                    0 => m.adjust.grading.shadows = [h, s, l],
                    1 => m.adjust.grading.midtones = [h, s, l],
                    2 => m.adjust.grading.highlights = [h, s, l],
                    3 => m.adjust.grading.global = [h, s, l],
                    _ => {}
                }
            }
            Ok(())
        })
    }

    pub fn set_mask_grading_blend_balance(
        &self,
        key: u64,
        mask_index: u32,
        blending: f32,
        balance: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                m.adjust.grading.blending = clamp_finite(blending, 0.0, 1.0, 0.5);
                m.adjust.grading.balance = clamp_finite(balance, -1.0, 1.0, 0.0);
            }
            Ok(())
        })
    }

    pub fn mask_curve_insert(
        &self,
        key: u64,
        mask_index: u32,
        x: f32,
        y: f32,
    ) -> Result<MaskCurveInsert> {
        let mut inserted_idx: u32 = 0;
        let mut was_added = false;
        let state = self.mutate_extended(key, true, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                let inserted = m.curves.master.insert([
                    clamp_finite(x, 0.0, 1.0, 0.0),
                    clamp_finite(y, 0.0, 1.0, 0.0),
                ]);
                inserted_idx = inserted.index() as u32;
                was_added = matches!(inserted, Inserted::Added(_));
            }
            Ok(())
        })?;
        let c = state
            .masks
            .get(mask_index as usize)
            .map(|m| m.curve.clone())
            .unwrap_or_else(|| curve_from_tone_curve(&rawmakase_model::color::curve::ToneCurve::default()));
        Ok(MaskCurveInsert {
            index: inserted_idx,
            added: was_added,
            curve: c,
            state,
        })
    }

    pub fn mask_curve_move(
        &self,
        key: u64,
        mask_index: u32,
        index: u32,
        x: f32,
        y: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                m.curves.master.move_point(
                    index as usize,
                    [
                        clamp_finite(x, 0.0, 1.0, 0.0),
                        clamp_finite(y, 0.0, 1.0, 0.0),
                    ],
                );
            }
            Ok(())
        })
    }

    pub fn mask_curve_remove(
        &self,
        key: u64,
        mask_index: u32,
        index: u32,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                m.curves.master.remove(index as usize);
            }
            Ok(())
        })
    }

    pub fn mask_curve_reset(&self, key: u64, mask_index: u32) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                m.curves.master = rawmakase_model::color::curve::ToneCurve::default();
            }
            Ok(())
        })
    }

    pub fn rename_mask(&self, key: u64, index: u32, name: String) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if let Some(m) = full.masks.get_mut(index as usize) {
                m.name = name;
            }
            Ok(())
        })
    }

    pub fn set_component_invert(
        &self,
        key: u64,
        mask_index: u32,
        comp_index: u32,
        invert: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                if let Some(c) = m.components.get_mut(comp_index as usize) {
                    c.invert = invert;
                }
            }
            Ok(())
        })
    }

    pub fn remove_mask(&self, key: u64, index: u32) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            let i = index as usize;
            if i < full.masks.len() {
                full.masks.remove(i);
            }
            Ok(())
        })
    }

    pub fn clear_masks(&self, key: u64) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            full.masks.clear();
            Ok(())
        })
    }

    pub fn set_levels(
        &self,
        key: u64,
        black_point: f32,
        white_point: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            let bp = sanitize_f32(black_point, 0.0).clamp(0.0, 0.95);
            let wp = sanitize_f32(white_point, 1.0).clamp(bp + 0.05, 1.0);
            full.black_point = bp;
            full.white_point = wp;
            Ok(())
        })
    }

    pub fn update_mask_geometry(
        &self,
        key: u64,
        index: u32,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        feather: f32,
        angle: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(m) = full.masks.get_mut(index as usize) {
                extended::update_mask_geometry(m, x0, y0, x1, y1, feather, angle);
            }
            Ok(())
        })
    }

    pub fn add_mask_brush_stroke(
        &self,
        key: u64,
        index: u32,
        points_xy: Vec<f32>,
        radius: f32,
        feather: f32,
        flow: f32,
        density: f32,
        erase: bool,
        auto_mask: bool,
    ) -> Result<ExtendedState> {
        self.add_component_brush_stroke(
            key, index, None, points_xy, radius, feather, flow, density, erase, auto_mask,
        )
    }

    pub fn add_component_brush_stroke(
        &self,
        key: u64,
        mask_index: u32,
        comp_index: Option<u32>,
        points_xy: Vec<f32>,
        radius: f32,
        feather: f32,
        flow: f32,
        density: f32,
        erase: bool,
        auto_mask: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                extended::append_brush_stroke_to_component(
                    m,
                    comp_index.map(|i| i as usize),
                    &points_xy,
                    radius,
                    feather,
                    flow,
                    density,
                    erase,
                    auto_mask,
                );
            }
            Ok(())
        })
    }

    pub fn add_mask_component(
        &self,
        key: u64,
        mask_index: u32,
        op: String,
        kind: String,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        radius: f32,
        feather: f32,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                let comp = extended::make_component(&op, &kind, x0, y0, x1, y1, radius, feather)?;
                m.components.push(comp);
            }
            Ok(())
        })
    }

    pub fn add_ai_mask_component(
        &self,
        key: u64,
        mask_index: u32,
        op: String,
        kind: String,
        rgba: &[u8],
        width: u32,
        height: u32,
    ) -> Result<ExtendedState> {
        let (src_rgba, src_w, src_h) = self
            .render_mask_input_frame(key)
            .unwrap_or_else(|_| (Arc::new(rgba.to_vec()), width, height));
        let (bitmap_id, bw, bh) =
            ai_models::generate_mask_bitmap(&kind, &src_rgba, src_w, src_h, [0.0, 0.0, 1.0, 1.0])
                .map_err(|message| EditorError::Library {
                    kind: Kind::Other,
                    message,
                })?;
        self.mutate_extended(key, false, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                let mut group = extended::make_bitmap_mask_group(String::new(), bitmap_id, bw, bh);
                if let Some(mut comp) = group.components.pop() {
                    comp.op = extended::parse_mask_op(&op);
                    m.components.push(comp);
                }
            }
            Ok(())
        })
    }

    pub fn update_component_geometry(
        &self,
        key: u64,
        mask_index: u32,
        comp_index: u32,
        x0: f32,
        y0: f32,
        x1: f32,
        y1: f32,
        feather: f32,
        angle: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                extended::update_component_geometry(
                    m,
                    comp_index as usize,
                    x0,
                    y0,
                    x1,
                    y1,
                    feather,
                    angle,
                );
            }
            Ok(())
        })
    }

    pub fn remove_mask_component(
        &self,
        key: u64,
        mask_index: u32,
        comp_index: u32,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            if let Some(m) = full.masks.get_mut(mask_index as usize) {
                let i = comp_index as usize;
                if i < m.components.len() {
                    m.components.remove(i);
                }
            }
            Ok(())
        })
    }

    pub fn add_color_range_mask_component(
        &self,
        key: u64,
        mask_index: u32,
        op: String,
        r: f32,
        g: f32,
        b: f32,
        amount: f32,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, false, |full| {
            let comp = extended::make_color_range_component(&op, r, g, b, amount);
            if let Some(group) = full.masks.get_mut(mask_index as usize) {
                group.components.push(comp);
            } else {
                full.masks.push(rawmakase_model::model::masks::MaskGroup {
                    id: None,
                    name: "Color Range".into(),
                    components: vec![comp],
                    invert: false,
                    amount: 1.0,
                    adjust: rawmakase_model::model::masks::LocalAdjust::default(),
                    curves: rawmakase_model::model::masks::LocalCurves::default(),
                    hidden: false,
                    filters: Vec::new(),
                });
            }
            Ok(())
        })
    }

    pub fn update_color_range_amount(
        &self,
        key: u64,
        mask_index: u32,
        comp_index: u32,
        amount: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(group) = full.masks.get_mut(mask_index as usize) {
                extended::update_color_range_amount(group, comp_index as usize, amount);
            }
            Ok(())
        })
    }

    pub fn update_luminance_range(
        &self,
        key: u64,
        mask_index: u32,
        comp_index: u32,
        low: f32,
        high: f32,
        falloff_low: f32,
        falloff_high: f32,
        held: bool,
    ) -> Result<ExtendedState> {
        self.mutate_extended(key, held, |full| {
            if let Some(group) = full.masks.get_mut(mask_index as usize) {
                extended::update_luminance_range(
                    group,
                    comp_index as usize,
                    low,
                    high,
                    falloff_low,
                    falloff_high,
                );
            }
            Ok(())
        })
    }

    /// Samples an averaged sRGB color `[r, g, b]` in `0..1` around normalized `(nx, ny)`.
    pub fn sample_rgb_from_frame(
        &self,
        rgba: &[u8],
        width: u32,
        height: u32,
        nx: f32,
        ny: f32,
        radius: u32,
    ) -> Option<Vec<f32>> {
        sample_rgb_slice(rgba, width, height, nx, ny, radius).map(|c| c.to_vec())
    }

    /// Renders the Before photo (either unedited default or a saved custom JSON snapshot)
    /// framed with the active edit's crop & orientation.
    pub fn render_before_frame(
        &self,
        key: u64,
        max_edge: u32,
        before_json: Option<String>,
    ) -> Result<Frame> {
        let started = Instant::now();
        let snap = self.editor.snapshot(PhotoKey::from_u64(key))?;
        let full_recipe = self.read_full_recipe(key)?;
        let base = before_json
            .as_deref()
            .and_then(|j| Recipe::from_json(j).ok())
            .and_then(|r| extended::decode_full(&r).ok())
            .unwrap_or_default();
        let before_full = rawmakase_editing::before_after::framed_like(base, &full_recipe);
        let before_recipe = extended::encode_full(&before_full)?;
        let edge = max_edge.clamp(256, 2048);
        let frame = self
            .render_pool
            .render(snap.image(), &before_recipe, View::Fit(edge), Cancel::NEVER)?;
        let (width, height, gpu) = (frame.width(), frame.height(), frame.on_gpu());
        let rgba = frame.into_rgba8();
        Ok(Frame {
            revision: 0,
            draft: false,
            width,
            height,
            rgba,
            gpu,
            render_ms: started.elapsed().as_secs_f64() * 1000.,
            region: None,
        })
    }

    /// Transfers settings between Before and After (`0=BeforeToAfter`, `1=AfterToBefore`, `2=Swap`),
    /// returning the updated Before recipe JSON (if changed).
    pub fn before_after_transfer(
        &self,
        key: u64,
        mode: u8,
        before_json: Option<String>,
    ) -> Result<Option<String>> {
        use rawmakase_editing::before_after::{Transfer, transfer};
        let t = match mode {
            0 => Transfer::BeforeToAfter,
            1 => Transfer::AfterToBefore,
            _ => Transfer::Swap,
        };
        let before_full = before_json
            .as_deref()
            .and_then(|j| Recipe::from_json(j).ok())
            .and_then(|r| extended::decode_full(&r).ok())
            .unwrap_or_default();
        let mut new_before_json: Option<String> = None;
        self.edit(key, false, |_photo, recipe| {
            let after_full = extended::decode_full(recipe)?;
            let out = transfer(t, before_full, &after_full);
            if let Some(nb) = out.before {
                let encoded = extended::encode_full(&nb)?;
                new_before_json = Some(encoded.to_json());
            }
            if let Some((na, _step)) = out.after {
                *recipe = extended::encode_full(&na)?;
            }
            Ok(())
        })?;
        Ok(new_before_json)
    }

    pub fn model_statuses(&self) -> Vec<ModelPackStatus> {
        ai_models::all_statuses()
    }

    pub fn download_model_pack(&self, id: String) -> Result<Vec<ModelPackStatus>> {
        ai_models::download_pack(&id).map_err(|message| EditorError::Library {
            kind: Kind::Other,
            message,
        })?;
        Ok(ai_models::all_statuses())
    }

    /// Reads all export-routing flags from a sidecar `.duckdevelop` recipe.
    /// Fast-paths recipes that don't mention `ai_denoise`, `ai_upscale`, or `hdr` in raw text,
    /// avoiding a 170 KB JSON DOM parse while keeping 100% exact RAWmakase parsing when present.
    pub fn recipe_export_flags(&self, recipe_path: Option<String>) -> RecipeExportFlags {
        let empty = RecipeExportFlags {
            uses_ai_denoise: false,
            uses_ai_upscale: false,
            uses_hdr: false,
        };
        let Some(ref p) = recipe_path else {
            return empty;
        };
        let Ok(text) = std::fs::read_to_string(p) else {
            return empty;
        };
        if !text.contains("\"ai_denoise\"")
            && !text.contains("\"ai_upscale\"")
            && !text.contains("\"hdr\"")
        {
            return empty;
        }
        Recipe::from_json(&text)
            .map(|r| RecipeExportFlags {
                uses_ai_denoise: r.uses_ai_denoise(),
                uses_ai_upscale: r.uses_ai_upscale(),
                uses_hdr: r.hdr(),
            })
            .unwrap_or(empty)
    }

    /// Checks whether a sidecar `.duckdevelop` recipe enables RAWmakase's full-sensor RAW AI Denoise.
    pub fn recipe_uses_ai_denoise(&self, recipe_path: Option<String>) -> bool {
        self.recipe_export_flags(recipe_path).uses_ai_denoise
    }

    /// Checks whether a sidecar `.duckdevelop` recipe enables RAWmakase's 2× AI Upscale.
    pub fn recipe_uses_ai_upscale(&self, recipe_path: Option<String>) -> bool {
        self.recipe_export_flags(recipe_path).uses_ai_upscale
    }

    /// Checks whether a sidecar `.duckdevelop` recipe enables HDR mode.
    pub fn recipe_uses_hdr(&self, recipe_path: Option<String>) -> bool {
        self.recipe_export_flags(recipe_path).uses_hdr
    }

    /// Thread-safe, lock-free headless RAWmakase export directly through `Context` without
    /// touching `self.editor` or queueing an unused 2048px preview render. Safe to call concurrently
    /// across multiple batch/DuckSort worker tasks with 100% RAWmakase parity.
    pub fn export_photo_direct(
        &self,
        path: String,
        recipe_path: Option<String>,
        target_path: String,
        quality: u8,
        sdr_rendition_mode: u8,
    ) -> Result<Option<String>> {
        let (photo, recipe) = self.load_photo_and_recipe(&path, recipe_path.as_deref())?;
        let mut request = ExportRequest::new(target_path);
        request.existing = Existing::Replace;
        request.settings.quality = quality.clamp(1, 100);
        request.settings.sdr_rendition = if sdr_rendition_mode == 1 {
            rawmakase_core::SdrRenditionMode::CameraRaw
        } else {
            rawmakase_core::SdrRenditionMode::HdrOff
        };
        if recipe.uses_ai_denoise() {
            request.set_ai_denoise(Some(self.ai_denoise.clone()));
        }
        if recipe.uses_ai_upscale() {
            request.set_ai_upscale(Some(self.ai_upscale.clone()));
        }
        let exported = photo.export(&recipe, &request, Cancel::NEVER, |_| {})?;
        let notices: Vec<String> = exported.notices.iter().map(ToString::to_string).collect();
        Ok((!notices.is_empty()).then(|| notices.join("\n")))
    }

    /// Thread-safe direct in-memory `View::Full` render for batch/headless photos that require
    /// post-stage `.duckdevelop-fx` or HEIF encoding — avoids both `Editor::open` preview renders
    /// and 200+ MB temporary disk TIFF round-trips. Uses `ExportBackend`'s banded Metal GPU path
    /// so >24.4 MP photos (e.g., 40–61 MP RAW) never fall back to CPU, and reads `DecodeCache`
    /// without writing 320 MB entries back to disk during batch runs.
    pub fn render_photo_direct_rgba8(
        &self,
        path: String,
        recipe_path: Option<String>,
    ) -> Result<crate::ai_onnx::ProcessedRgbaImage> {
        let core_recipe = match recipe_path {
            Some(ref p) if std::path::Path::new(p).exists() => Some(load_and_prune_recipe(p)?),
            _ => None,
        };
        let recipe = match core_recipe {
            Some(r) => r,
            None => {
                let photo = self.ctx.open(&path, Cancel::NEVER)?;
                photo.starting_recipe(&self.defaults)?.recipe
            }
        };
        render_full_with_export_backend(
            std::path::Path::new(&path),
            &recipe,
            &self.export_backend,
            &self.lenses,
            &self.decode_cache,
        )
    }
}

#[derive(uniffi::Object)]
pub struct Snapshot {
    snap: rawmakase_core::Snapshot,
    ai_denoise: rawmakase_core::AiDenoise,
    ai_upscale: rawmakase_core::AiUpscale,
    render_pool: Arc<RendererPool>,
    export_backend: Arc<rawmakase_engine::develop::ExportBackend>,
    lenses: Arc<rawmakase_decode::photo::LensProfiles>,
    decode_cache: rawmakase_decode::decode_cache::DecodeCache,
}

#[uniffi::export]
impl Snapshot {
    pub fn uses_ai_denoise(&self) -> bool {
        self.snap.recipe().uses_ai_denoise()
    }

    pub fn uses_ai_upscale(&self) -> bool {
        self.snap.recipe().uses_ai_upscale()
    }

    pub fn uses_hdr(&self) -> bool {
        self.snap.recipe().hdr()
    }

    pub fn export(&self, path: String) -> Result<Option<String>> {
        self.export_with_quality(path, 92)
    }

    pub fn export_with_quality(&self, path: String, quality: u8) -> Result<Option<String>> {
        self.export_with_options(path, quality, 0)
    }

    pub fn export_with_options(
        &self,
        path: String,
        quality: u8,
        sdr_rendition_mode: u8,
    ) -> Result<Option<String>> {
        let mut request = ExportRequest::new(path);
        request.existing = Existing::Replace;
        request.settings.quality = quality.clamp(1, 100);
        request.settings.sdr_rendition = if sdr_rendition_mode == 1 {
            rawmakase_core::SdrRenditionMode::CameraRaw
        } else {
            rawmakase_core::SdrRenditionMode::HdrOff
        };
        if self.snap.recipe().uses_ai_denoise() {
            request.set_ai_denoise(Some(self.ai_denoise.clone()));
        }
        if self.snap.recipe().uses_ai_upscale() {
            request.set_ai_upscale(Some(self.ai_upscale.clone()));
        }
        // Reuse the already-decoded full-resolution `Snapshot.image()` in RAM whenever compatible,
        // avoiding a redundant second RAW demosaic while keeping 100% byte-for-byte RAWmakase parity!
        let exported = if self.snap.image().can_export(self.snap.recipe()) {
            self.snap.photo().export_image(
                self.snap.image(),
                self.snap.recipe(),
                &request,
                Cancel::NEVER,
                |_| {},
            )?
        } else {
            self.snap
                .photo()
                .export(self.snap.recipe(), &request, Cancel::NEVER, |_| {})?
        };
        let notices: Vec<String> = exported.notices.iter().map(ToString::to_string).collect();
        Ok((!notices.is_empty()).then(|| notices.join("\n")))
    }

    /// Renders `View::Full` directly in memory on Metal. Images <=20 MP use the already-decoded
    /// `Snapshot.image()` through the persistent `RendererPool`; larger photos (e.g., 40–61 MP
    /// RAW) route through `ExportBackend`'s 6 MP banded Metal GPU compute pipeline so they never
    /// hit `PreviewRenderer`'s 24.4 MP CPU fallback.
    pub fn render_full_rgba8(&self) -> Result<crate::ai_onnx::ProcessedRgbaImage> {
        if let Ok((out_w, out_h)) = self.snap.image().output_size(self.snap.recipe()) {
            if (out_w as u64).saturating_mul(out_h as u64) > 20_000_000 {
                if let Ok(img) = render_full_with_export_backend(
                    self.snap.photo().path(),
                    self.snap.recipe(),
                    &self.export_backend,
                    &self.lenses,
                    &self.decode_cache,
                ) {
                    return Ok(img);
                }
            }
        }
        let frame = self.render_pool.render(
            self.snap.image(),
            self.snap.recipe(),
            View::Full,
            Cancel::NEVER,
        )?;
        let width = frame.width();
        let height = frame.height();
        let rgba = frame.into_rgba8();
        Ok(crate::ai_onnx::ProcessedRgbaImage {
            width,
            height,
            rgba,
        })
    }
}

/// Encodes an 8-bit sRGB RGBA buffer directly to a `.jxl` file using RAWmakase's `jixel`
/// encoder (matching `cjxl`'s quality-to-distance curve and atomic sibling temp-file replacement).
#[uniffi::export]
pub fn encode_rgba8_jxl(
    rgba: &[u8],
    width: u32,
    height: u32,
    path: String,
    quality: u8,
) -> Result<()> {
    let w = width as usize;
    let h = height as usize;
    let expected = w
        .checked_mul(h)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| EditorError::Library {
            kind: Kind::Invalid,
            message: "JXL dimensions overflow".into(),
        })?;
    if w == 0 || h == 0 || rgba.len() < expected {
        return Err(EditorError::Library {
            kind: Kind::Invalid,
            message: "Invalid RGBA buffer for JXL export".into(),
        });
    }

    let mut rgb = vec![0u8; w * h * 3];
    {
        use rayon::prelude::*;
        rgb.par_chunks_mut(w * 3).enumerate().for_each(|(y, dst_row)| {
            let src_row = &rgba[y * w * 4..(y + 1) * w * 4];
            for x in 0..w {
                dst_row[x * 3] = src_row[x * 4];
                dst_row[x * 3 + 1] = src_row[x * 4 + 1];
                dst_row[x * 3 + 2] = src_row[x * 4 + 2];
            }
        });
    }

    let q = quality.clamp(1, 100);
    let bytes = if q >= 100 {
        let meta = jixel::FlMeta::srgb();
        jixel::encode_fast_lossless(&rgb, w, h, jixel::ColorSpace::Rgb, false, &meta).map_err(
            |e| EditorError::Library {
                kind: Kind::Other,
                message: format!("JPEG XL lossless encoding failed: {e:?}"),
            },
        )?
    } else {
        let qf = f32::from(q);
        let distance = if qf >= 30.0 {
            0.1 + (100.0 - qf) * 0.09
        } else {
            53.0 / 3000.0 * qf * qf - 23.0 / 20.0 * qf + 25.0
        };
        let cfg = jixel::EncodeConfig::default()
            .with_distance(distance)
            .with_color_encoding(jixel::ColorEncoding::srgb())
            .with_speed(jixel::Speed::Fast);
        jixel::encode_image(&rgb, w, h, &cfg).map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: format!("JPEG XL encoding failed: {e:?}"),
        })?
    };

    let dest = std::path::Path::new(&path);
    if let Some(parent) = dest.parent() {
        std::fs::create_dir_all(parent).map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: format!("Failed to create JXL output folder: {e}"),
        })?;
    }
    static JXL_TMP_COUNTER: AtomicU64 = AtomicU64::new(1);
    let seq = JXL_TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    let tmp = dest.with_extension(format!(
        "jxl.tmp.{}.{seq}",
        std::process::id()
    ));
    std::fs::write(&tmp, &bytes).map_err(|e| EditorError::Library {
        kind: Kind::Other,
        message: format!("Failed to write JXL temp file: {e}"),
    })?;
    if let Err(e) = std::fs::rename(&tmp, dest) {
        let _ = std::fs::remove_file(&tmp);
        return Err(EditorError::Library {
            kind: Kind::Other,
            message: format!("Failed to finalize JXL file: {e}"),
        });
    }
    Ok(())
}

fn rgb8_to_rgba8(rgb: &[u8], width: u32, height: u32) -> Vec<u8> {
    use rayon::prelude::*;
    let w = width as usize;
    let h = height as usize;
    let mut rgba = vec![255u8; w * h * 4];
    rgba.par_chunks_mut(w * 4)
        .enumerate()
        .for_each(|(y, dst_row)| {
            let src_row = &rgb[y * w * 3..(y + 1) * w * 3];
            for x in 0..w {
                let s = x * 3;
                let d = x * 4;
                dst_row[d] = src_row[s];
                dst_row[d + 1] = src_row[s + 1];
                dst_row[d + 2] = src_row[s + 2];
                dst_row[d + 3] = 255;
            }
        });
    rgba
}

fn render_full_with_export_backend(
    path: &std::path::Path,
    recipe: &Recipe,
    export_backend: &rawmakase_engine::develop::ExportBackend,
    lenses: &rawmakase_decode::photo::LensProfiles,
    decode_cache: &rawmakase_decode::decode_cache::DecodeCache,
) -> Result<crate::ai_onnx::ProcessedRgbaImage> {
    use rawmakase_decode::decode::FullSize;
    use rawmakase_decode::photo::{Opened, open_by_content};
    use rawmakase_engine::develop::ExportFormat;
    use rawmakase_model::camera_data::Demosaic;
    use rawmakase_model::color::OutputSpace;
    use rawmakase_model::storage::Identity;

    let identity = Identity::read(path).ok();
    let opened = open_by_content(path, lenses, Cancel::NEVER).map_err(|e| EditorError::Library {
        kind: Kind::Other,
        message: format!("Failed to open photo for export render: {e:#}"),
    })?;
    let camera_image = match opened {
        Opened::Rendered(img) => img,
        Opened::Raw(raw) => {
            let full_size =
                FullSize::of_version(identity.as_ref(), Demosaic::default(), decode_cache.clone());
            // Read cache if present, never write back during batch/headless export renders.
            full_size
                .recovered(raw, false, Cancel::NEVER)
                .map_err(|e| EditorError::Library {
                    kind: Kind::Other,
                    message: format!("Failed to decode RAW for export render: {e:#}"),
                })?
        }
    };

    let mut full = extended::decode_full(recipe)?;
    let _ = rawmakase_engine::develop::upright::complete(&mut full, &camera_image);
    let valid = full.checked().map_err(|e| EditorError::Library {
        kind: Kind::Invalid,
        message: format!("Invalid develop recipe: {e:#}"),
    })?;
    let exported = export_backend
        .render_export(
            &camera_image,
            &valid,
            None,
            0,
            OutputSpace::Srgb,
            ExportFormat::Rgb8,
            Cancel::NEVER,
        )
        .map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: format!("ExportBackend render failed: {e:#}"),
        })?;
    let (width, height) = (exported.width(), exported.height());
    let rgb = exported.into_rgb8();
    let rgba = rgb8_to_rgba8(&rgb, width, height);
    Ok(crate::ai_onnx::ProcessedRgbaImage {
        width,
        height,
        rgba,
    })
}

impl Editor {
    fn load_photo_and_recipe(
        &self,
        path: &str,
        recipe_path: Option<&str>,
    ) -> Result<(Photo, Recipe)> {
        let loaded_recipe = match recipe_path {
            Some(p) if std::path::Path::new(p).exists() => Some(load_and_prune_recipe(p)?),
            _ => None,
        };
        let photo = self.ctx.open(path, Cancel::NEVER)?;
        let recipe = match loaded_recipe {
            Some(r) => r,
            None => photo.starting_recipe(&self.defaults)?.recipe,
        };
        Ok((photo, recipe))
    }

    fn read_full_recipe(&self, key: u64) -> Result<rawmakase_model::model::recipe::Recipe> {
        let core = self.read(key, |c| c.session().recipe().clone())?;
        if let Ok(guard) = self.full_recipe_cache.lock() {
            if let Some(ref cached) = *guard {
                if cached.key == key && cached.core == core {
                    return Ok(cached.full.clone());
                }
            }
        }
        let full = extended::decode_full(&core)?;
        if let Ok(mut guard) = self.full_recipe_cache.lock() {
            *guard = Some(CachedFullRecipe {
                key,
                core,
                full: full.clone(),
                fast_profile: false,
            });
        }
        Ok(full)
    }

    fn read_full_recipe_and_path(
        &self,
        key: u64,
    ) -> Result<(rawmakase_model::model::recipe::Recipe, PathBuf)> {
        let (core, path) = self.read(key, |c| {
            (c.session().recipe().clone(), c.photo().path().to_path_buf())
        })?;
        if let Ok(guard) = self.full_recipe_cache.lock() {
            if let Some(ref cached) = *guard {
                if cached.key == key && cached.core == core {
                    return Ok((cached.full.clone(), path));
                }
            }
        }
        let full = extended::decode_full(&core)?;
        if let Ok(mut guard) = self.full_recipe_cache.lock() {
            *guard = Some(CachedFullRecipe {
                key,
                core,
                full: full.clone(),
                fast_profile: false,
            });
        }
        Ok((full, path))
    }

    fn cached_metadata(
        &self,
        key: u64,
        photo_path: &PathBuf,
    ) -> Result<Arc<rawmakase_model::camera_data::Metadata>> {
        if let Ok(guard) = self.metadata_cache.lock() {
            if let Some((cached_key, ref meta)) = *guard {
                if cached_key == key {
                    return Ok(Arc::clone(meta));
                }
            }
        }
        let opened = rawmakase_decode::photo::open_by_content(
            photo_path,
            &rawmakase_decode::photo::LensProfiles::none(),
            Cancel::NEVER,
        )
        .map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: format!("Could not read photo metadata: {e:#}"),
        })?;
        let meta = Arc::new(opened.metadata().clone());
        if let Ok(mut guard) = self.metadata_cache.lock() {
            *guard = Some((key, Arc::clone(&meta)));
        }
        Ok(meta)
    }

    /// Mutates the open photo's `FullRecipe` using the cached decoded `FullRecipe` +
    /// self-verified fast profile encoding, and returns `ExtendedState` directly from the
    /// mutated struct (eliminating 2-3× 170 KB JSON round-trips on every extended edit).
    fn mutate_extended(
        &self,
        key: u64,
        held: bool,
        f: impl FnOnce(&mut rawmakase_model::model::recipe::Recipe) -> Result<()>,
    ) -> Result<ExtendedState> {
        let mut f = Some(f);
        self.edit(key, held, |photo, recipe| {
            let (mut full, mut fast_profile) = {
                let mut hit = None;
                if let Ok(guard) = self.full_recipe_cache.lock() {
                    if let Some(ref cached) = *guard {
                        if cached.key == key && cached.core == *recipe {
                            hit = Some((cached.full.clone(), cached.fast_profile));
                        }
                    }
                }
                match hit {
                    Some(v) => v,
                    None => {
                        let mut decoded = extended::decode_full(recipe)?;
                        // Self-verify once per photo/profile whether stripping the 168 KB embedded
                        // profile before JSON encode + photo.set_profile produces a bit-identical
                        // `CoreRecipe`. Only enable fast_profile when mathematically proven `==`.
                        let can_fast = if decoded.profile.is_some()
                            && (decoded.profile_amount - 1.0).abs() < 1e-6
                            && !decoded.effects.monochrome
                        {
                            extended::encode_full_fast(photo, &mut decoded, true)
                                .map(|rebuilt| rebuilt == *recipe)
                                .unwrap_or(false)
                        } else {
                            false
                        };
                        (decoded, can_fast)
                    }
                }
            };

            if let Some(func) = f.take() {
                func(&mut full)?;
            }

            if (full.profile_amount - 1.0).abs() >= 1e-6 || full.effects.monochrome {
                fast_profile = false;
            }

            let new_core = extended::encode_full_fast(photo, &mut full, fast_profile)?;
            let ext_state = extract_extended_from_full(&full);
            *recipe = new_core.clone();
            if let Ok(mut guard) = self.full_recipe_cache.lock() {
                *guard = Some(CachedFullRecipe {
                    key,
                    core: new_core,
                    full,
                    fast_profile,
                });
            }
            Ok(ext_state)
        })
    }

    fn render_mask_input_frame(&self, key: u64) -> Result<(Arc<Vec<u8>>, u32, u32)> {
        let snap = self.editor.snapshot(PhotoKey::from_u64(key))?;
        let core_now = snap.recipe();

        // Fast O(1) structural cache check before decoding/encoding any 170 KB recipe JSON.
        if let Ok(guard) = self.guide_frame_cache.lock() {
            if let Some(ref cached) = *guard {
                if cached.key == key && cached.core == *core_now {
                    return Ok((Arc::clone(&cached.rgba), cached.width, cached.height));
                }
            }
        }

        let full_recipe = self.read_full_recipe(key)?;
        let sel_full = rawmakase_engine::develop::masks::selection_input_recipe(&full_recipe);

        if let Ok(guard) = self.guide_frame_cache.lock() {
            if let Some(ref cached) = *guard {
                if cached.key == key && cached.sel_full == sel_full {
                    return Ok((Arc::clone(&cached.rgba), cached.width, cached.height));
                }
            }
        }

        let sel_recipe = extended::encode_full(&sel_full)?;
        // 2048px long edge provides 4x faster GPU render + guided filter + FFI than 4096px
        // while still exceeding all downstream AI segmentation model inputs (256-1024px).
        let frame = self
            .render_pool
            .render(snap.image(), &sel_recipe, View::Fit(2048), Cancel::NEVER)?;
        let (w, h) = (frame.width(), frame.height());
        let rgba = Arc::new(frame.into_rgba8());
        if let Ok(mut guard) = self.guide_frame_cache.lock() {
            *guard = Some(CachedGuideFrame {
                key,
                core: core_now.clone(),
                sel_full,
                rgba: Arc::clone(&rgba),
                width: w,
                height: h,
            });
        }
        Ok((rgba, w, h))
    }

    fn edit<T>(
        &self,
        key: u64,
        held: bool,
        change: impl FnOnce(&Photo, &mut Recipe) -> Result<T>,
    ) -> Result<T> {
        let gesture = if held {
            Gesture::Held
        } else {
            Gesture::Released
        };
        self.editor
            .edit(PhotoKey::from_u64(key), gesture, change)?
            .value
    }

    fn read<T>(&self, key: u64, read: impl FnOnce(&Current<'_>) -> T) -> Result<T> {
        Ok(self.editor.read(PhotoKey::from_u64(key), read)?)
    }
}

fn load_and_prune_recipe(p: &str) -> Result<Recipe> {
    let text = std::fs::read_to_string(p).map_err(|e| EditorError::Library {
        kind: Kind::Invalid,
        message: format!("Failed to load sidecar recipe at {p}: {e}"),
    })?;
    let r = Recipe::from_json(&text).map_err(|e| EditorError::Library {
        kind: Kind::Invalid,
        message: format!("Failed to load sidecar recipe at {p}: {e}"),
    })?;
    if text.contains("\"Bitmap\"") {
        Ok(prune_missing_bitmap_masks(r))
    } else {
        Ok(r)
    }
}

fn parameter(name: String) -> Result<Parameter> {
    Parameter::named(&name).ok_or(EditorError::UnknownControl { name })
}

/// Drops any AI bitmap mask component whose cached coverage blob is missing on disk
/// so opening a sidecar never fails with "A mask's data (sha256:...) is missing".
fn prune_missing_bitmap_masks(recipe: Recipe) -> Recipe {
    use rawmakase_model::model::masks::MaskShape;
    use rawmakase_model::storage::mask_assets;
    let Ok(mut full) = extended::decode_full(&recipe) else {
        return recipe;
    };
    let mut changed = false;
    full.masks.retain_mut(|group| {
        let before = group.components.len();
        group.components.retain(|comp| match &comp.shape {
            MaskShape::Bitmap(bm) => mask_assets::resolve_coverage(&bm.id).is_ok(),
            _ => true,
        });
        if group.components.len() != before {
            changed = true;
        }
        !group.components.is_empty()
    });
    if !changed {
        return recipe;
    }
    extended::encode_full(&full).unwrap_or(recipe)
}

fn state(current: &Current<'_>) -> EditorState {
    let photo = current.photo();
    let recipe = current.session().recipe();
    let metadata = photo.metadata();
    let (width, height) = current.image().output_size(recipe).unwrap_or_default();
    EditorState {
        photo: Some(PhotoInfo {
            name: photo
                .path()
                .file_name()
                .map(|name| name.to_string_lossy().into_owned())
                .unwrap_or_default(),
            path: photo.path().to_string_lossy().into_owned(),
            camera: format!("{} {}", metadata.make, metadata.model)
                .trim()
                .to_owned(),
            width,
            height,
        }),
        controls: Parameter::ALL
            .iter()
            .copied()
            .map(|id| photo.control(recipe, id).into())
            .collect(),
        curve: Some(curve(recipe.curve())),
        history: Some(current.session().into()),
        profiles: photo
            .profiles()
            .iter()
            .map(|p| ProfileInfo {
                name: p.name().to_owned(),
                camera: p.camera().to_owned(),
                is_hdr: p.is_hdr(),
            })
            .collect(),
        active_profile: recipe.profile().map(ToOwned::to_owned),
        hdr: recipe.hdr(),
        ai_denoise: recipe.ai_denoise(),
        ai_upscale: recipe.ai_upscale(),
    }
}

pub(crate) fn curve_from_tone_curve(tc: &rawmakase_core::ToneCurve) -> Curve {
    curve(tc)
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct MaskCurveInsert {
    pub index: u32,
    pub added: bool,
    pub curve: Curve,
    pub state: ExtendedState,
}

pub(crate) fn sample_rgb_slice(
    rgba: &[u8],
    width: u32,
    height: u32,
    nx: f32,
    ny: f32,
    radius: u32,
) -> Option<[f32; 3]> {
    let w = width as usize;
    let h = height as usize;
    let expected = w.checked_mul(h).and_then(|px| px.checked_mul(4))?;
    if w == 0 || h == 0 || rgba.len() < expected {
        return None;
    }
    let px = (clamp_finite(nx, 0.0, 1.0, 0.5) * (w.saturating_sub(1) as f32)).round() as isize;
    let py = (clamp_finite(ny, 0.0, 1.0, 0.5) * (h.saturating_sub(1) as f32)).round() as isize;
    let rad = radius.min(16) as isize;
    let mut sum = [0.0f32; 3];
    let mut count = 0.0f32;
    for dy in -rad..=rad {
        let yy = (py + dy).clamp(0, h as isize - 1) as usize;
        for dx in -rad..=rad {
            let xx = (px + dx).clamp(0, w as isize - 1) as usize;
            let off = (yy * w + xx) * 4;
            sum[0] += rgba[off] as f32 / 255.0;
            sum[1] += rgba[off + 1] as f32 / 255.0;
            sum[2] += rgba[off + 2] as f32 / 255.0;
            count += 1.0;
        }
    }
    (count > 0.0).then(|| [sum[0] / count, sum[1] / count, sum[2] / count])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sample_rgb_slice_handles_empty_and_short_buffers() {
        assert_eq!(sample_rgb_slice(&[], 0, 0, 0.5, 0.5, 1), None);
        assert_eq!(sample_rgb_slice(&[0; 8], 2, 2, 0.5, 0.5, 1), None);
    }

    #[test]
    fn prune_missing_bitmap_masks_drops_dangling_blobs_and_keeps_others() {
        use rawmakase_model::model::masks::{
            BITMAP_SAMPLING, BitmapMask, LocalAdjust, MaskComponent, MaskGroup, MaskShape,
        };
        let mut full = rawmakase_model::model::recipe::Recipe::default();
        full.exposure = 0.75;
        let missing = MaskComponent::new(MaskShape::Bitmap(BitmapMask {
            id: "sha256:0000000000000000000000000000000000000000000000000000000000000000".into(),
            width: 16,
            height: 16,
            sampling: BITMAP_SAMPLING,
            source: None,
        }));
        let linear = MaskComponent::new(MaskShape::Linear {
            from: [0.0, 0.0],
            to: [1.0, 1.0],
        });
        full.masks = vec![
            MaskGroup {
                id: None,
                name: "Missing Only".into(),
                components: vec![missing.clone()],
                invert: false,
                amount: 1.0,
                adjust: LocalAdjust::default(),
                curves: rawmakase_model::model::masks::LocalCurves::default(),
                hidden: false,
                filters: Vec::new(),
            },
            MaskGroup {
                id: None,
                name: "Mixed".into(),
                components: vec![missing, linear],
                invert: false,
                amount: 1.0,
                adjust: LocalAdjust::default(),
                curves: rawmakase_model::model::masks::LocalCurves::default(),
                hidden: false,
                filters: Vec::new(),
            },
        ];
        let encoded = extended::encode_full(&full).unwrap();
        let pruned = prune_missing_bitmap_masks(encoded);
        let decoded = extended::decode_full(&pruned).unwrap();
        assert!((decoded.exposure - 0.75).abs() < 1e-6);
        assert_eq!(decoded.masks.len(), 1);
        assert_eq!(decoded.masks[0].components.len(), 1);
    }

    #[test]
    fn sample_rgb_slice_averages_and_clamps_edges() {
        // 2x2 image: (0,0)=red, (1,0)=green, (0,1)=blue, (1,1)=white
        let rgba: Vec<u8> = vec![
            255, 0, 0, 255,   0, 255, 0, 255,
            0, 0, 255, 255,   255, 255, 255, 255,
        ];
        let red = sample_rgb_slice(&rgba, 2, 2, -0.5, -0.5, 0).unwrap();
        assert!((red[0] - 1.0).abs() < 1e-5 && red[1] < 1e-5 && red[2] < 1e-5);
        let avg = sample_rgb_slice(&rgba, 2, 2, 0.5, 0.5, 1).unwrap();
        assert!((avg[0] - 0.5).abs() < 0.15);
    }

    fn golden_ctx_and_image() -> (Context, rawmakase_core::Image) {
        let dir = std::env::temp_dir().join(format!("duckdevelop-golden-test-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        let ctx = Context::builder()
            .cache(&dir, CacheLimits { decoded: 64 * 1024 * 1024, ai_denoise: 0 }, "test")
            .gpu(Gpu::Off)
            .build()
            .expect("context");
        let dng = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../vendor/rawmakase/tests/corpus/charts/synthetic-d65.dng");
        let photo = ctx.open(&dng, Cancel::NEVER).expect("open synthetic-d65.dng");
        let image = photo
            .decode(rawmakase_core::Decode::Half, Cancel::NEVER)
            .expect("decode synthetic-d65.dng");
        (ctx, image)
    }

    #[test]
    fn golden_exposure_plus_one_increases_mean_luma() {
        let (ctx, image) = golden_ctx_and_image();
        let base_r = extended::encode_full(&rawmakase_model::model::recipe::Recipe::default()).unwrap();
        let mut bright_full = rawmakase_model::model::recipe::Recipe::default();
        bright_full.exposure = 1.0;
        let bright_r = extended::encode_full(&bright_full).unwrap();

        let f0 = ctx.render(&image, &base_r, View::Fit(256), Cancel::NEVER).unwrap().into_rgba8();
        let f1 = ctx.render(&image, &bright_r, View::Fit(256), Cancel::NEVER).unwrap().into_rgba8();
        let mean_luma = |rgba: &[u8]| -> f64 {
            rgba.chunks_exact(4)
                .map(|p| 0.2126 * p[0] as f64 + 0.7152 * p[1] as f64 + 0.0722 * p[2] as f64)
                .sum::<f64>()
                / (rgba.len() / 4) as f64
        };
        assert!(mean_luma(&f1) > mean_luma(&f0) + 10.0);
    }

    #[test]
    fn golden_monochrome_produces_neutral_rgb() {
        let (ctx, image) = golden_ctx_and_image();
        let mut full = rawmakase_model::model::recipe::Recipe::default();
        full.effects.monochrome = true;
        let r = extended::encode_full(&full).unwrap();
        let rgba = ctx.render(&image, &r, View::Fit(128), Cancel::NEVER).unwrap().into_rgba8();
        for p in rgba.chunks_exact(4).step_by(7) {
            assert!((p[0] as i32 - p[1] as i32).abs() <= 2);
            assert!((p[1] as i32 - p[2] as i32).abs() <= 2);
        }
    }

    #[test]
    fn export_cube_lut_preserves_neutral_wb_on_raw() {
        let dng = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../vendor/rawmakase/tests/corpus/charts/synthetic-d65.dng");
        let opened = rawmakase_decode::photo::open_by_content(
            &dng,
            &rawmakase_decode::photo::LensProfiles::none(),
            Cancel::NEVER,
        )
        .expect("open synthetic-d65.dng metadata");
        let meta = opened.metadata();
        let mut recipe = rawmakase_model::model::recipe::Recipe::default();
        recipe.reset_white_balance(meta);

        let cube = rawmakase_engine::develop::export_cube_lut(&recipe, meta, 5, "Neutral Test")
            .expect("export 5^3 cube lut");
        assert!(cube.contains("LUT_3D_SIZE 5"));
        assert!(cube.contains("TITLE \"Neutral Test\""));

        let triples: Vec<[f32; 3]> = cube
            .lines()
            .filter_map(|line| {
                let mut it = line.split_whitespace();
                let r: f32 = it.next()?.parse().ok()?;
                let g: f32 = it.next()?.parse().ok()?;
                let b: f32 = it.next()?.parse().ok()?;
                Some([r, g, b])
            })
            .collect();
        assert_eq!(triples.len(), 125);
        // Middle entry (r=2, g=2, b=2 -> index 2 + 2*5 + 2*25 = 62) must remain neutral (no WB cast)
        let mid = triples[62];
        assert!(
            (mid[0] - mid[1]).abs() < 0.03 && (mid[1] - mid[2]).abs() < 0.03,
            "expected neutral mid-gray without WB color cast, got {mid:?}"
        );
    }

    #[test]
    fn golden_crop_halves_output_dimensions() {
        let (_ctx, image) = golden_ctx_and_image();
        let base_r = extended::encode_full(&rawmakase_model::model::recipe::Recipe::default()).unwrap();
        let mut full = rawmakase_model::model::recipe::Recipe::default();
        full.crop = [0.25, 0.25, 0.75, 0.75];
        let crop_r = extended::encode_full(&full).unwrap();
        let (w0, h0) = image.output_size(&base_r).unwrap();
        let (w1, h1) = image.output_size(&crop_r).unwrap();
        assert!((w1 as i32 - (w0 / 2) as i32).abs() <= 2);
        assert!((h1 as i32 - (h0 / 2) as i32).abs() <= 2);
    }

    #[test]
    fn recipe_export_flags_fast_path_matches_full_load() {
        let dir = std::env::temp_dir().join(format!("duckdevelop-flags-test-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        struct NoopSink;
        impl FrameSink for NoopSink {
            fn frame(&self, _f: Frame) {}
            fn failed(&self, _r: u64, _m: String) {}
        }
        let editor = Editor::new(
            Config {
                data_dir: dir.to_string_lossy().into(),
                cache_dir: dir.to_string_lossy().into(),
                build_id: "test-flags".into(),
                gpu: false,
            },
            Box::new(NoopSink),
        )
        .expect("editor");

        // 1. Default recipe (no export flags in JSON -> fast path)
        let plain_path = dir.join("plain.duckdevelop");
        let plain = extended::encode_full(&rawmakase_model::model::recipe::Recipe::default()).unwrap();
        plain.save_to(&plain_path).unwrap();
        let f_plain = editor.recipe_export_flags(Some(plain_path.to_string_lossy().into()));
        assert!(!f_plain.uses_ai_denoise && !f_plain.uses_ai_upscale && !f_plain.uses_hdr);

        // 2. HDR + AI Denoise recipe (present in JSON -> full RAWmakase parser)
        let hdr_path = dir.join("hdr.duckdevelop");
        let mut hdr_r = plain.clone();
        hdr_r.set_hdr(true);
        hdr_r.set_ai_denoise(true);
        hdr_r.save_to(&hdr_path).unwrap();
        let f_hdr = editor.recipe_export_flags(Some(hdr_path.to_string_lossy().into()));
        assert!(f_hdr.uses_hdr);
        assert!(f_hdr.uses_ai_denoise);
        assert!(!f_hdr.uses_ai_upscale);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn batched_mask_image_points_to_view_matches_single_point_calls() {
        let dir = std::env::temp_dir().join(format!("duckdevelop-maskpts-test-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        struct NoopSink;
        impl FrameSink for NoopSink {
            fn frame(&self, _f: Frame) {}
            fn failed(&self, _r: u64, _m: String) {}
        }
        let editor = Editor::new(
            Config {
                data_dir: dir.to_string_lossy().into(),
                cache_dir: dir.to_string_lossy().into(),
                build_id: "test-maskpts".into(),
                gpu: false,
            },
            Box::new(NoopSink),
        )
        .expect("editor");
        let dng = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../vendor/rawmakase/tests/corpus/charts/synthetic-d65.dng");
        let key = editor.ask();
        editor.open(key, dng.to_string_lossy().into(), None).expect("open");
        let _ = editor.set_crop(key, 0.1, 0.15, 0.85, 0.9, false).unwrap();
        let _ = editor.set_straighten(key, 7.5, false).unwrap();

        let pts: Vec<f32> = vec![0.2, 0.3, 0.5, 0.5, 0.75, 0.65, 0.15, 0.8];
        let batched = editor.mask_image_points_to_view(key, pts.clone()).unwrap();
        assert_eq!(batched.len(), pts.len());
        for i in 0..(pts.len() / 2) {
            let single = editor.mask_image_to_view(key, pts[i * 2], pts[i * 2 + 1]).unwrap();
            assert!((batched[i * 2] - single.x).abs() < 1e-4, "x mismatch at {i}");
            assert!((batched[i * 2 + 1] - single.y).abs() < 1e-4, "y mismatch at {i}");
        }

        // Also test apply_extended_batch round-trip
        let mut batch = extended::ExtendedBatchUpdate::default();
        batch.hsl_flat = Some(vec![0.25; 24]);
        batch.parametric = Some(vec![0.1, -0.2, 0.3, -0.4]);
        batch.monochrome = Some(true);
        let ext = editor.apply_extended_batch(key, batch).unwrap();
        assert!((ext.hsl[0].hue - 0.25).abs() < 1e-5);
        assert!((ext.parametric[2] - 0.3).abs() < 1e-5);
        assert!(ext.monochrome);

        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn render_photo_direct_rgba8_matches_full_ctx_render_and_export_dims() {
        let dir = std::env::temp_dir().join(format!("duckdevelop-direct-parity-{}", std::process::id()));
        let _ = std::fs::create_dir_all(&dir);
        struct NoopSink;
        impl FrameSink for NoopSink {
            fn frame(&self, _f: Frame) {}
            fn failed(&self, _r: u64, _m: String) {}
        }
        let editor = Editor::new(
            Config {
                data_dir: dir.to_string_lossy().into(),
                cache_dir: dir.to_string_lossy().into(),
                build_id: "test-direct-parity".into(),
                gpu: false,
            },
            Box::new(NoopSink),
        )
        .expect("editor");

        let dng = PathBuf::from(env!("CARGO_MANIFEST_DIR"))
            .join("../vendor/rawmakase/tests/corpus/charts/synthetic-d65.dng");
        let recipe_path = dir.join("parity.duckdevelop");
        let mut full = rawmakase_model::model::recipe::Recipe::default();
        full.exposure = 0.35;
        let recipe = extended::encode_full(&full).unwrap();
        recipe.save_to(&recipe_path).unwrap();

        let direct = editor
            .render_photo_direct_rgba8(
                dng.to_string_lossy().into(),
                Some(recipe_path.to_string_lossy().into()),
            )
            .expect("render_photo_direct_rgba8");

        let photo = editor.ctx.open(&dng, Cancel::NEVER).expect("open dng");
        let image = photo
            .decode(rawmakase_core::Decode::Full, Cancel::NEVER)
            .expect("decode full");
        let ref_frame = editor
            .ctx
            .render(&image, &recipe, View::Full, Cancel::NEVER)
            .expect("ctx render full");
        let ref_w = ref_frame.width();
        let ref_h = ref_frame.height();
        let ref_rgba = ref_frame.into_rgba8();

        assert_eq!(direct.width, ref_w);
        assert_eq!(direct.height, ref_h);
        assert_eq!(direct.rgba.len(), ref_rgba.len());

        let mut max_diff = 0i32;
        for (a, b) in direct.rgba.iter().zip(ref_rgba.iter()) {
            let d = (*a as i32 - *b as i32).abs();
            if d > max_diff {
                max_diff = d;
            }
        }
        assert!(
            max_diff <= 2,
            "render_photo_direct_rgba8 differed from ctx.render(View::Full) by {max_diff} LSB (max allowed 2)"
        );

        let tif_path = dir.join("direct-parity.tif");
        let _ = editor
            .export_photo_direct(
                dng.to_string_lossy().into(),
                Some(recipe_path.to_string_lossy().into()),
                tif_path.to_string_lossy().into(),
                95,
                0,
            )
            .expect("export_photo_direct tif");
        assert!(tif_path.exists());

        let _ = std::fs::remove_dir_all(&dir);
    }
}
