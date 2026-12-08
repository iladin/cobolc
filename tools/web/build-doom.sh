#!/usr/bin/env bash
# build-doom.sh: DOOM on COBOL, for the browser -> build/web/doom.wasm
#
#   DOOM + web/doom/doom_web.c --cobolc--> COBOL --cobc--> C --clang--> WebAssembly
#   + web/doom/bridge.cob (the JavaScript bridge, in COBOL) + libcob + GMP
#
# The COBOL is split into parts so cobc and clang can run in parallel; parts
# that come out identical to last time are not rebuilt.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
WEB=build/web
mkdir -p "$WEB"
COBOLC_EXPORTS=web_tick bin/c2cob -S --wasi --mem=64M web/doom/doom_web.c third_party/doomgeneric/*.c -o "$WEB/doom.cob"
tools/web/split-cob.sh "$WEB/doom.cob" "${PARTS:-12}" "$WEB/doom-parts"
tools/web/build-wasm.sh -o "$WEB/doom.wasm" --mem=67108864 --exports=doom_init,doom_tick \
    --imports=web/doom/imports.txt --cobolc-runtime --entry web/doom/bridge.cob "$WEB"/doom-parts/doom-*.cob
cat "$WEB"/obj-doom/doom-*.c "$WEB"/obj-doom/doom-*.c.*h | wc -l | tr -d ' ' > "$WEB/doom.c.lines"
echo "build-doom: $(cat "$WEB/doom.c.lines") lines of C from $(wc -l < "$WEB/doom.cob") lines of COBOL"
