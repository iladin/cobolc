#!/usr/bin/env bash
# ROADMAP 23, stage 2: the translator compiles itself.
#
#   src/cobolc.cob --cobc -C--> C --cobolc (+ libcob, GMP, musl)--> COBOL --cobc--> build/ouro/stage2/cobolc2
#
# then stage 1 (build/cobolc) and stage 2 translate the same .ll, and the
# outputs must be byte-identical. Tables are shrunk first (sed, below): the
# full-size translator has ~180 MB of static tables and CC-MEM tops out at
# 256 MB, with libcob, GMP and the stack to fit beside them. The bound checks
# are shrunk with them, so an overflow is still a FATAL, never a scribble.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT="$ROOT/build/ouro/stage2"
OURO="$ROOT/build/ouro"
mkdir -p "$OUT"
TESTS=("${@:-tests/03_fib.c}")   # C tests whose IR both translators get

# 1. a translator with small tables
sed -e 's/BODY-LINE          PIC X(256) OCCURS 150000\./BODY-LINE          PIC X(256) OCCURS 20000./' \
    -e 's/IF BODY-N >= 150000/IF BODY-N >= 20000/' \
    -e 's/more than 150000 /more than 20000 /' \
    -e 's/INIT-LINE          PIC X(256) OCCURS 200000\./INIT-LINE          PIC X(256) OCCURS 20000./' \
    -e 's/IF INIT-N >= 200000/IF INIT-N >= 20000/' \
    -e 's/more than 200000 /more than 20000 /' \
    -e 's/SYM-ENTRY OCCURS 131072\./SYM-ENTRY OCCURS 32768./' \
    -e 's/IF SYM-N >= 131072/IF SYM-N >= 32768/' \
    "$ROOT/src/cobolc.cob" > "$OUT/cobolc.cob.new"
# (replaced only when it changed, so cobolc2 is rebuilt only when it must be)
cmp -s "$OUT/cobolc.cob.new" "$OUT/cobolc.cob" || mv "$OUT/cobolc.cob.new" "$OUT/cobolc.cob"
rm -f "$OUT/cobolc.cob.new"
for n in 20000 32768; do grep -q "$n" "$OUT/cobolc.cob" || { echo "stage2: table edit for $n did not apply" >&2; exit 1; }; done

# 2. COBOL -> C (cobc), C -> COBOL (cobolc), COBOL -> a.out (cobc)
COBSRC="$(ls -d "$OURO"/src/gnucobol3-*/ | head -1)"
if [[ ! -x "$OUT/cobolc2" || "$OUT/cobolc.cob" -nt "$OUT/cobolc2" ]]; then
    (cd "$OUT" && cobc -x -C -free -o cobolc.c cobolc.cob 2>&1 | grep -v -e FORTIFY -e previous || true)
    time COBOLC_CPPFLAGS="-I$COBSRC -I$OURO/cob-build -I$OURO/include -D_WASI_EMULATED_SIGNAL" \
        "$ROOT/bin/c2cob" --wasi --mem=256M "$OUT/cobolc.c" "$OURO"/libcob/*.bc \
        "$OURO/lib/libgmp.a" "$OURO/lib/libshim.a" -o "$OUT/cobolc2"
fi

# 3. the same IR through both translators
# (relative paths: under WASI, files resolve against the preopened ".")
fail=0
for T in "${TESTS[@]}"; do
    n="$(basename "${T%.c}")"
    "$ROOT/bin/c2cob" -k "$ROOT/$T" -o "$OUT/$n.x" > /dev/null
    COBOLC_MEM=4194304 "$ROOT/build/cobolc" "$OUT/$n.ll" "$OUT/$n.stage1.cob"
    s=$SECONDS
    (cd "$OUT" && COBOLC_ENV=COBOLC_MEM COBOLC_MEM=4194304 ./cobolc2 "$n.ll" "$n.stage2.cob") || true
    if cmp -s "$OUT/$n.stage1.cob" "$OUT/$n.stage2.cob"; then
        printf '  %-20s identical (%d lines, %d s)\n' "$n" "$(wc -l < "$OUT/$n.stage1.cob")" $((SECONDS - s))
    else
        printf '  %-20s DIFFERS\n' "$n"; diff "$OUT/$n.stage1.cob" "$OUT/$n.stage2.cob" | head -6 | sed 's/^/      /'
        fail=$((fail + 1))
    fi
done
[[ $fail == 0 ]] && echo "stage 2 agrees with stage 1. The snake has its tail." || { echo "stage 2: $fail differ" >&2; exit 1; }
