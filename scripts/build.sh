#!/bin/sh
# Builds the Rust UniFFI bridge for macOS (Apple Silicon / Intel) and generates
# the Swift bindings + XCFramework into build/DuckDevelopFFI.xcframework.
set -eu
cd "$(dirname "$0")/.."

export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$PATH"

case "$(uname -m)" in
arm64) target=aarch64-apple-darwin ;;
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

rm -rf build/generated build/headers build/DuckDevelopFFI.xcframework
(cd rust && cargo run --features bindgen --bin uniffi-bindgen -- generate \
    --library "target/$target/$profile/libduckdevelop_ffi.a" \
    --language swift --out-dir ../build/generated)

mkdir -p Sources/DuckDevelopBinding build/headers
mv build/generated/duckdevelop_ffi.swift Sources/DuckDevelopBinding/
mv build/generated/duckdevelop_ffiFFI.h build/headers/
mv build/generated/duckdevelop_ffiFFI.modulemap build/headers/module.modulemap

xcodebuild -create-xcframework \
    -library "rust/target/$target/$profile/libduckdevelop_ffi.a" \
    -headers build/headers \
    -output build/DuckDevelopFFI.xcframework
