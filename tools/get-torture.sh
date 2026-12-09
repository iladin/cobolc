#!/usr/bin/env bash
# Fetch gcc's C torture execute tests (Phase 3, ROADMAP 24) into build/torture.
# GPL-licensed, so they are downloaded, never committed. Pinned to a release.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${TORTURE_TAG:-releases/gcc-14.2.0}"
DEST="$ROOT/build/torture/gcc-src"
if [[ -d "$DEST/gcc/testsuite/gcc.c-torture/execute" ]]; then
    echo "torture tests already in $DEST"; exit 0
fi
mkdir -p "$ROOT/build/torture"
git clone -q --filter=blob:none --sparse --depth 1 --branch "$TAG" https://github.com/gcc-mirror/gcc.git "$DEST"
git -C "$DEST" sparse-checkout set gcc/testsuite/gcc.c-torture/execute
echo "$(ls "$DEST"/gcc/testsuite/gcc.c-torture/execute/*.c | wc -l) tests from gcc $TAG"
