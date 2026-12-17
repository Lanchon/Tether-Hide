#!/usr/bin/env bash
# Build the module. Run this from the module root:
#
#   ./build.sh
#
# LINEAGEOS_DIR is defined in config.sh (see config.sh.template).
# All output goes to build/.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
cd "$ROOT"

BUILD="$ROOT/build"
mkdir -p "$BUILD"
rm -rf "$BUILD"/*

CONFIG="$ROOT/config.sh"
if [ ! -f "$CONFIG" ]; then
    echo "missing $CONFIG" >&2
    exit 1
fi

# shellcheck source=config.sh
. "$CONFIG"
: "${LINEAGEOS_DIR:?set LINEAGEOS_DIR in $CONFIG}"
export LINEAGEOS_DIR

"$ROOT/tools/build.sh" "$@"
"$ROOT/package.sh"
