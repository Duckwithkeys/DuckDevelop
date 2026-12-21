# DuckDevelop

A **Develop-only**, native **macOS SwiftUI + Liquid Glass** RAW photo editor built as a companion to [**DuckSort**](https://github.com/Duckwithkeys/DuckSort), powered by [**RAWmakase**](https://github.com/pch/rawmakase)'s Rust + Metal + ONNX engine (`vendor/rawmakase`) via UniFFI.

> **Early v0.1 — work in progress!** It still needs a lot of work, polish, and testing. Contributions, bug reports, and feedback are very welcome.
>
> **100% open source (MIT)** — huge thanks to the [RAWmakase](https://github.com/pch/rawmakase) team and contributors for the fast, cross-platform Rust/Metal developing engine that makes this possible.

## Why DuckDevelop + DuckSort?

- **No Library tab** — [**DuckSort**](https://github.com/Duckwithkeys/DuckSort) handles fast culling, ratings, flags, on-device **People** face recognition, XMP tagging, and routed folder exports. Press **`D`** (customizable) or click **DuckDevelop** in DuckSort to jump straight into developing.
- **Native macOS SwiftUI + Liquid Glass UI** — binds directly to `rawmakase-core` and workspace engine crates through UniFFI (`duckdevelop-ffi`), replacing `egui` with a macOS-native unified toolbar, filmstrip, and inspector.
- **Exact 1:1 Preview & Export Parity** — Metal GPU rendering, Fujifilm X-Trans support, White Balance (gradient tracks, presets, Auto & Eyedropper), Tone (+ Auto Tone & HDR), Presence, Tone Curve, Refine, Levels, 8-Channel Color Mixer, Color Grading Wheels, Detail, Noise Reduction, AI Denoise, Lens Corrections (with Lensfun DB download), Distortion, Defringe, Vignetting, Transform, Effects, Calibration, and Histogram HUD.
- **Uncropped Crop & Multi-Component Masking** — smooth 1:1 crop box with Rule of Thirds, Golden Spiral, Golden Ratio, Triangle, Center, and Grid overlays; multiple masks with `+ Add` / `− Subtract` / `∩ Intersect` components (Brush with live cursor, Linear & Radial gradients, and on-demand AI Subject / Background / Sky models).
- **Dynamic Companion Pairing** — opens paired `RAW + JPEG` / `RAW + HIF` / `RAW + HEIC` sets as a single shot, defaulting to the RAW master and only showing the companion badge when a pair exists.
- **Headless Companion Exports** — supports `--export-job=<manifest.json>` so DuckSort's Export Rules can automatically render developed copies (JPEG, 16-bit TIFF, PNG, JPEG XL) into a mirrored `<Folder> Edited/` tree with full embedded XMP metadata.

## Download

Grab the latest macOS release from [GitHub Releases](https://github.com/Duckwithkeys/DuckDevelop/releases) (`DuckDevelop.dmg`).

- Companion app: [**DuckSort**](https://github.com/Duckwithkeys/DuckSort/releases)

## Repository Layout

- `vendor/rawmakase/` — git submodule tracking [`pch/rawmakase`](https://github.com/pch/rawmakase) (MIT License)
- `rust/` — `duckdevelop-ffi` UniFFI bridge crate wrapping `rawmakase-core`, `rawmakase-engine`, and AI/Lensfun helpers
- `Sources/DuckDevelopApp/` — native macOS SwiftUI + Liquid Glass application
- `scripts/build.sh` — builds the Rust UniFFI library, generates Swift bindings, and packages `build/DuckDevelopFFI.xcframework`
- `docs/ARCHITECTURE.md` — architecture overview and UniFFI bridge design

## Building from Source

Requires macOS 15+, Xcode (with Metal & CoreML), and Rust (`rustup`).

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

## License

MIT License. Built on [RAWmakase](https://github.com/pch/rawmakase) (MIT).
