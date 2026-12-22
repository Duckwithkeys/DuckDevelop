# Changelog

All notable changes to **DuckDevelop** are documented in this file.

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
