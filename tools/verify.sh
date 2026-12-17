#!/usr/bin/env bash
# Verify the built object against the stock APEX object.
#
#   ./tools/verify.sh [/path/to/stock/offload.o]
#
# The stock object defaults to ./build/offload.stock.o, pulled from the
# connected device if that file is missing.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"

if [ -z "${LINEAGEOS_DIR:-}" ] && [ -f "$ROOT/config.sh" ]; then
    # shellcheck source=config.sh
    . "$ROOT/config.sh"
fi
: "${LINEAGEOS_DIR:?set LINEAGEOS_DIR in $ROOT/config.sh}"

CLANG_DIR="$("$ROOT/tools/clang-dir.sh" "$LINEAGEOS_DIR")"
READELF="$CLANG_DIR/bin/llvm-readelf"
OBJCOPY="$CLANG_DIR/bin/llvm-objcopy"
NEW="$ROOT/build/offload.o"
STOCK="${1:-$ROOT/build/offload.stock.o}"

for f in "$READELF" "$OBJCOPY"; do
    [ -x "$f" ] || { echo "missing tool: $f (set LINEAGEOS_DIR)" >&2; exit 1; }
done
[ -f "$NEW" ] || { echo "missing built object: $NEW (run ./build.sh)" >&2; exit 1; }

if [ ! -f "$STOCK" ]; then
    echo "pulling stock object from device"
    mkdir -p "$(dirname "$STOCK")"
    adb shell su -c 'cat /apex/com.android.tethering/etc/bpf/mainline/offload.o' > "$STOCK"
fi

python3 - "$READELF" "$OBJCOPY" "$STOCK" "$NEW" <<'PY'
import hashlib, subprocess, sys, tempfile, os

readelf, objcopy, stock, new = sys.argv[1:5]
fail = []

# Sections whose size legitimately changes when code changes, or that only
# reflect the local toolchain.
IGNORE_SIZE = (
    ".BTF", ".BTF.ext", ".rel.BTF", ".rel.BTF.ext",
    ".strtab", ".symtab", ".shstrtab", ".llvm_addrsig",
    ".comment", ".note.GNU-stack",
)

def ignorable(name):
    return name.startswith(".debug") or name.startswith(".rel.debug") or name in IGNORE_SIZE

def sections(path):
    out = subprocess.check_output([readelf, "-SW", path], text=True)
    secs = {}
    for line in out.splitlines():
        parts = line.replace("[", " ").replace("]", " ").split()
        if len(parts) < 7 or not parts[0].isdigit():
            continue
        secs[parts[1]] = int(parts[5], 16)
    return secs

def section_bytes(path, name):
    fd, tmp = tempfile.mkstemp()
    os.close(fd)
    try:
        subprocess.run([objcopy, "-O", "binary", "--only-section", name, path, tmp],
                       check=True, capture_output=True)
        return open(tmp, "rb").read()
    finally:
        os.unlink(tmp)

def sha(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()

s_old, s_new = sections(stock), sections(new)

extra = {n for n in set(s_old) ^ set(s_new) if not ignorable(n)}
if extra:
    fail.append("section inventory differs: " + ", ".join(sorted(extra)))

for name in ["license", ".android_maps"]:
    if name not in s_old or name not in s_new:
        fail.append(f"{name} missing")
        continue
    old_b, new_b = section_bytes(stock, name), section_bytes(new, name)
    if old_b != new_b:
        fail.append(f"{name} differs (maps and pin names must be identical)")
    else:
        print(f"{name}: identical ({len(old_b)} bytes)")

changed_upstream, changed_other = [], []
for name in sorted(set(s_old) & set(s_new)):
    if s_old[name] == s_new[name] or ignorable(name):
        continue
    (changed_upstream if "upstream" in name else changed_other).append(name)

if changed_other:
    fail.append("non-upstream sections changed size: " + ", ".join(changed_other))
if not changed_upstream:
    fail.append("no upstream program section changed; patch did not take effect")

print(f"upstream program sections changed: {len(changed_upstream)}")
for name in changed_upstream:
    print(f"  {name}: {s_old[name]:#x} -> {s_new[name]:#x}")

print(f"stock sha256: {sha(stock)}")
print(f"built sha256: {sha(new)}")

if fail:
    print("\nFAIL:")
    for f in fail:
        print("  " + f)
    sys.exit(1)
print("\nOK: maps/license identical, only upstream programs changed")
PY
