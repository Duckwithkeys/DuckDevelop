use rawmakase_core::{
    CacheLimits, Cancel, Context, Current, Defaults, EditSession, ErrorKind, Existing,
    ExportRequest, Gesture, Gpu, Inserted, Parameter, Photo, PhotoKey, Preset, RawDefaults,
    Recipe, Rendered, Scale, ToneCurve, View,
};
use std::path::PathBuf;
use std::sync::Arc;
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

#[uniffi::export]
pub fn slider_position(control: &Control, value: f32) -> f32 {
    scale(control).position(value, &(control.min..=control.max))
}

#[uniffi::export]
pub fn slider_value(control: &Control, position: f32) -> f32 {
    let value = scale(control).value_at(position, &(control.min..=control.max));
    ((value / control.step).round() * control.step).clamp(control.min, control.max)
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct CurvePoint {
    pub x: f32,
    pub y: f32,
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
}

#[uniffi::export(callback_interface)]
pub trait FrameSink: Send + Sync {
    fn frame(&self, frame: Frame);
    fn failed(&self, revision: u64, message: String);
}

#[derive(uniffi::Object)]
pub struct Editor {
    ctx: Context,
    editor: rawmakase_core::Editor,
    defaults: Defaults,
    presets: Vec<Preset>,
}

#[uniffi::export]
impl Editor {
    #[uniffi::constructor]
    pub fn new(config: Config, sink: Box<dyn FrameSink>) -> Result<Arc<Self>> {
        let ctx = Context::builder()
            .data_dirs([PathBuf::from(config.data_dir)])
            .cache(config.cache_dir, CacheLimits::default(), config.build_id)
            .gpu(if config.gpu { Gpu::default() } else { Gpu::Off })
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
                        let rgba = frame.into_rgba8();
                        sink.frame(Frame {
                            revision: tag,
                            draft,
                            width,
                            height,
                            rgba,
                            gpu,
                            render_ms: (took + started.elapsed()).as_secs_f64() * 1000.,
                        });
                    }
                    Rendered::Failed { tag, error } => sink.failed(tag, format!("{error:#}")),
                })
            })
            .map_err(|e| EditorError::Thread {
                message: e.to_string(),
            })?;
        let defaults = ctx.raw_defaults(&RawDefaults::default());
        Ok(Arc::new(Self {
            ctx,
            editor,
            defaults,
            presets,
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

    pub fn ask(&self) -> u64 {
        self.editor.ask().get()
    }

    pub fn open(&self, key: u64, path: String, recipe_path: Option<String>) -> Result<Opened> {
        let loaded_recipe = match recipe_path {
            Some(ref p) if std::path::Path::new(p).exists() => Recipe::load_from(p).ok(),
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

    pub fn reset_parameter(&self, key: u64, name: String) -> Result<Control> {
        let id = parameter(name)?;
        self.editor.reset(PhotoKey::from_u64(key), id)?;
        self.read(key, |c| c.photo().control(c.session().recipe(), id).into())
    }

    pub fn auto_tone(&self, key: u64) -> Result<EditorState> {
        let next = self.read(key, |c| {
            c.photo()
                .auto_tone(c.session().recipe(), c.image(), Cancel::NEVER)
        })??;
        self.edit(key, false, |_, recipe| {
            *recipe = next;
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn auto_white_balance(&self, key: u64) -> Result<EditorState> {
        let next = self.read(key, |c| {
            c.photo()
                .auto_white_balance(c.session().recipe(), c.image(), Cancel::NEVER)
        })??;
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
        let applied = self.read(key, |c| {
            c.photo()
                .apply_preset(c.session().recipe(), &preset, Some(c.image()))
        })??;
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
            recipe.set_hdr(enabled);
            Ok(())
        })?;
        self.read(key, state)
    }

    pub fn set_ai_denoise(&self, key: u64, enabled: bool) -> Result<EditorState> {
        self.edit(key, false, |_, recipe| {
            recipe.set_ai_denoise(enabled);
            Ok(())
        })?;
        self.read(key, state)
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
        })
    }

    pub fn snapshot(&self, key: u64) -> Result<Arc<Snapshot>> {
        Ok(Arc::new(Snapshot {
            snap: self.editor.snapshot(PhotoKey::from_u64(key))?,
        }))
    }

    pub fn save_edit(&self, key: u64, path: String) -> Result<()> {
        Ok(self
            .editor
            .save(PhotoKey::from_u64(key), |recipe| recipe.save_to(&path))??)
    }
}

#[derive(uniffi::Object)]
pub struct Snapshot {
    snap: rawmakase_core::Snapshot,
}

#[uniffi::export]
impl Snapshot {
    pub fn export(&self, path: String) -> Result<Option<String>> {
        let mut request = ExportRequest::new(path);
        request.existing = Existing::Replace;
        let exported = self
            .snap
            .photo()
            .export(self.snap.recipe(), &request, Cancel::NEVER, |_| {})?;
        let notices: Vec<String> = exported.notices.iter().map(ToString::to_string).collect();
        Ok((!notices.is_empty()).then(|| notices.join("\n")))
    }
}

impl Editor {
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

fn parameter(name: String) -> Result<Parameter> {
    Parameter::named(&name).ok_or(EditorError::UnknownControl { name })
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
    }
}
