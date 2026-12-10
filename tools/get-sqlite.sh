#!/usr/bin/env bash
# Fetch the SQLite amalgamation (public domain) for tests/sqlite: sqlite3.c and
# sqlite3.h, into build/sqlite/. Pinned, and checked against sqlite.org's
# published SHA3-256.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/build/sqlite"
VER=3550000          # 3.55.0
YEAR=2026
SHA3=d1ae05ff834bde94ce8d795034d3727ea12fae09711b96703539ba580b824214
URL="https://www.sqlite.org/$YEAR/sqlite-amalgamation-$VER.zip"
[[ -f "$OUT/sqlite3.c" ]] && exit 0
mkdir -p "$OUT"
curl -fsSL -o "$OUT/sqlite.zip" "$URL"
got=$(openssl dgst -sha3-256 -r "$OUT/sqlite.zip" | cut -d' ' -f1)
if [[ "$got" != "$SHA3" ]]; then
    echo "cobolc: get-sqlite: SHA3-256 mismatch for $URL (got $got). Check the pin in $0." >&2
    rm -f "$OUT/sqlite.zip"; exit 1
fi
python3 -I - "$OUT" "$VER" <<'PY'
import sys, zipfile
out, ver = sys.argv[1], sys.argv[2]
z = zipfile.ZipFile(out + "/sqlite.zip")
for f in ("sqlite3.c", "sqlite3.h"):
    open(out + "/" + f, "wb").write(z.read("sqlite-amalgamation-%s/%s" % (ver, f)))
PY
rm "$OUT/sqlite.zip"
echo "sqlite: $OUT/sqlite3.c"
