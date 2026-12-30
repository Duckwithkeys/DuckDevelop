# Changelog

All notable changes to **DuckDevelop** are documented in this file.

## [0.4.3] — 2026-12-29

- **Live DuckSort Export Progress UI & NDJSON Sync** — whenever DuckSort runs an export via `--export-job`, DuckDevelop automatically opens (or surfaces) and displays a live Liquid Glass progress card on the starting screen (plus a compact persistent banner when a photo is open) with progress bar, photo count/percentage, current filename, live elapsed time & ETA, and a **Cancel** button (`SIGTERM`). Writes atomic status to `~/Library/Application Support/DuckDevelop/active-export.json` with stale-PID cleanup, posts `com.duckdevelop.exportStatusChanged`, and flushes per-photo NDJSON progress events to `stdout` while keeping `stderr` strictly for errors.
- **Fixed Blank Black Filmstrip Thumbnails on Fujifilm 10-bit `.HIF` + `.RAF` Shoots** — added `FilmstripThumbnailLoader` to detect visually blank/all-zero embedded thumbnails returned by macOS ImageIO for 10-bit `.HIF` files and automatically fall back to the paired RAW's fast embedded JPEG preview (~20 ms) or primary-image decode for standalone `.HIF`/`.HEIC` files.

## [0.4.2] — 2026-12-29

- **70× Faster Extended Sliders & Instant Copy/Paste Adjustments** — cached decoded camera-profile recipes in memory with a bit-exact fast-encode path (preserving 100% byte-for-byte `.duckdevelop` RAWmakase parity) and batched Paste Adjustments into a single edit transaction (129 ms → 0.02 ms), eliminating 170 KB profile JSON round-trips on every HSL, Color Grading, Tone Curve, Lens, and Mask slider tick.
- **120× Faster Radial Mask Overlays & Smoother Mask Refinement** — batched all Radial and Linear Gradient overlay points into a single `ViewMapping` pass (30.6 ms/frame → 0.25 ms/frame), capped smart-mask proxy renders at 2048px with zero-transpose parallel Guided Filter (6.7× faster) and cache-blocked morphology (13× faster), cached Subject/Sky AI sessions, and removed main-thread Metal/disk stalls on every mask slider drag.
- **26× Faster `.cube` 3D LUT Loading (4,400× Faster on Repeat Switches & Batch Exports)** — replaced `CubeLUTParser` with a zero-allocation UTF-8 byte scanner and stat-validated cache (466 ms → 17.8 ms cold, 0.5 ms warm).
- **Smoother 60 FPS Canvas, Faster Exports & Lower Memory** — isolated `@Observable` canvas size, Before/After overlay, Histogram HUD, Repair stroke canvas, and Tone Curve histogram from high-frequency updates; reused persistent Metal renderers across Before/After and full-res renders; cached AI Denoise with Apple Neural Engine support; unified the RAW `DecodeCache` across interactive, batch, and DuckSort headless exports; switched Deband to zero-allocation integer math (2.7× faster) and Clone Stamp / Skin Retouch to bounding-box in-place patching; accelerated Depth Effects (2.9×), SIMD4 alpha quantization (3.2×), and single-scan folder indexing (2.7×); and fixed hidden-scope compute, triple resize draws, and bounded filmstrip thumbnail prefetching.

## [0.4.1] — 2026-12-26

- **Upgraded Tone Curve UX** — added live photo Luminance + RGB histogram backdrop inside `InteractiveToneCurveView`, dark-to-bright Input/Output tonal axis strips, hover & drag tonal zone highlighting with ghost preview dot, live `Zone • In XX% → Out YY% (+/-Z%)` readout, evenly spaced 4-column tonal zone labels (fixing truncation), `Shift`-drag fine precision (`0.25×`), double-click interior point deletion, and replaced the cryptic icon-only preset button with a native labeled Preset pop-up picker (`Linear`, `Medium Contrast`, `Strong S-Curve`, `Matte / Faded Blacks`, `Soft Highlights`, `Lift Shadows`, or `Custom`) while removing the duplicate Reset button from the main Tone Curve panel.
- **Fixed Crash on Clicking Done** — switched `DuckDevelopView.filmstripBar` from `ForEach(visibleIndices, id: \.self)` to bounds-checked `(idx, item)` entries keyed by `item.id` (`UUID`), eliminating the `Index out of range` crash when `closeAllPhotos()` clears `model.filmstrip`.

## [0.4.0] — 2026-12-26

- **RAWmakase v0.15.0 Engine Upgrade** — bumped `vendor/rawmakase` to official upstream `v0.15.0` (`b77a5e37b`), bringing automatic hot-pixel correction, Camera Raw rendering parity, persistent profile/decoded-preview caches, panorama DNG distortion fixes, Panasonic DC-S5D support, and signed WASM extension verification.
- **Non-Destructive 2× AI Upscale (`spanx2_ch48`)** — added `Detail › AI Upscale (2×)` toggle with on-demand 2 MB model download, automatic mutual exclusion with AI Denoise and HDR mode, full panel bypass/reset support, shared `AiUpscale` export service, and consistent execution across direct, HEIF, FX post-pass, batch, and DuckSort exports.
- **Per-Mask Color Grading & Point Tone Curves** — added collapsible **Tone Curve** and 4-way **Color Grading** (Shadows, Midtones, Highlights, Global + Blending/Balance, SDR-only notice in HDR) inside `MaskingPanelView`, with unified single-edit mask reset.
- **Camera Raw HDR-to-SDR Rendition** — added `Off / Camera Raw` HDR-to-SDR tone-mapping option in `ExportOptionsSheet` (when HDR is active) and Settings → Export, wired consistently through direct, HEIF, FX post-pass, batch, and DuckSort exports with user-visible fallback notices.
- **Export Active Grade as `.cube` 3D LUT** — added **3D LUT › Export** (`17³`, `33³`, `65³`) using real as-shot RAW camera metadata so exported `.cube` files match the exact Develop look with zero white-balance cast.
- **Magnetic Neutral Slider Detents** — added subtle magnetic snapping to default/neutral positions on `PrecisionSliderTrack` (bypassed smoothly while holding `Shift`).
- **Viewing, Masking & Export Performance Sweep** — moved `.cube` 3D LUT sampling and Before/After split compositing directly into `MetalCanvasShader` (zero `@MainActor` `CIContext` roundtrip), switched RAW-only filmstrip thumbnails to embedded JPEG previews first (50–100× faster) with batched commits, isolated `MetalCanvasLayerView` / `StatusToastHostView`, moved `ScopeData.compute` off the Rust render thread, added rotating 2-texture-per-resolution `baseTexturePool`, upgraded Rust mask refinement to exact O(N) parallel monotonic-deque morphology + edge-cropped parallel guided filter + `Arc`-cached 4096px guide frame, parallelized `warp_mask_preview` & `build_depth_range_mask` with 640px cached preview depth and direct 256×256 SAM live warp, switched `HairEdgeGuidedRefiner.boxFilter` to hardware-transposed `vDSP_mtrans`, added actor-cached Core ML LaMa + in-place `cropBox` repair patching + parallel bbox Clone Stamp, and added strip-buffered parallel tiled ONNX accumulation (>10–20× lower SuperRes RAM) with a bounded per-model session pool and single-parse `recipe_export_flags`.

## [0.3.0] — 2026-12-25

- **Redesigned Darkroom UI & Connected Inspector Dock (PR #3)** — unified the window chrome onto a continuous color-neutral darkroom surface (`#18181A`, transparent titlebar, `.fullSizeContentView`), moved the 6 Inspector tabs (`Edits`, `Crop`, `Masks`, `Depth`, `Repair`, `History`) into a floating rounded Inspector dock, and unified all floating canvas tool banners onto `CanvasToolHUD` with native AppKit cursor tracking.
- **Histogram HUD & Zero-CPU GPU Clipping Overlays** — streamlined the Scope HUD to a clean RGB/Luminance Histogram with labeled **Shadows** (`circle.lefthalf.filled.righthalf.striped.horizontal.inverse`) and **Highlights** (`circle.lefthalf.striped.horizontal`) clipping reveal pills (`J` shortcut) rendered directly in the `MetalPreviewView` fragment shader, plus header-only EXIF metadata extraction.
- **Click-to-Type Precision Sliders & Section Workflow** — added inline click-to-type numeric readouts and `.accessibilityAdjustableAction` across every slider in the app (including Repair brushes, 3-Way Color Grading luminance, Export sheet, and Settings Export tab), Solo Mode & Modified-Only section filters, amber modified dots, Copy/Paste adjustments (`⇧⌘C` / `⇧⌘V` + context menus), and restored macOS section on/off switches, full-width **Reset All Edits** footer, and dual **Auto Tone** buttons (Inspector header + Tone section) with persistent active highlighting across photo, `RAW`/`JPEG`, and tab switches.
- **Complete Per-Section Reset & Restore** — fixed section reset and switch-restore handlers across Tone (HDR + Auto Tone), Refine, Levels (Black/White Point), Color Mixer (Point Colors), AI Denoise (JPEG mode), Defringe thresholds, 3D LUT, and Effects vignette style.
- **Upgraded Export Sheet, Settings Export & Modals** — redesigned `ExportOptionsSheet` with a live output filename/resolution/megapixel summary card, darkroom format cards, quality presets (`80%` / `92%` / `100%`), and `FloatSliderRow` quality slider; upgraded Settings **Export** with Super Resolution and Debanding controls; aligned Merge, Plugins, and Open-Source Licenses sheets to the darkroom surface palette.
- **Restored Filmstrip, `RAW | JPEG` Pill, Clean Onboarding & Minimum Window Size** — kept the `58×58` Liquid Glass filmstrip with `RAW`/`JPEG` badges, filter menu, and `F` hide toggle; restored the dedicated top-left `RAW | JPEG` Liquid Glass toolbar pill; simplified Onboarding with drag-and-drop plus **Open Photos or Folder…** and **Open Folder…**; added universal `Space`-drag panning, `[`/`]` brush resizing, and `⌘1`–`⌘6` tab shortcuts; enforced a `1260×740` minimum window size on both SwiftUI and `NSWindow.contentMinSize` so toolbar controls never overflow.

## [0.2.6] — 2026-12-25

- **Multi-Core `rayon` & Apple Silicon NEON Engine (`-C target-cpu=apple-m1`, `codegen-units = 1`)** — parallelized Depth Studio (24-sample Vogel Lens Blur, 3D Relight, Atmospheric Fog), 3-channel frequency-separated Skin Retouch, large-plane transposed `box_filter_f32` Guided Filter, ONNX tile normalization/scratch buffers, and bracketed HDR RAW loading across all Apple Silicon performance cores.
- **Direct RGBA → Metal Post-Stage FX & GPU `r8Unorm` Mask Overlays** — kept Depth Studio, Skin Retouch, `.cube` 3D LUTs, and JPEG AI Denoise on direct RGBA buffers into `MetalPreviewView` without `CGImage`/`NSImage` churn, moved Ruby / Green / White / B&W mask overlay compositing into the `duck_fs` Metal fragment shader via a 1-byte/px `r8Unorm` texture with non-blocking async slider drawable commits, and skipped background scope calculations (`0 ms`) whenever the Scopes HUD is hidden.
- **Parallel Lock-Free Batch & DuckSort Headless Exports** — reused in-RAM decoded sensor buffers (`1.5 GiB` decode cache) to eliminate redundant RAW demosaicing on export, added lock-free `exportPhotoDirect` / `renderPhotoDirectRgba8` bypassing wasted 2048px preview renders, chained `.duckdevelop-fx` (`.cube` LUTs, Depth, Retouch, Repair, `512px`-tiled Super-Resolution, Deband) in a single in-memory RGBA buffer with zero temp-TIFF disk round-trips, added native Rust `jixel` `.jxl` encoding, and scaled Batch & DuckSort `--export-job` runs across `2–4` concurrent workers with multi-Person source deduplication.
- **Instant $O(N)$ Large-Shoot Filmstrip & Fast-Draft Mask Handles** — replaced $O(N^2)$ folder pairing with single-pass `CatalogDirectoryIndexer` + precompiled `FastXMPMetadataParser` background hydration, added center-out thumbnail loading backed by a bounded `NSCache` (`±180` window), parallelized Core AI planar RGB tensor prep & Big-LaMa output assembly, and added `1024px` interactive mask-handle draft rendering that snaps to `3072px` on release.

## [0.2.5] — 2026-12-24

- **macOS 27 Native Hair-Preserving AI Subject Matting** — added `Pro High-Res Hair (2048² MLX)` (`BiRefNet_HR-matting-fp16`) for 32 GB+ Macs, `Standard Hair & Subject (1024² Core AI)` (`cutout-birefnet-float16.aimodel`, ~3.5 GB peak GPU) for 8–24 GB Macs, and instant zero-download Apple Vision fallback behind a clean `SubjectMattingProvider` protocol with SHA-256 on-demand downloads, automatic memory step-down, and idle memory unloading.
- **4096px Hair-Strand Precision & Photomator-Bright Ruby Overlay** — upgraded mask proxy rendering to 4096px, added a zoomed hair-crown refinement pass + multi-core tight-bbox Guided Filter hair-edge snap, boosted mask overlay previews to 3072px, and brightened the Ruby Red overlay (`rgb(255, 28, 28)` with gamma lift for translucent hair wisps).
- **Core AI SAM 2.1 Click-to-Select Object + BiRefNet Edge Fusion** — replaced slow ONNX SAM 1 with macOS 27 Native Core AI `SAM 2.1 Hiera Tiny` (63 MB, ~5 ms GPU click decode with per-click caching) and automatic BiRefNet hair/edge fusion on commit, plus a live 0%–100% progress bar in both the Masks panel and canvas HUD.
- **Big-LaMa Core AI Cleanup (Object Removal)** — upgraded AI Remove to macOS 27 Native Core AI `Big-LaMa FFCResNet` (54 MB, 8-bit palettized with custom Metal FFT kernels) with automatic `832×832` / `1024×1024` sizing and zero-seam feathered compositing.
- **Whole-App Snappiness Overhaul** — migrated `DuckDevelopModel` (140 properties) from `ObservableObject` to Swift's `@Observable` for per-property UI updates, added dirty-checking to `MetalPreviewView`, eliminated per-frame CPU `NSImage` allocations on the Metal render path, added filmstrip neighbor read-ahead (`F_RDADVISE`) + bounded 4-worker thumbnails, and added fast 1280px interactive draft rendering on slider drags with ~15 fps scope throttling.

## [0.2.3] — 2026-12-24

- **Fixed Mask Preview Beachball Hang** — switched `warp_mask_preview` in Rust to batch-map all pixels in a single `view_points_to_image` call (constructing `ViewMapping`/`LensMap` once instead of ~273k times per frame) and moved `updateDepthRangePreview()` off the main thread into a cancellable detached task, eliminating multi-second UI freezes in Depth Range and SAM Object masks.

## [0.2.2] — 2026-12-24

- **Data Safety & Export Reliability** — stopped silent `.duckdevelop` sidecar deletion on open/save (sidecars are only removed on explicit Reset All), propagated sidecar load errors in Rust `Editor::open`, unified Undo/Redo across Rust engine, FX, Repair, and metadata domains, and routed batch & DuckSort headless exports through a shared FX-aware atomic export pipeline on a dedicated `Editor` instance.
- **Crash, UI & Input Fixes** — fixed Color Grading out-of-bounds crash (`ext.grading[-1]`), scoped `NSEvent` monitors to the main workspace window when no sheet is open, fixed `NonMovableSlider` window-movability lock, fixed Tone Curve Option-click re-insertion, clamped locked-aspect crop resizes inside `[0, 1]`, switched filmstrip to `LazyHStack` with cached sidecar badges, and cleaned up macOS 27 Liquid Glass styling.
- **AI, Masking & Rust Engine Hardening** — pinned SHA-256 verification for Depth Anything V2, fixed `URLSession` leak on download failure, fixed SAM float-encoder aspect-ratio padding, sanitized `NaN`/inverted `f32::clamp` bounds and ONNX output dimensions across FFI, decoupled per-model ONNX session locking with bounded eviction, made panorama stitching scratch/output isolated and atomic, and restricted Skin Retouch frequency separation to the active stroke bounding box.
- **FX & Settings Polish** — shared GPU `CIContext`, preserved image color spaces across Deband/ONNX/Repair, added `DOMAIN_MIN`/`DOMAIN_MAX` and UTF-8 BOM handling in `.cube` 3D LUTs, parallelized Deband, honored erase strokes & per-stroke radius in Clone Stamp, added HEIF quality slider, synced Shortcuts reference, and embedded Plugins cleanly in Settings.

## [0.1.5] — 2026-12-21

- **Native macOS Settings Window (`⌘,`)** — added a tabbed `.preference` `NSToolbar` Settings window matching DuckSort's exact Liquid Glass layout and grouped `Form` panes (**General**, **Export**, **AI Models**, **Shortcuts**, **Plugins**, **About**).
- **Liquid Glass Enabled** — stamped binary `LC_BUILD_VERSION` to `sdk 27.3` (while keeping `minos 15.0` compatibility) so macOS renders native Liquid Glass toolbars and selected-tab pills.
- **Crop Defaults & Culling Hotkeys** — crop ratio now defaults to `Original` and resets per photo; added `P` (Pick), `X` (Reject), `U` (Unflag), `0–5` (Stars), and `G` / `⇧⌘R` (Reveal in DuckSort) with live XMP sync.
- **Export Polish** — removed PNG export option (keeping **JPEG**, **TIFF (16-bit)**, and **JPEG XL**) and removed tick-mark dots from the Quality sliders.

## [0.1.4] — 2026-12-21

- **Rigidly Locked Crop Aspect Ratios** — selecting a fixed ratio (e.g. `3:2`, `16:9`, `1:1`, `4:5`) now locks every corner and edge drag strictly to that exact ratio (keeping the opposite corner/edge anchored) and snaps `draftCrop` immediately when switching ratios.
- **Verified Native Dock Icon Packaging** — verified `Assets.car` + `AppIcon.icns` compilation via `actool --output-partial-info-plist` so the DuckDevelop Dock icon matches exact macOS squircle sizing and switches **Light, Dark, Clear, and Tinted** themes natively.

## [0.1.3] — 2026-12-21

- **Unified Companion App Icon & Native macOS Theme Switching** — updated DuckDevelop icon using the exact DuckSort duck silhouette with the color wheel dial on a vibrant yellow→orange gradient, compiled into a multi-appearance `Assets.car` (`CFBundleIconName = AppIcon`) so macOS switches **Light, Dark, Clear Light, Clear Dark, and Tinted** icons natively in the Dock, Finder, and Spotlight.

## [0.1.2] — 2026-12-21

- **On-Demand AI Super Resolution (2× / 4×)** — Real-ESRGAN General x4v3 Core ML model downloaded on demand in the Export sheet, with tiled low-memory rendering, live tile progress, and output megapixel readout.
- **Native Edge-Preserving Debanding** — zero-download bilateral smoothing + 4×4 Bayer ordered dithering (`Off / Low / Medium / High`) in the Export sheet.
- **Dedicated Repair Tab (AI Object Removal + Clone Stamp)** — on-demand LaMa Core ML inpainting (`800×800`) and Photoshop/Photomator-style aligned Clone Stamp (`⌥`-click source picker, live sampled brush preview, ultra-fine brush sizing, instant undo, and full-res export replay).
- **Oversized (>150 MP) Photo Support** — automatically opens massive 4× Super-Resolution exports and stitched panoramas via a cached high-res Metal preview proxy while keeping the original file untouched.
- **RAWmakase ↔ DuckDevelop Recipe Compatibility Test** — pinned strict round-trip test verifying byte-for-byte parity between `.duckdevelop` sidecars and RAWmakase `0.14.0` (`schema: 11`) recipes.
- **UI & Ergonomics Polish** — fixed full-screen toolbar visibility, native AppKit non-movable zoom slider (no more window dragging), mouse-wheel zoom, centered startup welcome screen, and smooth 60 fps slider edits after AI Heal.

## [0.1.1] — 2026-12-21

- **Calm Liquid Glass Toolbar** — redesigned top toolbar with vertically centered `RAW`/`JPEG` source toggle, unified traffic-light alignment, and drag blocking under interactive controls.
- **One-Click Auto Enhance** — toolbar Auto Enhance button that opens the Edits inspector when closed, highlights in yellow when applied, and persists that indicator per photo as you navigate.
- **Smarter Zoom & Pan** — smooth `.magnify` trackpad zoom, persistent gesture layer without jiggle, and a properly clipped canvas so zoomed photos never overlap the toolbar.
- **Cleaner Sidecars** — never writes empty `.duckdevelop` sidecar files and automatically prunes unedited sidecars on open.
