#!/system/bin/sh
# Runs during post-fs-data, before init triggers load-bpf-programs.
#
# Asks Hybrid Mount for a VFS rule that makes the canonical APEX path resolve to
# this module's patched object. The rule is runtime-only, so it is added on
# every boot. Nothing is bind mounted.
#
# Hybrid Mount's own pipeline (which loads the VFS provider) can run after
# module post-fs-data scripts; that is what happens on APatch. The provider is
# therefore loaded here explicitly with 'vfs load', so the rule is in place
# before netbpfload opens the object regardless of the pipeline stage order.
#
# Every failure path drops the rule again and records why, so the stock object
# is used for the rest of the boot. The module stays enabled and retries on the
# next boot; action.sh reports the last failure.
#
# The log lives in the module directory, never in a shared one, and is truncated
# at the start of every attempt so it only ever describes the latest one.

umask 077

MODDIR=${0%/*}
LOG="$MODDIR/tether-hide.log"
VIRT=/apex/com.android.tethering/etc/bpf/mainline/offload.o
REAL="$MODDIR/offload.o"
EXPECTED=$(cat "$MODDIR/offload.stock.sha256" 2>/dev/null)
hm=

log() { echo "$*" >> "$LOG"; }
hash_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

find_hm() {
    command -v hybrid-mount 2>/dev/null && return 0
    for p in /data/adb/modules/*/hybrid-mount; do
        [ -x "$p" ] && { echo "$p"; return 0; }
    done
    return 1
}

# Leave the stock object in place for this boot and keep the reason in the log.
# The module is NOT disabled: the Action button is unavailable for disabled
# modules, and the log is where the reason is read. It retries on every boot,
# and the log is truncated at the start of each attempt.
fail() {
    log "failed: $*"
    if [ -n "$hm" ] && "$hm" vfs rule list 2>/dev/null | grep -qF "\"$VIRT\""; then
        "$hm" vfs rule del "$VIRT" >> "$LOG" 2>&1 ||
            log "vfs rule del failed; check the VFS provider"
    fi
    # Disabled on failure. Kept commented out on purpose: a disabled module
    # cannot show its Action button, so the failure reason would be unreadable.
    # : > "$MODDIR/disable"
    # chmod 0644 "$MODDIR/disable" 2>/dev/null || true
    # sync
    exit 0
}

# A disabled module is normally skipped by the module manager; if it still runs,
# do not add the redirect.
if [ -f "$MODDIR/disable" ]; then
    exit 0
fi

# New attempt: start from an empty log.
rm -f "$LOG"

# bpfloader has no DAC_OVERRIDE; the object must be world readable and labelled
# like the APEX file it replaces.
chcon u:object_r:system_file:s0 "$REAL" 2>/dev/null || true
chmod 0644 "$REAL" 2>/dev/null || true

if ! hm=$(find_hm); then
    fail "hybrid-mount not found; Hybrid Mount is required"
fi

# No rule has been added in this boot yet, so the canonical path is the shipped
# object.
stock_hash=$(hash_of "$VIRT")
log "eBPF before redirection: ${stock_hash:-unreadable}"
[ -n "$stock_hash" ] || fail "cannot read $VIRT; the Connectivity APEX is missing"
[ -n "$EXPECTED" ] || fail "missing $MODDIR/offload.stock.sha256; the module is incomplete"
[ "$stock_hash" = "$EXPECTED" ] ||
    fail "unexpected version of the tethering eBPF code; a newer module build is needed"

# Load the VFS provider now instead of waiting for Hybrid Mount's pipeline,
# which runs after this script on APatch.
if ! "$hm" vfs version >/dev/null 2>&1; then
    "$hm" vfs load >> "$LOG" 2>&1 || fail "vfs load failed; Hybrid Mount could not load its VFS provider"
fi
"$hm" vfs version >/dev/null 2>&1 || fail "VFS provider unavailable; Hybrid Mount has no VFS support"

"$hm" vfs rule add "$VIRT" "$REAL" >> "$LOG" 2>&1 || fail "vfs rule add failed; Hybrid Mount rejected the redirect"

real_hash=$(hash_of "$REAL")
virt_hash=$(hash_of "$VIRT")
log "eBPF after redirection: ${virt_hash:-unreadable}"
[ -n "$real_hash" ] || fail "cannot read $REAL"
[ "$virt_hash" = "$real_hash" ] ||
    fail "the redirect does not resolve to the module object"

exit 0
