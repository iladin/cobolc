#!/usr/bin/env bash
# wasi-sdk (clang, wasm-ld, wasi-libc, compiler-rt for wasm32), pinned and checksummed.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DIR="$ROOT/build/tools"
VER=25
SHA256=52640dde13599bf127a95499e61d6d640256119456d1af8897ab6725bcf3d89c
[[ -x "$DIR/wasi-sdk/bin/clang" ]] && exit 0
mkdir -p "$DIR"
curl -fsSL -o "$DIR/wasi-sdk.tar.gz" "https://github.com/WebAssembly/wasi-sdk/releases/download/wasi-sdk-$VER/wasi-sdk-$VER.0-x86_64-linux.tar.gz"
echo "$SHA256  $DIR/wasi-sdk.tar.gz" | sha256sum -c --quiet -
tar -xzf "$DIR/wasi-sdk.tar.gz" -C "$DIR"
mv "$DIR/wasi-sdk-$VER.0-x86_64-linux" "$DIR/wasi-sdk"
rm "$DIR/wasi-sdk.tar.gz"
echo "wasi-sdk: $DIR/wasi-sdk"
