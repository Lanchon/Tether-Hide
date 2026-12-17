#!/usr/bin/env bash
# Build offload.o with the exact flags the AOSP "bpf" Soong rule uses.
#
# The AOSP/LineageOS checkout is only read for the clang toolchain and the
# bionic UAPI headers; nothing in it is modified.
#
#   ./build.sh
#   LINEAGEOS_DIR=/path/to/aosp-or-lineageos/source ./build.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
: "${LINEAGEOS_DIR:?run ./build.sh from the module root (LINEAGEOS_DIR comes from config.sh)}"

if [ "$(pwd -P)" != "$ROOT" ]; then
    echo "run ./build.sh from the module root: $ROOT" >&2
    exit 1
fi

cd "$ROOT"

BUILD="$ROOT/build"
OUT="$BUILD/offload.o"

CLANG_DIR="$("$ROOT/tools/clang-dir.sh" "$LINEAGEOS_DIR")"
CLANG="$CLANG_DIR/bin/clang"
STRIP="$CLANG_DIR/bin/llvm-strip"

for f in "$CLANG" "$STRIP"; do
    [ -x "$f" ] || { echo "missing tool: $f (set LINEAGEOS_DIR)" >&2; exit 1; }
done
for d in \
    "$LINEAGEOS_DIR/bionic/libc/include" \
    "$LINEAGEOS_DIR/bionic/libc/kernel/uapi" \
    "$LINEAGEOS_DIR/bionic/libc/kernel/uapi/asm-arm64" \
    "$LINEAGEOS_DIR/bionic/libc/kernel/android/uapi" \
    "$LINEAGEOS_DIR/system/core/libcutils/include"; do
    [ -d "$d" ] || { echo "missing include dir: $d (set LINEAGEOS_DIR)" >&2; exit 1; }
done

"$CLANG" --target=bpf -mcpu=v1 -c \
    -nostdlibinc -no-canonical-prefixes -O2 -Wall -Werror -Wextra \
    -isystem "$LINEAGEOS_DIR/bionic/libc/include" \
    -isystem "$LINEAGEOS_DIR/bionic/libc/kernel/uapi" \
    -isystem "$LINEAGEOS_DIR/bionic/libc/kernel/uapi/asm-arm64" \
    -isystem "$LINEAGEOS_DIR/bionic/libc/kernel/android/uapi" \
    -I "$LINEAGEOS_DIR/system/core/libcutils/include" \
    -I src \
    -I src/include \
    -g -fdebug-prefix-map="$ROOT"= -fdebug-prefix-map="$LINEAGEOS_DIR"= \
    src/offload.c -o "$BUILD/offload.o.unstripped"

"$STRIP" -g "$BUILD/offload.o.unstripped" -o "$OUT"
chmod 0644 "$OUT"

echo "built $OUT"
