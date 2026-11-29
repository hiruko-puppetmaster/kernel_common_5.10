## Kernel features

Everything below is compiled into `Image` as `=y`; there are no new loadable modules, so the boot image gains no module dependency. Every item is asserted in CI against the final `out/.config`.

### Base, toolchain, hardening

| Item | Value |
|---|---|
| Source | AOSP ACK `android12-5.10-lts`, `5.10.274` (`c5acf8d66b6c3d1957c3bbf410370e06a68a6f40`) |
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

### Containers and namespaces (new in v3)

Every item Droidspaces v7.2.0 reported missing is enabled:

| Check | Config |
|---|---|
| PID namespace | `CONFIG_PID_NS=y` |
| IPC namespace | `CONFIG_IPC_NS=y` + `CONFIG_SYSVIPC=y` (`SYSVIPC_SYSCTL=y`) |
| devtmpfs support | `CONFIG_DEVTMPFS=y` (`DEVTMPFS_MOUNT` stays off: Android init owns `/dev`) |
| Macvlan | `CONFIG_MACVLAN=y` |
| IPv6 NAT | `CONFIG_IP6_NF_NAT=y`, `CONFIG_IP6_NF_TARGET_MASQUERADE=y` |
| CPU limit | `CONFIG_CFS_BANDWIDTH=y` |
| Process limit | `CONFIG_CGROUP_PIDS=y` |
| User namespaces | `CONFIG_USER_NS=y` |

Already present from the GKI baseline: `NAMESPACES`, `UTS_NS`, `NET_NS`, `CGROUPS`, cgroup v2, `CGROUP_DEVICE`, `MEMCG`, `CGROUP_BPF`, `OVERLAY_FS`, `FUSE_FS`, `TUN`, `BRIDGE`, `VETH`, seccomp, `epoll`, `signalfd`, `devpts`, loop, ext4.

Two runtime caveats that the kernel cannot fix from the boot image: `--cpus` also needs no `cgroup_disable=cpu` on the bootloader command line, and `--pids-limit` needs no `cgroup_disable=pids`. AnyKernel3 preserves the existing command line.

### Scheduler and timer

- `CONFIG_HZ=300`, `CONFIG_PREEMPT=y`, `CONFIG_SCHED_MC=y`
- `CONFIG_UCLAMP_TASK=y`, `CONFIG_UCLAMP_TASK_GROUP=y`
- PELT halflife **16 ms** compiled in as the default; `pelt=` on the kernel command line still selects 8 or 32 ms
- `struct sched_avg` untouched, so no KMI drift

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

- `CONFIG_ZSMALLOC=y`, `CONFIG_ZRAM=y`, `CONFIG_ZRAM_WRITEBACK=y`
- `CONFIG_TRANSPARENT_HUGEPAGE=y` with `TRANSPARENT_HUGEPAGE_MADVISE` (always-on is off, GKI invariant)

### Networking and crypto

- `CONFIG_NET_SCH_FQ=y`
- `CONFIG_TCP_CONG_ADVANCED=y`, `CONFIG_TCP_CONG_BBR=y`, `CONFIG_DEFAULT_TCP_CONG="bbr"`
- `CONFIG_CRYPTO_LZ4=y`

### ABI guarantees

- `module_layout` CRC `0x7c24b32d`
- Vendor ABI: `required=1395 crc_ok=1395 crc_mismatch=0 missing=0`
- KMI parity: `kmi=7298 crc_ok=7298 crc_mismatch=0 absent=0`
- Gate run without bypass by `abi/abi_gate.py`

Kept off on purpose: `DEVTMPFS_MOUNT`, `STACKPROTECTOR_PER_TASK` (patch `0001` keeps the global `__stack_chk_guard` the vendor modules import), `TRIM_UNUSED_KSYMS`, `LTO_CLANG_FULL`, `MODULE_SIG`, `TRANSPARENT_HUGEPAGE_ALWAYS`, `DEFAULT_CUBIC`, `WERROR`, `UAPI_HEADER_TEST`, `DEBUG_INFO`.

Because `CONFIG_SCHED_DEBUG` is off (GKI default), the `sched_latency_ns`-style CFS sysctls do not exist; the optional tune script skips them.

### Limits

- The image has **not been boot-tested on a device**.
- AnyKernel3 replaces the kernel only; the vendor modules must remain the stock ones, which the ABI gate guarantees.
- The tune script is optional and non-persistent; it never writes charging, thermal, cpufreq, or SELinux nodes.
