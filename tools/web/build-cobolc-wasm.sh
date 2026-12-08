#!/usr/bin/env bash
# build-cobolc-wasm.sh: the translator itself, for the browser -> build/web/cobolc.wasm
#   src/cobolc.cob (smaller tables) --cobc -x -C--> C --clang--> WebAssembly (+ libcob, GMP)
# A command module: the page runs it as "cobolc in.ll out.cob" with WASI files.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
WEB=build/web
mkdir -p "$WEB"
sed -f tools/ouroboros/small-tables.sed src/cobolc.cob > "$WEB/cobolc-small.cob.new"
if cmp -s "$WEB/cobolc-small.cob.new" "$WEB/cobolc-small.cob"; then rm "$WEB/cobolc-small.cob.new"; else mv "$WEB/cobolc-small.cob.new" "$WEB/cobolc-small.cob"; fi
tools/web/build-wasm.sh -o "$WEB/cobolc.wasm" --main "$WEB/cobolc-small.cob"
