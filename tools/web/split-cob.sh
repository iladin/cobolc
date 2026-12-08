#!/usr/bin/env bash
# split-cob.sh FILE.cob N OUTDIR: cut cobolc's output into about N files at
# END PROGRAM boundaries, in order. Each program stands alone (they share
# only EXTERNAL storage and static CALLs), so cobc and clang can work on the
# parts in parallel, and a part that didn't change needn't be rebuilt.
set -euo pipefail
IN="$1"; N="$2"; OUT="$3"
mkdir -p "$OUT"
total=$(wc -l < "$IN")
base="$(basename "${IN%.cob}")"
rm -f "$OUT/$base"-*.new
awk -v n="$N" -v total="$total" -v out="$OUT" -v base="$base" '
  NR == 1 { hdr = $0; part = 1; file = sprintf("%s/%s-%02d.cob.new", out, base, part); print hdr > file; next }
  { print > file }
  /^END PROGRAM/ && part < n && NR >= total * part / n {
    close(file); part++; file = sprintf("%s/%s-%02d.cob.new", out, base, part); print hdr > file
  }' "$IN"
# keep parts that came out the same (their objects stay valid), replace the
# rest, and drop parts an earlier split had that this one doesn't
for t in "$OUT/$base"-*.cob; do [[ -f "$t.new" ]] || rm -f "$t"; done
for f in "$OUT/$base"-*.cob.new; do
    t="${f%.new}"
    if cmp -s "$f" "$t"; then rm "$f"; else mv "$f" "$t"; fi
done
