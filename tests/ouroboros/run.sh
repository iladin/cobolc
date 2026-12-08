#!/usr/bin/env bash
# ROADMAP 23: the ouroboros. Each tests/ouroboros/NAME.cob is a COBOL program
# that goes the long way round:
#
#   COBOL --cobc -C--> C --+ libcob + GMP (as C)--cobolc--> COBOL --cobc--> C --cc--> a.out
#
# i.e. GnuCOBOL's own runtime library, compiled to COBOL, runs the program.
# It must exit 42; NAME.out, if present, is its exact stdout.
cd "$(dirname "$0")/../.."
OURO=build/ouro
COBSRC="$(realpath $OURO/src/gnucobol3-3.1.2)"
CPP="-I$COBSRC -I$(realpath $OURO/cob-build) -I$(realpath $OURO/include) -D_WASI_EMULATED_SIGNAL"
pass=0; fail=0; failed=()
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
for src in tests/ouroboros/${ONLY:-[0-9]*}.cob; do
    name="$(basename "${src%.cob}")"
    if ! (cobc -x -C -free -o "$work/$name.c" "$src" 2> "$work/$name.err" &&
          COBOLC_CPPFLAGS="$CPP" bin/c2cob --wasi --mem=32M "$work/$name.c" $OURO/libcob/*.bc \
              $OURO/lib/libgmp.a $OURO/lib/libshim.a -o "$work/$name" 2>> "$work/$name.err"); then
        printf '  %-16s COMPILE FAILED\n' "$name"; grep -v "warning\|^ *[0-9]* |\|^ *|\|note:\|generated\|^In file\|^ *from" "$work/$name.err" | head -5 | sed 's/^/      /'
        fail=$((fail+1)); failed+=("$name"); continue
    fi
    mkdir -p "$work/$name.cwd"
    (cd "$work/$name.cwd" && "$work/$name" > "$work/$name.stdout" 2> "$work/$name.stderr" < /dev/null); rc=$?
    ok=1; why=""
    [[ $rc == 42 ]] || { ok=0; why="exit $rc, wanted 42"; }
    if [[ -f "tests/ouroboros/$name.out" ]] && ! cmp -s "tests/ouroboros/$name.out" "$work/$name.stdout"; then
        ok=0; why="${why:+$why; }stdout differs"; cp "$work/$name.stdout" "tests/ouroboros/$name.out.actual"
    fi
    if [[ $ok == 1 ]]; then printf '  %-16s PASS\n' "$name"; pass=$((pass+1))
    else printf '  %-16s FAIL (%s)\n' "$name" "$why"; fail=$((fail+1)); failed+=("$name"); fi
done
echo
if [[ $fail == 0 ]]; then echo "ALL $pass TESTS PASSED. STOP RUN. (Twice: once in each direction.)"
else echo "$pass passed, $fail failed: ${failed[*]}"; exit 1; fi
