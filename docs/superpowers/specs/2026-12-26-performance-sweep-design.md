# DuckDevelop Performance Sweep — Design Specification

**Date:** 2026-12-26
**Status:** Draft (awaiting approval)
**Approach:** Approach A — High-ROI Sweep across Viewing, Masking, and Exporting

---

## 1. Intent & Why

Make DuckDevelop feel noticeably faster and smoother across viewing, masking, and exporting — especially on 45–61 MP RAW photos, multi-op repair edits, `.cube` LUT grading, RAW-only shoots, and batch/DuckSort exports — **without changing any visual output, removing any capability, or introducing workarounds**.

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- Eliminate main-thread stalls during live viewing (`.cube` LUTs, pan/zoom, slider drags, Before/After split, thumbnail loading).
- Speed up AI & manual mask refinement, live Depth Range / SAM previews, and hair-edge snapping by 3–15×.
- Speed up multi-repair exports, tiled ONNX SuperRes / Denoise / Depth passes, and batch/DuckSort exports while cutting peak RAM spikes.
- Verify every optimization with automated Rust and Swift tests (including numerical/visual parity tests against baseline behavior) followed by an independent `/requesting-code-review`.

### Non-Goals
- Rewriting the UniFFI `Frame` transport to raw-pointer ring buffers (deferred — higher FFI lifetime complexity than needed for this pass).
- Changing any UI layout, shortcuts, sidecar schemas (`.duckdevelop` / `.duckdevelop-fx`), or DuckSort CLI/JSON contracts.

### Anti-Goals (Hard Constraints)
- **No cutarounds or quality shortcuts:** Every optimized path must produce visually and functionally equivalent results to before (identical LUT math, identical morphology/guided-filter/hair-matting quality, identical Clone Stamp / LaMa compositing, identical export metadata and RAWmakase parity).
- **No broken edge cases:** Keep all existing features intact — HDR mode, 3D LUT domain bounds & intensity blending, Repair + LUT + Depth FX ordering, Before/After split at any zoom/pan, RAW-only vs. RAW+JPEG pairing, and cancellation.

---

## 3. Approaches Considered

| Approach | Summary | Trade-off |
|---|---|---|
| **A — High-ROI Sweep (Selected)** | Implement all 8 verified bottlenecks across Viewing/UI, Masking, and Exporting (Rust + Swift + Metal). | Highest real-world speedup across the entire app with clean, localized, testable changes and low regression risk. |
| **B — Full-Stack Maximum Speed** | Approach A + custom raw-pointer / shared-ring-buffer UniFFI frame delivery. | Saves an extra ~2–5 ms/frame on 2048px copies, but adds unsafe pointer lifetime management across Rust/Swift/Metal. |
| **C — Single-Subsystem Pass** | Optimize only one area (e.g., Viewing or Export). | Smaller diff, but leaves obvious stalls in the other areas untouched. |

---

## 4. Concrete Design (8 Optimizations)

### Subsystem 1: Viewing & UI

#### 1.1 GPU `.cube` 3D LUT in `MetalCanvasShader`
- **Current:** `DuckDevelopModel.recompositePreviewFX()` and `relay.onFrame` run `CubeLUTFilter.applyToRGBA()` synchronously on `@MainActor` via `CIContext`, causing an 8–25 ms GPU→CPU→GPU stall per frame.
- **Change:**
  - Upload the parsed `ParsedCubeLUT` (`size × size × size` RGBA16Float or RGBA32Float with `DOMAIN_MIN` / `DOMAIN_MAX`) once into a `.type3D` `MTLTexture` on `MetalPreviewView.Coordinator` (invalidated only when `lutID` changes).
  - Sample it in `MetalCanvasShader.duck_fs` (`mix(color.rgb, lut3D.sample(linearSamp, lutUV).rgb, u.lutIntensity)`) using the exact same `DOMAIN_MIN`/`DOMAIN_MAX` normalization and `(0.5 / N)` texel-center mapping as `CIColorCubeWithColorSpace`.
  - Keep `CubeLUTFilter.applyToRGBA` for CPU export pipelines (unchanged parity), and keep `recompositePreviewFX` off `@MainActor` when CPU-side post-FX (JPEG Denoise / Repair) are active.
- **Parity check:** Unit test comparing Metal 3D LUT output / coordinate mapping against `ParsedCubeLUT` trilinear interpolation (including non-`[0,1]` `DOMAIN_MIN`/`DOMAIN_MAX`).

#### 1.2 Fast Embedded-Preview Thumbnails on RAW-Only Shoots
- **Current:** `makeFastThumbnailCG` sets `kCGImageSourceCreateThumbnailFromImageAlways: true`, forcing a full CPU RAW demosaic for every 140 px filmstrip thumbnail (~150–400 ms each).
- **Change:**
  - First request `kCGImageSourceCreateThumbnailFromImageIfAbsent: true` (extracts embedded JPEG preview in ~1–3 ms with EXIF orientation applied).
  - If `CGImageSourceCreateThumbnailAtIndex` returns `nil`, immediately fall back to `kCGImageSourceCreateThumbnailFromImageAlways: true` so RAWs without embedded previews still generate identical thumbnails.

#### 1.3 SwiftUI View Isolation, Batched Thumbnails, Off-Thread Scopes & Draft/Full Metal Textures
- **Current:** `DuckDevelopView` evaluates `photoCanvas`, `inspectorPanel`, and `filmstripBar` inside one monolithic `body`; `loadFilmstripThumbnails` mutates `filmstrip[idx].thumbnail` one-by-one; `ScopeData.compute` runs synchronously on `duckdevelop-render`; `MetalPreviewView` reallocates `baseTexture` on every `1280 ↔ 2048` slider press/release.
- **Change:**
  - Extract isolated child `View` structs (`PhotoCanvasRegionView`, `FilmstripBarView`, `InspectorPanelContainerView`) so `@Observable` tracks only the properties each region actually reads.
  - Batch thumbnail arrivals in `loadFilmstripThumbnails` (commit in groups of 8–12 or every ~40 ms) so opening a 100-photo shoot triggers ~10 SwiftUI updates instead of 100+.
  - Move `ScopeData.compute` off the Rust `duckdevelop-render` callback onto a coalesced latest-wins `.utility` background queue.
  - Cache two `MTLTexture` slots (draft vs. full) in `MetalPreviewView.Coordinator` so toggling `1280 ↔ 2048` reuses existing GPU textures without reallocating.

#### 1.4 Metal-Native Before/After Split
- **Current:** Before/After split renders a separate SwiftUI `Image(nsImage:)` with a CoreAnimation `.mask` over `MetalPreviewView`, causing zoom/pan desync and extra compositor passes.
- **Change:**
  - Store `beforeBuffer: PreviewFrameBuffer?` on `DuckDevelopModel`, upload it to a `beforeTexture` in `MetalPreviewView`, and perform the split directly in `MetalCanvasShader.duck_fs` (`photoUV.x < u.beforeSplit`).
  - Keep the draggable divider handle and Before/After pill labels identical in SwiftUI.

---

### Subsystem 2: Masking

#### 2.1 Fast Rust Mask Refinement (`smart_masks.rs` & `editor.rs`)
- **Current:** `morph_and_feather_mask` is O(N·r) single-threaded; `guided_filter_mask` runs 6 uncropped 4096px `box_filter_f32` passes (~500 MB RAM) with single-threaded elementwise loops; `rgba_to_resized_luma` and `resize_mask_bilinear` are single-threaded; `refine_bitmap_mask` re-renders a 4096px RAW proxy on every apply.
- **Change:**
  - Replace O(N·r) min/max morphology with an exact **O(N) van Herk / monotonic-deque** separable 1D min/max filter parallelized with `rayon` across rows/columns (bit-identical output to the naive loop).
  - Crop `guided_filter_mask` to the uncertain edge bounding box (padded by `radius + 4`, falling back to full image if needed) and parallelize elementwise math, `rgba_to_resized_luma`, and `resize_mask_bilinear` with `rayon`.
  - Cache `(photo_key, width, height, luma)` on `Editor` (invalidated on photo switch / crop / orientation change) so repeated Refine tweaks reuse the 4096px guide luma instead of re-rendering the RAW.
- **Parity check:** Rust unit tests verifying O(N) morphology matches naive O(N·r) byte-for-byte on random/edge inputs, and cropped guided filter matches full-image guided filter within tight epsilon.

#### 2.2 Parallel `warp_mask_preview`, Direct 640px Depth / 256px SAM Previews & Accelerate Hair Refiner
- **Current:** `warp_mask_preview` samples single-threaded; `updateDepthRangePreview` runs single-threaded on 2048px depth then downsamples to 640px; `rerunSamPrediction` upsamples 256→1024px before warping; `HairEdgeGuidedRefiner.boxFilter` walks columns with 16 KB stride (cache thrash); `fuseSAMWithBiRefNetCrop` and `mergeHairRefinement` are single-threaded; `VisionSubjectMattingProvider` rasterizes 4096px just to check if empty.
- **Change:**
  - Parallelize `warp_mask_preview` and `build_depth_range_mask` with `rayon`.
  - Precompute a 640px preview depth map once per photo for `updateDepthRangePreview` (keeping full-res 2048px depth for mask commit & Depth Studio).
  - Pass SAM's 256×256 mask directly into `warp_mask_preview` during interactive pin clicks (keeping full-res SAM+BiRefNet fusion on commit).
  - Replace `HairEdgeGuidedRefiner.boxFilter` with Accelerate `vImageBoxConvolve_PlanarF` (or cache-friendly transposed pass), parallelize `fuseSAMWithBiRefNetCrop` / `mergeHairRefinement` with `DispatchQueue.concurrentPerform`, and check Vision non-zero directly on the raw `CVPixelBuffer`.

---

### Subsystem 3: Exporting

#### 3.1 Cached Core ML LaMa, In-Place Patch Compositing & Parallel BBox Clone Stamp
- **Current:** `RepairService.applyLaMa` reloads the 187 MB Core ML `MLModel` on every op; `compositeMaskedPatch` redraws the full 45 MP image in a fresh `CGContext` per op; `applyCloneStamp` iterates all 45 MP pixels single-threaded.
- **Change:**
  - Cache the compiled Core ML `MLModel` inside an actor (with idle unload matching Big-LaMa / BiRefNet memory discipline).
  - Add an in-place RGBA patch helper for `exportCurrent` so each LaMa / Big-LaMa op writes only its `cropBox` region directly into `workRGBA` without allocating or redrawing a 180 MB `CGContext` per op.
  - Restrict `applyCloneStamp` to the stroke bounding box (clamped to image bounds) and parallelize rows via `DispatchQueue.concurrentPerform`.
- **Parity check:** Swift unit test verifying bbox-parallel `applyCloneStamp` produces byte-identical RGBA to the full-image scan, and in-place patch compositing matches `compositeMaskedPatch`.

#### 3.2 Parallel Tiled ONNX, Session Pool, Low-RAM Direct-Interior Writes & Single Recipe Parse
- **Current:** `get_or_load_session` holds a single `Mutex<OrtSession>` per model across the entire tiled pass (serializing batch workers); tile NCHW packing & accumulation are single-threaded; full-frame `f32` accumulators spike 3.6–14.3 GB on 45 MP SuperRes; `exportSingleWithSidecarFX` parses the sidecar JSON up to 4 times per photo.
- **Change:**
  - Parallelize NCHW tile packing and tile output blending/accumulation with `rayon`, and write non-overlapping tile interiors directly to `out_rgba: Vec<u8>` (keeping `f32` accumulation only for overlap bands, cutting peak RAM 2–3×).
  - Replace the single-session mutex with a small bounded per-model session pool (up to 2 concurrent sessions for batch workers, still bounded and evictable).
  - Add a single Rust helper `Editor::recipe_export_flags(recipe_path)` returning `{ uses_ai_denoise, uses_ai_upscale, uses_hdr }` in one JSON parse instead of 3 separate FFI calls.

---

## 5. Verification & Review Plan

1. **Automated Tests:**
   - Rust `cargo test --lib -- --skip golden_`: all existing 24 tests + new parity tests for O(N) morphology, cropped guided filter, `recipe_export_flags`, and tiled ONNX seam/interior equivalence.
   - Swift `swift test`: all existing 55 tests + new parity tests for 3D LUT coordinate math, bbox-parallel `applyCloneStamp`, and `HairEdgeGuidedRefiner` `vImage` box filter.
2. **Release Build & Smoke:**
   - Rebuild `DuckDevelopFFI.xcframework` via `./scripts/build.sh`.
   - `swift build -c release --product DuckDevelop`, sign (`codesign --verify --deep --strict`), install & launch `/Applications/DuckDevelop.app`.
3. **Independent Code Review (`/requesting-code-review`):**
   - Dispatch a read-only reviewer subagent over the full diff to catch any regressions, race conditions, or edge cases before wrapping up.
