#!/usr/bin/env bash
# Print the clang toolchain directory to build with.
#
#   tools/clang-dir.sh /path/to/aosp-or-lineageos/source
#
# CLANG_VER selects a directory under prebuilts/clang/host/linux-x86 by name.
# Without it the newest clang-r<number> directory wins; a letter suffix on the
# release (clang-r584948b) is treated as newer than the plain one.
set -euo pipefail

base="${1:?usage: clang-dir.sh LINEAGEOS_DIR}/prebuilts/clang/host/linux-x86"

if [ -n "${CLANG_VER:-}" ]; then
    dir="$base/$CLANG_VER"
    if [ ! -x "$dir/bin/clang" ]; then
        echo "missing clang toolchain: $dir" >&2
        exit 1
    fi
    printf '%s\n' "$dir"
    exit 0
fi

best=
best_release=-1
for dir in "$base"/clang-r*; do
    [ -d "$dir" ] && [ -x "$dir/bin/clang" ] || continue
    name=${dir##*/}
    release=${name#clang-r}
    release=${release%%[!0-9]*}
    [ -n "$release" ] || continue
    if [ "$release" -gt "$best_release" ] ||
        { [ "$release" -eq "$best_release" ] && [[ $name > $best ]]; }; then
        best=$name
        best_release=$release
    fi
done

if [ -z "$best" ]; then
    echo "no clang toolchain found under $base; set CLANG_VER" >&2
    exit 1
fi

printf '%s\n' "$base/$best"
