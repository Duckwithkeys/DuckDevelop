# DuckDevelop

A **Develop-only**, native **macOS SwiftUI + Liquid Glass** RAW photo editor built as a companion to [**DuckSort**](https://github.com/Duckwithkeys/DuckSort), powered by [**RAWmakase**](https://github.com/pch/rawmakase)'s Rust + Metal + ONNX engine (`vendor/rawmakase`) via UniFFI.

> **v0.2.6 — Multi-Core Rayon & Metal Shader Pipeline, Parallel Lock-Free Exports & $O(N)$ Large-Shoot Filmstrip!** Actively evolving — contributions, bug reports, and ideas are very welcome.
>
> **100% open source (MIT)** — huge thanks to the [RAWmakase](https://github.com/pch/rawmakase) team and contributors for the fast, cross-platform Rust/Metal developing engine that powers DuckDevelop.

---

## Release Notes

See [CHANGELOG.md](CHANGELOG.md) for the full version history (currently **v0.2.6**).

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

Grab the latest macOS release from [GitHub Releases](https://github.com/Duckwithkeys/DuckDevelop/releases) (**`DuckDevelop-v0.2.6.dmg`** — currently **v0.2.6**).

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

Requires **macOS 27.0+** (matching `Package.swift` Liquid Glass toolbar APIs), **Xcode** (with Metal & CoreML), and **Rust** (`rustup`).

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
| **DuckDevelop** | `0.2.6` | Reads & writes native RAWmakase `Recipe` JSON |
| **RAWmakase** | `0.14.0` (commit `f3baa37fb`) | Base `schema: 11` (newest supported: `19`) |
| **DuckSort** | `2.1.3` | Companion culling, XMP tagging & routed export |

Run `swift test` after any RAWmakase submodule update to verify `RawmakaseRecipeCompatibilityTests` still passes and the saved recipe envelope hasn't changed.

## License

MIT License. Built on [RAWmakase](https://github.com/pch/rawmakase) (MIT).
