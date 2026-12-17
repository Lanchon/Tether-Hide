#!/usr/bin/env bash
# Install the module tree over adb (APatch/KernelSU device with Hybrid Mount).
# Files are streamed straight into the module directory through 'su'; nothing is
# staged in a shared directory.
#
#   ./tools/install.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
PROP="$ROOT/module/module.prop"

id="$(sed -n 's/^id=//p' "$PROP")"
[ -n "$id" ] || { echo "missing id in $PROP" >&2; exit 1; }
DST="/data/adb/modules/$id"

adb shell "su -c 'rm -rf $DST && mkdir -p $DST'"

for f in "$ROOT"/module/*; do
    adb shell "su -c 'cat > $DST/$(basename "$f")'" < "$f"
done

adb shell "su -c 'cd $DST && \
    chmod 755 post-fs-data.sh service.sh action.sh && \
    chmod 644 module.prop offload.o offload.stock.sha256 && \
    chown -R 0:0 .'"
adb shell "su -c 'chcon u:object_r:system_file:s0 \
    module.prop offload.o offload.stock.sha256 \
    post-fs-data.sh service.sh action.sh' 2>/dev/null || true"

echo "installed $DST; reboot to load the patched object"
