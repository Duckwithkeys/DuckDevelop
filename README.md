# DuckDevelop

A **Develop-only**, native **macOS 27 SwiftUI + Liquid Glass** RAW photo editor built as a companion to [**DuckSort**](https://github.com/Duckwithkeys/DuckSort), powered by [**RAWmakase**](https://github.com/pch/rawmakase)'s Rust + Metal + ONNX engine (`vendor/rawmakase`) via UniFFI, plus macOS 27 native **Core AI** and **MLX** models.

![DuckDevelop darkroom workspace with Liquid Glass inspector, live RGB histogram, Auto Tone, and bottom filmstrip](docs/screenshots/duckdevelop-edits.webp)

> **v0.4.6 — Sidecar & Export Parity Hardening, Persistent AI Repairs, JXL EXIF/XMP Preservation, Hardened Auto-Updater & Zero Swift 6 Warnings!** Actively evolving — contributions, bug reports, and ideas are very welcome.
>
> **100% open source (MIT)** — huge thanks to the [RAWmakase](https://github.com/pch/rawmakase) team and contributors for the fast, cross-platform Rust/Metal developing engine that powers DuckDevelop.

---

## Release Notes

See [CHANGELOG.md](CHANGELOG.md) for the full version history (currently **v0.4.6**).

---

## Why DuckDevelop + DuckSort?

Most photo editors try to do everything in one heavy catalog app. DuckDevelop deliberately stays **Develop-only**:

- [**DuckSort**](https://github.com/Duckwithkeys/DuckSort) handles the library workflow: ultra-fast culling, flags, star ratings, on-device **People** face recognition, XMP keywording, and routed folder exports.
- **DuckDevelop** opens right when you want to edit. Press **`D`** (customizable) or click the **DuckDevelop** button in DuckSort to jump straight into developing the selected photo—no importing, no catalog database, no Library tab.

---

## How DuckDevelop Talks to DuckSort

DuckDevelop and DuckSort stay in sync automatically with zero manual importing or syncing:

### 1. Shared Non-Destructive Sidecars
Original RAW and JPEG files are **never modified**. Instead, both apps read and write lightweight sidecars right next to each photo:

| Sidecar | Purpose |
| --- | --- |
| `.duckdevelop` | Byte-for-byte RAWmakase develop recipe JSON (`exposure`, `wb`, `tone curve`, `HSL`, `masks`, `crop`, etc.). Empty sidecars are never written; sidecars are only deleted on explicit **Reset All Edits**. |
| `.duckdevelop-fx` | Non-destructive post-stage FX recipe (3D Depth Studio, Skin Smooth strokes, `.cube` 3D LUTs, AI Remove / Clone Stamp operations, JPEG/HEIF AI Denoise). Applied automatically on both live preview and DuckSort headless exports. |
| `.xmp` | Standard XMP sidecar for star ratings (`0–5`) and Pick/Reject flags (`P` / `X` / `U`). |

### 2. Live Bidirectional IPC (`DistributedNotificationCenter`)
When both apps are open, edits and navigation sync instantly over macOS distributed notifications:

- **DuckSort → DuckDevelop (`com.ducksort.duckdevelop.command`)** — Opens selected photos/folders or triggers a directory batch export directly inside the running DuckDevelop window without spawning duplicate instances.
- **DuckDevelop → DuckSort (`com.ducksort.duckdevelop.edited`)** — Updates DuckSort's edited indicator badge the moment a `.duckdevelop` recipe is saved or reset.
- **DuckDevelop → DuckSort (`com.ducksort.duckdevelop.xmpUpdated`)** — Syncs star ratings and Pick/Reject flags immediately when changed in DuckDevelop.
- **DuckDevelop → DuckSort (`com.ducksort.duckdevelop.reveal`)** — Pressing **`G`** / **`⇧⌘R`** (or clicking the **DuckSort** toolbar button) brings DuckSort forward and reveals the current photo.
- **DuckDevelop Export Worker → DuckDevelop UI (`com.duckdevelop.exportStatusChanged`)** — Streams live export progress and cancellation updates whenever DuckSort triggers a companion export.

### 3. CLI & Companion Exports
DuckSort can also launch DuckDevelop via CLI arguments:

- `--photo=<path>` / `--photos-file=<list.txt>` — Opens one photo or a list of photos straight into the editor.
- `--export-job=<manifest.json>` — Renders full-resolution developed copies (**JPEG**, **HEIF/HEIC**, **16-bit TIFF**, **JPEG XL** with ISO/IEC 18181-2 EXIF/XMP preservation) through the Metal GPU export pipeline with both `.duckdevelop` and `.duckdevelop-fx` applied. Automatically opens or surfaces a **live Liquid Glass export progress card** (or compact persistent banner when a photo is open) showing photo count, percentage, current filename, elapsed time, ETA, and a **Cancel** button (`SIGTERM`), while writing atomic progress to `~/Library/Application Support/DuckDevelop/active-export.json` and emitting per-photo NDJSON to `stdout` (set `DUCKDEVELOP_NO_AUTO_GUI=1` to keep runs strictly headless). Jobs are deduplicated by `(source, recipe, format, quality)` so a photo routed to multiple People folders is rendered **once** and fanned out atomically across `2–4` concurrent workers.

---

## How It Works

```text
┌──────────────────────────────────────────────────────────────────────┐
│  DuckDevelop (Native macOS 27 SwiftUI + Liquid Glass + @Observable)  │
│  • Single-pass Metal canvas (base + 1:1 zoom tile + GPU mask/clip)   │
│  • macOS 27 Core AI & MLX models (BiRefNet, SAM 2.1, Big-LaMa)       │
│  • O(N) filmstrip indexer, center-out thumbnails & fast XMP parser   │
└─────────────────────────────────┬────────────────────────────────────┘
                                  │ UniFFI (DuckDevelopFFI.xcframework)
┌─────────────────────────────────▼────────────────────────────────────┐
│  duckdevelop-ffi (Rust + Rayon multi-core bridge crate in rust/)     │
│  • Wraps editor state, unified history, masks, HDR/Pano DNG merges   │
│  • Parallel Rayon Depth Studio, Skin Retouch, Guided Filter & jixel  │
│  • Lock-free direct export & 1.5 GiB decoded RAW sensor cache        │
└─────────────────────────────────┬────────────────────────────────────┘
                                  │
┌─────────────────────────────────▼────────────────────────────────────┐
│  RAWmakase Engine (vendor/rawmakase submodule)                       │
│  • RAW decoding (incl. Fujifilm X-Trans), Metal GPU rendering        │
│  • ONNX Runtime / CoreML AI Denoise & AI Masking models              │
│  • Lensfun database lookup & 1:1 preview/export pipeline             │
└──────────────────────────────────────────────────────────────────────┘
```

### Under the Hood
- **Native macOS 27 UI, Zero `egui`** — Every control, floating Inspector dock, modal sheet, and toolbar pill is native SwiftUI + Liquid Glass backed by `@Observable` for fine-grained per-property updates, while heavy image processing stays in Rust + Metal.
- **Zero-CPU Metal Shaders & Texture Pooling** — Shadow/Highlight clipping overlays (`J`), Ruby/Green/White/B&W mask overlays (`r8Unorm` 1-byte/px textures), `.cube` 3D LUT sampling, and Before/After split compositing all run directly inside `MetalCanvasShader` with rotating 2-slot Metal texture pools and zero CPU readback.
- **Hardware-Aware Two-Tier AI Matting** — Automatically profiles Apple Silicon unified memory and Metal working set at runtime (`SubjectMattingProvider`):
  - **Pro High-Res Hair (2048² MLX):** `BiRefNet_HR-matting-fp16` on 32 GB+ Macs (steps down gracefully if memory is tight).
  - **Standard Hair & Subject (1024² Core AI):** `cutout-birefnet-float16.aimodel` (~3.5 GB peak GPU) for 8–24 GB Macs.
  - **Zero-Download Fallback:** Built-in Apple Vision foreground segmentation while offline or before first download.
  - All AI weights download on demand with pinned commit SHAs and SHA-256 verification to `~/Library/Application Support/DuckDevelop/Models/` and unload automatically after idle timeout so unified memory returns to RAW editing.
- **Fast Large-Shoot Opening** — `CatalogDirectoryIndexer` pairs `RAW + JPEG/HEIC/HIF` companions and detects sidecars in a single $O(N)$ pass, hydrating off-screen XMP metadata asynchronously while decoding filmstrip thumbnails center-out into a bounded `NSCache` (with automatic RAW embedded-preview fallback for 10-bit Fujifilm `.HIF` files).
- **Exact 1:1 Preview & Metal GPU Export Parity** — Both the interactive Metal canvas and final exports (including 40+ MP HEIF, JPEG XL, and `.duckdevelop-fx` renders via RAWmakase's banded Metal GPU export pipeline) run in memory without temp-TIFF disk round-trips.

---

## Features

### Color, Tone & Grading
- **White Balance** — `As Shot`, `Auto`, presets, gradient Temp/Tint tracks, and **WB Eyedropper (`W`)**.
- **Tone & Auto Enhance** — One-click **Auto Tone** in both the Inspector header and the Tone card (persists its active state across photo, `RAW`/`JPEG`, and tab switches), **HDR** toggle, Exposure, Contrast, Highlights, Shadows, Whites, and Blacks.
- **Presence, Curve, Refine & Levels** — Texture, Clarity, Dehaze, Vibrance, Saturation; interactive Point Tone Curve with live Luminance + RGB histogram backdrop, tonal zone readout, labeled preset picker, and Targeted Adjustment Tool (TAT); Refine Saturation + 4-band Parametric Tone; Levels (Black Point, Midtone, White Point).
- **Color Mixer & Color Grading** — 8-channel HSL / Color / B&W Gray Mix with TAT, **Point Color** eyedropper swatches, 3-Way + Global interactive Color Grading wheels with Blending/Balance, Camera Calibration, **`.cube` 3D LUTs** (direct GPU sampling in `MetalCanvasShader` with a zero-allocation cached parser + **Export Active Grade as `.cube` 3D LUT** in `17³` / `33³` / `65³`), and 28 built-in + XMP Presets & Camera Profiles.
- **Precision Darkroom Sliders** — Color-neutral silver tracks across every tab and sheet with **magnetic neutral detents** (bypassed while holding `Shift`), **click-to-type** exact numeric readouts, **Shift-drag** fine mode (0.2× sensitivity), double-click to reset, and non-destructive per-section on/off switches + `↺` section resets.

### Detail, Optics & Denoise
- **Sharpening & Noise Reduction** — Amount, Radius, Detail, Masking; Luminance & Color Noise Reduction.
- **AI Denoise & Non-Destructive AI Upscale** — RAW sensor AI Denoise, **NIND UTNet** JPEG/HEIF AI Denoise (CoreML accelerated), and non-destructive **2× AI Upscale (`spanx2_ch48`)** right in the Detail panel.
- **Optics & Effects** — Lens Corrections (with downloadable Lensfun DB), Distortion, Defringe (purple/green amount + thresholds), Vignetting, Transform, Post-Crop Vignette, and Film Grain.

### Hair-Preserving AI Masking & Local Adjustments
- **AI Masks** — **Subject** & **Background** (Core AI / MLX hair-preserving soft alpha matte + 4096px hair-crown refinement & Guided Filter edge snap), **Sky**, **Object Click-to-Select** (macOS 27 Core AI **SAM 2.1** with BiRefNet edge fusion), **Portrait Parts** (Hair, Face Skin, Body Skin, Clothes, Accessories), and **Depth Range** (live depth-band preview).
- **Manual & Range Masks** — Paint/Erase **Brush** (live cursor, `[`/`]` resize, `⌥` invert, Auto-Mask, Flow/Density), **Linear** & **Radial** gradients, **Color Range**, and **Luminance Range**.
- **Multi-Component Layer Tree** — Combine unlimited `+ Add` / `− Subtract` / `∩ Intersect` components per mask with grouped Light / Color / Detail local adjustments, **Per-Mask Point Tone Curves & 4-Way Color Grading**, Refine Edges (Expand/Contract, Feather, Guided Filter), and Ruby/Green/White/B&W GPU overlays (`O`).

### 3D Depth Studio
- Powered by on-demand **Depth Anything V2** + multi-core Rayon rendering (recomputed at full resolution on export and invalidated automatically on crop/rotate/geometry edits):
  - **Background Blur (Lens Blur)** with click-to-focus picker, focal range, and bokeh glow.
  - **3D Light (Relight)** with draggable sun pin and Warm Sun / Studio / Cool Moon presets.
  - **Atmospheric Fog** with Morning Mist / Soft Haze / Golden Hour presets and ground-hug falloff.

### Repair, Retouching, Crop & Merges
- **Clean Up & Clone** — macOS 27 Core AI **Big-LaMa** object/blemish removal (`Paint`/`Erase` + `⌥` invert) and aligned **Clone Stamp** (`⌥`-click source picker with live sampled brush preview), both persisted non-destructively in `.duckdevelop-fx` across photo switches and replayed identically on direct, batch, and DuckSort exports.
- **Skin Smooth** — Frequency-separated skin smoothing brush with Smoothness, Keep Pores, Show Area, and Compare toggles.
- **Crop & Perspective** — Locked aspect ratios, visual Straighten ruler + Auto Straighten, Rotate/Flip, **Guided Perspective Upright** (draw 2–4 vertical/horizontal guides), and 7 composition overlays.
- **HDR & Panorama Merges** — Merge bracketed RAWs to 32-bit linear HDR DNG (alignment + deghosting) or stitch RAW panoramas (Auto/Spherical/Cylindrical/Perspective).

### Workspace, Export & Updates
- **Connected Darkroom UI** — Seamless `#18181A` window chrome, floating right Inspector dock with integrated 6-tab bar (`Edits`, `Crop`, `Masks`, `Depth`, `Repair`, `History`), Solo Mode, Modified-Only filter, Copy/Paste adjustments, and a `1260×740` minimum window size so toolbar controls never collapse.
- **Histogram & Clipping HUD** — Live RGB/Luminance Histogram with labeled **Shadows** and **Highlights** GPU clipping reveal pills (`J`) and header-only EXIF readout.
- **Filmstrip & Companion Switching** — `58×58` Liquid Glass filmstrip with `RAW`/`JPEG` badges, star/flag/edited badges, filter menu, hide toggle (`F`), and a dedicated top-left `RAW | JPEG` Liquid Glass toolbar pill.
- **Multi-Format Metal GPU Export** — Redesigned Export sheet & Settings Export tab with live resolution/megapixel preview, **JPEG**, **HEIF (`.heic`)**, **16-bit TIFF**, and native Rust **JPEG XL (`.jxl`)** (wrapped in an ISO/IEC 18181-2 container preserving EXIF & XMP metadata), **Camera Raw HDR-to-SDR Rendition**, **2× / 4× SPAN Super Resolution**, and zero-download **Sky & Gradient Debanding**.
- **Built-In GitHub Releases Auto-Updater** — Check for updates from **DuckDevelop → Check for Updates…** or **Settings → Updates** with mandatory SHA-256 DMG digest verification, code-signature & bundle validation, and in-place install with automatic rollback.

---

## Keyboard Shortcuts

| Action | Shortcut |
| --- | --- |
| Open Photos or Folder / Open Folder | `⌘O` / `⇧⌘O` |
| Save Recipe / Export | `⌘S` / `⇧⌘E` |
| Undo / Redo | `⌘Z` / `⇧⌘Z` |
| Copy / Paste Adjustments | `⇧⌘C` / `⇧⌘V` |
| Switch Inspector Tabs (`Edits` → `History`) | `⌘1` – `⌘6` |
| Show / Hide Inspector | `⌥⌘I` |
| Show / Hide Filmstrip | `F` (or `⇧⌘F`) |
| Toggle Shadow & Highlight Clipping | `J` (or `⌥⌘J`) |
| Cycle Before / After | `\` |
| White Balance Eyedropper | `W` |
| Toggle Mask Overlay (Masks tab) | `O` |
| Shrink / Grow Active Brush | `[` / `]` |
| Pan While Zoomed (Any Tab) | Hold `Space` + Drag |
| Zoom In / Out / Fit | `⌘+` / `⌘-` / `⌘0` (or Scroll / Pinch) |
| Pick / Reject / Clear Flag | `P` / `X` / `U` |
| Star Rating | `0` – `5` |
| Previous / Next Photo | `←` / `→` |
| Reveal in DuckSort | `G` (or `⇧⌘R`) |
| Settings | `⌘,` |

---

## Download

Grab the latest macOS release from [GitHub Releases](https://github.com/Duckwithkeys/DuckDevelop/releases) (**`DuckDevelop-v0.4.6.dmg`** — currently **v0.4.6**).

- Companion app: [**DuckSort**](https://github.com/Duckwithkeys/DuckSort/releases)

---

## Repository Layout

- `vendor/rawmakase/` — git submodule tracking [`pch/rawmakase`](https://github.com/pch/rawmakase) (MIT License)
- `rust/` — `duckdevelop-ffi` UniFFI bridge crate wrapping `rawmakase-core`, `rawmakase-engine`, Rayon FX engines, merges, and `jixel` JXL encoding
- `Sources/DuckDevelopApp/` — native macOS 27 SwiftUI + Liquid Glass application, Metal shaders, Core AI / MLX matting, and headless export runner
- `Sources/DuckDevelopCore/` — shared core math, catalog indexer, fast XMP parser, and `.duckdevelop-fx` sidecar models
- `Sources/DuckDevelopBinding/` — generated Swift UniFFI bindings
- `Tests/DuckDevelopTests/` — Swift Testing suite covering recipe compatibility, Metal shaders, matting, catalog indexing, and parallel exports
- `scripts/build.sh` — builds the Rust UniFFI library (`-C target-cpu=apple-m1`), generates Swift bindings, and packages `build/DuckDevelopFFI.xcframework`
- `docs/ARCHITECTURE.md` — architecture notes and milestones

## Building from Source

Requires **macOS 27.0+** (for Liquid Glass and Core AI APIs), **Xcode** (with Metal & Core AI SDK), and **Rust** (`rustup`).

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
| **DuckDevelop** | `0.4.6` | Reads & writes native RAWmakase `Recipe` JSON + `.duckdevelop-fx` |
| **RAWmakase** | `0.15.0` (tag `v0.15.0` / `b77a5e37b`) | Base `schema: 11` (newest supported: `19+`) |
| **DuckSort** | `2.4.2` | Companion culling, XMP tagging, live IPC & routed companion export |

Run `swift test` after any RAWmakase submodule update to verify `RawmakaseRecipeCompatibilityTests` still passes and the saved recipe envelope hasn't changed.

## License

MIT License. Built on [RAWmakase](https://github.com/pch/rawmakase) (MIT).
