# Review guidelines

Read [AGENTS.md](AGENTS.md) for the rules and the commits behind them. Look hardest for
these, in this order.

1. **Lost or damaged edits or originals.** An original modified in place, a `.duckdevelop`
   or `.duckdevelop-fx` sidecar silently deleted on open/save, a sidecar load error
   swallowed, or an export that writes non-atomically or drops EXIF/XMP metadata.
2. **Preview and export divergence.** A develop parameter, `.duckdevelop-fx` stage, LUT,
   AI Upscale, or HDR rendition that works in the live Metal canvas but is missing or
   different in direct, HEIF, batch, or DuckSort `--export-job` headless exports.
3. **Unsafe Rust FFI or AI model handling.** Unsanitized `NaN` or inverted clamp bounds,
   unchecked ONNX dimensions, unverified model downloads, leaked `URLSession`s, or
   unintended edits inside the `vendor/rawmakase` submodule.
4. **Main-thread or Metal render stalls.** CPU `NSImage`/`CIContext` round-trips on the
   canvas path, per-pixel `ViewMapping` construction, scope or depth work on the main
   actor, or $O(N^2)$ filmstrip scans.
5. **UI crashes and incomplete resets.** Index-keyed `ForEach` on mutable collections,
   `Bundle.module` assumptions that crash in a packaged `.app`, destructive section
   toggles, or controls missed by section reset/restore handlers.
6. **Tests that touch real data or skip parity.** Tests writing into `Test Photos/` or
   `~/Library/Application Support/DuckDevelop/`, or new sidecar/export behavior with no
   test.

## Reporting

- For each finding, give the steps that trigger it and what the user would see.
- Check findings on older commits against the latest one before reporting them.
- Ask for a test when you can name the bug it would catch.
- Leave dated records in `docs/superpowers/` alone.
