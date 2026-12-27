# DuckDevelop

A native macOS Develop-only RAW photo editor built as a companion to DuckSort. Swift 6,
SwiftUI + Liquid Glass, macOS 27+, backed by RAWmakase's Rust + Metal + ONNX engine
(`vendor/rawmakase`) via UniFFI, plus macOS 27 Core AI and MLX models. Architecture and
DuckSort integration are described in [README.md](README.md) and
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

This file is shared by every coding agent. `CLAUDE.md` links here, and each skill in
`.agents/skills/` has a link in `.claude/skills/`. Edit the real files, and add the link
when you add a skill.

## Repo map

The Swift package lives at the repository root (`Package.swift`).

- `Sources/DuckDevelopApp/`: the SwiftUI macOS app
  - `DuckDevelopModel.swift`: main `@Observable` editor state (over 7,000 lines)
  - `DuckDevelopView.swift`, `EditsPanelView.swift`, `ToolPanelsView.swift`,
    `CanvasOverlaysView.swift`, `ScopeAndCurveViews.swift`, `SettingsWindow.swift`: UI
  - `MetalPreviewView.swift`: single-pass Metal canvas and GPU overlays
  - `HeadlessExportRunner.swift`: CLI `--export-job` companion export path for DuckSort
  - `AIWorkflowService.swift`, `SubjectMattingService.swift`: Core AI / MLX / ONNX models
- `Sources/DuckDevelopCore/`: pure Swift math, `.duckdevelop-fx` sidecar, `.cube` LUT
  parser, filmstrip indexer, Metal shader source, and hardware profiler
- `Sources/DuckDevelopBinding/`: generated UniFFI Swift bindings (ignored by git; produced
  by `scripts/build.sh`)
- `Tests/DuckDevelopTests/`: Swift Testing suites
- `rust/`: `duckdevelop-ffi` Rust crate wrapping `vendor/rawmakase`
- `vendor/rawmakase/`: unmodified upstream RAWmakase git submodule
- `scripts/`: `build.sh` (Rust + UniFFI + XCFramework) and `check_repo.py`
- `docs/`: architecture, patches, and dated specs under `docs/superpowers/` (leave dated
  records as written)

## Commands

Run from the repository root.

```sh
git submodule update --init --recursive        # once per checkout
scripts/build.sh                               # rebuild Rust FFI, Swift bindings & XCFramework
swift build
swift test
swift test --filter DuckDevelopCoreTests
cargo test --manifest-path rust/Cargo.toml
python3 -B scripts/check_repo.py               # agent links, changelog and repo checks
```

Before calling work done, run `swift test` and `check_repo.py` (plus `scripts/build.sh`
and `cargo test --manifest-path rust/Cargo.toml` whenever `rust/` changed) and read the
output.

## Rules

### Never lose a photographer's work

- Original RAW, HEIF and JPEG files are never modified. Edits live in `.duckdevelop`
  (byte-for-byte RAWmakase recipe JSON), `.duckdevelop-fx` (post-stage FX), and `.xmp`
  (star ratings and Pick/Reject flags).
- Never silently delete `.duckdevelop` or `.duckdevelop-fx` sidecars on open or save. Only
  remove them on an explicit **Reset All Edits** (`2bea4fe`, `933bbca`).
- Propagate sidecar load errors instead of silently discarding them (`2bea4fe`).
- Keep exports atomic (no colliding temp files) and preserve EXIF/XMP metadata (`9b733be`).

### Keep preview and every export path in parity

- Interactive preview, direct export, HEIF export, FX post-pass, batch export, and
  DuckSort's `--export-job` headless runner must all apply `.duckdevelop` and
  `.duckdevelop-fx` consistently (`2bea4fe`, `fc342f0`).
- When adding a new develop parameter, FX stage, or export option, wire it through every
  export path and verify with a test.

### Keep `vendor/rawmakase` clean and FFI safe

- Keep `vendor/rawmakase` an unmodified upstream git submodule so upstream camera and
  engine updates pull cleanly.
- After any change under `rust/`, run `scripts/build.sh` to regenerate
  `Sources/DuckDevelopBinding/duckdevelop_ffi.swift` and `build/DuckDevelopFFI.xcframework`.
- Sanitize `NaN`, inverted `f32::clamp` bounds, and ONNX output dimensions across FFI
  (`2bea4fe`).
- Verify downloaded AI model weights with pinned SHA-256 hashes and avoid leaking
  `URLSession` instances on download failure (`2bea4fe`).

### Keep the main thread and Metal canvas free

- Keep clipping overlays, mask overlays, 3D LUT sampling, and Before/After compositing in
  the Metal shader — avoid `@MainActor` `CIContext` or CPU `NSImage` round-trips
  (`c07b704`, `fc342f0`).
- Compute scopes and depth previews off the main and render threads, and batch
  `ViewMapping` lookups instead of constructing them per pixel (`f476981`, `fc342f0`).
- Keep filmstrip indexing $O(N)$ and unload idle AI models so unified memory returns to
  RAW editing (`c07b704`, `3907a1e`).

### SwiftUI and packaged `.app` safety

- Key `ForEach` over mutable collections (such as the filmstrip) by stable item IDs, never
  raw indices that can go out of bounds when closing photos (`4abb0d5`).
- Load bundled app resources (such as Dock icons) from `Bundle.main` before
  `Bundle.module` so packaged `.app` launches do not crash (`1addcca`).
- Keep per-section on/off switches non-destructive and verify every control is covered by
  its section reset and restore handler (`6a6723a`, `28d31a6`).
- Scope global `NSEvent` monitors to the active main workspace window when no sheet is
  open (`2bea4fe`).

### Keep tests away from real user data

- Use temporary directories for test photos, sidecars, and exports. Never modify files in
  `Test Photos/` or real model downloads in
  `~/Library/Application Support/DuckDevelop/Models/`.
- Put pure logic in `DuckDevelopCore` so it can be unit-tested without launching the app.

## Workflow

- Work on a branch and open a pull request.
- Use the `commit-messages` skill for every commit and the `release` skill for every
  release.
- Review against [REVIEW.md](REVIEW.md) before asking for a merge.
- `DuckDevelopModel.swift` is over 7,000 lines and changes in most fixes. Put new logic in
  `DuckDevelopCore` or its own file where it can be tested alone.
