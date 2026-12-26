#!/bin/sh
# Builds the Rust UniFFI bridge for the host macOS architecture (arm64 or x86_64)
# and atomically updates Swift bindings + build/DuckDevelopFFI.xcframework.
set -eu
cd "$(dirname "$0")/.."

export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"

if [ ! -f "vendor/rawmakase/Cargo.toml" ]; then
    echo "$0: vendor/rawmakase submodule is not initialized. Run: git submodule update --init --recursive" >&2
    exit 1
fi

case "$(uname -m)" in
arm64)
    target=aarch64-apple-darwin
    export RUSTFLAGS="${RUSTFLAGS:-} -C target-cpu=apple-m1"
    ;;
x86_64) target=x86_64-apple-darwin ;;
*) echo "$0: unsupported arch $(uname -m)" >&2; exit 1 ;;
esac

profile=release
flag=--release
if [ "${1:-}" = "--debug" ]; then
    profile=debug
    flag=""
fi

cargo build --manifest-path rust/Cargo.toml --lib $flag --target "$target"

staging="$(mktemp -d "${TMPDIR:-/tmp}/duckdevelop-ffi.XXXXXX")"
trap 'rm -rf "$staging"' EXIT

(cd rust && cargo run --features bindgen --bin uniffi-bindgen -- generate \
    --library "target/$target/$profile/libduckdevelop_ffi.a" \
    --language swift --out-dir "$staging/generated")

mkdir -p "$staging/headers"
cp "$staging/generated/duckdevelop_ffiFFI.h" "$staging/headers/"
cp "$staging/generated/duckdevelop_ffiFFI.modulemap" "$staging/headers/module.modulemap"

xcodebuild -create-xcframework \
    -library "rust/target/$target/$profile/libduckdevelop_ffi.a" \
    -headers "$staging/headers" \
    -output "$staging/DuckDevelopFFI.xcframework"

# Swap outputs only after bindgen and xcodebuild both succeed
mkdir -p Sources/DuckDevelopBinding build/headers
cp "$staging/generated/duckdevelop_ffi.swift" Sources/DuckDevelopBinding/duckdevelop_ffi.swift
cp "$staging/headers/duckdevelop_ffiFFI.h" build/headers/duckdevelop_ffiFFI.h
cp "$staging/headers/module.modulemap" build/headers/module.modulemap
rm -rf build/DuckDevelopFFI.xcframework
mv "$staging/DuckDevelopFFI.xcframework" build/DuckDevelopFFI.xcframework
