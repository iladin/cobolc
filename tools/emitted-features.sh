#!/usr/bin/env bash
# emitted-features.sh -- which COBOL features does cobolc actually emit?
#
# Translates every test in tests/ to COBOL (c2cob -S) and greps the result and
# the runtime (runtime/*.cob, linked into every program) for the constructs the
# 2026-12-11 COBOL feature audit asked about (issue #1, docs/AUDIT.md). Prints
# one row per feature: generated-code lines, runtime lines, and the status that
# follows: E (emitted) or - (not emitted). Lexical, like the audit itself:
# a pattern can miss a form, so a 0 is "not seen", and docs/AUDIT.md says how
# each one was checked by hand.
#
# usage: tools/emitted-features.sh [DIR]    (DIR keeps the generated .cob files)
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-$(mktemp -d)}"; mkdir -p "$OUT"
for src in tests/[0-9]*.c; do
    name="$(basename "${src%.c}")"
    [[ -f "$OUT/$name.cob" ]] && continue
    flags=(); first="$(head -1 "$src")"
    if [[ "$first" == "// c2cob: "* ]]; then for w in ${first#// c2cob: }; do flags+=("$w"); done; fi
    extra=(); [[ -f "tests/$name.ll" ]] && extra=("tests/$name.ll")
    bin/c2cob -S "${flags[@]}" "$src" "${extra[@]}" -o "$OUT/$name.cob" 2>/dev/null \
        || echo "emitted-features: $name did not translate (skipped)" >&2
done
GEN=("$OUT"/*.cob)
RT=(runtime/*.cob runtime/*.cpy)
count() {   # count PATTERN FILES...: matching non-comment lines
    local pat="$1"; shift
    cat "$@" | grep -v '^ *\*>' | grep -Eci -- "$pat" || true
}
row() {   # row ID "what" PATTERN
    local g r st
    g=$(count "$3" "${GEN[@]}"); r=$(count "$3" "${RT[@]}")
    if (( g + r > 0 )); then st=E; else st=-; fi
    printf '%-8s %-44s %8s %8s   %s\n' "$1" "$2" "$g" "$r" "$st"
}
printf '%-8s %-44s %8s %8s   %s\n' ID feature generated runtime status
row D10 "OCCURS on a group (a 05 with OCCURS, no PIC)" '^ *[0-9]+ +[A-Z0-9-]+ +OCCURS +[0-9]+( +TIMES)? *\.?$'
row D11 "OCCURS under OCCURS (VHN in VH-E: 2-D)"     'REDEFINES +VH +USAGE .*OCCURS'
row D19 "VALUE on a group, VALUE ALL, VALUE figurative" 'VALUE +(IS +)?(ALL|ZEROE?S?|SPACES?|LOW-VALUES?|HIGH-VALUES?|QUOTES?)\b'
row M02 "numeric display MOVEd to alphanumeric"      'MOVE +BN-NINE +TO +FM-DS'
row M03 "group MOVE (BN-ROW is a group)"            'MOVE +BN-ROW'
row M17 "figurative constants"                      '\b(ZEROE?S?|SPACES?|LOW-VALUES?|HIGH-VALUES?|QUOTES?)\b'
row K08 "comparison with a figurative constant"     '(=|EQUAL( TO)?) *(SPACES?|ZEROE?S?|LOW-VALUES?|HIGH-VALUES?)\b'
row R02 "LENGTH OF"                                 'LENGTH +OF'
row T08 "INSPECT ... REPLACING"                     'INSPECT .*REPLACING'
row T09 "INSPECT ... CONVERTING"                    'INSPECT .*CONVERTING'
row T10 "INSPECT ... BEFORE/AFTER INITIAL"          '(BEFORE|AFTER) +INITIAL'
row A02 "ADD/SUBTRACT/MULTIPLY ... GIVING"          '^ *(ADD|SUBTRACT|MULTIPLY) .*GIVING'
row A03 "MULTIPLY ... BY in place"                  '^ *MULTIPLY '
row A04 "DIVIDE INTO/BY in place"                   '^ *DIVIDE [^G]*$'
row F11 "OPEN I-O / EXTEND"                         'OPEN +(I-O|EXTEND)'
row F15 "WRITE"                                     '^ *WRITE '
row N08 "USAGE COMP / BINARY / COMP-4 (not BINARY-x)" '(USAGE +(IS +)?)?\b(COMP|COMPUTATIONAL|BINARY|COMP-4)\b *(\.|$| VALUE)'
row O06 "plain ACCEPT (console)"                    '^ *ACCEPT +[A-Z0-9-]+ *\.?$'
row O07 "ACCEPT/DISPLAY environment or arguments"   '(ACCEPT .*FROM|UPON) +(ENVIRONMENT|ARGUMENT)'
row R03 "ADDRESS OF"                                'ADDRESS +OF'
row N12 "USAGE POINTER"                             'USAGE +(IS +)?(PROGRAM-|PROCEDURE-|FUNCTION-)?POINTER'
row P-NEW-1 "THREAD-LOCAL-STORAGE SECTION"          'THREAD-LOCAL-STORAGE'
