#!/system/bin/sh
# ---------------------------------------------------------------------------
# satetsu_shigure_v3_gaming.sh - per-game GrayRavens arming for the X6882
#
# The v3.10 kernel exposes four bounded helpers under /sys/kernel/grayravens/.
# This script arms them while Mobile Legends or Genshin is the foreground
# package and releases them when it leaves the foreground.  It never writes
# cpufreq, thermal, charging, pnpmgr, FPSGO or SELinux nodes: the vendor stack
# keeps owning those.
#
# Usage:
#   sh satetsu_shigure_v3_gaming.sh                 # background loop (service.d)
#   sh satetsu_shigure_v3_gaming.sh --loop          # foreground loop
#   sh satetsu_shigure_v3_gaming.sh --once          # arm the current game once
#   sh satetsu_shigure_v3_gaming.sh --status        # print knob/active state
#   sh satetsu_shigure_v3_gaming.sh --release       # release all four helpers
#
# Install for KernelSU (runs at boot, returns immediately):
#   cp satetsu_shigure_v3_gaming.sh /data/adb/service.d/99-satetsu-gaming.sh
#   chmod 0755 /data/adb/service.d/99-satetsu-gaming.sh
#
# Optional overrides live in /data/local/tmp/satetsu_gaming.conf:
#   ML_GPU_PCT=60
#   GS_GPU_PCT=70
#   SLEEP=3
# ---------------------------------------------------------------------------

set -u

GR=${GR:-/sys/kernel/grayravens}
LOG=${LOG:-/data/local/tmp/satetsu_gaming.log}
CONF=${CONF:-/data/local/tmp/satetsu_gaming.conf}
DEVFREQ=${DEVFREQ:-/sys/class/devfreq}
SLEEP=${SLEEP:-3}

ML_PKG=${ML_PKG:-com.mobile.legends}
GS_PKG=${GS_PKG:-com.miHoYo.GenshinImpact}

# Conservative starting points.  A floor is not a lock: the vendor governor
# still decides above it, and the thermal HAL can still lower max_freq.
ML_GPU_PCT=${ML_GPU_PCT:-60}
ML_GPU_HOLD=${ML_GPU_HOLD:-300000}
ML_UC_PCT=${ML_UC_PCT:-55}
ML_UC_HOLD=${ML_UC_HOLD:-300000}

GS_GPU_PCT=${GS_GPU_PCT:-70}
GS_GPU_HOLD=${GS_GPU_HOLD:-300000}
GS_UC_PCT=${GS_UC_PCT:-60}
GS_UC_HOLD=${GS_UC_HOLD:-300000}

# Best-effort class 2 = BE, level 0 = highest BE.  RT is deliberately not the
# default: it can starve system I/O and make frame pacing worse.
IOPRIO_CLASS=${IOPRIO_CLASS:-2}
IOPRIO_LEVEL=${IOPRIO_LEVEL:-0}

# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF"

log() {
    [ -f "$LOG" ] && [ "$(wc -c < "$LOG" 2>/dev/null || echo 0)" -gt 262144 ] && : > "$LOG"
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG" 2>/dev/null
}

put() {
    [ -e "$1" ] || return 0
    printf '%s\n' "$2" > "$1" 2>/dev/null
}

fg_pkg() {
    p=$(dumpsys activity activities 2>/dev/null \
        | sed -n -e 's/.*mResumedActivity.* u[0-9][0-9]* \([^ /]*\)\/.*/\1/p' \
                 -e 's/.*topResumedActivity.* u[0-9][0-9]* \([^ /]*\)\/.*/\1/p' \
        | head -n 1)
    if [ -z "$p" ]; then
        p=$(dumpsys window windows 2>/dev/null \
            | sed -n 's/.*mCurrentFocus=Window{[^ ]* u[0-9][0-9]* \([^ /]*\)\/.*/\1/p' \
            | head -n 1)
    fi
    printf '%s\n' "$p"
}

game_pid() {
    p=$(pidof "$1" 2>/dev/null | awk '{print $1}')
    if [ -n "$p" ]; then
        printf '%s\n' "$p"
        return 0
    fi
    # Fallback for a pidof that does not match the full package name.
    for d in /proc/[0-9]*; do
        [ -r "$d/cmdline" ] || continue
        c=$(tr '\0' '\n' < "$d/cmdline" 2>/dev/null | head -n 1)
        if [ "$c" = "$1" ]; then
            printf '%s\n' "${d##*/}"
            return 0
        fi
    done
    return 1
}

gpu_device() {
    for d in "$DEVFREQ"/*; do
        [ -r "$d/name" ] || continue
        n=$(cat "$d/name" 2>/dev/null)
        if [ "$n" = "mali" ]; then
            printf '%s\n' "${d##*/}"
            return 0
        fi
    done
    for d in "$DEVFREQ"/*; do
        [ -r "$d/name" ] || continue
        n=$(cat "$d/name" 2>/dev/null)
        case "$n" in
            *mali*|*Mali*|*gpu*|*GPU*|*-3d*)
                printf '%s\n' "${d##*/}"
                return 0 ;;
        esac
    done
    return 1
}

release_all() {
    put "$GR/gpu/release" 1
    put "$GR/uclamp/release" 1
    put "$GR/ioprio/release" 1
}

arm_needed() {
    pkg=$1
    gp=$2
    gh=$3
    up=$4
    uh=$5

    pid=$(game_pid "$pkg")
    if [ -z "$pid" ]; then
        log "$pkg: no pid"
        return 1
    fi

    if [ -r "$GR/gpu/active" ]; then
        ga=$(cut -d' ' -f1 "$GR/gpu/active" 2>/dev/null)
        if [ "$ga" != "1" ]; then
            dev=$(gpu_device)
            if [ -n "$dev" ]; then
                put "$GR/gpu/device" "$dev"
                put "$GR/gpu/pct" "$gp"
                put "$GR/gpu/hold_ms" "$gh"
                put "$GR/gpu/boost" 1
                log "$pkg: gpu ${gp}% ${gh}ms dev=$dev"
            else
                log "$pkg: no GPU devfreq node, gpu skipped"
            fi
        fi
    fi

    if [ -r "$GR/uclamp/active" ]; then
        # active is "<single-task pid> <thread-group count>"; boost_group
        # leaves the first field at 0, so check both before re-arming.
        ua=$(cut -d' ' -f1 "$GR/uclamp/active" 2>/dev/null)
        ut=$(cut -d' ' -f2 "$GR/uclamp/active" 2>/dev/null)
        if [ "$ua" != "$pid" ] && [ "${ut:-0}" -eq 0 ]; then
            put "$GR/uclamp/pct" "$up"
            put "$GR/uclamp/hold_ms" "$uh"
            put "$GR/uclamp/boost_group" "$pid"
            log "$pkg: uclamp ${up}% ${uh}ms pid=$pid"
        fi
    fi

    if [ -r "$GR/ioprio/active" ]; then
        ia=$(cat "$GR/ioprio/active" 2>/dev/null)
        if [ "$ia" != "$pid" ]; then
            put "$GR/ioprio/class" "$IOPRIO_CLASS"
            put "$GR/ioprio/level" "$IOPRIO_LEVEL"
            put "$GR/ioprio/boost" "$pid"
            log "$pkg: ioprio class=${IOPRIO_CLASS} level=${IOPRIO_LEVEL} pid=$pid"
        fi
    fi
    return 0
}

once() {
    fg=$(fg_pkg)
    release_all
    case "$fg" in
        "$ML_PKG")
            arm_needed "$ML_PKG" "$ML_GPU_PCT" "$ML_GPU_HOLD" "$ML_UC_PCT" "$ML_UC_HOLD" ;;
        "$GS_PKG")
            arm_needed "$GS_PKG" "$GS_GPU_PCT" "$GS_GPU_HOLD" "$GS_UC_PCT" "$GS_UC_HOLD" ;;
        *)
            echo "satetsu-gaming: no supported game in foreground (got '${fg:-none}')"
            return 1 ;;
    esac
}

status() {
    for f in gpu/active gpu/available gpu/device gpu/pct gpu/hold_ms \
             uclamp/active uclamp/pct uclamp/hold_ms \
             ioprio/active ioprio/class ioprio/level \
             idle_gov/effective idle_gov/available; do
        if [ -r "$GR/$f" ]; then
            printf '%-20s %s\n' "$f:" "$(cat "$GR/$f" 2>/dev/null)"
        fi
    done
}

loop() {
    log "loop start sleep=${SLEEP}s"
    current=
    while :; do
        fg=$(fg_pkg)
        case "$fg" in
            "$ML_PKG")
                pkg=$ML_PKG; gp=$ML_GPU_PCT; gh=$ML_GPU_HOLD
                up=$ML_UC_PCT; uh=$ML_UC_HOLD ;;
            "$GS_PKG")
                pkg=$GS_PKG; gp=$GS_GPU_PCT; gh=$GS_GPU_HOLD
                up=$GS_UC_PCT; uh=$GS_UC_HOLD ;;
            *)
                pkg= ;;
        esac

        if [ -z "$pkg" ]; then
            if [ -n "$current" ]; then
                release_all
                log "release $current (fg=${fg:-none})"
                current=
            fi
        else
            if [ "$current" != "$pkg" ]; then
                release_all
                current=$pkg
                log "foreground $pkg"
            fi
            arm_needed "$pkg" "$gp" "$gh" "$up" "$uh"
        fi
        sleep "$SLEEP"
    done
}

usage() {
    sed -n '2,32p' "$0"
}

case "${1:-}" in
    ""|--daemon)
        ( trap '' HUP; "$0" --loop ) >/dev/null 2>&1 &
        echo "satetsu-gaming: background pid $! (log $LOG)"
        ;;
    --loop)
        [ "$(id -u)" = 0 ] || { echo "satetsu-gaming: root required" >&2; exit 1; }
        [ -d "$GR" ] || { echo "satetsu-gaming: $GR missing; flash the v3.10 kernel" >&2; exit 1; }
        loop
        ;;
    --once)
        [ "$(id -u)" = 0 ] || { echo "satetsu-gaming: root required" >&2; exit 1; }
        [ -d "$GR" ] || { echo "satetsu-gaming: $GR missing; flash the v3.10 kernel" >&2; exit 1; }
        once
        ;;
    --status)
        [ -d "$GR" ] || { echo "satetsu-gaming: $GR missing" >&2; exit 1; }
        status
        ;;
    --release)
        [ "$(id -u)" = 0 ] || { echo "satetsu-gaming: root required" >&2; exit 1; }
        release_all
        echo "satetsu-gaming: released"
        ;;
    -h|--help)
        usage
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac
