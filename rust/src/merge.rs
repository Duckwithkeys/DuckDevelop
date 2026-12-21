//! Photo Merge UniFFI wrappers: Merge to HDR (`rawmakase-hdr-merge`) and
//! Merge to Panorama (`rawmakase-pano`), outputting linear floating-point DNGs.

use crate::editor::{EditorError, Kind, Result};
use rawmakase_cancel::Cancel;
use rawmakase_hdr_merge::{
    Deghost, Destination, Extras, FrameInput, MergeOptions, Stage as HdrStage, merge, write_dng,
};
use rawmakase_model::camera_data::Demosaic;
use rawmakase_pano::{Options as PanoOptions, Projection, Stage as SolveStage, StitchOptions, StitchStage, stitch};
use std::path::{Path, PathBuf};

#[uniffi::export(callback_interface)]
pub trait MergeProgressSink: Send + Sync {
    fn progress(&self, stage: String, fraction: f32);
}

fn format_hdr_stage(stage: HdrStage) -> String {
    match stage {
        HdrStage::Check => "Checking exposure bracket…".into(),
        HdrStage::Decode(n) => format!("Decoding frame {}…", n + 1),
        HdrStage::Align(n) => format!("Aligning frame {}…", n + 1),
        HdrStage::Measure(n) => format!("Measuring exposure {}…", n + 1),
        HdrStage::Deghost(n) => format!("Deghosting frame {}…", n + 1),
        HdrStage::Merge(n) => format!("Merging frame {}…", n + 1),
        HdrStage::Encode => "Encoding linear HDR DNG…".into(),
    }
}

fn format_pano_stage(stage: StitchStage) -> (String, f32) {
    match stage {
        StitchStage::Solve(SolveStage::Decode(n)) => (format!("Analyzing frame {}…", n + 1), 0.15),
        StitchStage::Solve(SolveStage::Match) => ("Matching features…".into(), 0.35),
        StitchStage::Solve(SolveStage::Solve) => ("Solving camera alignment…".into(), 0.5),
        StitchStage::Decode(n) => (format!("Decoding place {}…", n + 1), 0.6),
        StitchStage::Render(f) => (format!("Rendering panorama ({}%)…", (f * 100.0).round() as u32), 0.65 + f * 0.3),
        StitchStage::Write => ("Writing linear Panorama DNG…".into(), 0.96),
    }
}

pub(crate) fn parse_deghost(code: u8) -> Deghost {
    match code {
        1 => Deghost::Low,
        2 => Deghost::Medium,
        3 => Deghost::High,
        _ => Deghost::None,
    }
}

pub(crate) fn parse_projection(code: u8) -> Option<Projection> {
    match code {
        1 => Some(Projection::Spherical),
        2 => Some(Projection::Cylindrical),
        3 => Some(Projection::Perspective),
        _ => None, // Auto
    }
}

/// Merges 2+ bracketed RAW photos into a linear floating-point DNG beside the sources.
#[uniffi::export]
pub fn merge_hdr_dng(
    paths: Vec<String>,
    output_folder: String,
    stem: String,
    align: bool,
    deghost: u8,
    progress: Option<Box<dyn MergeProgressSink>>,
) -> Result<String> {
    if paths.len() < 2 {
        return Err(EditorError::Library {
            kind: Kind::Invalid,
            message: "Select at least 2 bracketed RAW photos to merge to HDR.".into(),
        });
    }
    let mut inputs = Vec::with_capacity(paths.len());
    for p in &paths {
        inputs.push(
            FrameInput::read(Path::new(p)).map_err(|e| EditorError::Library {
                kind: Kind::Other,
                message: e.to_string(),
            })?,
        );
    }
    let opts = MergeOptions {
        demosaic: Demosaic::default(),
        align,
        deghost: parse_deghost(deghost),
        software: "DuckDevelop 0.1".into(),
    };
    let merged = merge(
        &inputs,
        &opts,
        &|stage, frac| {
            if let Some(sink) = &progress {
                sink.progress(format_hdr_stage(stage), frac.clamp(0.0, 1.0));
            }
        },
        Cancel::NEVER,
    )
    .map_err(|e| EditorError::Library {
        kind: Kind::Other,
        message: e.to_string(),
    })?;
    if let Some(sink) = &progress {
        sink.progress("Writing HDR DNG…".into(), 0.98);
    }
    let dest = Destination::Beside {
        folder: PathBuf::from(output_folder),
        stem,
    };
    let out = write_dng(&merged, &Extras::default(), &dest, Cancel::NEVER).map_err(|e| {
        EditorError::Library {
            kind: Kind::Other,
            message: e.to_string(),
        }
    })?;
    Ok(out.to_string_lossy().into_owned())
}

/// Stitches 2+ overlapping RAW photos into a linear floating-point panorama DNG.
#[uniffi::export]
pub fn merge_panorama_dng(
    paths: Vec<String>,
    output_path: String,
    projection: u8,
    hdr: bool,
    progress: Option<Box<dyn MergeProgressSink>>,
) -> Result<String> {
    if paths.len() < 2 {
        return Err(EditorError::Library {
            kind: Kind::Invalid,
            message: "Select at least 2 overlapping RAW photos to stitch a panorama.".into(),
        });
    }
    let input_paths: Vec<PathBuf> = paths.iter().map(PathBuf::from).collect();
    let scratch = std::env::temp_dir().join("duckdevelop-pano-scratch");
    let _ = std::fs::create_dir_all(&scratch);
    let opts = StitchOptions {
        solve: PanoOptions {
            demosaic: Demosaic::default(),
            projection: parse_projection(projection),
            hdr,
        },
        software: "DuckDevelop 0.1".into(),
        scratch,
        gpu: Some(rawmakase_engine::develop::gpu::Options::default()),
    };
    let stitched = stitch(
        &input_paths,
        &opts,
        &|stage| {
            if let Some(sink) = &progress {
                let (label, frac) = format_pano_stage(stage);
                sink.progress(label, frac);
            }
        },
        Cancel::NEVER,
    )
    .map_err(|e| EditorError::Library {
        kind: Kind::Other,
        message: e.to_string(),
    })?;
    let dng = stitched
        .dng
        .with(&Extras::default())
        .map_err(|e| EditorError::Library {
            kind: Kind::Other,
            message: e.to_string(),
        })?;
    let out = PathBuf::from(output_path);
    let mut file = std::fs::File::create(&out).map_err(|e| EditorError::Library {
        kind: Kind::Other,
        message: e.to_string(),
    })?;
    dng.write_to(&mut file).map_err(|e| EditorError::Library {
        kind: Kind::Other,
        message: e.to_string(),
    })?;
    Ok(out.to_string_lossy().into_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_deghost_maps_all_levels() {
        assert_eq!(parse_deghost(0), Deghost::None);
        assert_eq!(parse_deghost(1), Deghost::Low);
        assert_eq!(parse_deghost(2), Deghost::Medium);
        assert_eq!(parse_deghost(3), Deghost::High);
        assert_eq!(parse_deghost(99), Deghost::None);
    }

    #[test]
    fn parse_projection_maps_auto_and_explicit_modes() {
        assert_eq!(parse_projection(0), None);
        assert_eq!(parse_projection(1), Some(Projection::Spherical));
        assert_eq!(parse_projection(2), Some(Projection::Cylindrical));
        assert_eq!(parse_projection(3), Some(Projection::Perspective));
    }

    #[test]
    fn merge_hdr_and_pano_reject_fewer_than_two_inputs() {
        assert!(merge_hdr_dng(vec!["only-one.RAF".into()], "/tmp".into(), "out".into(), true, 0, None).is_err());
        assert!(merge_panorama_dng(vec!["only-one.RAF".into()], "/tmp/out.dng".into(), 0, false, None).is_err());
    }
}
