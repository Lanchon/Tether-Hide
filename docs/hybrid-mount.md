# Hybrid Mount integration

The module needs one VFS rule:

```
/apex/com.android.tethering/etc/bpf/mainline/offload.o
  -> <module-dir>/offload.o
```

`post-fs-data.sh` adds it with Hybrid Mount's own runtime CLI:

```sh
HM=/data/adb/modules/hybrid_mount/hybrid-mount
"$HM" vfs version || "$HM" vfs load
"$HM" vfs rule add /apex/com.android.tethering/etc/bpf/mainline/offload.o \
                   "$MODDIR/offload.o"
```

`$MODDIR` is the directory the module manager created, so the rule works
regardless of the name it chooses.

The rule is runtime-only (Hybrid Mount does not persist it), so it is added on
every boot. Nothing is bind mounted; the rule is a kernel-side path redirect
visible in every mount namespace.

## What it needs from Hybrid Mount

- a build that bundles the **VFS provider** (the loadable kernel module);
- the `vfs version`, `vfs load` and `vfs rule add` commands.

Hybrid Mount 6.2.6 has both and is the version this module was developed and
tested with. Hybrid Mount is a meta-module for **APatch and KernelSU**; it does
not run under Magisk.

## Where the file actually lives

An APEX is only a shipping format. Once activated it is mounted at
`/apex/com.android.tethering@<version>` and again at
`/apex/com.android.tethering`. `/system/apex` only holds the installed `.capex`
packages, not the mounted tree, so the runtime path really does contain `apex`.
`netbpfload` opens exactly:

```
/apex/com.android.tethering/etc/bpf/mainline/offload.o
```

`mainline/` is the recent layout (Android 17 / LineageOS 24). Older
Connectivity releases installed the same program under `tethering/`; the path
in the rule has to match the target ROM.

## Why the module tree + extra_mount cannot be used

The declarative way to ask Hybrid Mount for a mount is a partition tree in the
module directory. That requires the target to be a known partition root, and
`/apex` is not one of the built-ins (`system`, `vendor`, `product`,
`system_ext`, ...), so it would have to be declared:

```toml
extra_mount = ["apex"]
```

Hybrid Mount 6.2.6 refuses it at config load:

```
extra_mount "apex": /system entry already exists
```

because `/system/apex` exists. The legacy `partitions` field is ignored
("obsolete partitions entries are ignored; configure extra_mount"). Without a
registered root, `<module>/apex/...` is never scanned at all, so no backend
(overlay, magic, vfs) ever sees the request.

If a later Hybrid Mount accepts `apex` as an extra root, this module can go back
to a plain tree plus:

```toml
[rules.tether_hide]
default_mode = "vfs"
```

## Why VFS

- the target is a file inside a read-only, dm-verity APEX mount;
- overlay works at partition-root granularity, not for one file inside a child
  mount such as `/apex/com.android.tethering`;
- Magic Mount would be a bind mount, which this module avoids;
- VFS redirects the lookup in the kernel for every process and namespace, which
  is what makes it visible to `netbpfload` without any mount.

## Why `vfs load` is called explicitly

Hybrid Mount's own pipeline loads the VFS provider after module
`post-fs-data.sh` scripts have run (measured on APatch):

```
37.000  module post-fs-data scripts
37.137  hybridmount: Loaded successfully      (Hybrid Mount's pipeline)
37.202  init: processing action (load-bpf-programs)
37.211  NetBpfLoad: .../netbpfload
```

So at script time the provider is usually not loaded yet, and a plain
`vfs rule add` fails with `No such device`. `vfs load` brings up the bundled
provider immediately; Hybrid Mount's pipeline then finds it already present.
The rule is in place roughly 200 ms before `netbpfload` reads the object.

Calling `vfs load` only when `vfs version` fails also makes the script
independent of the stage order, so it works the same if a different root
solution or a later Hybrid Mount runs its pipeline earlier.

If `vfs load` fails, the script leaves the stock object in place.

## Portability

None of this is specific to the test device. Any AOSP-derived Android whose
tether offload program is loaded from the Connectivity mainline APEX uses the
same mechanism (`netbpfload`); only the APEX subdirectory and the object itself
differ between releases. Any Hybrid Mount installation with the VFS provider on
APatch or KernelSU provides the same CLI (6.2.6 is known-good). The per-ROM
artifacts are the APEX path, the compiled `offload.o`, and the stock hash it is
gated on.
