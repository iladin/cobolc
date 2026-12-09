#!/usr/bin/env bash
# gcc's C torture execute tests through cobolc (Phase 3, ROADMAP 24).
#
#   tools/get-torture.sh                    once: fetch the tests (gcc 14.2.0)
#   tools/torture.sh [PATTERN]              default: every execute/*.c
#   tools/torture.sh @names.txt             the tests named in a file, one per line
#   JOBS=2 tools/torture.sh 'pr4*'
#
# Each test is self-checking: it calls abort() or exits non-zero when wrong.
# It's built natively (gcc -m32 -malign-double, ILP32 like wasm32, and clang
# -m32) and must pass there; then through cobolc with the stand-in libc, or with the real
# one (--wasi) when the stand-in lacks a function it calls. The flags of the
# test's dg-options / dg-additional-options go to both. Results:
#   OK        exit 0 and the same stdout as native
#   SKIP      a native build or run failed (target-specific, or undefined
#             behaviour that gcc and clang read differently)
#   REJECT    clang rejects it (GNU C clang lacks: nested functions, ...)
#   FATAL     cobolc refuses it, loudly (the message says which ROADMAP item)
#   CFAIL     another build failure (cobc, gcc, link)
#   FAIL      the COBOL build exited non-zero: a wrong answer, or a crash
#   MISMATCH  exit 0, different stdout
#   TIMEOUT   the COBOL build ran past $COB_TIMEOUT s
# Failures keep NAME.c and NAME.why in build/torture/results/; the log is
# build/torture/last-run.log.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PAT="${1:-*}"
JOBS="${JOBS:-$(nproc)}"
export COB_TIMEOUT="${COB_TIMEOUT:-120}"
export SRC="$ROOT/build/torture/gcc-src/gcc/testsuite/gcc.c-torture/execute"
export OUT="$ROOT/build/torture/results"; mkdir -p "$OUT"
export ROOT
[[ -d "$SRC" ]] || { echo "torture.sh: no tests; run tools/get-torture.sh first" >&2; exit 1; }
# clang 16+ makes these errors; gcc 14's torture tests mark them -fpermissive
export PERMISSIVE="-Wno-error=implicit-function-declaration -Wno-error=implicit-int -Wno-error=int-conversion -Wno-error=incompatible-pointer-types -Wno-error=return-type -Wno-error=incompatible-function-pointer-types"

one() {
    local f=$1 name w flags=() opt
    name="$(basename "$f" .c)"; w="$(mktemp -d)"
    trap 'rm -rf "$w"' RETURN
    # the -f/-std options a test asks for (dg-options, dg-additional-options)
    for opt in $(grep -ohE 'dg-(additional-)?options "[^"]*"' "$f" | sed -E 's/.*"([^"]*)"/\1/'); do
        case "$opt" in -fwrapv|-fno-strict-aliasing|-fgnu89-inline|-std=*|-fsigned-char|-funsigned-char) flags+=("$opt");; esac
    done
    gcc -m32 -malign-double -O1 -w -fpermissive "${flags[@]}" "$f" -o "$w/n" -lm > /dev/null 2>&1 || { echo "SKIP $name native-build"; return; }
    timeout 10 "$w/n" > "$w/n.out" 2>/dev/null || { echo "SKIP $name native-run"; return; }
    # and with clang, cobolc's own front end: a test that leans on gcc's
    # reading of undefined behaviour (20031003-1: (int)2147483648.0f) fails here
    clang -m32 -O1 -w $PERMISSIVE "${flags[@]}" "$f" -o "$w/k" -lm > /dev/null 2>&1 || { echo "SKIP $name clang-build"; return; }
    timeout 10 "$w/k" > /dev/null 2>&1 || { echo "SKIP $name clang-run"; return; }
    local mode=""
    COBOLC_CPPFLAGS="-w $PERMISSIVE ${flags[*]}" "$ROOT/bin/c2cob" "$f" -o "$w/c" > /dev/null 2> "$w/err"; local b=$?
    if [[ $b != 0 ]] && grep -q "undefined reference to \`c_\|\.h' file not found" "$w/err"; then
        # the stand-in libc lacks a function or a header: build with the real one
        mode=" (wasi)"
        COBOLC_CPPFLAGS="-w $PERMISSIVE ${flags[*]}" "$ROOT/bin/c2cob" --wasi "$f" -o "$w/c" > /dev/null 2> "$w/err"; b=$?
    fi
    if [[ $b != 0 ]]; then
        cp "$f" "$OUT/$name.c"
        grep -v "warning:\|^ *[0-9]* |\|^ *|\|note:\|generated\.$\|^In file\|^ *from \|FORTIFY" "$w/err" | head -20 > "$OUT/$name.why"
        if grep -q "cobolc:" "$OUT/$name.why"; then echo "FATAL $name$mode $(grep -m1 "cobolc:" "$OUT/$name.why" | cut -c1-150)"
        elif grep -q "error:" "$w/err" && ! grep -q "\.cob:\|cobc" "$w/err"; then echo "REJECT $name $(grep -m1 "error:" "$w/err" | sed 's/.*error: //' | cut -c1-120)"
        else echo "CFAIL $name$mode $(head -1 "$OUT/$name.why" | cut -c1-150)"; fi
        return
    fi
    timeout "$COB_TIMEOUT" "$w/c" > "$w/c.out" 2> "$w/c.err"; local rc=$?
    if [[ $rc == 124 ]]; then cp "$f" "$OUT/$name.c"; echo timeout > "$OUT/$name.why"; echo "TIMEOUT $name$mode"; return; fi
    if [[ $rc != 0 ]]; then cp "$f" "$OUT/$name.c"; { echo "exit $rc"; head -5 "$w/c.err"; } > "$OUT/$name.why"; echo "FAIL $name$mode exit $rc"; return; fi
    if ! cmp -s "$w/n.out" "$w/c.out"; then
        cp "$f" "$OUT/$name.c"; { echo "native:"; head -5 "$w/n.out"; echo "cobol:"; head -5 "$w/c.out"; } > "$OUT/$name.why"
        echo "MISMATCH $name$mode"; return
    fi
    echo "OK $name$mode"
}
export -f one

make -s -C "$ROOT" all > /dev/null
if [[ "$PAT" == @* ]]; then sed "s|.*|$SRC/&.c|" "${PAT#@}"; else ls "$SRC"/$PAT.c; fi | xargs -P "$JOBS" -I{} bash -c 'one {}' | tee "$ROOT/build/torture/last-run.log" |
    awk '{ n[$1]++; if ($1 != "OK" && $1 != "SKIP") print } END {
        printf "\n%d tests: %d ok, %d skipped", NR, n["OK"], n["SKIP"]
        for (k in n) if (k != "OK" && k != "SKIP") printf ", %d %s", n[k], k
        printf "\n" }'
