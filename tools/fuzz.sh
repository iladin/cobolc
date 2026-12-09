#!/usr/bin/env bash
# Differential fuzzing with Csmith (ROADMAP milestone 19).
#
#   tools/fuzz.sh [COUNT] [FIRST_SEED]      default: 100 seeds from 1
#   JOBS=2 CSMITH_FLAGS="--no-bitfields" tools/fuzz.sh 1000
#
# Each seed: csmith writes a random, UB-free C program that prints a
# checksum of its globals. It's built natively as ILP32 (gcc -m32
# -malign-double: 32-bit pointers and longs, 8-byte-aligned 64-bit fields,
# like wasm32) and through cobolc, and the outputs must match.
# Csmith's minimal mode needs only putchar, so the stand-in libc will do.
# Needs: csmith, libcsmith-dev, gcc-multilib.
#
# Interesting seeds land in build/fuzz/: SEED.c plus a .why file.
#   MISMATCH  different output (a miscompile, or a test-harness difference)
#   CFAIL     cobolc or cobc failed
#   CRASH     the COBOL build exited non-zero
#   TIMEOUT   the COBOL build ran past $COB_TIMEOUT s (native had < $NATIVE_TIMEOUT s)
#
# NATIVE_TIMEOUT (default 1 s) skips seeds whose native build runs longer:
# COBOL is 30-100x slower. Retry those with NATIVE_TIMEOUT=10 COB_TIMEOUT=900.
# Each run's log is build/fuzz/run-FIRST-LAST.log (and last-run.log).
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COUNT="${1:-100}"; FIRST="${2:-1}"
JOBS="${JOBS:-$(nproc)}"
COB_TIMEOUT="${COB_TIMEOUT:-60}"
NATIVE_TIMEOUT="${NATIVE_TIMEOUT:-1}"
OUT="$ROOT/build/fuzz"; mkdir -p "$OUT"
export CPP="-DCSMITH_MINIMAL -DNO_PRINTF -I $ROOT/tools/csmith -I /usr/include/csmith"
export ROOT OUT COB_TIMEOUT NATIVE_TIMEOUT CSMITH_FLAGS="${CSMITH_FLAGS:-}"

one() {
    local seed=$1 w; w="$(mktemp -d)"
    trap 'rm -rf "$w"' RETURN
    # shellcheck disable=SC2086
    csmith --seed "$seed" $CSMITH_FLAGS > "$w/s.c" 2>/dev/null || { echo "SKIP $seed csmith"; return; }
    # shellcheck disable=SC2086
    gcc -m32 -malign-double -O0 -w $CPP "$w/s.c" -o "$w/n" 2>/dev/null || { echo "SKIP $seed native-build"; return; }
    timeout "$NATIVE_TIMEOUT" "$w/n" > "$w/n.out" 2>/dev/null || { echo "SKIP $seed native-run"; return; }
    if ! COBOLC_CPPFLAGS="$CPP" "$ROOT/bin/c2cob" "$w/s.c" -o "$w/c" > /dev/null 2> "$w/err"; then
        cp "$w/s.c" "$OUT/$seed.c"; grep -v "warning:\|^ *[0-9]* |\|^ *|\|note:\|generated\.$\|^In file\|^ *from " "$w/err" | head -20 > "$OUT/$seed.why"
        echo "CFAIL $seed $(head -1 "$OUT/$seed.why")"; return
    fi
    timeout "$COB_TIMEOUT" "$w/c" > "$w/c.out" 2> "$w/c.err"; local rc=$?
    if [[ $rc == 124 ]]; then cp "$w/s.c" "$OUT/$seed.c"; echo timeout > "$OUT/$seed.why"; echo "TIMEOUT $seed"; return; fi
    if [[ $rc != 0 ]]; then cp "$w/s.c" "$OUT/$seed.c"; { echo "exit $rc"; head -5 "$w/c.err"; } > "$OUT/$seed.why"; echo "CRASH $seed exit $rc"; return; fi
    if ! cmp -s "$w/n.out" "$w/c.out"; then
        cp "$w/s.c" "$OUT/$seed.c"; { echo "native: $(cat "$w/n.out")"; echo "cobol:  $(cat "$w/c.out")"; } > "$OUT/$seed.why"
        echo "MISMATCH $seed"; return
    fi
    echo "OK $seed"
}
export -f one

make -s -C "$ROOT" all > /dev/null
seq "$FIRST" $((FIRST + COUNT - 1)) | xargs -P "$JOBS" -I{} bash -c 'one {}' | tee "$OUT/run-$FIRST-$((FIRST + COUNT - 1)).log" "$OUT/last-run.log" |
    awk '{ n[$1]++; if ($1 != "OK" && $1 != "SKIP") print } END {
        printf "\n%d seeds: %d ok, %d skipped", NR, n["OK"], n["SKIP"]
        for (k in n) if (k != "OK" && k != "SKIP") printf ", %d %s", n[k], k
        printf "\n" }'
