# DuckDevelop

A **Develop-only**, native **macOS SwiftUI + Liquid Glass** RAW photo editor built as a companion to [**DuckSort**](https://github.com/Duckwithkeys/DuckSort), powered by [**RAWmakase**](https://github.com/pch/rawmakase)'s Rust + Metal + ONNX engine (`vendor/rawmakase`) via UniFFI.

> **v0.1.4 — Locked Crop Ratios & Polished Dock Icon!** Actively evolving — contributions, bug reports, and ideas are very welcome.
>
> **100% open source (MIT)** — huge thanks to the [RAWmakase](https://github.com/pch/rawmakase) team and contributors for the fast, cross-platform Rust/Metal developing engine that powers DuckDevelop.

---

## What's New in v0.1.4

- **Rigidly Locked Crop Aspect Ratios** — selecting a fixed ratio (e.g. `3:2`, `16:9`, `1:1`, `4:5`) now locks every corner and edge drag strictly to that ratio and snaps the crop box immediately when switching ratios.
- **Verified Native Dock Icon Packaging** — verified `Assets.car` + `AppIcon.icns` compilation via `actool --output-partial-info-plist` so the DuckDevelop Dock icon matches exact macOS squircle sizing and switches **Light, Dark, Clear, and Tinted** themes natively.

### Earlier in v0.1.3

- **Unified Companion App Icon & Native macOS Theme Switching** — updated DuckDevelop icon using the exact DuckSort duck silhouette with the color wheel dial on a vibrant yellow→orange gradient, compiled into a multi-appearance `Assets.car` (`CFBundleIconName = AppIcon`) so macOS switches **Light, Dark, Clear Light, Clear Dark, and Tinted** icons natively in the Dock, Finder, and Spotlight.

### Earlier in v0.1.2

- **On-Demand AI Super Resolution (2× / 4×)** — Real-ESRGAN General x4v3 Core ML model downloaded on demand in the Export sheet, with tiled low-memory rendering, live tile progress, and output megapixel readout.
- **Native Edge-Preserving Debanding** — zero-download bilateral smoothing + 4×4 Bayer ordered dithering (`Off / Low / Medium / High`) in the Export sheet.
- **Dedicated Repair Tab (AI Object Removal + Clone Stamp)** — on-demand LaMa Core ML inpainting (`800×800`) and Photoshop/Photomator-style aligned Clone Stamp (`⌥`-click source picker, live sampled brush preview, ultra-fine brush sizing, instant undo, and full-res export replay).
- **Oversized (>150 MP) Photo Support** — automatically opens massive 4× Super-Resolution exports and stitched panoramas via a cached high-res Metal preview proxy while keeping the original file untouched.
- **RAWmakase ↔ DuckDevelop Recipe Compatibility Test** — pinned strict round-trip test verifying byte-for-byte parity between `.duckdevelop` sidecars and RAWmakase `0.14.0` (`schema: 11`) recipes.
- **UI & Ergonomics Polish** — fixed full-screen toolbar visibility, native AppKit non-movable zoom slider (no more window dragging), mouse-wheel zoom, centered startup welcome screen, and smooth 60 fps slider edits after AI Heal.

### Earlier in v0.1.1

- **Calm Liquid Glass Toolbar** — redesigned top toolbar with vertically centered `RAW`/`JPEG` source toggle, unified traffic-light alignment, and drag blocking under interactive controls.
- **One-Click Auto Enhance** — toolbar Auto Enhance button that opens the Edits inspector when closed, highlights in yellow when applied, and persists that indicator per photo as you navigate.
- **Smarter Zoom & Pan** — smooth `.magnify` trackpad zoom, persistent gesture layer without jiggle, and a properly clipped canvas so zoomed photos never overlap the toolbar.
- **Cleaner Sidecars** — never writes empty `.duckdevelop` sidecar files and automatically prunes unedited sidecars on open.

---

## Why DuckDevelop + DuckSort?

Most photo editors try to do everything in one heavy catalog app. DuckDevelop deliberately stays **Develop-only**:

- [**DuckSort**](https://github.com/Duckwithkeys/DuckSort) handles the library workflow: ultra-fast culling, flags, star ratings, on-device **People** face recognition, XMP keywording, and routed folder exports.
- **DuckDevelop** opens right when you want to edit. Press **`D`** (customizable) or click the **DuckDevelop** button in DuckSort to jump straight into developing the selected photo—no importing, no catalog database, no Library tab.

---

## How It Works

```text
┌────────────────────────────────────────────────────────────────┐
│  DuckDevelop (Native macOS SwiftUI + Liquid Glass UI)          │
│  • Metal preview canvas, zoom/pan, Before/After & filmstrip    │
│  • Scopes (Waveform & RGB Histogram), Curve & Mask overlays    │
│  • Flags/stars & non-destructive .duckdevelop / .xmp sidecars  │
└───────────────────────────────┬────────────────────────────────┘
                                │ UniFFI (DuckDevelopFFI.xcframework)
┌───────────────────────────────▼────────────────────────────────┐
│  duckdevelop-ffi (Rust bridge crate in rust/)                  │
│  • Wraps editor state, history, masks, merges & AI/extensions  │
└───────────────────────────────┬────────────────────────────────┘
                                │
┌───────────────────────────────▼────────────────────────────────┐
│  RAWmakase Engine (vendor/rawmakase submodule)                 │
│  • RAW decoding (incl. Fujifilm X-Trans), Metal GPU rendering  │
│  • ONNX Runtime / CoreML AI Denoise & AI Masking models        │
│  • Lensfun database lookup & 1:1 preview/export pipeline       │
└────────────────────────────────────────────────────────────────┘
```

1. **Zero `egui`, Native macOS UI** — all controls, inspectors, sheets, and toolbars are native SwiftUI + Liquid Glass, while heavy image processing stays in Rust + Metal.
2. **Exact 1:1 Preview & Export Parity** — both the interactive canvas and final exports run through the exact same `rawmakase` Metal pipeline.
3. **Non-Destructive Sidecars** — original RAW and JPEG files are never modified. Edits are saved alongside each photo as `.duckdevelop` sidecars (empty sidecars are never written and unedited ones are auto-pruned on open), while flags and star ratings sync via `.xmp`.
4. **Dynamic Companion Pairing** — paired `RAW + JPEG` / `RAW + HIF` / `RAW + HEIC` shots open as a single item, defaulting to the RAW master. The source switcher badge only appears when a pair exists.
5. **Headless Companion Exports** — DuckSort can invoke DuckDevelop with `--export-job=<manifest.json>` so Export Rules automatically render developed copies (JPEG, 16-bit TIFF, PNG, JPEG XL) into a mirrored `<Folder> Edited/` tree with embedded XMP metadata.
6. **Clean Upstream Engine Updates** — `vendor/rawmakase` stays a git submodule, making it easy to pull new camera support and engine improvements from upstream.

---

## Features

- **Color & Tone** — White Balance (`As Shot`, `Auto`, presets, manual Temp/Tint, **WB Eyedropper**), Auto Enhance, Auto Tone, HDR, Exposure/Contrast/Highlights/Shadows/Whites/Blacks, Presence (Texture/Clarity/Dehaze/Vibrance/Saturation), Tone Curve (Parametric + Point Curve), Refine, Levels, 8-Channel Color Mixer (HSL), 3-Way Color Grading wheels, Calibration, `.cube` LUTs, and 28 built-in + XMP Presets & Camera Profiles.
- **Detail & Optics** — Sharpening (Amount, Radius, Detail, Masking), Luminance/Color Noise Reduction, GPU-accelerated **AI Denoise**, Lens Corrections (with downloadable Lensfun DB), Distortion, Defringe, Vignetting, Transform, and Film Grain/Effects.
- **Crop & Retouching** — Uncropped interactive Crop & Straighten with aspect presets, rotate/flip, Rule of Thirds, Golden Spiral, Golden Ratio, Diagonal, Triangle, Center, and Grid overlays; Healing, Cloning, and Red-Eye removal.
- **Multi-Component Masking** — Layer multiple masks with `+ Add` / `− Subtract` / `∩ Intersect` components using Brush (live cursor), Linear & Radial gradients, Color & Luminance ranges, and on-demand **AI Subject / Background / Sky** ONNX models.
- **Workspace & Inspection** — Live **Waveform & RGB Histogram** HUD, Before/After (full toggle & draggable split divider), full undo/redo History panel, HDR & Panorama merge sheets, and native filmstrip navigation.

---

## Download

Grab the latest macOS release from [GitHub Releases](https://github.com/Duckwithkeys/DuckDevelop/releases) (**`DuckDevelop-v0.1.4.dmg`** — currently **v0.1.4**).

- Companion app: [**DuckSort**](https://github.com/Duckwithkeys/DuckSort/releases)

---

## Repository Layout

- `vendor/rawmakase/` — git submodule tracking [`pch/rawmakase`](https://github.com/pch/rawmakase) (MIT License)
- `rust/` — `duckdevelop-ffi` UniFFI bridge crate wrapping `rawmakase-core`, `rawmakase-engine`, and AI/Lensfun helpers
- `Sources/DuckDevelopApp/` — native macOS SwiftUI + Liquid Glass application
- `Sources/DuckDevelopCore/` — shared core math/helpers
- `Sources/DuckDevelopBinding/` — generated Swift UniFFI bindings
- `scripts/build.sh` — builds the Rust UniFFI library, generates Swift bindings, and packages `build/DuckDevelopFFI.xcframework`
- `docs/ARCHITECTURE.md` — architecture notes and milestones

## Building from Source

Requires **macOS 15+**, **Xcode** (with Metal & CoreML), and **Rust** (`rustup`).

```sh
git clone --recursive https://github.com/Duckwithkeys/DuckDevelop.git
cd DuckDevelop
./scripts/build.sh
swift build -c release
```

## Updating Upstream RAWmakase

```sh
git submodule update --remote vendor/rawmakase
```

## Recipe Compatibility (RAWmakase ↔ DuckDevelop)

DuckDevelop `.duckdevelop` sidecar files use RAWmakase's exact native `saved_format` JSON envelope (`{"schema": <u32>, "pipeline": <u32>, "recipe": { ... }}`), so a `.duckdevelop` file and a RAWmakase recipe file are **byte-for-byte identical**.

Verified working versions:

| Component | Verified Version | Notes |
| --- | --- | --- |
| **DuckDevelop** | `0.1.4` | Reads & writes native RAWmakase `Recipe` JSON |
| **RAWmakase** | `0.14.0` (commit `f3baa37fb`) | Base `schema: 11` (newest supported: `19`) |
| **DuckSort** | `2.1.3` | Companion culling, XMP tagging & routed export |

Run `swift test` after any RAWmakase submodule update to verify `RawmakaseRecipeCompatibilityTests` still passes and the saved recipe envelope hasn't changed.

## License

MIT License. Built on [RAWmakase](https://github.com/pch/rawmakase) (MIT).
