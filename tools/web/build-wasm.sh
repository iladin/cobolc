#!/usr/bin/env bash
# build-wasm.sh: COBOL -> (cobc -C) -> C -> (clang, wasi-sdk) -> WebAssembly.
#
# The browser half of the joke. cobolc writes COBOL, cobc turns it into C,
# and instead of handing that C to gcc we hand it to clang for wasm32, with
# GnuCOBOL's runtime (libcob) and GMP, which tools/build-libcob-bc.sh already
# built as wasm32 bitcode for the ouroboros. wasm-ld links them with LTO.
#
# usage: build-wasm.sh -o OUT.wasm --mem=BYTES [--exports=a,b] [--imports=FILE]
#                      [--cobolc-runtime] [--entry X.cob ...] [--main X.cob] [Y.cob ...]
#   --exports    a reactor module (JavaScript calls these), else a command (_start)
#   --imports    names JavaScript provides (one per line); anything else
#                undefined is a link error, as it should be
#   --cobolc-runtime  link runtime/{core,softfloat,wasi}.cob, built for --mem
#   --entry X.cob     a program JavaScript calls first: built -fimplicit-init
#   --main X.cob      the main program of a command (cobc -x)
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SDK="${WASI_SDK:-$ROOT/build/tools/wasi-sdk}"
OURO="$ROOT/build/ouro"
COBSRC="$OURO/src/gnucobol3-3.1.2"
[[ -x "$SDK/bin/clang" ]] || { echo "build-wasm: no wasi-sdk at $SDK (tools/web/get-wasi-sdk.sh)" >&2; exit 1; }
[[ -f "$OURO/libcob/common.bc" ]] || { echo "build-wasm: no libcob bitcode (make libcob-bc)" >&2; exit 1; }

OUT=; MEM=4194304; EXPORTS=; IMPORTS=; RUNTIME=0; ENTRIES=(); MAINS=(); COBS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        -o) OUT="$2"; shift 2 ;;
        --mem=*) MEM="${1#--mem=}"; shift ;;
        --exports=*) EXPORTS="${1#--exports=}"; shift ;;
        --imports=*) IMPORTS="$(realpath "${1#--imports=}")"; shift ;;
        --cobolc-runtime) RUNTIME=1; shift ;;
        --entry) ENTRIES+=("$(realpath "$2")"); shift 2 ;;
        --main) MAINS+=("$(realpath "$2")"); shift 2 ;;
        *.cob) COBS+=("$(realpath "$1")"); shift ;;
        *) echo "build-wasm: unexpected $1" >&2; exit 2 ;;
    esac
done
[[ -n "$OUT" ]] || { echo "build-wasm: -o OUT.wasm" >&2; exit 2; }
make -s -C "$ROOT" all MEM="$MEM" > /dev/null
RT="$ROOT/build/rt-$MEM"
[[ $RUNTIME == 1 ]] && COBS+=("$ROOT/runtime/core.cob" "$ROOT/runtime/softfloat.cob" "$ROOT/runtime/wasi.cob")

W="$(dirname "$(realpath -m "$OUT")")/obj-$(basename "${OUT%.wasm}")"
mkdir -p "$W"
CFLAGS=(--target=wasm32-wasip1 -O2 -fno-strict-aliasing -Wno-everything
        -I"$COBSRC" -I"$OURO/cob-build" -I"$OURO/include" -D_WASI_EMULATED_SIGNAL -D__wasm_exception_handling__)

# 1+2. COBOL -> C -> wasm object, a job per file (JOBS at once), skipping
#      files whose object is newer than the COBOL
JOBS="${JOBS:-$(nproc)}"
OBJS=(); PIDS=()
build() {   # build FILE.cob KIND(plain|entry|main)
    local cob="$1" kind="$2" n; n="$(basename "${cob%.*}")"
    local c="$W/$n.c" o="$W/$n.o" flags=(-C -free -fstatic-call -frelax-syntax-checks -I "$RT" -I "$ROOT/runtime")
    [[ $kind == entry ]] && flags+=(-fimplicit-init)
    [[ $kind == main ]] && flags+=(-x)
    (cd "$W" && cobc "${flags[@]}" -o "$n.c" "$cob" 2>&1 | grep -v -e _FORTIFY_SOURCE -e 'previous definition' >&2 || true)
    [[ -f "$c" ]] || { echo "build-wasm: cobc failed on $cob" >&2; return 1; }
    "$SDK/bin/clang" "${CFLAGS[@]}" -c "$c" -o "$o.tmp" && mv "$o.tmp" "$o"
    echo "  $(basename "$cob"): $(wc -l < "$cob") lines of COBOL -> $(wc -l < "$c") lines of C -> $(wc -c < "$o") bytes of wasm"
}
queue() {
    local cob="$1" kind="$2" o; o="$W/$(basename "${cob%.*}").o"
    OBJS+=("$o")
    if [[ -f "$o" && ! "$cob" -nt "$o" && ! "$RT/cobolc-abi.cpy" -nt "$o" ]]; then return; fi
    while (( $(jobs -rp | wc -l) >= JOBS )); do wait -n; done
    build "$cob" "$kind" &
    PIDS+=($!)
}
for f in "${ENTRIES[@]}"; do queue "$f" entry; done
for f in "${MAINS[@]}"; do queue "$f" main; done
for f in "${COBS[@]}"; do queue "$f" plain; done
for p in "${PIDS[@]}"; do wait "$p" || { echo "build-wasm: a compile failed" >&2; exit 1; }; done
cat "$W"/*.c 2>/dev/null | wc -l > "$W/c.lines"

# 3. link: our objects + libcob and GMP bitcode (LTO) + wasi-sdk's libc
LDFLAGS=(-Wl,-z,stack-size=33554432 -Wl,--max-memory=1073741824)
if [[ -n "$EXPORTS" ]]; then
    LDFLAGS+=(-mexec-model=reactor)
    IFS=, read -ra ex <<< "$EXPORTS"; for e in "${ex[@]}"; do LDFLAGS+=("-Wl,--export=$e"); done
fi
[[ -n "$IMPORTS" ]] && LDFLAGS+=("-Wl,--allow-undefined-file=$IMPORTS")
echo "  wasm-ld  -> $(basename "$OUT")"
"$SDK/bin/clang" "${CFLAGS[@]}" "${LDFLAGS[@]}" "${OBJS[@]}" "$OURO"/libcob/*.bc \
    "$OURO/lib/libgmp.a" "$OURO/lib/libshim.a" -o "$OUT"
ls -la "$OUT" | awk '{printf "  %s: %.1f MB of WebAssembly\n", $9, $5/1048576}'
