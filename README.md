# Tether Hide

> This module was vibe-coded in a hurry with DeepSeek V4.1 Flash 1017.

A Hybrid Mount module that masks tethered uploads as phone-originated by
forging the IPv4 TTL / IPv6 hop limit of forwarded packets. Client traffic
leaves the phone with `min(client TTL, 64)`, so the phone stops being visible
as an extra IP hop.

The patch is against the AOSP Connectivity tether offload BPF program, not a
vendor file. It is not specific to one device or ROM; the shipped object is
compiled for the Connectivity mainline APEX of the target Android build.

Tested on a Motorola Edge+ 2023 (`rtwo`), LineageOS 24.0 / Android 17, APatch,
kernel 5.15, with both a cellular (`rmnet_*`) and a Wi-Fi (`wlan0`) upstream.

## Requirements

- **AOSP-derived Android with the Connectivity mainline module**, where
  `netbpfload` loads the tether offload program from the Connectivity APEX.
  This build targets the `.../etc/bpf/mainline/offload.o` layout used by
  Android 17 / LineageOS 24. Older Connectivity releases install the same
  program under `.../etc/bpf/tethering/offload.o`; porting means changing that
  path and rebuilding against the matching source. The patch itself is
  ordinary AOSP Connectivity code; LineageOS 24 is only the test ROM.
- **Root with Hybrid Mount**, including its VFS provider and the
  `vfs version` / `vfs load` / `vfs rule add` commands, on **APatch or
  KernelSU**. 6.2.6 is the version this module was developed and tested with;
  a build without the VFS provider cannot redirect anything. Hybrid Mount is a
  meta-module and does not run under Magisk; there the module installs but
  cannot do its job.
- **Tethering hardware acceleration enabled.** The module depends on the
  tether offload path. Disabling acceleration is a quick way to disable the
  module temporarily. On AOSP, the "Tethering hardware acceleration" setting
  gates the hardware offload HAL while the BPF tether programs are controlled
  separately by `config_tether_enable_bpf_offload`; on such a build the module
  keeps working with acceleration off.
- **An `offload.o` built for the device's Connectivity APEX.** The hash gate
  compares the APEX object with `module/offload.stock.sha256`; a mismatch
  leaves the stock object in place. Rebuild and regenerate the hash when the
  ROM's Connectivity module changes.

No runtime configuration is needed. The module loads the VFS provider and adds
the rule itself during post-fs-data, before `netbpfload` opens the object.

## The problem

Android tethering uploads two ways:

- the **offload fast path** (BPF, `schedcls_tether_upstream*` on the tether
  input interface), which decrements the IPv4 TTL / IPv6 hop limit by one and
  redirects the packet to the upstream interface;
- the **kernel forward path** (`ip_forward`), used for anything the offload
  punts: TCP SYN/FIN/RST, ICMP, fragments, IP options, and flows before netd
  has installed an offload entry. It also decrements the TTL.

Either way, a client that sends TTL 64 reaches the carrier as **63**, which is
the usual "this is tethered" fingerprint.

The obvious workarounds are poor:

- `iptables -j TTL` / `ip6tables -j HL` need `CONFIG_NETFILTER_XT_TARGET_HL`,
  which many production kernels do not enable;
- netfilter never sees offloaded traffic anyway;
- a hook on the upstream interface's egress also catches the phone's own
  traffic, and would have to separate it from tethered traffic.

## What AOSP already does

The eBPF offload program has no TTL clamp or normalization. Its only TTL
handling is the hop decrement and a punt at `<= 1`:

- IPv6: `if (ip6->hop_limit <= 1) TC_PUNT(LOW_TTL);`, then `--ip6->hop_limit`;
- IPv4: `if (ip->ttl <= 1) TC_PUNT(LOW_TTL);`, then one is subtracted from the
  TTL/protocol word and the header checksum is updated.

Nothing in the other Connectivity BPF programs (`netd.c`, `clatd.c`,
`dscpPolicy.c`) clamps or normalizes the TTL of forwarded packets either.

There is a related, but different, mechanism in the Tethering Java code:
`IPv6TetheringCoordinator.getTtlAdjustment()` makes the IPv6 Router
Advertisement default hop limit one higher than the upstream for non-cellular
upstreams (and one lower for cellular). That is a client-cooperation mechanism:
it only affects IPv6, only clients that honour the RA, and it does not change
packets that are already in flight. Tether Hide applies the same idea to IPv4
and IPv6, to both the offload and kernel forward paths, without client
cooperation.

## The approach

Patch the system offload program (`offload.o`) so that, **in the upstream
direction only**, it clamps the client TTL to 64 and adds one before any other
processing. The single decrement that follows — either the offload's own or
`ip_forward`'s — cancels the addition:

| client | at ingress | after the forward decrement | carrier sees |
| --- | --- | --- | --- |
| Android/Linux 64 | 65 | 64 | 64 |
| Windows 128 | 65 | 64 | 64 |
| 255 | 65 | 64 | 64 |
| traceroute 5 | 6 | 5 | 5 |

The phone is transparent as a hop: traceroute from the client shows the carrier
exactly as if the client were connected directly. A probe that arrives with
TTL 1 is forwarded with TTL 1 instead of being expired at the phone, so it
expires at the next router and the phone does not appear as the first hop.

The addition is placed before the IP-options, checksum, fragment and TTL checks,
so those punted packets are covered as well. Downstream traffic is untouched.
The program runs only when tethering is up, on the tether input interfaces
(`ap_br_wlan*`, `ncm*`, `bt-pan`, ...), because netd attaches it there. It runs
before the program decides to fast-forward or punt, so both upload paths see
the same TTL normalization. If netd has no offload entry for a flow (common on
a Wi-Fi upstream), the program returns the packet to the kernel stack after
the bump; `ip_forward` then performs the one decrement. If an entry exists, the
program performs it itself.

## Install

The module is distributed as a standard module zip, installed from the APatch,
KernelSU or Magisk module screen. It is **not** a recovery-flashable zip:
`build/<id>-<version>.zip` contains the files from `module/` at the zip root,
and the module manager installs them. Under Magisk the zip installs, but the
module cannot redirect anything because Hybrid Mount is not available there.

`./package.sh` rebuilds `./build/<id>-<version>.zip` from `module/` (requires
`zip`). For development, `./tools/install.sh` streams the module tree into the
module directory over `adb` and `su`; it stages nothing in a shared directory.

The module id is `tether-hide`, so it installs as
`/data/adb/modules/tether-hide`.

## Portability

Nothing in the patch depends on the device model, SoC or carrier. The binary
does: it must be compiled against the same Connectivity source/APEX as the
ROM, because netd and the BPF program share the pinned map layout
(`.android_maps`, `license`, program names). `tools/verify.sh` checks that the
maps and license are unchanged, and that only the upstream program sections
differ from the stock object.

The deployment uses a Hybrid Mount VFS rule, so it needs a Hybrid Mount build
with the VFS provider and the `vfs version` / `vfs load` / `vfs rule add`
commands. 6.2.6 is the version this module was developed and tested with.
Any root mechanism that can redirect a single path inside an APEX mount without
a bind mount could replace it; the module deliberately does not use bind
mounts.

The APEX path is also layout-dependent: `mainline/` is the recent layout, while
older releases used `tethering/`. The path appears in `post-fs-data.sh`,
`service.sh`, `tools/verify.sh` and the docs; update it together with the
object.

## Module contents

```
module/
  module.prop
  post-fs-data.sh                          VFS rule and hash gate
  service.sh                               post-boot check
  action.sh                                status and failure reason
  offload.stock.sha256                     the shipped offload.o this was built for
```

`package.sh` adds `build/offload.o` to the zip as `offload.o`, so a build is
required before packaging. These are the files at the root of
`build/<id>-<version>.zip`; the `module/` directory itself is not part of the
zip. The zip also carries `LICENSE` and `NOTICE`.

The redirect is a Hybrid Mount VFS rule, added at boot:

```
/apex/com.android.tethering/etc/bpf/mainline/offload.o
  -> <module-dir>/offload.o
```

`<module-dir>` is the directory the module manager created; the scripts use
`$MODDIR`, so the rule follows whatever name the manager uses.

See [docs/hybrid-mount.md](docs/hybrid-mount.md) for why the plain module tree
(`apex/` + `extra_mount`) cannot be used with Hybrid Mount 6.2.6, and why the
provider is loaded explicitly.

## Safety

- **Hash gate.** Before adding the rule, `post-fs-data.sh` compares the
  canonical APEX object with `offload.stock.sha256`. On mismatch it does not add
  the rule, so `netbpfload` loads the stock object. This makes Connectivity APEX
  updates fail safe instead of mismatching netd's expected maps.
- **Fail-safe.** Any failure — no Hybrid Mount, no VFS provider, a failed
  `vfs rule add`, a hash gate mismatch, or a redirect that does not resolve to
  the module's object — drops the rule again, so the stock object is used for
  the rest of this boot, and records the reason in the log.
- **Retries on every boot.** The module never disables itself: the Action
  button is unavailable for disabled modules, and that is where the reason is
  read. The log is truncated at the start of each attempt, so it always
  describes the latest one.
- **Why it failed** is recorded in `<module-dir>/tether-hide.log` and shown by
  the module's Action button (`action.sh`), with the hashes and the redirect.
  Its terminal stays open until it is closed, so the text is readable.

There is no bootloop counter: no pending marker, and no disable because a
previous boot did not finish. The few lines that would write the standard
`disable` marker are kept commented out in the scripts.

The log is the only file the module writes, it lives inside its own root-only
directory with mode 0600, and it is truncated at the start of every attempt, so
it only ever describes the latest one. Nothing is written to a shared directory
such as `/data/local/tmp`.

## Verify after a boot

The module's Action button reports `Status: ACTIVE`, or `Status: FAILED` with the
reason, next to the current tethering eBPF object, the module's copy, the
expected stock hash, the redirect target and the provider path. The terminal
stays open until it is closed (and at most 5 minutes). The same information is
in the log:

```sh
cat /data/adb/modules/tether-hide/tether-hide.log
sha256sum /apex/com.android.tethering/etc/bpf/mainline/offload.o
bpftool prog show pinned /sys/fs/bpf/tethering/prog_offload_schedcls_tether_upstream4_ether
```

The pinned program tag must differ from the stock object's. With tethering on,
`tc filter show dev <tether-input> ingress` shows the same program names, and
`tc filter show dev <upstream> ingress` still shows the stock downstream
program (only upstream is patched).

A packet capture on the upstream interface shows the result. With a client
pinging through the phone and the upstream interface being `wlan0`:

```sh
tcpdump -i wlan0 -n -v 'ip'
# client ICMP echo request: ttl 64
# server ICMP echo reply:   ttl 117 (untouched)
```

Without the patch the request would leave as 63.

## Build

Needs an AOSP/LineageOS checkout for the clang toolchain and the bionic UAPI
headers. Nothing in that checkout is modified.

Copy the local config template and set `LINEAGEOS_DIR`:

```sh
cp config.sh.template config.sh
$EDITOR config.sh       # LINEAGEOS_DIR=/path/to/lineageos/source
```

`config.sh` is gitignored; `config.sh.template` is the tracked copy.

Run the build from this directory:

```sh
./build.sh
./tools/verify.sh
```

`./build.sh` sources `config.sh` and refuses to run from anywhere except the
module root. All output stays in `./build/` (gitignored): the intermediate
object, the stripped `offload.o` the zip is made from, and the module zip
`./build/<id>-<version>.zip`. Nothing is written into `module/`.
`tools/build.sh` reproduces the AOSP `bpf` Soong rule
(`--target=bpf -mcpu=v1 -O2 ...`, then `llvm-strip -g`).

`tools/clang-dir.sh` uses the newest `clang-r*` prebuilt under
`prebuilts/clang/host/linux-x86`; set `CLANG_VER` to pick a specific one.

Builds are reproducible for a given toolchain: `offload.o` is byte-identical
regardless of checkout path, umask, timezone or clock, and `package.sh` stages
the zip inputs with fixed permissions and a 1980-01-01 00:00 UTC timestamp, so
the zip is byte-identical too. A different clang version or `zip`
implementation can produce different bytes.

`tools/verify.sh` also reloads `config.sh`; it checks the section inventory,
that `.android_maps` and `license` are identical to the stock object, and that
only the upstream program sections changed. It uses
`./build/offload.stock.o`, or pulls the stock object from a connected device if
that file is missing.

`src/aosp/` is the pristine source the patch was made against;
`src/patches/0001-tether-hide.patch` is the exact change.

Regenerate `module/offload.stock.sha256` from the device's
`/apex/com.android.tethering/etc/bpf/mainline/offload.o` whenever you rebuild
for a new Connectivity APEX:

```sh
adb shell su -c 'sha256sum /apex/com.android.tethering/etc/bpf/mainline/offload.o' \
  | cut -d' ' -f1 > module/offload.stock.sha256
```

## Limitations

- **Connectivity APEX updates** invalidate the module; the hash gate leaves the
  stock object in place and logs that a newer module build is needed. The module
  retries on every boot.
- **IPv6** is implemented but was not exercised on the test device (the test
  upstreams had no global IPv6).
- **Vendor hardware offload** that sends tethered data through a path that
  bypasses the host networking stack is not covered; the BPF program only sees
  packets that reach the tether input interface.
- Client-to-client traffic bridged inside the hotspot also gains one TTL
  (clamped at 65); the carrier never sees it.
- The phone no longer decrements as a hop for tethered traffic, by design.

## License

Apache License 2.0. The patched sources are derived from the Android Open
Source Project; see `NOTICE`.
