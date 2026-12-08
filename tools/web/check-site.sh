#!/usr/bin/env bash
# check-site.sh doom|translator|browser: what the pages workflow checks before
# it publishes build/site.
#   doom        DOOM in WebAssembly draws frame 60 of Freedoom's demo with the
#               native build's hash (node, tools/web/doom-verify.mjs)
#   translator  the translator in WebAssembly writes the same COBOL as the
#               native one, for every example on the page
#   browser     the page loads without errors, and its live compiler works
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"
case "${1:?doom|translator|browser}" in
  doom)
    rc=0; node tools/web/doom-verify.mjs build/web/doom.wasm build/freedoom/freedoom1.wad || rc=$?
    [[ $rc == 42 ]] ;;
  translator)
    W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
    for ll in build/site/data/examples/*.ll; do
        cp "$ll" "$W/"
        COBOLC_MEM=4194304 build/cobolc "$ll" "$W/$(basename "${ll%.ll}").native.cob"
    done
    node tools/web/cobolc-wasm-check.mjs build/web/cobolc.wasm "$W"/*.ll ;;
  browser)
    (cd build/site && python3 -m http.server 8642 > /dev/null 2>&1 &)
    trap 'pkill -f "http.server 8642" || true' EXIT
    sleep 1
    node tools/web/smoke.cjs http://localhost:8642/ ;;
  *) echo "check-site: doom, translator or browser" >&2; exit 2 ;;
esac
