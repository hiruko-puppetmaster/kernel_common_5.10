# v3.10 gaming notes (X6882, ML / Genshin)

This build is the v3-9-1 kernel rebased onto ACK **5.10.276** plus four
GrayRavens helpers that userspace can arm per game. It does **not** replace
FPSGO, GED, pnpmgr, `sugov_ext`, `scheduler.ko` or the thermal HAL; those stay
in charge. The helpers only raise a floor for a bounded window and restore it.

## What is actually new

| Helper | Sysfs | Effect |
|---|---|---|
| GPU floor | `/sys/kernel/grayravens/gpu/` | `min_freq = max_freq * pct / 100` on the GPU devfreq node, restored after `hold_ms` |
| Thread-group uclamp | `/sys/kernel/grayravens/uclamp/` | `uclamp_min = pct%` on every thread of a PID, dropped after `hold_ms` |
| I/O priority | `/sys/kernel/grayravens/ioprio/` | whole thread group raised to the chosen class/level, held until release |
| cpuidle governor | `/sys/kernel/grayravens/idle_gov/` | optional TEO switch with restore; not used by the default script |

Everything else in the GrayRavens suite (`CPUSET`, `RECLAIM_TUNE`,
`TASK_PIN`, `THERMAL_CAP`, `READAHEAD`, `BOOT_BOOST`, `TOUCH_BOOST`,
`AUDIO_RT`, `SCREEN_CLAMP`) is compiled out. Each one duplicates a vendor
policy and would make frame pacing less predictable, not more.

## Which game gets which vendor path

- **Mobile Legends** (`com.mobile.legends`) is in the vendor
  `GameGPUMaster.xml` list (`support=1`) and in the four per-mode XML files.
  Game Space / pnpmgr can already apply its GPU profile.
- **Genshin** (`com.miHoYo.GenshinImpact`) is in `GameSpaceList.json` and the
  four per-mode XML files, but **not** in `GameGPUMaster.xml`. It therefore
  does not get the vendor GPU-master profile. A kernel-side floor can still
  change its GPU residency; this is the main reason the helper exists.

Do not disable pnpmgr/FPSGO/GED to "make the kernel tweak win". Let both
stacks run; the helpers are additive floors.

## Install

The kernel is a boot image. Flash only `boot` (AnyKernel3), never `super`,
`vendor`, `vbmeta`, preloader or LK. Keep the working v3-9-1 `Image`/boot
image for rollback.

After boot:

```sh
uname -r
# 5.10.276-android12-9-Satetsu-Shigure

ls /sys/kernel/grayravens/
# gpu  idle_gov  ioprio  uclamp
```

Install the arming script:

```sh
su -c 'cp /sdcard/Download/satetsu_shigure_v3_gaming.sh /data/adb/service.d/99-satetsu-gaming.sh'
su -c 'chmod 0755 /data/adb/service.d/99-satetsu-gaming.sh'
```

The script backgrounds itself when started without arguments, so `service.d`
does not block boot. Run it once by hand first:

```sh
su -c 'sh /data/adb/service.d/99-satetsu-gaming.sh --once'
su -c 'sh /data/adb/service.d/99-satetsu-gaming.sh --status'
```

Log: `/data/local/tmp/satetsu_gaming.log`. Overrides:
`/data/local/tmp/satetsu_gaming.conf`.

## Starting values

| Game | GPU floor | GPU hold | uclamp | uclamp hold | I/O |
|---|---:|---:|---:|---:|---|
| Mobile Legends | 60% | 300 s | 55% | 300 s | BE 0 |
| Genshin | 70% | 300 s | 60% | 300 s | BE 0 |

The script re-arms only after a hold expires, so it does not drop and
re-apply the floor every few seconds. When the game leaves the foreground it
calls `release` on all three first.

`300 s` is a safety net, not a target: the script releases on foreground
change. If it is killed, the GPU and uclamp floors disappear after five
minutes. The ioprio boost has no timer and stays until `--release` or reboot.

## Measure, do not guess

Run the same scene for 30 minutes, brightness fixed, battery 80→40%, not
charging, ambient ~25 °C. Record:

- p99 frame time and 1% low (Perfetto frame timeline, or
  `dumpsys SurfaceFlinger --latency`);
- jank % and the number of frames > 2× the frame budget;
- skin temperature and the vendor thermal throttle events;
- GPU frequency histogram and CPU cluster residency;
- `logcat -b all | grep -i avc` for new denials.

Accept a change only if p99 drops by ~20% or 1% low rises by ~15%, while skin
temperature stays ≤43 °C. If temperature crosses 43 °C, lower the GPU floor by
5 points before touching anything else. One variable per boot.

Suggested order:

1. Baseline v3-9-1, stock game settings.
2. v3.10 with the script **not** installed (kernel-only ABI check).
3. Script with GPU floor only (`ML_GPU_PCT`, `GS_GPU_PCT`; comment out the
   uclamp/ioprio lines if you want a strict A/B).
4. Add uclamp.
5. Add ioprio.
6. Optional: `echo teo > /sys/kernel/grayravens/idle_gov/governor` then
   `echo teo > /sys/kernel/grayravens/idle_gov/boost`, and compare.

A 45 fps cap for Genshin and 60 fps for ML is usually more effective for
"stable" than any kernel floor. The floor is there to stop the drops between
frames, not to raise the average.

## Rollback

```sh
su -c 'sh /data/adb/service.d/99-satetsu-gaming.sh --release'
su -c 'rm /data/adb/service.d/99-satetsu-gaming.sh'
```

Then flash the v3-9-1 boot image. `--release` restores the saved GPU min_freq,
drops the uclamp requests and resets the game's ioprio to its nice-derived
best-effort level.

## Unverified on hardware

- The GPU devfreq node name on this exact vendor stack. The script looks for
  a node named `mali` first, then any name containing `mali`/`gpu`/`-3d`.
  Check `cat /sys/kernel/grayravens/gpu/available` after boot.
- Whether FPSGO's own `enable_uclamp_boost` already keeps the render threads
  at the same floor. If `uclamp/active` shows a nonzero thread count and frame
  time does not move, the helper is redundant; drop it.
- The thermal cost of a 70% Genshin floor. The vendor thermal HAL can still
  cap `max_freq`; the floor cannot exceed it.
- The vendor pnpmgr game-mode state. Confirm Game Space actually engages for
  ML; for Genshin assume it does not (no `GameGPUMaster` entry).
