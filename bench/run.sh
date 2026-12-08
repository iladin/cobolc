#!/usr/bin/env bash
# make bench: time each benchmark through COBOL and natively (gcc -O0, which
# flatters us), best of $RUNS, and check both print the same thing.
#   bench/run.sh            the quick set (bench/*.c)
#   bench/run.sh --lua      also build and run Lua on COBOL (minutes)
cd "$(dirname "$0")/.."
RUNS="${RUNS:-3}"
LUA=0; [[ "${1:-}" == --lua ]] && LUA=1
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
TIMEFORMAT=%R

best() {   # best-of-$RUNS wall time of "$@", stdout to $work/last.out
    local b="" t
    for ((r = 0; r < RUNS; r++)); do
        t=$( { time "$@" > "$work/last.out" 2>/dev/null; } 2>&1 )
        b=$(awk -v a="$b" -v t="$t" 'BEGIN { print (a == "" || t < a) ? t : a }')
    done
    echo "$b"
}
row() {    # name, cobol binary, native binary
    local c n ok
    c=$(best "$2"); cp "$work/last.out" "$work/c.out"
    n=$(best "$3")
    cmp -s "$work/c.out" "$work/last.out" && ok="" || ok=" **MISMATCH**"
    printf '| %s | %s s | %s s | %s |%s\n' "$1" "$c" "$n" \
        "$(awk -v c="$c" -v n="$n" 'BEGIN { if (n >= 0.05) printf "%d×", c / n; else printf "—" }')" "$ok"
}

echo "cobolc bench, $(date -u +%Y-%m-%d), $(git rev-parse --short HEAD)"
echo "$(nproc) CPU: $(awk -F': ' '/model name/ { print $2; exit }' /proc/cpuinfo); cobc $(cobc --version | awk 'NR==1 { print $NF }'); best of $RUNS"
echo
echo "| benchmark | COBOL | native -O0 | ratio (when native ≥ 0.05 s) |"
echo "|---|---|---|---|"
for src in bench/*.c; do
    name="$(basename "${src%.c}")"
    bin/c2cob "$src" -o "$work/$name.cob" 2>/dev/null || { echo "| $name | COMPILE FAILED | | |"; continue; }
    gcc -O0 -w "$src" -o "$work/$name.nat"
    row "$name" "$work/$name.cob" "$work/$name.nat"
done
if [[ $LUA == 1 ]]; then
    t=$( { time bin/c2cob --wasi tests/wasi/04_lua.c -o "$work/lua.cob" 2>/dev/null; } 2>&1 )
    gcc -O0 -w -Ithird_party/lua tests/wasi/04_lua.c -o "$work/lua.nat" -lm
    row "lua (wasi/04_lua)" "$work/lua.cob" "$work/lua.nat"
    echo "| lua build (c2cob, all stages) | $t s | | |"
fi
