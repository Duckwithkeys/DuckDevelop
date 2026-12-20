# DuckDevelop

A **Develop-only**, native **macOS SwiftUI + Liquid Glass** RAW photo editor built as a companion to [DuckSort](https://github.com/Duckwithkeys/DuckSort), powered by [RAWmakase](https://github.com/pch/rawmakase)'s Rust + Metal + ONNX engine (`vendor/rawmakase`) via UniFFI.

## Why DuckDevelop?

- **No Library tab** — DuckSort handles culling, ratings, flags, People recognition, and per-person routing. Clicking **Edit in DuckDevelop** in DuckSort opens the photo straight into Develop.
- **100% Native macOS SwiftUI + Liquid Glass UI** — drops `egui` completely and binds directly to RAWmakase's Rust crates (`rawmakase-core` + workspace crates) through UniFFI.
- **Exact 1:1 Preview & Export Parity** — Metal GPU rendering, Fujifilm X-Trans support, measured Fuji-ish camera profiles, Auto Tone & Auto White Balance, AI Denoise, AI Subject/Sky/Background masks, Heal/Clone/Red-Eye, Crop & Overlays, and full-res export (JPEG, 16-bit TIFF, PNG, JPEG XL, HDR gain-map).
- **Photomator-style RAW + JPEG Pairing** — opens paired `RAW + JPEG` sets as a single photo, defaulting to the RAW master with an optional RAW / JPEG source switcher.

## Repository Layout

- `vendor/rawmakase/` — git submodule tracking [`pch/rawmakase`](https://github.com/pch/rawmakase) (MIT License)
- `docs/ARCHITECTURE.md` — milestone plan and UniFFI bridge design
- `rust/` *(Milestone 1)* — `duckdevelop-ffi` UniFFI bridge crate wrapping `rawmakase-core` and workspace engine crates
- `DuckDevelop/` *(Milestone 1)* — native macOS SwiftUI + Liquid Glass app

## Updating Upstream RAWmakase

```sh
git submodule update --remote vendor/rawmakase
```

## License

MIT License. Built on [RAWmakase](https://github.com/pch/rawmakase) (MIT).
