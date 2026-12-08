#!/usr/bin/env bash
# ROADMAP 23 (Ouroboros): GnuCOBOL's runtime, libcob, and the GMP it needs,
# built as wasm32 LLVM bitcode, so C that cobc generated can be compiled
# back to COBOL by cobolc together with the library it calls.
#
#   tools/build-libcob-bc.sh   -> build/ouro/{libcob/*.bc, lib/libgmp.a, lib/libshim.a, include/}
#
# Sources: Ubuntu's source packages for the installed gnucobol3 (3.1.2) and
# GMP (6.3.0), so libcob matches the cobc that generated the C. Needs
# deb-src enabled (the script does it with sudo) and wasi-libc (make wasi-libc).
#
# The cross build: tools/ouroboros/wcc is the "compiler". It compiles to
# wasm32 bitcode for real and checks a link honestly (llvm-link with
# libc.bc, fail on undefined functions), so configure's feature tests come
# out right without a wasm linker. tools/ouroboros/shim.c supplies the
# POSIX pieces WASI lacks (raise, signal, dlopen, getpid, getlogin).
set -euo pipefail
trap 'echo "build-libcob-bc: failed at line $LINENO: $BASH_COMMAND" >&2
      for l in "$OUT"/gmp-build/cfg.log "$OUT"/gmp-build/make.log "$OUT"/cob-build/cfg.log; do
          [[ -s "$l" ]] && { echo "--- tail of $l" >&2; tail -25 "$l" >&2; }; done' ERR
for t in clang llvm-link llvm-dis llvm-ar llvm-nm llvm-ranlib opt; do
    command -v "$t" > /dev/null || { echo "build-libcob-bc: $t not found (LLVM 18 tools, unversioned names)" >&2; exit 1; }
done
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/build/ouro"
SRC="$OUT/src"
WCC="$ROOT/tools/ouroboros/wcc"
[[ -f "$OUT/libcob/common.bc" ]] && exit 0
[[ -f "$ROOT/build/wasi/libc.bc" ]] || { echo "build-libcob-bc: run make wasi-libc first" >&2; exit 1; }
mkdir -p "$SRC" "$OUT/lib" "$OUT/include" "$OUT/libcob"

# 1. sources
echo "build-libcob-bc: sources (apt-get source gnucobol3 gmp)"
if [[ ! -d "$SRC/gnucobol3-3.1.2" ]] || ! ls -d "$SRC"/gmp-6.3.0* >/dev/null 2>&1; then
    if ! (cd "$SRC" && apt-get source -qq gnucobol3 gmp > "$OUT/apt-source.log" 2>&1); then
        # no deb-src configured: add one for this release, then retry
        . /etc/os-release
        printf 'Types: deb-src\nURIs: http://archive.ubuntu.com/ubuntu\nSuites: %s %s-updates\nComponents: main universe\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' \
            "$VERSION_CODENAME" "$VERSION_CODENAME" | sudo tee /etc/apt/sources.list.d/cobolc-src.sources > /dev/null
        sudo apt-get update -qq
        (cd "$SRC" && apt-get source -qq gnucobol3 gmp > "$OUT/apt-source.log" 2>&1) ||
            { cat "$OUT/apt-source.log" >&2; echo "build-libcob-bc: apt-get source failed (see above)" >&2; exit 1; }
    fi
fi
GMPSRC="$(ls -d "$SRC"/gmp-6.3.0*/ 2>/dev/null | head -1 || true)"
COBSRC="$SRC/gnucobol3-3.1.2"
if [[ -z "$GMPSRC" || ! -d "$COBSRC" ]]; then
    echo "build-libcob-bc: expected gnucobol3-3.1.2 and gmp-6.3.0 sources; apt-get source gave:" >&2
    ls "$SRC" >&2; cat "$OUT/apt-source.log" >&2 2>/dev/null || true; exit 1
fi

# 2. the shim
"$WCC" -c "$ROOT/tools/ouroboros/shim.c" -o "$OUT/shim.o"
llvm-ar rcs "$OUT/lib/libshim.a" "$OUT/shim.o"

# 3. GMP, portable C (no assembly). The dfsg tarball has no doc/.
mkdir -p "$GMPSRC/doc"
[[ -f "$GMPSRC/doc/Makefile.in" ]] || printf 'all:\ninstall:\nclean:\ncheck:\ndistclean:\n' > "$GMPSRC/doc/Makefile.in"
rm -rf "$OUT/gmp-build" && mkdir -p "$OUT/gmp-build"
(cd "$OUT/gmp-build" && "$GMPSRC/configure" --host=none-unknown-linux --build=x86_64-pc-linux-gnu \
    --disable-assembly --disable-shared --enable-static CC="$WCC" CC_FOR_BUILD=gcc \
    AR=llvm-ar NM=llvm-nm RANLIB=llvm-ranlib ac_cv_func_raise=yes LIBS="-L$OUT/lib -lshim" > cfg.log 2>&1 &&
    make -j"$(nproc)" -s > make.log 2>&1)
cp "$OUT/gmp-build/gmp.h" "$OUT/include/"
cp "$OUT/gmp-build/.libs/libgmp.a" "$OUT/lib/"

# 4. libcob: configure (for config.h), then compile its sources directly
#    (Debian's patches make the autotools want to regenerate; skip them)
rm -rf "$OUT/cob-build" && mkdir -p "$OUT/cob-build"
(cd "$OUT/cob-build" && "$COBSRC/configure" --host=wasm32-unknown-none --build=x86_64-pc-linux-gnu \
    --disable-shared --enable-static --disable-nls --without-db --without-curses --without-xml2 \
    --without-json --with-dl --with-math=gmp CC="$WCC" CPPFLAGS="-I$OUT/include" \
    LDFLAGS="-L$OUT/lib" LIBS="-lshim" AR=llvm-ar NM=llvm-nm RANLIB=llvm-ranlib \
    ac_cv_func_fcntl=no > cfg.log 2>&1)
# configure can't run test programs when cross-compiling, so it *assumes*
# long is 64 bits and leaves "#define COB_LI_IS_LL $COB_LI_IS_LL" behind.
# On wasm32, long is 32 bits: say so, or every move of a decimal into a
# 64-bit binary field keeps 32 bits (mpz_get_ui). Any other $placeholder fails.
sed -i -e 's|^#define COB_LI_IS_LL .*|/* #undef COB_LI_IS_LL (wasm32: long is 32 bits) */|' \
       -e 's|^#define COB_32_BIT_LONG .*|#define COB_32_BIT_LONG 1|' "$OUT/cob-build/config.h"
if grep -n '\$' "$OUT/cob-build/config.h"; then
    echo "build-libcob-bc: unsubstituted configure values in config.h (above)" >&2; exit 1
fi
# WASI has no file locks (fcntl exists for F_GETFL only), hence fcntl=no above.
# libcob reads errno after a *successful* fopen; wasi-libc's isatty probe
# leaves ENOTTY there, so fopen goes through the shim, which restores errno.
for f in call cobgetopt common fileio intrinsic mlio move numeric reportio screenio strings termio; do
    "$WCC" -c -DHAVE_CONFIG_H -I"$OUT/cob-build" -I"$COBSRC" -I"$COBSRC/lib" -I"$OUT/cob-build/lib" \
        -I"$OUT/include" -DLOCALEDIR=\"/usr/share/locale\" -Wno-error=implicit-function-declaration \
        -Dfopen=cobolc_shim_fopen "$COBSRC/libcob/$f.c" -o "$OUT/libcob/$f.bc"
done
echo "libcob bitcode: $OUT/libcob ($(ls "$OUT"/libcob/*.bc | wc -l) files), GMP: $OUT/lib/libgmp.a"
