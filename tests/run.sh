#!/usr/bin/env bash
# Every test is a C program that must exit 42. If tests/NAME.out exists,
# stdout must match it byte for byte. If tests/NAME.in exists, it is stdin;
# a directory tests/NAME.files/ is copied into the test's scratch dir, and
# tests/NAME.cob and tests/NAME.cbl (hand-written COBOL) and tests/NAME.ll (hand-written LLVM IR) are linked into the program.
# tests/NAME.args holds command-line arguments (one line, split on spaces) and
# tests/NAME.env holds KEY=VALUE lines added to the environment.
# Each test runs in its own empty scratch directory.
cd "$(dirname "$0")/.."
DIR="${1:-tests}"
FLAGS=()
[[ "$(basename "$DIR")" == wasi ]] && FLAGS=(--wasi)   # tests/wasi: the real libc
shopt -s nullglob
pass=0; fail=0; failed=()
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
for src in "$DIR"/[0-9]*.c; do
    name="$(basename "${src%.c}")"
    flags=("${FLAGS[@]}")
    # a first line of "// c2cob: FLAGS" adds flags (--wasi: the real libc; --mem=32M)
    first="$(head -1 "$src")"
    # (unquoted on purpose: globs like third_party/doomgeneric/*.c expand, from the repo root)
    if [[ "$first" == "// c2cob: "* ]]; then for w in ${first#// c2cob: }; do flags+=("$w"); done; fi
    extra=(); [[ -f "$DIR/$name.cob" ]] && extra=("$DIR/$name.cob")   # hand-written COBOL to link in
    [[ -f "$DIR/$name.cbl" ]] && extra+=("$DIR/$name.cbl")   # and legacy COBOL (its first line can carry cobc flags)
    [[ -f "$DIR/$name.ll" ]] && extra+=("$DIR/$name.ll")   # hand-written LLVM IR to link in
    if ! bin/c2cob "${flags[@]}" "$src" "${extra[@]}" -o "$work/$name" 2> "$work/$name.err"; then
        printf '  %-16s COMPILE FAILED\n' "$name"; sed 's/^/      /' "$work/$name.err" | head -5
        fail=$((fail+1)); failed+=("$name"); continue
    fi
    # stdin is NAME.in if present (else empty); cwd is a scratch dir, so file tests can't litter the repo
    input=/dev/null; [[ -f "$DIR/$name.in" ]] && input="$(realpath "$DIR/$name.in")"
    mkdir -p "$work/$name.cwd"
    # data files: everything in tests/NAME.files/ is copied into the scratch dir
    [[ -d "$DIR/$name.files" ]] && cp -r "$DIR/$name.files/." "$work/$name.cwd/"
    args=(); [[ -f "$DIR/$name.args" ]] && read -ra args < "$DIR/$name.args"
    envs=(); [[ -f "$DIR/$name.env" ]] && mapfile -t envs < "$DIR/$name.env"
    (cd "$work/$name.cwd" && env "${envs[@]}" "$work/$name" "${args[@]}" < "$input" > "$work/$name.stdout" 2> "$work/$name.stderr"); rc=$?
    ok=1; why=""
    [[ $rc == 42 ]] || { ok=0; why="exit $rc, wanted 42"; }
    if [[ -f "$DIR/$name.out" ]] && ! cmp -s "$DIR/$name.out" "$work/$name.stdout"; then
        ok=0; why="${why:+$why; }stdout differs"
        cp "$work/$name.stdout" "$DIR/$name.out.actual"
    fi
    if [[ $ok == 1 ]]; then printf '  %-16s PASS\n' "$name"; pass=$((pass+1))
    else printf '  %-16s FAIL (%s)\n' "$name" "$why"; fail=$((fail+1)); failed+=("$name"); fi
done
echo
if [[ $pass == 0 && $fail == 0 ]]; then echo "No tests in $DIR. (Nothing pending: write the next milestone's test first.)"; exit 0; fi
if [[ $fail == 0 ]]; then echo "ALL $pass TESTS PASSED. STOP RUN."
else echo "$pass passed, $fail failed: ${failed[*]}"; exit 1; fi
