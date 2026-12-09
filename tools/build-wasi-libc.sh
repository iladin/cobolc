#!/usr/bin/env bash
# Build wasi-libc (musl underneath) as LLVM *bitcode*, so cobolc can compile
# the real C library to COBOL along with your program.
#
#   tools/build-wasi-libc.sh            -> build/wasi/{libc.bc,include/}
#
# Needs: git, cmake, clang, llvm-ar, llvm-link (LLVM 18 tested).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/build/wasi"
WORK="$ROOT/build/wasi-src"
REPO="https://github.com/WebAssembly/wasi-libc.git"
COMMIT="${WASI_LIBC_COMMIT:-4555ea580bdf56eca2412e6ef52fc1a80a3cf127}"

mkdir -p "$OUT" "$WORK"
if [[ ! -d "$WORK/src/.git" ]]; then
    git clone -q "$REPO" "$WORK/src"
fi
git -C "$WORK/src" fetch -q --depth 1 origin "$COMMIT" 2>/dev/null || true
git -C "$WORK/src" checkout -q "$COMMIT"

# Full LTO makes every object file LLVM bitcode instead of wasm. The static
# libc uses the "no long double" printf, so no 128-bit floats get dragged in.
cmake -S "$WORK/src" -B "$WORK/build" -G "Unix Makefiles" \
    -DCMAKE_C_COMPILER=clang -DCMAKE_AR="$(command -v llvm-ar)" \
    -DCMAKE_NM="$(command -v llvm-nm)" -DCMAKE_RANLIB="$(command -v llvm-ranlib)" \
    -DLTO=full -DBUILD_SHARED=OFF -DSETJMP=OFF -DBINDINGS_TARGET=OFF > "$WORK/cmake.log"
make -s -C "$WORK/build" -j"$(nproc)" c-static > "$WORK/make.log" 2>&1

# Unpack, keep only bitcode (a couple of objects are hand-written assembly),
# and link it all into one module. Dead code is stripped per program later.
rm -rf "$WORK/objs" && mkdir -p "$WORK/objs"
(cd "$WORK/objs" && llvm-ar x "$WORK/build/libc-static.a")
bc=()
for f in "$WORK"/objs/*; do
    [[ "$(head -c 2 "$f")" == "BC" ]] && bc+=("$f")
done
llvm-link "${bc[@]}" -o "$OUT/libc.bc"

# The long double printf/scanf (musl's own, with binary128 arithmetic): c2cob
# links it over libc.bc's with llvm-link --override when a program uses fp128.
make -s -C "$WORK/build" -j"$(nproc)" c-printscan-long-double >> "$WORK/make.log" 2>&1
rm -rf "$WORK/ld-objs" && mkdir -p "$WORK/ld-objs"
(cd "$WORK/ld-objs" && llvm-ar x "$WORK/build/libc-top-half/libc-printscan-long-double.a")
llvm-link "$WORK"/ld-objs/* -o "$OUT/printscan-ld.bc"
rm -rf "$OUT/include"
cp -r "$WORK/build/sysroot/include/wasm32-wasip1" "$OUT/include"
echo "wasi-libc bitcode: $OUT/libc.bc (${#bc[@]} objects), headers: $OUT/include"
