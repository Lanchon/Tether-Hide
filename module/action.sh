#!/system/bin/sh
# Run by the module manager's Action button. Reports whether the APEX path
# resolves to this module's patched object and, if not, why.
#
# The manager closes its terminal as soon as this script exits, so the script
# stays alive at the end. Closing the terminal ends it.

MODDIR=${0%/*}
LOG="$MODDIR/tether-hide.log"
VIRT=/apex/com.android.tethering/etc/bpf/mainline/offload.o
REAL="$MODDIR/offload.o"

hash_of() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
short() { [ -n "$1" ] && printf '%s...' "$(printf '%s' "$1" | cut -c1-8)" || printf '%s' "$2"; }

find_hm() {
    command -v hybrid-mount 2>/dev/null && return 0
    for p in /data/adb/modules/*/hybrid-mount; do
        [ -x "$p" ] && { echo "$p"; return 0; }
    done
    return 1
}

v=$(hash_of "$VIRT")
r=$(hash_of "$REAL")
e=$(cat "$MODDIR/offload.stock.sha256" 2>/dev/null)
rules=
tgt=
if hm=$(find_hm); then
    rules=$("$hm" vfs rule list 2>/dev/null)
    if printf '%s\n' "$rules" | grep -qF "\"$VIRT\""; then
        tgt=$(printf '%s\n' "$rules" |
            sed -n "s|^\"$VIRT\" -> \"\(.*\)\" .*|\1|p")
        [ -n "$tgt" ] || tgt=present
    fi
else
    hm=
fi
reason=$(sed -n 's/.*failed: //p' "$LOG" 2>/dev/null | tail -n 1)

if [ -f "$MODDIR/disable" ]; then
    state="DISABLED"
elif [ -z "$v" ]; then
    state="FAILED"
    [ -n "$reason" ] || reason="cannot read $VIRT"
elif [ -n "$r" ] && [ "$v" = "$r" ]; then
    state="ACTIVE"
else
    state="FAILED"
fi

echo "Tether Hide"
echo
echo "Status: $state"
case "$state" in
    ACTIVE*) ;;
    *)
        if [ -n "$reason" ]; then
            echo "Reason: $reason"
        fi
        ;;
esac

echo
echo "--- Tethering eBPF Code ---"
echo
echo "Active version: $(short "$v" unreadable)"
echo "Expected (unpatched) version: $(short "$e" missing)"
echo "Module (patched) version: $(short "$r" unreadable)"

echo
echo "Redirect: ${tgt:-none}"
echo "Redirect provider: ${hm:-not found}"

echo
echo "Log file: $LOG"

echo
echo "--- Log Contents ---"
echo
if [ -f "$LOG" ]; then
    cat "$LOG"
else
    echo "(log file does not exist)"
fi

# Keep the report on screen while the manager's terminal is open. Exit as soon
# as the parent goes away (terminal closed), and in any case after 5 minutes.
ppid=$PPID
i=0
while kill -0 "$ppid" 2>/dev/null && [ "$i" -lt 300 ]; do
    sleep 1
    i=$((i + 1))
done
