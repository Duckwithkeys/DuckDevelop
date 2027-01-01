//! Extended Develop state & mutations built on `rawmakase_model::model::recipe::Recipe`
//! (Crop, Straighten, Auto-Straighten, Orientation, HSL Color Mixer, 3-Way Color Grading,
//! Refine/Parametric Curve, Lens Corrections, Spot Removal, Red-Eye, and Masks).

use crate::editor::{clamp_finite, sanitize_f32, EditorError, Kind, Result};
use rawmakase_core::Recipe as CoreRecipe;
use rawmakase_model::model::color_grading::Region;
use rawmakase_model::model::effects::VignetteStyle;
use rawmakase_model::model::point_color::{MAX_SWATCHES, PointColor};
use rawmakase_model::color::hsv::rgb_to_hsv;
use rawmakase_model::color::srgb_decode;
use rawmakase_model::model::masks::{
    BITMAP_SAMPLING, BitmapMask, BrushStroke, ColorSample, LocalAdjust, LocalCurves, MAX_POINTS,
    MAX_STROKES, MaskComponent, MaskGroup, MaskShape,
};
use rawmakase_model::model::recipe::Recipe as FullRecipe;
use rawmakase_model::model::red_eye::{EyeKind, EyeType, RedEyeOp};
use rawmakase_model::model::retouch::{RetouchMode, RetouchOp, RetouchShape};
use rawmakase_model::model::saved_format;
use std::sync::Arc;

#[derive(Clone, Debug, uniffi::Record)]
pub struct CropState {
    pub left: f32,
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
    pub straighten: f32,
    pub rotation: u8,
    pub flip_x: bool,
    pub flip_y: bool,
    pub constrain_crop: bool,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct HslChannel {
    pub index: u8,
    pub name: String,
    pub hue: f32,
    pub saturation: f32,
    pub luminance: f32,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct GradingWheel {
    pub index: u8,
    pub name: String,
    pub hue: f32,        // 0..1
    pub saturation: f32, // 0..1
    pub luminance: f32,  // -1..1
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct LensState {
    pub builtin: bool,
    pub profile: bool,
    pub ca: bool,
    pub distortion: f32,
    pub vignetting: f32,
    pub manual_distortion: f32,
    pub defringe_purple: f32,
    pub defringe_green: f32,
    pub lens_vignette: f32,
    pub lens_vignette_midpoint: f32,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct SpotItem {
    pub index: u32,
    pub is_clone: bool,
    pub cx: f32,
    pub cy: f32,
    pub sx: f32,
    pub sy: f32,
    pub radius: f32,
    pub feather: f32,
    pub opacity: f32,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct RedEyeItem {
    pub index: u32,
    pub is_pet: bool,
    pub cx: f32,
    pub cy: f32,
    pub rx: f32,
    pub ry: f32,
    pub pupil_size: f32,
    pub darken: f32,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct MaskLocalAdjust {
    pub temperature: f32,
    pub tint: f32,
    pub exposure: f32,
    pub contrast: f32,
    pub highlights: f32,
    pub shadows: f32,
    pub whites: f32,
    pub blacks: f32,
    pub texture: f32,
    pub clarity: f32,
    pub dehaze: f32,
    pub hue: f32,
    pub saturation: f32,
    pub sharpness: f32,
    pub noise: f32,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct MaskComponentItem {
    pub index: u32,
    pub op: String, // "Add" | "Subtract" | "Intersect"
    pub kind: String,
    pub invert: bool,
    pub x0: f32,
    pub y0: f32,
    pub x1: f32,
    pub y1: f32,
    pub rx: f32,
    pub ry: f32,
    pub angle: f32,
    pub feather: f32,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct MaskItem {
    pub index: u32,
    pub name: String,
    pub kind: String,
    pub hidden: bool,
    pub invert: bool,
    pub amount: f32,
    pub x0: f32,
    pub y0: f32,
    pub x1: f32,
    pub y1: f32,
    pub rx: f32,
    pub ry: f32,
    pub angle: f32,
    pub feather: f32,
    pub components: Vec<MaskComponentItem>,
    pub preview_alpha: Vec<u8>,
    pub preview_w: u32,
    pub preview_h: u32,
    pub adjust: MaskLocalAdjust,
    pub grading: Vec<GradingWheel>,
    pub grading_blending: f32,
    pub grading_balance: f32,
    pub curve: crate::editor::Curve,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct PointColorItem {
    pub index: u32,
    pub hue: f32,
    pub saturation: f32,
    pub value: f32,
    pub hue_shift: f32,
    pub sat_shift: f32,
    pub lum_shift: f32,
    pub range: f32,
    pub variance: f32,
}

#[derive(Clone, Debug, uniffi::Record)]
pub struct ExtendedState {
    pub crop: CropState,
    pub black_point: f32,
    pub white_point: f32,
    pub refine_curve_sat: f32,
    pub parametric: Vec<f32>,
    pub hsl: Vec<HslChannel>,
    pub point_colors: Vec<PointColorItem>,
    pub monochrome: bool,
    pub gray_mix: Vec<f32>,
    pub grading: Vec<GradingWheel>,
    pub grading_blending: f32,
    pub grading_balance: f32,
    pub lens: LensState,
    pub defringe_purple_low: f32,
    pub defringe_purple_high: f32,
    pub defringe_green_low: f32,
    pub defringe_green_high: f32,
    pub vignette_style: u8,
    pub vignette_roundness: f32,
    pub vignette_highlights: f32,
    pub grain_seed: u32,
    pub profile_amount: f32,
    pub spots: Vec<SpotItem>,
    pub red_eyes: Vec<RedEyeItem>,
    pub masks: Vec<MaskItem>,
}

const HSL_NAMES: [&str; 8] = [
    "Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Magenta",
];

impl From<LocalAdjust> for MaskLocalAdjust {
    fn from(a: LocalAdjust) -> Self {
        Self {
            temperature: a.temperature,
            tint: a.tint,
            exposure: a.exposure,
            contrast: a.contrast,
            highlights: a.highlights,
            shadows: a.shadows,
            whites: a.whites,
            blacks: a.blacks,
            texture: a.texture,
            clarity: a.clarity,
            dehaze: a.dehaze,
            hue: a.hue,
            saturation: a.saturation,
            sharpness: a.sharpness,
            noise: a.noise,
        }
    }
}

pub fn apply_mask_local_adjust(dst: &mut LocalAdjust, a: MaskLocalAdjust) {
    dst.temperature = clamp_finite(a.temperature, -1.0, 1.0, 0.0);
    dst.tint = clamp_finite(a.tint, -1.0, 1.0, 0.0);
    dst.exposure = clamp_finite(a.exposure, -4.0, 4.0, 0.0);
    dst.contrast = clamp_finite(a.contrast, -1.0, 1.0, 0.0);
    dst.highlights = clamp_finite(a.highlights, -1.0, 1.0, 0.0);
    dst.shadows = clamp_finite(a.shadows, -1.0, 1.0, 0.0);
    dst.whites = clamp_finite(a.whites, -1.0, 1.0, 0.0);
    dst.blacks = clamp_finite(a.blacks, -1.0, 1.0, 0.0);
    dst.texture = clamp_finite(a.texture, -1.0, 1.0, 0.0);
    dst.clarity = clamp_finite(a.clarity, -1.0, 1.0, 0.0);
    dst.dehaze = clamp_finite(a.dehaze, -1.0, 1.0, 0.0);
    dst.hue = clamp_finite(a.hue, -180.0, 180.0, 0.0);
    dst.saturation = clamp_finite(a.saturation, -1.0, 1.0, 0.0);
    dst.sharpness = clamp_finite(a.sharpness, -1.0, 1.0, 0.0);
    dst.noise = clamp_finite(a.noise, -1.0, 1.0, 0.0);
    // Preserve dst.color and dst.grading untouched.
}

fn clamp_pos(v: f32) -> f32 {
    if v.is_finite() {
        v.clamp(-4.0, 4.0)
    } else {
        0.5
    }
}

fn clamp_radial_radius(v: f32) -> f32 {
    if v.is_finite() {
        v.abs().clamp(0.005, 4.0)
    } else {
        0.25
    }
}

fn normalize_angle(deg: f32) -> f32 {
    if !deg.is_finite() {
        return 0.0;
    }
    let a = (deg + 180.0).rem_euclid(360.0) - 180.0;
    if a == -180.0 && deg > 0.0 { 180.0 } else { a }
}

pub fn decode_full(core: &CoreRecipe) -> Result<FullRecipe> {
    saved_format::from_text(&core.to_json()).map_err(|e| EditorError::Library {
        kind: Kind::Other,
        message: e.to_string(),
    })
}

pub fn encode_full(full: &FullRecipe) -> Result<CoreRecipe> {
    let json = saved_format::to_text(full);
    CoreRecipe::from_json(&json).map_err(Into::into)
}

/// Fast path for encoding a `FullRecipe` back to `CoreRecipe` when a large embedded
/// `CameraProfile` (often ~168 KB of LUT/curve JSON) is already listed in `photo.profiles()`.
/// Strips the profile before the ~1.5 KB JSON round-trip and re-attaches the `Arc<CameraProfile>`
/// via `photo.set_profile`, avoiding ~99% of JSON serialization & DOM-parsing work.
///
/// Callers should only pass `allow_fast_profile == true` after verifying once on the unmodified
/// recipe that the stripped+reattached `CoreRecipe` compares bit-for-bit `==` to the original.
pub fn encode_full_fast(
    photo: &rawmakase_core::Photo,
    full: &mut FullRecipe,
    allow_fast_profile: bool,
) -> Result<CoreRecipe> {
    if allow_fast_profile
        && (full.profile_amount - 1.0).abs() < 1e-6
        && !full.effects.monochrome
    {
        if let Some(profile_name) = full.profile.as_deref().map(|p| p.name.clone()) {
            if let Some(matched) = photo.profiles().iter().find(|p| p.name() == profile_name) {
                let saved_profile = full.profile.take();
                let encoded = encode_full(full);
                full.profile = saved_profile;
                if let Ok(mut core) = encoded {
                    if photo.set_profile(&mut core, matched).is_ok() {
                        return Ok(core);
                    }
                }
            }
        }
    }
    encode_full(full)
}

pub fn mutate_full<T>(
    core: &mut CoreRecipe,
    f: impl FnOnce(&mut FullRecipe) -> Result<T>,
) -> Result<T> {
    let mut full = decode_full(core)?;
    let out = f(&mut full)?;
    *core = encode_full(&full)?;
    Ok(out)
}

#[derive(Debug, Clone, Default, uniffi::Record)]
pub struct ExtendedBatchUpdate {
    /// Optional 8×3 flattened HSL values `[h0, s0, l0, h1, s1, l1, ...]`.
    pub hsl_flat: Option<Vec<f32>>,
    /// Optional 4×3 flattened grading wheels `[sh_h, sh_s, sh_l, mid..., hi..., glob...]`.
    pub grading_flat: Option<Vec<f32>>,
    pub grading_blending: Option<f32>,
    pub grading_balance: Option<f32>,
    /// Optional 4 parametric curve values `[shadows, darks, lights, highlights]`.
    pub parametric: Option<Vec<f32>>,
    pub curve_saturation: Option<f32>,
    pub monochrome: Option<bool>,
    /// Optional 8 gray mix channel values.
    pub gray_mix: Option<Vec<f32>>,
    pub lens_builtin: Option<bool>,
    pub lens_profile: Option<bool>,
    pub lens_ca: Option<bool>,
    pub lens_distortion: Option<f32>,
    pub lens_vignetting: Option<f32>,
    pub lens_manual_distortion: Option<f32>,
    pub defringe_purple: Option<f32>,
    pub defringe_green: Option<f32>,
    pub defringe_purple_low: Option<f32>,
    pub defringe_purple_high: Option<f32>,
    pub defringe_green_low: Option<f32>,
    pub defringe_green_high: Option<f32>,
    pub lens_vignette: Option<f32>,
    pub lens_vignette_midpoint: Option<f32>,
    pub vignette_style: Option<u8>,
    pub vignette_roundness: Option<f32>,
    pub vignette_highlights: Option<f32>,
    pub profile_amount: Option<f32>,
    pub black_point: Option<f32>,
    pub white_point: Option<f32>,
}

pub fn apply_extended_batch(full: &mut FullRecipe, batch: &ExtendedBatchUpdate) {
    if let Some(ref flat) = batch.hsl_flat {
        for ch in 0..8 {
            let base = ch * 3;
            if base + 2 < flat.len() {
                full.hsl[ch][0] = clamp_finite(flat[base], -1.0, 1.0, 0.0);
                full.hsl[ch][1] = clamp_finite(flat[base + 1], -1.0, 1.0, 0.0);
                full.hsl[ch][2] = clamp_finite(flat[base + 2], -1.0, 1.0, 0.0);
            }
        }
    }
    if let Some(ref flat) = batch.grading_flat {
        for reg in 0..4 {
            let base = reg * 3;
            if base + 2 < flat.len() {
                let g = [
                    sanitize_f32(flat[base], 0.0).rem_euclid(1.0),
                    clamp_finite(flat[base + 1], 0.0, 1.0, 0.0),
                    clamp_finite(flat[base + 2], -1.0, 1.0, 0.0),
                ];
                match reg {
                    0 => full.grading[0] = g,
                    1 => full.grading[1] = g,
                    2 => full.grading[2] = g,
                    _ => full.effects.global_grade = g,
                }
            }
        }
    }
    if let Some(v) = batch.grading_blending {
        full.effects.blending = clamp_finite(v, 0.0, 1.0, 0.5);
    }
    if let Some(v) = batch.grading_balance {
        full.effects.balance = clamp_finite(v, -1.0, 1.0, 0.0);
    }
    if let Some(ref p) = batch.parametric {
        for i in 0..4.min(p.len()) {
            full.effects.parametric[i] = clamp_finite(p[i], -1.0, 1.0, 0.0);
        }
    }
    if let Some(v) = batch.curve_saturation {
        full.curve_saturation = clamp_finite(v, 0.0, 2.0, 1.0);
    }
    if let Some(on) = batch.monochrome {
        full.effects.monochrome = on;
    }
    if let Some(ref gm) = batch.gray_mix {
        for i in 0..8.min(gm.len()) {
            full.effects.gray_mix[i] = clamp_finite(gm[i], -1.0, 1.0, 0.0);
        }
    }
    if let Some(on) = batch.lens_builtin {
        full.lens_builtin = on;
    }
    if let Some(on) = batch.lens_profile {
        full.lens_profile = on;
    }
    if let Some(on) = batch.lens_ca {
        full.lens_ca = on;
    }
    if let Some(v) = batch.lens_distortion {
        full.lens_distortion = clamp_finite(v, 0.0, 2.0, 1.0);
    }
    if let Some(v) = batch.lens_vignetting {
        full.lens_vignetting = clamp_finite(v, 0.0, 2.0, 1.0);
    }
    if let Some(v) = batch.lens_manual_distortion {
        full.lens_manual_distortion = clamp_finite(v, -1.0, 1.0, 0.0);
    }
    if let Some(v) = batch.defringe_purple {
        full.effects.defringe[0] = clamp_finite(v, 0.0, 1.0, 0.0);
    }
    if let Some(v) = batch.defringe_green {
        full.effects.defringe[1] = clamp_finite(v, 0.0, 1.0, 0.0);
    }
    if let Some(v) = batch.defringe_purple_low {
        let hi = clamp_finite(full.effects.defringe_ranges[0][1], 0.01, 1.0, 1.0);
        full.effects.defringe_ranges[0][1] = hi;
        full.effects.defringe_ranges[0][0] = clamp_finite(v, 0.0, hi - 0.01, 0.0);
    }
    if let Some(v) = batch.defringe_purple_high {
        let lo = clamp_finite(full.effects.defringe_ranges[0][0], 0.0, 0.99, 0.0);
        full.effects.defringe_ranges[0][0] = lo;
        full.effects.defringe_ranges[0][1] = clamp_finite(v, lo + 0.01, 1.0, 1.0);
    }
    if let Some(v) = batch.defringe_green_low {
        let hi = clamp_finite(full.effects.defringe_ranges[1][1], 0.01, 1.0, 1.0);
        full.effects.defringe_ranges[1][1] = hi;
        full.effects.defringe_ranges[1][0] = clamp_finite(v, 0.0, hi - 0.01, 0.0);
    }
    if let Some(v) = batch.defringe_green_high {
        let lo = clamp_finite(full.effects.defringe_ranges[1][0], 0.0, 0.99, 0.0);
        full.effects.defringe_ranges[1][0] = lo;
        full.effects.defringe_ranges[1][1] = clamp_finite(v, lo + 0.01, 1.0, 1.0);
    }
    if let Some(v) = batch.lens_vignette {
        full.effects.lens_vignette = clamp_finite(v, -1.0, 1.0, 0.0);
    }
    if let Some(v) = batch.lens_vignette_midpoint {
        full.effects.lens_vignette_midpoint = clamp_finite(v, 0.0, 1.0, 0.5);
    }
    if let Some(code) = batch.vignette_style {
        full.effects.vignette_style = vignette_style_from_code(code);
    }
    if let Some(v) = batch.vignette_roundness {
        full.effects.vignette_roundness = clamp_finite(v, -1.0, 1.0, 0.0);
    }
    if let Some(v) = batch.vignette_highlights {
        full.effects.vignette_highlights = clamp_finite(v, 0.0, 1.0, 0.0);
    }
    if let Some(v) = batch.profile_amount {
        full.profile_amount = clamp_finite(v, 0.0, 2.0, 1.0);
    }
    if let Some(bp) = batch.black_point {
        let bp = clamp_finite(bp, 0.0, 0.95, 0.0);
        full.black_point = bp;
        let wp = sanitize_f32(full.white_point, 1.0);
        if wp < bp + 0.05 {
            full.white_point = (bp + 0.05).min(1.0);
        } else {
            full.white_point = wp.clamp(bp + 0.05, 1.0);
        }
    }
    if let Some(wp) = batch.white_point {
        let bp = clamp_finite(full.black_point, 0.0, 0.95, 0.0);
        full.black_point = bp;
        full.white_point = clamp_finite(wp, bp + 0.05, 1.0, 1.0);
    }
}

pub fn extract_extended(core: &CoreRecipe) -> Result<ExtendedState> {
    let r = decode_full(core)?;
    Ok(extract_extended_from_full(&r))
}

pub fn extract_extended_from_full(r: &FullRecipe) -> ExtendedState {
    let hsl = HSL_NAMES
        .iter()
        .enumerate()
        .map(|(i, name)| HslChannel {
            index: i as u8,
            name: (*name).into(),
            hue: r.hsl[i][0],
            saturation: r.hsl[i][1],
            luminance: r.hsl[i][2],
        })
        .collect();

    let grading = Region::ALL
        .iter()
        .enumerate()
        .map(|(i, region)| {
            let g = region.grade(&r);
            GradingWheel {
                index: i as u8,
                name: region.title().into(),
                hue: g[0],
                saturation: g[1],
                luminance: g[2],
            }
        })
        .collect();

    let spots = r
        .retouch
        .iter()
        .enumerate()
        .map(|(i, op)| {
            let (cx, cy, radius) = match &op.shape {
                RetouchShape::Spot { center, radius } => (center[0], center[1], *radius),
                RetouchShape::Brush { points, radius } => {
                    let p = points.first().copied().unwrap_or([0.5, 0.5]);
                    (p[0], p[1], *radius)
                }
                RetouchShape::Strokes { strokes, radius } => {
                    let p = strokes
                        .first()
                        .and_then(|s| s.first())
                        .copied()
                        .unwrap_or([0.5, 0.5]);
                    (p[0], p[1], *radius)
                }
            };
            SpotItem {
                index: i as u32,
                is_clone: op.mode == RetouchMode::Clone,
                cx,
                cy,
                sx: (cx + op.offset[0]).clamp(0.0, 1.0),
                sy: (cy + op.offset[1]).clamp(0.0, 1.0),
                radius,
                feather: op.feather,
                opacity: op.opacity,
            }
        })
        .collect();

    let red_eyes = r
        .red_eye
        .iter()
        .enumerate()
        .map(|(i, op)| RedEyeItem {
            index: i as u32,
            is_pet: EyeType::of(op.kind) == EyeType::Pet,
            cx: op.center[0],
            cy: op.center[1],
            rx: op.radius[0],
            ry: op.radius[1],
            pupil_size: op.pupil_size,
            darken: op.darken,
        })
        .collect();

    let masks = r
        .masks
        .iter()
        .enumerate()
        .map(|(i, m)| {
            let mut x0 = 0.5f32;
            let mut y0 = 0.5f32;
            let mut x1 = 0.5f32;
            let mut y1 = 0.8f32;
            let mut rx = 0.0f32;
            let mut ry = 0.0f32;
            let mut angle = 0.0f32;
            let mut feather = 0.5f32;
            let components: Vec<MaskComponentItem> = m
                .components
                .iter()
                .enumerate()
                .map(|(ci, c)| {
                    let op = match c.op {
                        rawmakase_model::model::masks::MaskOp::Add => "Add",
                        rawmakase_model::model::masks::MaskOp::Subtract => "Subtract",
                        rawmakase_model::model::masks::MaskOp::Intersect => "Intersect",
                    }
                    .to_string();
                    let (mut cx0, mut cy0, mut cx1, mut cy1, mut crx, mut cry, mut cangle, mut cf) =
                        (0.5f32, 0.5f32, 0.5f32, 0.8f32, 0.0f32, 0.0f32, 0.0f32, 0.5f32);
                    let ckind = match &c.shape {
                        MaskShape::Brush { .. } => "Brush",
                        MaskShape::Linear { from, to } => {
                            cx0 = from[0];
                            cy0 = from[1];
                            cx1 = to[0];
                            cy1 = to[1];
                            "Linear Gradient"
                        }
                        MaskShape::Radial {
                            center,
                            radii,
                            angle: a,
                            feather: f,
                        } => {
                            cx0 = center[0];
                            cy0 = center[1];
                            cx1 = radii[0];
                            cy1 = radii[1];
                            crx = radii[0];
                            cry = radii[1];
                            cangle = *a;
                            cf = *f;
                            "Radial Gradient"
                        }
                        MaskShape::LuminanceRange { low, high, falloff } => {
                            cx0 = *low;
                            cy0 = falloff[0];
                            cx1 = *high;
                            cy1 = falloff[1];
                            "Luminance Range"
                        }
                        MaskShape::ColorRange { amount, .. } => {
                            cf = *amount;
                            "Color Range"
                        }
                        MaskShape::Bitmap(_) => "AI Mask",
                    }
                    .to_string();
                    if ci == 0 {
                        x0 = cx0;
                        y0 = cy0;
                        x1 = cx1;
                        y1 = cy1;
                        rx = crx;
                        ry = cry;
                        angle = cangle;
                        feather = cf;
                    }
                    MaskComponentItem {
                        index: ci as u32,
                        op,
                        kind: ckind,
                        invert: c.invert,
                        x0: cx0,
                        y0: cy0,
                        x1: cx1,
                        y1: cy1,
                        rx: crx,
                        ry: cry,
                        angle: cangle,
                        feather: cf,
                    }
                })
                .collect();

            let kind = components
                .first()
                .map(|c| c.kind.clone())
                .unwrap_or_else(|| "Mask".to_string());

            MaskItem {
                index: i as u32,
                name: if m.name.is_empty() {
                    format!("Mask {}", i + 1)
                } else {
                    m.name.clone()
                },
                kind,
                hidden: m.hidden,
                invert: m.invert,
                amount: m.amount,
                x0,
                y0,
                x1,
                y1,
                rx,
                ry,
                angle,
                feather,
                components,
                preview_alpha: Vec::new(),
                preview_w: 0,
                preview_h: 0,
                adjust: m.adjust.into(),
                grading: vec![
                    GradingWheel {
                        index: 0,
                        name: "Shadows".into(),
                        hue: m.adjust.grading.shadows[0],
                        saturation: m.adjust.grading.shadows[1],
                        luminance: m.adjust.grading.shadows[2],
                    },
                    GradingWheel {
                        index: 1,
                        name: "Midtones".into(),
                        hue: m.adjust.grading.midtones[0],
                        saturation: m.adjust.grading.midtones[1],
                        luminance: m.adjust.grading.midtones[2],
                    },
                    GradingWheel {
                        index: 2,
                        name: "Highlights".into(),
                        hue: m.adjust.grading.highlights[0],
                        saturation: m.adjust.grading.highlights[1],
                        luminance: m.adjust.grading.highlights[2],
                    },
                    GradingWheel {
                        index: 3,
                        name: "Global".into(),
                        hue: m.adjust.grading.global[0],
                        saturation: m.adjust.grading.global[1],
                        luminance: m.adjust.grading.global[2],
                    },
                ],
                grading_blending: m.adjust.grading.blending,
                grading_balance: m.adjust.grading.balance,
                curve: crate::editor::curve_from_tone_curve(&m.curves.master),
            }
        })
        .collect();

    ExtendedState {
        crop: CropState {
            left: r.crop[0],
            top: r.crop[1],
            right: r.crop[2],
            bottom: r.crop[3],
            straighten: r.straighten,
            rotation: r.rotation,
            flip_x: r.flip_x,
            flip_y: r.flip_y,
            constrain_crop: r.constrain_crop,
        },
        black_point: r.black_point,
        white_point: r.white_point,
        refine_curve_sat: r.curve_saturation,
        parametric: r.effects.parametric.to_vec(),
        hsl,
        point_colors: r
            .point_colors
            .iter()
            .enumerate()
            .map(|(i, pc)| PointColorItem {
                index: i as u32,
                hue: pc.source[0] / 6.0,
                saturation: pc.source[1],
                value: pc.source[2],
                hue_shift: pc.shift[0],
                sat_shift: pc.shift[1],
                lum_shift: pc.shift[2],
                range: pc.range,
                variance: pc.variance,
            })
            .collect(),
        monochrome: r.effects.monochrome,
        gray_mix: r.effects.gray_mix.to_vec(),
        grading,
        grading_blending: r.effects.blending,
        grading_balance: r.effects.balance,
        lens: LensState {
            builtin: r.lens_builtin,
            profile: r.lens_profile,
            ca: r.lens_ca,
            distortion: r.lens_distortion,
            vignetting: r.lens_vignetting,
            manual_distortion: r.lens_manual_distortion,
            defringe_purple: r.effects.defringe[0],
            defringe_green: r.effects.defringe[1],
            lens_vignette: r.effects.lens_vignette,
            lens_vignette_midpoint: r.effects.lens_vignette_midpoint,
        },
        defringe_purple_low: r.effects.defringe_ranges[0][0],
        defringe_purple_high: r.effects.defringe_ranges[0][1],
        defringe_green_low: r.effects.defringe_ranges[1][0],
        defringe_green_high: r.effects.defringe_ranges[1][1],
        vignette_style: r.effects.vignette_style.code(),
        vignette_roundness: r.effects.vignette_roundness,
        vignette_highlights: r.effects.vignette_highlights,
        grain_seed: r.effects.grain_seed,
        profile_amount: r.profile_amount,
        spots,
        red_eyes,
        masks,
    }
}

pub fn make_spot_op(
    is_clone: bool,
    cx: f32,
    cy: f32,
    sx: f32,
    sy: f32,
    radius: f32,
    feather: f32,
    opacity: f32,
) -> RetouchOp {
    let cx = clamp_finite(cx, 0.0, 1.0, 0.5);
    let cy = clamp_finite(cy, 0.0, 1.0, 0.5);
    let sx = clamp_finite(sx, 0.0, 1.0, cx);
    let sy = clamp_finite(sy, 0.0, 1.0, cy);
    RetouchOp {
        mode: if is_clone {
            RetouchMode::Clone
        } else {
            RetouchMode::Heal
        },
        shape: RetouchShape::Spot {
            center: [cx, cy],
            radius: clamp_finite(radius, 0.002, 0.25, 0.02),
        },
        feather: clamp_finite(feather, 0.0, 1.0, 0.5),
        opacity: clamp_finite(opacity, 0.0, 1.0, 1.0),
        offset: [sx - cx, sy - cy],
        patch: None,
    }
}

pub fn make_red_eye_op(
    is_pet: bool,
    cx: f32,
    cy: f32,
    rx: f32,
    ry: f32,
    pupil_size: f32,
    darken: f32,
) -> RedEyeOp {
    RedEyeOp {
        kind: if is_pet {
            EyeType::Pet.new_kind()
        } else {
            EyeKind::Red
        },
        center: [
            clamp_finite(cx, 0.0, 1.0, 0.5),
            clamp_finite(cy, 0.0, 1.0, 0.5),
        ],
        radius: [
            clamp_finite(rx, 0.004, 0.25, 0.02),
            clamp_finite(ry, 0.004, 0.25, 0.02),
        ],
        correlation: 0.0,
        pupil_size: clamp_finite(pupil_size, 0.0, 1.0, 0.5),
        darken: clamp_finite(darken, 0.0, 1.0, 0.5),
    }
}

pub fn make_bitmap_mask_group(name: String, bitmap_id: String, width: u32, height: u32) -> MaskGroup {
    let shape = MaskShape::Bitmap(BitmapMask {
        id: bitmap_id,
        width,
        height,
        sampling: BITMAP_SAMPLING,
        source: None,
    });
    MaskGroup {
        id: None,
        name,
        components: vec![MaskComponent::new(shape)],
        invert: false,
        amount: 1.0,
        adjust: LocalAdjust::default(),
        curves: LocalCurves::default(),
        hidden: false,
        filters: Vec::new(),
    }
}

pub fn make_shape_mask_group(
    kind: &str,
    name: String,
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    radius: f32,
    feather: f32,
) -> Result<MaskGroup> {
    let _ = radius;
    let shape = match kind {
        "linear" => MaskShape::Linear {
            from: [clamp_pos(x0), clamp_pos(y0)],
            to: [clamp_pos(x1), clamp_pos(y1)],
        },
        "radial" => MaskShape::Radial {
            center: [clamp_pos(x0), clamp_pos(y0)],
            radii: [clamp_radial_radius(x1), clamp_radial_radius(y1)],
            angle: 0.0,
            feather: clamp_finite(feather, 0.0, 1.0, 0.5),
        },
        "brush" => MaskShape::Brush {
            strokes: Vec::new(),
        },
        "luminance" => {
            let low = clamp_finite(x0, 0.0, 0.95, 0.0);
            let high = clamp_finite(x1, low + 0.05, 1.0, 1.0);
            MaskShape::LuminanceRange {
                low,
                high,
                falloff: [0.1, 0.1],
            }
        }
        _ => {
            return Err(EditorError::Library {
                kind: Kind::Invalid,
                message: format!("Unknown mask shape kind: {kind}"),
            });
        }
    };
    Ok(MaskGroup {
        id: None,
        name,
        components: vec![MaskComponent::new(shape)],
        invert: false,
        amount: 1.0,
        adjust: LocalAdjust::default(),
        curves: LocalCurves::default(),
        hidden: false,
        filters: Vec::new(),
    })
}

pub fn vignette_style_from_code(code: u8) -> VignetteStyle {
    VignetteStyle::try_from(code).unwrap_or(VignetteStyle::HighlightPriority)
}

pub fn downsample_alpha(data: &[u8], w: u32, h: u32, max_edge: u32) -> (u32, u32, Vec<u8>) {
    let Some(expected) = (w as usize).checked_mul(h as usize) else {
        return (0, 0, Vec::new());
    };
    if w == 0 || h == 0 || data.len() < expected {
        return (0, 0, Vec::new());
    }
    let scale = (w.max(h) as f32 / max_edge as f32).max(1.0);
    let dw = ((w as f32 / scale).round() as u32).max(1);
    let dh = ((h as f32 / scale).round() as u32).max(1);
    let mut out = Vec::with_capacity((dw as usize) * (dh as usize));
    for y in 0..dh {
        let sy = (((y as f32 + 0.5) * h as f32 / dh as f32) as u32).min(h - 1);
        for x in 0..dw {
            let sx = (((x as f32 + 0.5) * w as f32 / dw as f32) as u32).min(w - 1);
            out.push(data[(sy as usize) * (w as usize) + (sx as usize)]);
        }
    }
    (dw, dh, out)
}

pub fn append_brush_stroke_to_component(
    group: &mut MaskGroup,
    comp_index: Option<usize>,
    points_xy: &[f32],
    radius: f32,
    feather: f32,
    flow: f32,
    density: f32,
    erase: bool,
    auto_mask: bool,
) {
    let mut pts = Vec::with_capacity((points_xy.len() / 2).min(MAX_POINTS));
    for chunk in points_xy.chunks_exact(2).take(MAX_POINTS) {
        pts.push([clamp_pos(chunk[0]), clamp_pos(chunk[1])]);
    }
    if pts.is_empty() {
        return;
    }
    let stroke = BrushStroke {
        points: Arc::from(pts),
        radius: if radius.is_finite() {
            radius.clamp(0.001, 0.5)
        } else {
            0.05
        },
        feather: if feather.is_finite() {
            feather.clamp(0.0, 1.0)
        } else {
            0.5
        },
        flow: if flow.is_finite() {
            flow.clamp(0.01, 1.0)
        } else {
            1.0
        },
        density: if density.is_finite() {
            density.clamp(0.01, 1.0)
        } else {
            1.0
        },
        erase,
        auto_mask,
    };
    let target = match comp_index {
        Some(idx) => group.components.get_mut(idx),
        None => group
            .components
            .iter_mut()
            .rev()
            .find(|c| matches!(c.shape, MaskShape::Brush { .. })),
    };
    if let Some(comp) = target {
        if let MaskShape::Brush { strokes } = &mut comp.shape {
            if strokes.len() < MAX_STROKES {
                strokes.push(stroke);
            }
            return;
        }
    }
    group.components.push(MaskComponent::new(MaskShape::Brush {
        strokes: vec![stroke],
    }));
}

pub fn parse_mask_op(op: &str) -> rawmakase_model::model::masks::MaskOp {
    match op {
        "Subtract" | "subtract" => rawmakase_model::model::masks::MaskOp::Subtract,
        "Intersect" | "intersect" => rawmakase_model::model::masks::MaskOp::Intersect,
        _ => rawmakase_model::model::masks::MaskOp::Add,
    }
}

pub fn make_component(
    op: &str,
    kind: &str,
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    radius: f32,
    feather: f32,
) -> Result<MaskComponent> {
    let _ = radius;
    let shape = match kind {
        "linear" => MaskShape::Linear {
            from: [clamp_pos(x0), clamp_pos(y0)],
            to: [clamp_pos(x1), clamp_pos(y1)],
        },
        "radial" => MaskShape::Radial {
            center: [clamp_pos(x0), clamp_pos(y0)],
            radii: [clamp_radial_radius(x1), clamp_radial_radius(y1)],
            angle: 0.0,
            feather: clamp_finite(feather, 0.0, 1.0, 0.5),
        },
        "brush" => MaskShape::Brush {
            strokes: Vec::new(),
        },
        "luminance" => {
            let low = clamp_finite(x0, 0.0, 0.95, 0.0);
            let high = clamp_finite(x1, low + 0.05, 1.0, 1.0);
            MaskShape::LuminanceRange {
                low,
                high,
                falloff: [0.1, 0.1],
            }
        }
        _ => {
            return Err(EditorError::Library {
                kind: Kind::Invalid,
                message: format!("Unknown mask component kind: {kind}"),
            });
        }
    };
    let mut comp = MaskComponent::new(shape);
    comp.op = parse_mask_op(op);
    Ok(comp)
}

pub fn update_component_geometry(
    group: &mut MaskGroup,
    comp_index: usize,
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    feather: f32,
    angle: f32,
) {
    if let Some(comp) = group.components.get_mut(comp_index) {
        match &mut comp.shape {
            MaskShape::Linear { from, to } => {
                *from = [clamp_pos(x0), clamp_pos(y0)];
                *to = [clamp_pos(x1), clamp_pos(y1)];
            }
            MaskShape::Radial {
                center,
                radii,
                angle: a,
                feather: f,
            } => {
                *center = [clamp_pos(x0), clamp_pos(y0)];
                *radii = [clamp_radial_radius(x1), clamp_radial_radius(y1)];
                *a = normalize_angle(angle);
                *f = clamp_finite(feather, 0.0, 1.0, 0.5);
            }
            MaskShape::LuminanceRange { low, high, .. } => {
                let l = (if x0.is_finite() { x0 } else { 0.0 }).clamp(0.0, 0.95);
                let h = (if x1.is_finite() { x1 } else { 1.0 }).clamp(l + 0.05, 1.0);
                *low = l;
                *high = h;
            }
            _ => {}
        }
    }
}

pub fn update_mask_geometry(
    group: &mut MaskGroup,
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    feather: f32,
    angle: f32,
) {
    update_component_geometry(group, 0, x0, y0, x1, y1, feather, angle);
}

/// Estimates a horizon straighten angle (degrees, -15..15) from an RGBA preview frame
/// using RAWmakase's own `upright::segments` line segment detector.
pub fn estimate_straighten_angle(rgba: &[u8], width: u32, height: u32) -> f32 {
    let w = width as usize;
    let h = height as usize;
    let Some(px_count) = w.checked_mul(h) else {
        return 0.0;
    };
    let Some(expected) = px_count.checked_mul(4) else {
        return 0.0;
    };
    if w < 16 || h < 16 || rgba.len() < expected {
        return 0.0;
    }
    let mut luma = Vec::with_capacity(px_count);
    for px in rgba[..expected].chunks_exact(4) {
        let y = (0.2126 * px[0] as f32 + 0.7152 * px[1] as f32 + 0.0722 * px[2] as f32) / 255.0;
        luma.push(y);
    }
    let segs = rawmakase_engine::develop::upright::segments(&luma, w, h);
    let mut weighted_sum = 0.0f64;
    let mut weight_total = 0.0f64;
    for s in segs {
        let dx = (s.b[0] - s.a[0]) as f64;
        let dy = (s.b[1] - s.a[1]) as f64;
        let len = dx.hypot(dy);
        if len < 12.0 {
            continue;
        }
        let mut deg = dy.atan2(dx).to_degrees();
        // Snap near-horizontal or near-vertical lines to ±12°
        while deg > 45.0 {
            deg -= 90.0;
        }
        while deg < -45.0 {
            deg += 90.0;
        }
        if deg.abs() <= 12.0 {
            weighted_sum += deg * len;
            weight_total += len;
        }
    }
    if weight_total < 1.0 {
        return 0.0;
    }
    (-(weighted_sum / weight_total) as f32).clamp(-15.0, 15.0)
}

pub fn make_point_color_from_srgb(r: f32, g: f32, b: f32) -> PointColor {
    let lin = [
        srgb_decode(clamp_finite(r, 0.0, 1.0, 0.0)),
        srgb_decode(clamp_finite(g, 0.0, 1.0, 0.0)),
        srgb_decode(clamp_finite(b, 0.0, 1.0, 0.0)),
    ];
    let hsv = rgb_to_hsv(lin);
    PointColor::sampled(hsv)
}

/// Converts an sRGB color (0..1) to Oklab matching `rawmakase_engine::develop::masks::range::oklab`.
fn srgb_to_oklab(p: [f32; 3]) -> [f32; 3] {
    let l = p.map(|v| srgb_decode(clamp_finite(v, 0.0, 1.0, 0.0)));
    let m = |r: [f32; 3], v: [f32; 3]| r[0] * v[0] + r[1] * v[1] + r[2] * v[2];
    let lms = [
        m([0.41222146, 0.53633255, 0.051445995], l).cbrt(),
        m([0.2119035, 0.6806995, 0.10739696], l).cbrt(),
        m([0.08830246, 0.28171885, 0.6299787], l).cbrt(),
    ];
    [
        m([0.21045426, 0.7936178, -0.004072047], lms),
        m([1.9779985, -2.4285922, 0.4505937], lms),
        m([0.025904037, 0.78277177, -0.80867577], lms),
    ]
}

pub fn make_color_range_component(
    op: &str,
    r: f32,
    g: f32,
    b: f32,
    amount: f32,
) -> MaskComponent {
    let lab = srgb_to_oklab([r, g, b]);
    let mut comp = MaskComponent::new(MaskShape::ColorRange {
        samples: vec![ColorSample::point(lab)],
        amount: clamp_finite(amount, 0.0, 1.0, 0.5),
    });
    comp.op = parse_mask_op(op);
    comp
}

pub fn update_color_range_amount(group: &mut MaskGroup, comp_index: usize, amount: f32) {
    if let Some(comp) = group.components.get_mut(comp_index) {
        if let MaskShape::ColorRange { amount: a, .. } = &mut comp.shape {
            *a = clamp_finite(amount, 0.0, 1.0, 0.5);
        }
    }
}

pub fn update_luminance_range(
    group: &mut MaskGroup,
    comp_index: usize,
    low: f32,
    high: f32,
    falloff_low: f32,
    falloff_high: f32,
) {
    if let Some(comp) = group.components.get_mut(comp_index) {
        if let MaskShape::LuminanceRange {
            low: l,
            high: h,
            falloff,
        } = &mut comp.shape
        {
            let nl = (if low.is_finite() { low } else { 0.0 }).clamp(0.0, 0.95);
            let nh = (if high.is_finite() { high } else { 1.0 }).clamp(nl + 0.05, 1.0);
            *l = nl;
            *h = nh;
            let fl = if falloff_low.is_finite() { falloff_low } else { 0.0 };
            let fh = if falloff_high.is_finite() { falloff_high } else { 0.0 };
            *falloff = [fl.clamp(0.0, 1.0), fh.clamp(0.0, 1.0)];
        }
    }
}

pub fn can_add_point_color(count: usize) -> bool {
    count < MAX_SWATCHES
}

#[cfg(test)]
mod tests {
    use super::*;
    use rawmakase_editing::before_after::{self, Transfer};

    #[test]
    fn color_range_component_uses_oklab_and_clamps_amount() {
        let comp = make_color_range_component("Subtract", 0.2, 0.4, 0.9, 1.5);
        assert_eq!(comp.op, rawmakase_model::model::masks::MaskOp::Subtract);
        match comp.shape {
            MaskShape::ColorRange { samples, amount } => {
                assert_eq!(samples.len(), 1);
                assert!((amount - 1.0).abs() < 1e-6);
            }
            other => panic!("Expected ColorRange, got {other:?}"),
        }
    }

    #[test]
    fn luminance_range_enforces_min_span_and_falloff_bounds() {
        let comp = make_component("Add", "luminance", 0.7, 0.0, 0.2, 1.0, 0.05, 0.5).unwrap();
        let mut group = MaskGroup {
            id: None,
            name: "Test".into(),
            components: vec![comp],
            invert: false,
            amount: 1.0,
            adjust: LocalAdjust::default(),
            curves: LocalCurves::default(),
            hidden: false,
            filters: Vec::new(),
        };
        update_luminance_range(&mut group, 0, 0.8, 0.81, -0.2, 1.4);
        match &group.components[0].shape {
            MaskShape::LuminanceRange { low, high, falloff } => {
                assert!((low - 0.8).abs() < 1e-6);
                assert!((high - 0.85).abs() < 1e-6);
                assert!((falloff[0] - 0.0).abs() < 1e-6);
                assert!((falloff[1] - 1.0).abs() < 1e-6);
            }
            other => panic!("Expected LuminanceRange, got {other:?}"),
        }
    }

    #[test]
    fn before_after_transfer_preserves_crop_and_orientation() {
        let before = FullRecipe {
            contrast: 0.25,
            ..FullRecipe::default()
        };
        let after = FullRecipe {
            exposure: 1.2,
            crop: [0.1, 0.15, 0.9, 0.85],
            rotation: 1,
            flip_x: true,
            ..FullRecipe::default()
        };
        let out = before_after::transfer(Transfer::Swap, before, &after);
        assert_eq!(out.before.as_ref(), Some(&after));
        let (swapped, _) = out.after.expect("swap should change after");
        assert!((swapped.contrast - 0.25).abs() < 1e-6);
        assert_eq!(swapped.crop, after.crop);
        assert_eq!(swapped.rotation, 1);
        assert!(swapped.flip_x);
    }

    #[test]
    fn point_color_clamps_srgb_and_respects_max_swatches() {
        let pc = make_point_color_from_srgb(-0.5, 1.5, 0.5);
        assert!(pc.source[0].is_finite());
        assert!(can_add_point_color(0));
        assert!(!can_add_point_color(MAX_SWATCHES));
    }

    #[test]
    fn brush_mask_starts_empty_and_accepts_full_params() {
        let mut group = make_shape_mask_group("brush", "Brush".into(), 0.5, 0.5, 0.5, 0.5, 0.05, 0.5).unwrap();
        match &group.components[0].shape {
            MaskShape::Brush { strokes } => assert!(strokes.is_empty()),
            other => panic!("Expected Brush, got {other:?}"),
        }
        append_brush_stroke_to_component(
            &mut group,
            Some(0),
            &[-0.25, 1.3, 0.5, 0.5],
            0.002,
            0.7,
            0.4,
            0.8,
            true,
            true,
        );
        match &group.components[0].shape {
            MaskShape::Brush { strokes } => {
                assert_eq!(strokes.len(), 1);
                let s = &strokes[0];
                assert!((s.points[0][0] - (-0.25)).abs() < 1e-6);
                assert!((s.points[0][1] - 1.3).abs() < 1e-6);
                assert!((s.radius - 0.002).abs() < 1e-6);
                assert!((s.flow - 0.4).abs() < 1e-6);
                assert!((s.density - 0.8).abs() < 1e-6);
                assert!(s.erase);
                assert!(s.auto_mask);
            }
            other => panic!("Expected Brush, got {other:?}"),
        }
    }

    #[test]
    fn radial_and_linear_preserve_unclamped_coords_long_edge_radii_and_angle() {
        let mut full = FullRecipe::default();
        let mut radial = make_shape_mask_group("radial", "R".into(), 1.2, -0.3, 1.5, 0.25, 0.0, 0.4).unwrap();
        update_component_geometry(&mut radial, 0, 1.2, -0.3, 1.5, 0.25, 0.4, 37.5);
        let mut linear = make_shape_mask_group("linear", "L".into(), -0.5, 0.2, 1.5, 1.2, 0.0, 0.5).unwrap();
        update_component_geometry(&mut linear, 0, -0.5, 0.2, 1.5, 1.2, 0.5, 0.0);
        let color_comp = make_color_range_component("Add", 0.2, 0.5, 0.8, 0.72);
        let mut lum = make_shape_mask_group("luminance", "Lum".into(), 0.2, 0.0, 0.8, 0.0, 0.0, 0.5).unwrap();
        update_luminance_range(&mut lum, 0, 0.2, 0.8, 0.12, 0.34);
        lum.components.push(color_comp);
        full.masks = vec![radial, linear, lum];

        let core = encode_full(&full).unwrap();
        let ext = extract_extended(&core).unwrap();
        assert_eq!(ext.masks.len(), 3);

        let r = &ext.masks[0].components[0];
        assert!((r.x0 - 1.2).abs() < 1e-5);
        assert!((r.y0 - (-0.3)).abs() < 1e-5);
        assert!((r.rx - 1.5).abs() < 1e-5);
        assert!((r.ry - 0.25).abs() < 1e-5);
        assert!((r.angle - 37.5).abs() < 1e-5);
        assert!((r.feather - 0.4).abs() < 1e-5);

        let l = &ext.masks[1].components[0];
        assert!((l.x0 - (-0.5)).abs() < 1e-5);
        assert!((l.x1 - 1.5).abs() < 1e-5);

        let lum_c = &ext.masks[2].components[0];
        assert!((lum_c.x0 - 0.2).abs() < 1e-5);
        assert!((lum_c.x1 - 0.8).abs() < 1e-5);
        assert!((lum_c.y0 - 0.12).abs() < 1e-5);
        assert!((lum_c.y1 - 0.34).abs() < 1e-5);

        let col_c = &ext.masks[2].components[1];
        assert!((col_c.feather - 0.72).abs() < 1e-5);
    }

    #[test]
    fn apply_mask_local_adjust_preserves_color_swatch() {
        let mut dst = LocalAdjust {
            color: [0.35, 0.65],
            ..LocalAdjust::default()
        };
        let mut mla: MaskLocalAdjust = dst.into();
        mla.exposure = 1.25;
        apply_mask_local_adjust(&mut dst, mla);
        assert!((dst.exposure - 1.25).abs() < 1e-6);
        assert!((dst.color[0] - 0.35).abs() < 1e-6);
        assert!((dst.color[1] - 0.65).abs() < 1e-6);
    }

    #[test]
    fn apply_mask_local_adjust_preserves_grading_and_curves_round_trip() {
        let mut group = make_shape_mask_group("radial", "Graded".into(), 0.5, 0.5, 0.3, 0.3, 0.0, 0.5).unwrap();
        group.adjust.grading.shadows = [0.58, 0.45, -0.15];
        group.adjust.grading.highlights = [0.11, 0.30, 0.10];
        group.adjust.grading.blending = 0.72;
        group.adjust.grading.balance = -0.25;
        group.curves.master.insert([0.5, 0.65]);

        let mut mla: MaskLocalAdjust = group.adjust.clone().into();
        mla.exposure = 0.8;
        apply_mask_local_adjust(&mut group.adjust, mla);

        assert!((group.adjust.exposure - 0.8).abs() < 1e-6);
        assert!((group.adjust.grading.shadows[0] - 0.58).abs() < 1e-5);
        assert!((group.adjust.grading.shadows[1] - 0.45).abs() < 1e-5);
        assert!((group.adjust.grading.highlights[0] - 0.11).abs() < 1e-5);
        assert!((group.adjust.grading.blending - 0.72).abs() < 1e-5);
        assert!((group.adjust.grading.balance - (-0.25)).abs() < 1e-5);

        let mut full = FullRecipe::default();
        full.masks = vec![group];
        let core = encode_full(&full).unwrap();
        let ext = extract_extended(&core).unwrap();
        assert_eq!(ext.masks.len(), 1);
        let m = &ext.masks[0];
        assert!((m.grading[0].hue - 0.58).abs() < 1e-4);
        assert!((m.grading[0].saturation - 0.45).abs() < 1e-4);
        assert!((m.grading_blending - 0.72).abs() < 1e-4);
        assert!((m.grading_balance - (-0.25)).abs() < 1e-4);
        assert_eq!(m.curve.points.len(), 3);
        assert!((m.curve.points[1].y - 0.65).abs() < 1e-4);
    }

    #[test]
    fn non_finite_inputs_do_not_panic_or_persist_nan() {
        for bad in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY] {
            let mut full = FullRecipe::default();
            // Seed corrupted defringe ranges and points to verify recovery as well.
            full.effects.defringe_ranges = [[bad, bad], [bad, bad]];
            full.black_point = bad;
            full.white_point = bad;

            let batch = ExtendedBatchUpdate {
                hsl_flat: Some(vec![bad; 24]),
                grading_flat: Some(vec![bad; 12]),
                grading_blending: Some(bad),
                grading_balance: Some(bad),
                parametric: Some(vec![bad; 4]),
                curve_saturation: Some(bad),
                monochrome: None,
                gray_mix: Some(vec![bad; 8]),
                lens_builtin: None,
                lens_profile: None,
                lens_ca: None,
                lens_distortion: Some(bad),
                lens_vignetting: Some(bad),
                lens_manual_distortion: Some(bad),
                defringe_purple: Some(bad),
                defringe_green: Some(bad),
                defringe_purple_low: Some(bad),
                defringe_purple_high: Some(bad),
                defringe_green_low: Some(bad),
                defringe_green_high: Some(bad),
                lens_vignette: Some(bad),
                lens_vignette_midpoint: Some(bad),
                vignette_style: None,
                vignette_roundness: Some(bad),
                vignette_highlights: Some(bad),
                profile_amount: Some(bad),
                black_point: Some(bad),
                white_point: Some(bad),
            };
            apply_extended_batch(&mut full, &batch);

            for ch in &full.hsl {
                for &v in ch {
                    assert!(v.is_finite());
                }
            }
            for reg in &full.grading {
                for &v in reg {
                    assert!(v.is_finite());
                }
            }
            for &v in &full.effects.global_grade {
                assert!(v.is_finite());
            }
            assert!(full.effects.blending.is_finite());
            assert!(full.effects.balance.is_finite());
            for &v in &full.effects.parametric {
                assert!(v.is_finite());
            }
            assert!(full.curve_saturation.is_finite());
            for &v in &full.effects.gray_mix {
                assert!(v.is_finite());
            }
            assert!(full.lens_distortion.is_finite());
            assert!(full.lens_vignetting.is_finite());
            assert!(full.lens_manual_distortion.is_finite());
            assert!(full.effects.defringe[0].is_finite());
            assert!(full.effects.defringe[1].is_finite());
            for range in &full.effects.defringe_ranges {
                assert!(range[0].is_finite() && range[1].is_finite());
                assert!(range[0] < range[1]);
            }
            assert!(full.effects.lens_vignette.is_finite());
            assert!(full.effects.lens_vignette_midpoint.is_finite());
            assert!(full.effects.vignette_roundness.is_finite());
            assert!(full.effects.vignette_highlights.is_finite());
            assert!(full.profile_amount.is_finite());
            assert!(full.black_point.is_finite() && full.white_point.is_finite());
            assert!(full.black_point < full.white_point);

            let mut local = LocalAdjust::default();
            apply_mask_local_adjust(
                &mut local,
                MaskLocalAdjust {
                    temperature: bad,
                    tint: bad,
                    exposure: bad,
                    contrast: bad,
                    highlights: bad,
                    shadows: bad,
                    whites: bad,
                    blacks: bad,
                    texture: bad,
                    clarity: bad,
                    dehaze: bad,
                    hue: bad,
                    saturation: bad,
                    sharpness: bad,
                    noise: bad,
                },
            );
            for v in [
                local.temperature,
                local.tint,
                local.exposure,
                local.contrast,
                local.highlights,
                local.shadows,
                local.whites,
                local.blacks,
                local.texture,
                local.clarity,
                local.dehaze,
                local.hue,
                local.saturation,
                local.sharpness,
                local.noise,
            ] {
                assert!(v.is_finite(), "expected finite local adjust value, got {v}");
            }
        }
    }
}
