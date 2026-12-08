#!/usr/bin/env bash
# Fetch Freedoom (BSD-licensed DOOM game data) for tests/doom: freedoom1.wad
# and its license, into build/freedoom/. Pinned and checksummed.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/build/freedoom"
VER=0.13.0
SHA256=3f9b264f3e3ce503b4fb7f6bdcb1f419d93c7b546f4df3e874dd878db9688f59
URL="https://github.com/freedoom/freedoom/releases/download/v$VER/freedoom-$VER.zip"
[[ -f "$OUT/freedoom1.wad" ]] && exit 0
mkdir -p "$OUT"
curl -fsSL -o "$OUT/freedoom.zip" "$URL"
echo "$SHA256  $OUT/freedoom.zip" | sha256sum -c --quiet -
python3 - "$OUT" <<'PY'
import sys, zipfile
out = sys.argv[1]
z = zipfile.ZipFile(out + "/freedoom.zip")
for name, dest in (("freedoom-0.13.0/freedoom1.wad", "freedoom1.wad"), ("freedoom-0.13.0/COPYING.txt", "COPYING-freedoom.txt")):
    open(out + "/" + dest, "wb").write(z.read(name))
PY
rm "$OUT/freedoom.zip"
echo "freedoom: $OUT/freedoom1.wad"
