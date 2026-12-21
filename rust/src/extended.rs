//! Extended Develop state & mutations built on `rawmakase_model::model::recipe::Recipe`
//! (Crop, Straighten, Auto-Straighten, Orientation, HSL Color Mixer, 3-Way Color Grading,
//! Refine/Parametric Curve, Lens Corrections, Spot Removal, Red-Eye, and Masks).

use crate::editor::{EditorError, Kind, Result};
use rawmakase_core::Recipe as CoreRecipe;
use rawmakase_model::model::color_grading::Region;
use rawmakase_model::model::effects::VignetteStyle;
use rawmakase_model::model::point_color::{MAX_SWATCHES, PointColor};
use rawmakase_model::color::hsv::rgb_to_hsv;
use rawmakase_model::color::srgb_decode;
use rawmakase_model::model::masks::{
    BITMAP_SAMPLING, BitmapMask, BrushStroke, ColorSample, LocalAdjust, MaskComponent, MaskGroup,
    MaskShape,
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
    pub feather: f32,
    pub components: Vec<MaskComponentItem>,
    pub preview_alpha: Vec<u8>,
    pub preview_w: u32,
    pub preview_h: u32,
    pub adjust: MaskLocalAdjust,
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

impl From<MaskLocalAdjust> for LocalAdjust {
    fn from(a: MaskLocalAdjust) -> Self {
        Self {
            temperature: a.temperature.clamp(-1.0, 1.0),
            tint: a.tint.clamp(-1.0, 1.0),
            exposure: a.exposure.clamp(-4.0, 4.0),
            contrast: a.contrast.clamp(-1.0, 1.0),
            highlights: a.highlights.clamp(-1.0, 1.0),
            shadows: a.shadows.clamp(-1.0, 1.0),
            whites: a.whites.clamp(-1.0, 1.0),
            blacks: a.blacks.clamp(-1.0, 1.0),
            texture: a.texture.clamp(-1.0, 1.0),
            clarity: a.clarity.clamp(-1.0, 1.0),
            dehaze: a.dehaze.clamp(-1.0, 1.0),
            hue: a.hue.clamp(-180.0, 180.0),
            saturation: a.saturation.clamp(-1.0, 1.0),
            sharpness: a.sharpness.clamp(-1.0, 1.0),
            noise: a.noise.clamp(-1.0, 1.0),
            color: [0.0, 0.0],
        }
    }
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

pub fn mutate_full<T>(
    core: &mut CoreRecipe,
    f: impl FnOnce(&mut FullRecipe) -> Result<T>,
) -> Result<T> {
    let mut full = decode_full(core)?;
    let out = f(&mut full)?;
    *core = encode_full(&full)?;
    Ok(out)
}

pub fn extract_extended(core: &CoreRecipe) -> Result<ExtendedState> {
    let r = decode_full(core)?;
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
                    let (mut cx0, mut cy0, mut cx1, mut cy1, mut cf) = (0.5f32, 0.5f32, 0.5f32, 0.8f32, 0.5f32);
                    let ckind = match &c.shape {
                        MaskShape::Brush { .. } => "Brush",
                        MaskShape::Linear { from, to } => {
                            cx0 = from[0];
                            cy0 = from[1];
                            cx1 = to[0];
                            cy1 = to[1];
                            "Linear Gradient"
                        }
                        MaskShape::Radial { center, radii, feather: f, .. } => {
                            cx0 = center[0];
                            cy0 = center[1];
                            cx1 = (center[0] + radii[0]).clamp(0.0, 1.0);
                            cy1 = (center[1] + radii[1]).clamp(0.0, 1.0);
                            cf = *f;
                            "Radial Gradient"
                        }
                        MaskShape::LuminanceRange { low, high, .. } => {
                            cx0 = *low;
                            cx1 = *high;
                            "Luminance Range"
                        }
                        MaskShape::ColorRange { .. } => "Color Range",
                        MaskShape::Bitmap(_) => "AI Mask",
                    }
                    .to_string();
                    if ci == 0 {
                        x0 = cx0;
                        y0 = cy0;
                        x1 = cx1;
                        y1 = cy1;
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
                        feather: cf,
                    }
                })
                .collect();

            let kind = components
                .first()
                .map(|c| c.kind.clone())
                .unwrap_or_else(|| "Mask".to_string());
            let (preview_w, preview_h, preview_alpha) =
                rasterize_group_preview(m, r.crop, 224, 160);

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
                feather,
                components,
                preview_alpha,
                preview_w,
                preview_h,
                adjust: m.adjust.into(),
            }
        })
        .collect();

    Ok(ExtendedState {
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
    })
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
    RetouchOp {
        mode: if is_clone {
            RetouchMode::Clone
        } else {
            RetouchMode::Heal
        },
        shape: RetouchShape::Spot {
            center: [cx.clamp(0.0, 1.0), cy.clamp(0.0, 1.0)],
            radius: radius.clamp(0.002, 0.25),
        },
        feather: feather.clamp(0.0, 1.0),
        opacity: opacity.clamp(0.0, 1.0),
        offset: [
            (sx.clamp(0.0, 1.0) - cx.clamp(0.0, 1.0)),
            (sy.clamp(0.0, 1.0) - cy.clamp(0.0, 1.0)),
        ],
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
        center: [cx.clamp(0.0, 1.0), cy.clamp(0.0, 1.0)],
        radius: [rx.clamp(0.004, 0.25), ry.clamp(0.004, 0.25)],
        correlation: 0.0,
        pupil_size: pupil_size.clamp(0.0, 1.0),
        darken: darken.clamp(0.0, 1.0),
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
    let shape = match kind {
        "linear" => MaskShape::Linear {
            from: [x0.clamp(0.0, 1.0), y0.clamp(0.0, 1.0)],
            to: [x1.clamp(0.0, 1.0), y1.clamp(0.0, 1.0)],
        },
        "radial" => MaskShape::Radial {
            center: [x0.clamp(0.0, 1.0), y0.clamp(0.0, 1.0)],
            radii: [
                (x1 - x0).abs().max(0.05).clamp(0.02, 0.9),
                (y1 - y0).abs().max(0.05).clamp(0.02, 0.9),
            ],
            angle: 0.0,
            feather: feather.clamp(0.0, 1.0),
        },
        "brush" => MaskShape::Brush {
            strokes: vec![BrushStroke {
                points: Arc::from([[x0.clamp(0.0, 1.0), y0.clamp(0.0, 1.0)]]),
                radius: radius.clamp(0.005, 0.25),
                feather: feather.clamp(0.0, 1.0),
                flow: 1.0,
                density: 1.0,
                erase: false,
                auto_mask: false,
            }],
        },
        "luminance" => MaskShape::LuminanceRange {
            low: x0.clamp(0.0, 1.0),
            high: x1.clamp(0.0, 1.0).max(x0.clamp(0.0, 1.0) + 0.05).min(1.0),
            falloff: [0.1, 0.1],
        },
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
        hidden: false,
        filters: Vec::new(),
    })
}

pub fn vignette_style_from_code(code: u8) -> VignetteStyle {
    VignetteStyle::try_from(code).unwrap_or(VignetteStyle::HighlightPriority)
}

pub fn downsample_alpha(data: &[u8], w: u32, h: u32, max_edge: u32) -> (u32, u32, Vec<u8>) {
    if w == 0 || h == 0 || data.len() < (w as usize) * (h as usize) {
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

pub fn append_brush_stroke(
    group: &mut MaskGroup,
    points_xy: &[f32],
    radius: f32,
    feather: f32,
    erase: bool,
) {
    append_brush_stroke_to_component(group, None, points_xy, radius, feather, erase);
}

pub fn append_brush_stroke_to_component(
    group: &mut MaskGroup,
    comp_index: Option<usize>,
    points_xy: &[f32],
    radius: f32,
    feather: f32,
    erase: bool,
) {
    let mut pts = Vec::with_capacity(points_xy.len() / 2);
    for chunk in points_xy.chunks_exact(2) {
        pts.push([chunk[0].clamp(0.0, 1.0), chunk[1].clamp(0.0, 1.0)]);
    }
    if pts.is_empty() {
        return;
    }
    let stroke = BrushStroke {
        points: Arc::from(pts),
        radius: radius.clamp(0.005, 0.25),
        feather: feather.clamp(0.0, 1.0),
        flow: 1.0,
        density: 1.0,
        erase,
        auto_mask: false,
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
            strokes.push(stroke);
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
    let shape = match kind {
        "linear" => MaskShape::Linear {
            from: [x0.clamp(0.0, 1.0), y0.clamp(0.0, 1.0)],
            to: [x1.clamp(0.0, 1.0), y1.clamp(0.0, 1.0)],
        },
        "radial" => MaskShape::Radial {
            center: [x0.clamp(0.0, 1.0), y0.clamp(0.0, 1.0)],
            radii: [
                (x1 - x0).abs().max(0.05).clamp(0.02, 0.9),
                (y1 - y0).abs().max(0.05).clamp(0.02, 0.9),
            ],
            angle: 0.0,
            feather: feather.clamp(0.0, 1.0),
        },
        "brush" => MaskShape::Brush {
            strokes: Vec::new(),
        },
        "luminance" => MaskShape::LuminanceRange {
            low: x0.clamp(0.0, 1.0),
            high: x1.clamp(0.0, 1.0).max(x0.clamp(0.0, 1.0) + 0.05).min(1.0),
            falloff: [0.1, 0.1],
        },
        _ => {
            let _ = radius;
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
) {
    if let Some(comp) = group.components.get_mut(comp_index) {
        match &mut comp.shape {
            MaskShape::Linear { from, to } => {
                *from = [x0.clamp(0.0, 1.0), y0.clamp(0.0, 1.0)];
                *to = [x1.clamp(0.0, 1.0), y1.clamp(0.0, 1.0)];
            }
            MaskShape::Radial {
                center,
                radii,
                feather: f,
                ..
            } => {
                let cx = x0.clamp(0.0, 1.0);
                let cy = y0.clamp(0.0, 1.0);
                *center = [cx, cy];
                *radii = [
                    (x1 - cx).abs().clamp(0.02, 0.9),
                    (y1 - cy).abs().clamp(0.02, 0.9),
                ];
                *f = feather.clamp(0.0, 1.0);
            }
            MaskShape::LuminanceRange { low, high, .. } => {
                let l = x0.clamp(0.0, 0.95);
                let h = x1.clamp(l + 0.05, 1.0);
                *low = l;
                *high = h;
            }
            _ => {}
        }
    }
}

/// Rasterizes the full composited alpha preview (0..255) for a `MaskGroup` across all
/// components (AI Bitmap, Brush strokes, Linear & Radial gradients) with Add/Subtract/Intersect.
pub fn rasterize_group_preview(
    group: &MaskGroup,
    crop: [f32; 4],
    w: u32,
    h: u32,
) -> (u32, u32, Vec<u8>) {
    if group.components.is_empty() {
        return (0, 0, Vec::new());
    }
    let cl = crop[0].clamp(0.0, 0.99);
    let ct = crop[1].clamp(0.0, 0.99);
    let cr = crop[2].clamp(cl + 0.01, 1.0);
    let cb = crop[3].clamp(ct + 0.01, 1.0);
    let cw = cr - cl;
    let ch = cb - ct;

    let n = (w as usize) * (h as usize);
    let mut acc = vec![0.0f32; n];

    for (ci, comp) in group.components.iter().enumerate() {
        let mut layer = vec![0.0f32; n];
        match &comp.shape {
            MaskShape::Bitmap(bm) => {
                if let Ok(bmp) = rawmakase_model::storage::mask_assets::resolve_coverage(&bm.id) {
                    let bw = bmp.width.max(1);
                    let bh = bmp.height.max(1);
                    for y in 0..h {
                        let ny = ct + ((y as f32 + 0.5) / h as f32) * ch;
                        let sy = ((ny * bh as f32) as u32).min(bh - 1);
                        for x in 0..w {
                            let nx = cl + ((x as f32 + 0.5) / w as f32) * cw;
                            let sx = ((nx * bw as f32) as u32).min(bw - 1);
                            layer[(y * w + x) as usize] =
                                bmp.data[(sy * bw + sx) as usize] as f32 / 255.0;
                        }
                    }
                }
            }
            MaskShape::Linear { from, to } => {
                let dx = to[0] - from[0];
                let dy = to[1] - from[1];
                let len2 = (dx * dx + dy * dy).max(1e-5);
                for y in 0..h {
                    let ny = ct + ((y as f32 + 0.5) / h as f32) * ch;
                    for x in 0..w {
                        let nx = cl + ((x as f32 + 0.5) / w as f32) * cw;
                        let t = (((nx - from[0]) * dx + (ny - from[1]) * dy) / len2).clamp(0.0, 1.0);
                        let smooth = 1.0 - (t * t * (3.0 - 2.0 * t));
                        layer[(y * w + x) as usize] = smooth;
                    }
                }
            }
            MaskShape::Radial {
                center,
                radii,
                feather,
                ..
            } => {
                let rx = radii[0].max(0.01);
                let ry = radii[1].max(0.01);
                let inner = (1.0 - feather.clamp(0.0, 0.99)).max(0.01);
                for y in 0..h {
                    let ny = ct + ((y as f32 + 0.5) / h as f32) * ch;
                    let dy = (ny - center[1]) / ry;
                    for x in 0..w {
                        let nx = cl + ((x as f32 + 0.5) / w as f32) * cw;
                        let dx = (nx - center[0]) / rx;
                        let d = (dx * dx + dy * dy).sqrt();
                        let v = if d <= inner {
                            1.0
                        } else if d >= 1.0 {
                            0.0
                        } else {
                            let t = (d - inner) / (1.0 - inner);
                            1.0 - t * t * (3.0 - 2.0 * t)
                        };
                        layer[(y * w + x) as usize] = v;
                    }
                }
            }
            MaskShape::Brush { strokes } => {
                for stroke in strokes {
                    let r = stroke.radius.max(0.004);
                    let inner = r * (1.0 - stroke.feather.clamp(0.0, 0.95));
                    let pts = &stroke.points;
                    if pts.is_empty() {
                        continue;
                    }
                    let (mut min_x, mut min_y, mut max_x, mut max_y) = (1.0f32, 1.0f32, 0.0f32, 0.0f32);
                    for p in pts.iter() {
                        min_x = min_x.min(p[0] - r);
                        max_x = max_x.max(p[0] + r);
                        min_y = min_y.min(p[1] - r);
                        max_y = max_y.max(p[1] + r);
                    }
                    let x0 = ((((min_x - cl) / cw).max(0.0) * w as f32) as u32).min(w);
                    let x1 = (((((max_x - cl) / cw).min(1.0) * w as f32).ceil()) as u32).min(w);
                    let y0 = ((((min_y - ct) / ch).max(0.0) * h as f32) as u32).min(h);
                    let y1 = (((((max_y - ct) / ch).min(1.0) * h as f32).ceil()) as u32).min(h);
                    for y in y0..y1 {
                        let ny = ct + ((y as f32 + 0.5) / h as f32) * ch;
                        for x in x0..x1 {
                            let nx = cl + ((x as f32 + 0.5) / w as f32) * cw;
                            let mut min_d = f32::MAX;
                            if pts.len() == 1 {
                                min_d = (nx - pts[0][0]).hypot(ny - pts[0][1]);
                            } else {
                                for seg in pts.windows(2) {
                                    let ax = seg[0][0];
                                    let ay = seg[0][1];
                                    let bx = seg[1][0];
                                    let by = seg[1][1];
                                    let vx = bx - ax;
                                    let vy = by - ay;
                                    let l2 = vx * vx + vy * vy;
                                    let t = if l2 > 1e-8 {
                                        (((nx - ax) * vx + (ny - ay) * vy) / l2).clamp(0.0, 1.0)
                                    } else {
                                        0.0
                                    };
                                    let d = (nx - (ax + t * vx)).hypot(ny - (ay + t * vy));
                                    if d < min_d {
                                        min_d = d;
                                    }
                                }
                            }
                            if min_d < r {
                                let wgt = if min_d <= inner {
                                    1.0
                                } else {
                                    let t = (min_d - inner) / (r - inner).max(1e-5);
                                    1.0 - t * t * (3.0 - 2.0 * t)
                                };
                                let idx = (y * w + x) as usize;
                                if stroke.erase {
                                    layer[idx] = (layer[idx] - wgt).max(0.0);
                                } else {
                                    layer[idx] = layer[idx].max(wgt);
                                }
                            }
                        }
                    }
                }
            }
            MaskShape::LuminanceRange { .. } | MaskShape::ColorRange { .. } => {
                // Range masks depend on image pixels; show subtle uniform indicator
                for v in &mut layer {
                    *v = 0.5;
                }
            }
        }

        if comp.invert {
            for v in &mut layer {
                *v = 1.0 - *v;
            }
        }
        let op_scale = comp.opacity.clamp(0.0, 1.0);
        for i in 0..n {
            let v = layer[i] * op_scale;
            if ci == 0 {
                acc[i] = v;
            } else {
                match comp.op {
                    rawmakase_model::model::masks::MaskOp::Add => acc[i] = acc[i].max(v),
                    rawmakase_model::model::masks::MaskOp::Subtract => acc[i] = (acc[i] - v).max(0.0),
                    rawmakase_model::model::masks::MaskOp::Intersect => acc[i] = acc[i].min(v),
                }
            }
        }
    }

    if group.invert {
        for v in &mut acc {
            *v = 1.0 - *v;
        }
    }

    let bytes = acc
        .into_iter()
        .map(|v| (v.clamp(0.0, 1.0) * 255.0).round() as u8)
        .collect();
    (w, h, bytes)
}

pub fn update_mask_geometry(
    group: &mut MaskGroup,
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    feather: f32,
) {
    if let Some(comp) = group.components.first_mut() {
        match &mut comp.shape {
            MaskShape::Linear { from, to } => {
                *from = [x0.clamp(0.0, 1.0), y0.clamp(0.0, 1.0)];
                *to = [x1.clamp(0.0, 1.0), y1.clamp(0.0, 1.0)];
            }
            MaskShape::Radial {
                center,
                radii,
                feather: f,
                ..
            } => {
                let cx = x0.clamp(0.0, 1.0);
                let cy = y0.clamp(0.0, 1.0);
                *center = [cx, cy];
                *radii = [
                    (x1 - cx).abs().clamp(0.02, 0.9),
                    (y1 - cy).abs().clamp(0.02, 0.9),
                ];
                *f = feather.clamp(0.0, 1.0);
            }
            MaskShape::LuminanceRange { low, high, .. } => {
                let l = x0.clamp(0.0, 0.95);
                let h = x1.clamp(l + 0.05, 1.0);
                *low = l;
                *high = h;
            }
            _ => {}
        }
    }
}

/// Estimates a horizon straighten angle (degrees, -15..15) from an RGBA preview frame
/// using RAWmakase's own `upright::segments` line segment detector.
pub fn estimate_straighten_angle(rgba: &[u8], width: u32, height: u32) -> f32 {
    let w = width as usize;
    let h = height as usize;
    if w < 16 || h < 16 || rgba.len() < w * h * 4 {
        return 0.0;
    }
    let mut luma = Vec::with_capacity(w * h);
    for px in rgba[..(w * h * 4)].chunks_exact(4) {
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
        srgb_decode(r.clamp(0.0, 1.0)),
        srgb_decode(g.clamp(0.0, 1.0)),
        srgb_decode(b.clamp(0.0, 1.0)),
    ];
    let hsv = rgb_to_hsv(lin);
    PointColor::sampled(hsv)
}

/// Converts an sRGB color (0..1) to Oklab matching `rawmakase_engine::develop::masks::range::oklab`.
fn srgb_to_oklab(p: [f32; 3]) -> [f32; 3] {
    let l = p.map(|v| srgb_decode(v.clamp(0., 1.)));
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
        amount: amount.clamp(0.0, 1.0),
    });
    comp.op = parse_mask_op(op);
    comp
}

pub fn update_color_range_amount(group: &mut MaskGroup, comp_index: usize, amount: f32) {
    if let Some(comp) = group.components.get_mut(comp_index) {
        if let MaskShape::ColorRange { amount: a, .. } = &mut comp.shape {
            *a = amount.clamp(0.0, 1.0);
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
            let nl = low.clamp(0.0, 0.95);
            let nh = high.clamp(nl + 0.05, 1.0);
            *l = nl;
            *h = nh;
            *falloff = [falloff_low.clamp(0.0, 1.0), falloff_high.clamp(0.0, 1.0)];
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
}
