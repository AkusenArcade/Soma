#!/usr/bin/env bash
# Which application a process belongs to (tests/owners.luau), offscreen.
# GENOMA names the genoma to run it with.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/soma-test.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/app"
ln -s "$here/genoma/core" "$work/app/core"
cp "$here/tests/owners.luau" "$work/app/shell.luau"
SOMA_TEST_OUT="$work/out" "${GENOMA:-genoma}" snapshot "$work/app" --out "$work/shot" --size 300x200 --wait 0.5 >"$work/log" 2>&1 || true
[[ -s $work/out ]] || { tail -20 "$work/log"; exit 1; }
grep -v '^ok' "$work/out" || true
tail -1 "$work/out" | grep -q '^0 failed'
