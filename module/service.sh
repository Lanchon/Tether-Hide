#!/system/bin/sh
# Runs late in boot, after netbpfload has loaded the tether programs. Confirms
# that the APEX path still resolves to this module's object. If it does not, it
# records why and drops the redirect. action.sh reports the failure.

umask 077

MODDIR=${0%/*}
LOG="$MODDIR/tether-hide.log"
VIRT=/apex/com.android.tethering/etc/bpf/mainline/offload.o
REAL="$MODDIR/offload.o"

log() { echo "$*" >> "$LOG"; }
hash_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

find_hm() {
    command -v hybrid-mount 2>/dev/null && return 0
    for p in /data/adb/modules/*/hybrid-mount; do
        [ -x "$p" ] && { echo "$p"; return 0; }
    done
    return 1
}

[ -f "$MODDIR/disable" ] && exit 0

# post-fs-data already recorded why this attempt failed and left the stock
# object in place; a boot check would only repeat it.
grep -q "failed: " "$LOG" 2>/dev/null && exit 0

v=$(hash_of "$VIRT")
r=$(hash_of "$REAL")
log "eBPF at service stage: ${v:-unreadable}"
if [ -n "$v" ] && [ "$v" = "$r" ]; then
    exit 0
fi

log "failed: the redirect was lost after boot; the tethering eBPF code is not the module's"
if hm=$(find_hm); then
    if "$hm" vfs rule list 2>/dev/null | grep -qF "\"$VIRT\""; then
        "$hm" vfs rule del "$VIRT" >> "$LOG" 2>&1 ||
            log "vfs rule del failed; check the VFS provider"
    fi
fi
# Disabled on failure. Kept commented out on purpose: a disabled module cannot
# show its Action button, so the failure reason would be unreadable.
# : > "$MODDIR/disable"
# chmod 0644 "$MODDIR/disable" 2>/dev/null || true
# sync
exit 0
