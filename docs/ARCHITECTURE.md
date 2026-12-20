# DuckDevelop Architecture & Milestones

DuckDevelop is a **Develop-only** macOS SwiftUI app backed by RAWmakase's Rust engine (`vendor/rawmakase`) via UniFFI, designed to launch directly from DuckSort (or standalone on any photo).

## Core Principles

1. **Zero `egui`, 100% Native SwiftUI + Liquid Glass** — all UI is native macOS SwiftUI; all RAW decoding, Metal GPU rendering, AI inference, and export run in Rust (`vendor/rawmakase`).
2. **Non-Destructive Sidecars** — originals are never modified; recipes save as JSON/XMP sidecars alongside the photo and stay paired in DuckSort.
3. **RAW + JPEG Single-Photo Workflow** — paired RAW + JPEG photos open as one editable item (defaulting to the RAW master, with a RAW/JPEG source toggle).
4. **Clean Upstream Updates** — `vendor/rawmakase` stays an unmodified git submodule so upstream RAWmakase camera/engine updates pull cleanly.

---

## Milestones

### Milestone 1 — Core Develop Shell, Auto, Presets, Profiles & DuckSort Handoff
- `duckdevelop-ffi` Rust crate bridging `rawmakase-core` via UniFFI (`RawmakaseFFI.xcframework` for `aarch64-apple-darwin`).
- Single-window SwiftUI + Liquid Glass Develop UI:
  - Live Metal-rendered canvas with smooth zoom/pan, Before/After compare, and RAW / JPEG source toggle.
  - **Live Waveform & RGB Histogram** computed from the rendered frame.
  - **Flags & Stars** bar synced with `.xmp` sidecars.
  - **White Balance** (`As Shot`, `Auto`, manual Temp/Tint, and **WB Eyedropper**).
  - **Auto Tone**, Basic sliders (Exposure, Contrast, Highlights, Shadows, Whites, Blacks, Texture, Clarity, Dehaze, Vibrance, Saturation).
  - **Tone Curve** (Parametric + Point Curve).
  - **Presets** (all 28 built-in + XMP presets) & **Camera Profiles** (including Fuji-ish looks & DCP/XMP).
  - **History** panel + Undo/Redo (`⌘Z` / `⇧⌘Z`) + Export (JPEG, 16-bit TIFF, PNG, JPEG XL, HDR).
- **"Open in DuckDevelop"** handoff button / shortcut in DuckSort.

### Milestone 2 — Pro Color, Detail, AI Denoise & Optics
- **Color Mixer (HSL)** (8-band Hue / Saturation / Luminance).
- **3-Way Color Grading** wheels + Blending / Balance.
- **Detail**: Sharpening (Amount, Radius, Detail, Masking), Luminance/Color Denoise, and **AI Denoise** (Apple Silicon GPU).
- **Lens Corrections, Transform, Grain, Vignette, Calibration, and `.cube` LUTs**.

### Milestone 3 — Crop, Overlays & Retouching
- Interactive **Crop & Straighten** canvas with aspect presets, rotate/flip, and all composition overlays (Rule of Thirds, Golden Ratio, Golden Spiral, Diagonal, Triangle, Grid).
- **Healing**, **Cloning** (with auto-source & manual source picker), and **Red-Eye** removal.

### Milestone 4 — Masking & Downloaded AI Models
- **AI Subject, Sky, and Background Masks** using RAWmakase's downloadable ONNX models (`extensions/ai-masks` + `rawmakase-inference`).
- **Brush, Linear Gradient, Radial Gradient, Color Range, and Luminance Range** masks with local adjustments and Add/Subtract/Intersect composition.
