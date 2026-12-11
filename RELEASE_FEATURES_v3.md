## Kernel features

Everything below is compiled into `Image` as `=y`; there are no new loadable modules, so the boot image gains no module dependency. Every item is asserted in CI against the final `out/.config`.

### Base, toolchain, hardening

| Item | Value |
|---|---|
| Source | AOSP ACK `android12-5.10-lts`, `5.10.276` (`d5c0b800f887a6b039cdd63a165cfc1806b872fa`) |
| Arch | arm64 (aarch64), `Image` only |
| Compiler | AOSP clang `r416183b` — clang 12.0.5, LLD 12.0.5 |
| KCFLAGS | `-mcpu=cortex-a55 -mtune=cortex-a76` |
| LTO | `CONFIG_LTO_CLANG_THIN=y` (full LTO off) |
| CFI | `CONFIG_CFI_CLANG=y` |
| Shadow stack | `CONFIG_SHADOW_CALL_STACK=y` |
| KASAN | `CONFIG_KASAN=y`, `CONFIG_KASAN_HW_TAGS=y` |
| Modules | `MODVERSIONS`, `MODULE_SCMVERSION`, `MODULE_UNLOAD`, `MODULE_FORCE_LOAD`, `LOCALVERSION_AUTO` |
| Module signing | off (`CONFIG_MODULE_SIG` unset) |
| Debug info | off (`CONFIG_DEBUG_INFO` unset), `CONFIG_WERROR` off |

SuSFS comes from `susfs4ksu` `6205b1e5c24710b3b07505a2e6984dbba7dcf6a6`
(v2.4.0). Its `fs/stat.c` hunk is carried as
`patches/susfs/50_add_susfs_in_gki-android12-5.10-5.10.276.patch`, rebased
for the 5.10.276 backport of upstream `fe7a45108120`
(`vfs_statx_path()` error exit); every other hunk is unchanged.

### Containers and namespaces (new in v3)

Enabled, all verified ABI-neutral against `android/abi_gki_aarch64.xml`:

| Check | Config |
|---|---|
| PID namespace | `CONFIG_PID_NS=y` |
| IPC namespace | `CONFIG_IPC_NS=y`, `CONFIG_SYSVIPC=y`, `CONFIG_POSIX_MQUEUE=y` (`POSIX_MQUEUE_SYSCTL=y`), backed by control patch `0005` (see below) |
| User namespaces | `CONFIG_USER_NS=y` |
| devtmpfs support | `CONFIG_DEVTMPFS=y` (`DEVTMPFS_MOUNT` stays off: Android init owns `/dev`) |
| Macvlan | `CONFIG_MACVLAN=y` |
| IPv6 NAT | `CONFIG_IP6_NF_NAT=y`, `CONFIG_IP6_NF_TARGET_MASQUERADE=y`, `CONFIG_NETFILTER_XT_MATCH_ADDRTYPE=y` |

Two Droidspaces checks are deliberately **not** satisfied, because each one moves a struct that `task_struct` reaches and would drift every vendor module CRC:

| Check | Why it is off |
|---|---|
| CPU limit (`--cpus`) | `CONFIG_CFS_BANDWIDTH` adds `runtime_enabled`, `runtime_remaining`, `runtime_expires`, `throttled`, `throttle_count` and `throttled_list` to `struct cfs_rq`. `task_struct` embeds `struct sched_entity` by value and `sched_entity` holds `struct cfs_rq *cfs_rq`; genksyms expands pointer targets recursively, so `task_struct`'s CRC moves and every symbol that reaches it drifts. |
| Process limit (`--pids-limit`) | `CONFIG_CGROUP_PIDS` grows `CGROUP_SUBSYS_COUNT` from 7 to 8, which resizes `subsys[]` and `e_cset_node[]` in `struct css_set`; `task_struct` holds `struct css_set *cgroups`. |

`CGROUP_NET_PRIO` must also stay **on**: `struct net_device` carries a `netprio_map *priomap` member behind it, so disabling that controller to make room for `pids` would move `net_device` itself and break far more than it fixes.

The pristine ACK headers put three members in the middle of KMI-reachable structs: `struct sysv_sem sysvsem` and `struct sysv_shm sysvshm` in `task_struct`, and `unsigned long mq_bytes` in `user_struct`, all ahead of the Android KABI padding. Enabling `SYSVIPC` or `POSIX_MQUEUE` without help therefore moves every CRC that reaches those structs. Control patch `0005-droidspaces-kabi-safe-ipc.patch` moves the three members into the existing padding instead: `task_struct` slots 6–8 (8 + 16 bytes) and `user_struct` slot 1 (8 bytes). The compiled layout is then identical to the GKI layout with those options off, and `__GENKSYMS__` still sees the original `u64 android_kabi_reservedN` fields, so no CRC moves. This is the same approach Droidspaces-OSS carries (`nullptr-t-oss`, `lateautumn233`).

Verified locally with the real `genksyms` before dispatch: 22/22 probe CRCs identical between v2 and v3, `struct user_struct` byte-identical, `task_struct` differing only in the line wrapping of the two reserved fields.

`CONFIG_IPC_NS` itself is layout-neutral: `struct ipc_namespace` is defined unconditionally and carries its `mq_*` members regardless of `POSIX_MQUEUE`. `DEVTMPFS`, `MACVLAN`, `PID_NS` and `USER_NS` only gate inline helpers and extern declarations, never a struct member.

Already present from the GKI baseline: `NAMESPACES`, `UTS_NS`, `NET_NS`, `CGROUPS`, cgroup v2, `MEMCG`, `CGROUP_BPF` (device access control on this GKI goes through cgroup v2 BPF; `CGROUP_DEVICE` itself is off in the baseline), `BLK_CGROUP`, `CPUSETS`, `CGROUP_SCHED`, `CGROUP_CPUACCT`, `CGROUP_FREEZER`, `CGROUP_NET_PRIO`, `OVERLAY_FS`, `FUSE_FS`, `TUN`, `BRIDGE`, `VETH`, seccomp, `epoll`, `signalfd`, `devpts`, loop, ext4.

Runtime caveat that the kernel cannot fix from the boot image: `--cpus` and `--pids-limit` will stay unsupported on this build. `--net=macvlan` and `--net=nat` are supported, and SYSV IPC plus POSIX message queues are available inside IPC namespaces. AnyKernel3 preserves the existing command line.

### Scheduler and timer

- `CONFIG_HZ=300`, `CONFIG_PREEMPT=y`, `CONFIG_SCHED_MC=y`
- `CONFIG_UCLAMP_TASK=y`, `CONFIG_UCLAMP_TASK_GROUP=y`
- PELT halflife **16 ms** compiled in as the default; `pelt=` on the kernel command line still selects 8 or 32 ms
- `struct sched_avg` untouched, so no KMI drift

### GrayRavens gaming helpers (v3.10, ML / Genshin)

Four in-tree helpers from `patches/0006-grayravens-gaming.patch`, built as
`=y` but inert until a root script writes them. They are bounded actuators on
top of the vendor FPSGO/GED/pnpmgr/thermal stack, not a replacement for it.

| Helper | Sysfs | What it does |
|---|---|---|
| GPU floor | `/sys/kernel/grayravens/gpu/` | Raises the GPU devfreq `min_freq` to `pct`% of `max_freq` for `hold_ms`, then restores it |
| Thread-group uclamp | `/sys/kernel/grayravens/uclamp/` | Applies `uclamp_min=pct`% to every thread of a PID for `hold_ms` |
| I/O priority | `/sys/kernel/grayravens/ioprio/` | Raises the whole thread group's ioprio; the script uses BE 0 |
| cpuidle governor | `/sys/kernel/grayravens/idle_gov/` | Optional TEO switch with timed restore; the script leaves it alone |

The driver defaults are GPU 70%/30 s, uclamp 80%/2 s and ioprio RT 6. The
supplied `scripts/satetsu_shigure_v3_gaming.sh` uses lower per-game values
and BE 0 for I/O; see `GAMING_V3.md`.

Deliberately **off**: `CPUSET` (would overwrite the vendor `foreground-l`
layout), `RECLAIM_TUNE` (swappiness 30 vs the ROM's 100), `TASK_PIN` (fights
FPSGO/GED affinity), `THERMAL_CAP` (double-caps with the thermal HAL),
`READAHEAD` (level loads only), `BOOT_BOOST`/`TOUCH_BOOST` (sugov_ext already
ramps), `AUDIO_RT` (vendor audio HAL owns RT) and `SCREEN_CLAMP` (vendor
display/thermal policy owns screen-off).

KMI: the helpers export no symbols and add no struct member. ACK's
`android/abi_gki_aarch64.xml` is byte-identical between 5.10.274 and 5.10.276
(SHA-256 `42c79d0f…`), and `module_layout` stays `0x7c24b32d`.

### KernelSU-Next + SuSFS

- KernelSU-Next `038d337d07a856891758ad72b246374d89dccccd` (`KSU_VERSION=33746`, tag `v3.4.2`)
- SuSFS `6205b1e5c24710b3b07505a2e6984dbba7dcf6a6` (v2.4.0), `CONFIG_KSU_SUSFS=y`
- Sub-features: `SUS_PATH`, `SUS_MOUNT`, `SUS_KSTAT`, `SUS_MAP`, `SPOOF_UNAME`, `SPOOF_CMDLINE_OR_BOOTCONFIG`, `OPEN_REDIRECT`, `HIDE_KSU_SUSFS_SYMBOLS`, `ENABLE_LOG`, `PRIORITY_UID_FILTER`

### Bootloader state spoof

`/proc/cmdline` is filtered in-kernel so it reports:

```
androidboot.verifiedbootstate=green
androidboot.flash.locked=1
androidboot.vbmeta.device_state=locked
androidboot.veritymode=enforcing
```

Implemented as a token walk in `fs/proc/cmdline.c`; no exported symbols, ABI-neutral.

### NTSYNC

- `CONFIG_NTSYNC=y`, in-tree `drivers/misc/ntsync.c` + `include/uapi/linux/ntsync.h`
- `/dev/ntsync` created with `.mode = 0666` so Wine/Proton can open it as the app user
- No kprobe, no SELinux bypass, no delayed work

### USB gadget (`configfs`)

`CONFIG_USB_GADGET`, `CONFIG_USB_CONFIGFS` and the uevent helper, plus:

- Serial: `SERIAL`, `ACM`, `OBEX`
- Network: `NCM`, `ECM`, `ECM_SUBSET`, `RNDIS`, `EEM`
- Storage: `MASS_STORAGE`
- FunctionFS: `F_FS` (this is how MTP/PTP is served)
- Audio: `F_UAC1`, `F_UAC2`
- Other: `F_MIDI`, `F_HID`, `F_PRINTER`, `F_LB_SS`
- Debug: `USB_RAW_GADGET`, `USB_DUMMY_HCD`

Not included: UVC, TCM and ACC gadget functions (their `VIDEO_V4L2` / `TARGET_CORE` / `HID` dependencies are not in `gki_defconfig`), and in-kernel `f_mtp` / `f_ptp`, which do not exist on this tree.

### USB host

`USB`, `XHCI_HCD`, `EHCI_HCD`, `USB_STORAGE`, `USB_UAS`, `USB_ACM`, `USB_SERIAL` (`GENERIC`, `OPTION`, `CH341`, `CP210X`, `FTDI_SIO`, `PL2303`), `USB_USBNET` (`AX8817X`, `CDCETHER`, `CDC_NCM`, `SMSC95XX`, `MCS7830`, `RNDIS_HOST`), `USB_RTL8152`.

### Filesystems

- **F2FS**: `F2FS_FS`, `F2FS_FS_COMPRESSION` with `LZO`, `LZ4`, `LZ4HC`, `ZSTD`, `LZORLE`
- **EROFS**: `EROFS_FS`, `EROFS_FS_ZIP`
- **SquashFS**: `SQUASHFS` with `XZ`, `LZ4`, `LZO`, `ZSTD`, plus `XATTR` and `FILE_DIRECT`

### Memory / swap

- zram / zsmalloc are **not built in**: the vendor modules in `vendor_dlkm` provide them exactly as on stock 5.10.226. Building them in makes PBRP's `modules.load.recovery` insmods fail (duplicate `zs_*` exports; `-EEXIST` from `zram-control` and `lzo-generic`), and Android 12 first-stage init treats the first failure as fatal, which bootloops recovery.
- `CONFIG_TRANSPARENT_HUGEPAGE=y` with `TRANSPARENT_HUGEPAGE_MADVISE` (always-on is off, GKI invariant)

### Networking and crypto

- `CONFIG_NET_SCH_FQ=y`
- `CONFIG_TCP_CONG_ADVANCED=y`, `CONFIG_TCP_CONG_BBR=y`, `CONFIG_DEFAULT_TCP_CONG="bbr"`
- `CONFIG_NETFILTER_XT_MATCH_ADDRTYPE=y` (iptables `-m addrtype` for NAT rules)
- `CONFIG_CRYPTO_LZ4=y`

### ABI guarantees

- `module_layout` CRC `0x7c24b32d`
- Vendor ABI: `required=1395 crc_ok=1395 crc_mismatch=0 missing=0`
- KMI parity: `kmi=7298 crc_ok=7298 crc_mismatch=0 absent=0`
- Gate run without bypass by `abi/abi_gate.py`

Kept off on purpose: `CFS_BANDWIDTH` (moves `struct cfs_rq`), `CGROUP_PIDS` (moves `struct css_set`), `DEVTMPFS_MOUNT`, `STACKPROTECTOR_PER_TASK` (patch `0001` keeps the global `__stack_chk_guard` the vendor modules import), `TRIM_UNUSED_KSYMS`, `LTO_CLANG_FULL`, `MODULE_SIG`, `TRANSPARENT_HUGEPAGE_ALWAYS`, `DEFAULT_CUBIC`, `WERROR`, `UAPI_HEADER_TEST`, `DEBUG_INFO`.

Because `CONFIG_SCHED_DEBUG` is off (GKI default), the `sched_latency_ns`-style CFS sysctls do not exist; the optional tune script skips them.

### Limits

- The image has **not been boot-tested on a device**.
- AnyKernel3 replaces the kernel only; the vendor modules must remain the stock ones, which the ABI gate guarantees.
- The tune script is optional and non-persistent; it never writes charging, thermal, cpufreq, or SELinux nodes.
