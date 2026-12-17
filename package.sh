#!/usr/bin/env bash
# Build the module zip for the APatch/KernelSU/Magisk module screen.
# This is a module zip, not a recovery-flashable zip.
#
#   ./package.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
PROP="$ROOT/module/module.prop"

id="$(sed -n 's/^id=//p' "$PROP")"
version="$(sed -n 's/^version=//p' "$PROP")"
[ -n "$id" ] || { echo "missing id in $PROP" >&2; exit 1; }
[ -n "$version" ] || { echo "missing version in $PROP" >&2; exit 1; }

OBJ="$ROOT/build/offload.o"
[ -f "$OBJ" ] || { echo "missing $OBJ; run ./build.sh first" >&2; exit 1; }

BUILD="$ROOT/build"

OUT="$BUILD/$id-$version.zip"
rm -f "$OUT"

STAGE="$BUILD/package"
mkdir -p "$STAGE"
rm -rf "$STAGE"/*

# Stage the files with fixed permissions and timestamps, so the zip is
# byte-identical across runs, checkouts and umasks. Without this the zip embeds
# each file's mtime, in local time, and its source mode.
cp "$ROOT/module/module.prop" \
    "$ROOT/module/post-fs-data.sh" \
    "$ROOT/module/service.sh" \
    "$ROOT/module/action.sh" \
    "$ROOT/module/offload.stock.sha256" \
    "$ROOT/LICENSE" \
    "$ROOT/NOTICE" \
    "$STAGE/"
cp "$OBJ" "$STAGE/offload.o"
chmod 0644 "$STAGE"/*
chmod 0755 "$STAGE"/*.sh
TZ=UTC touch -t 198001010000 "$STAGE"/*

(
    cd "$STAGE"
    TZ=UTC zip -9 -X "$OUT" \
        module.prop \
        post-fs-data.sh \
        service.sh \
        action.sh \
        offload.o \
        offload.stock.sha256 \
        LICENSE \
        NOTICE
)
chmod 0644 "$OUT"

echo "built $OUT"
