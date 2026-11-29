#!/system/bin/sh
# ---------------------------------------------------------------------------
# satetsu_shigure_v2_tune.sh - optional userspace tuning for the X6882
#
# Run once per boot from a root shell:
#   su -c 'sh /data/local/tmp/satetsu_shigure_v2_tune.sh'
#
# This script only writes sysctl, scheduler, network and block-queue
# parameters. It deliberately does NOT touch:
#   - /sys/class/power_supply/*        (charging current / voltage)
#   - /sys/class/thermal/*             (thermal zones / trip points)
#   - cpufreq governors or frequencies (vendor thermal policy owns these)
#   - any SELinux mode or policy
# Every write is best-effort: a missing file or a rejected value is logged and
# skipped, so the same script works on kernels with different options.
# ---------------------------------------------------------------------------

set -u

log() {
    echo "satetsu-tune: $*"
}

put() {
    [ -e "$1" ] || return 0
    if echo "$2" > "$1" 2>/dev/null; then
        log "$1 = $2"
    else
        log "skip $1 (write failed)"
    fi
}

# --- VM / writeback --------------------------------------------------------
put /proc/sys/vm/swappiness 100
put /proc/sys/vm/vfs_cache_pressure 100
put /proc/sys/vm/dirty_background_ratio 5
put /proc/sys/vm/dirty_ratio 15
put /proc/sys/vm/dirty_expire_centisecs 3000
put /proc/sys/vm/dirty_writeback_centisecs 1500
put /proc/sys/vm/page-cluster 0
put /proc/sys/vm/watermark_scale_factor 100
put /proc/sys/vm/stat_interval 2

# --- CFS scheduler ---------------------------------------------------------
put /proc/sys/kernel/sched_tunable_scaling 0
put /proc/sys/kernel/sched_latency_ns 10000000
put /proc/sys/kernel/sched_min_granularity_ns 1000000
put /proc/sys/kernel/sched_wakeup_granularity_ns 2000000
put /proc/sys/kernel/sched_migration_cost_ns 500000
put /proc/sys/kernel/sched_nr_migrate 32
put /proc/sys/kernel/sched_util_clamp_min 0
put /proc/sys/kernel/sched_util_clamp_max 1024

# --- Network ---------------------------------------------------------------
put /proc/sys/net/core/default_qdisc fq
put /proc/sys/net/core/rps_sock_flow_entries 32768
put /proc/sys/net/ipv4/tcp_congestion_control bbr
put /proc/sys/net/ipv4/tcp_fastopen 3
put /proc/sys/net/ipv4/tcp_notsent_lowat 131072
put /proc/sys/net/ipv4/tcp_rmem "4096 87380 6291456"
put /proc/sys/net/ipv4/tcp_wmem "4096 16384 4194304"

# --- Block queues ----------------------------------------------------------
# zram/loop/ram have no seek cost and must keep their defaults. dm-* is
# included because the system/vendor logical volumes sit on top of the UFS
# queue; the write is harmless when the queue rejects it.
for q in /sys/block/*/queue; do
    [ -d "$q" ] || continue
    dev="${q%/queue}"
    dev="${dev##*/}"
    case "$dev" in
        zram*|loop*|ram*) continue ;;
    esac
    put "$q/read_ahead_kb" 128
    put "$q/nr_requests" 128
    put "$q/rq_affinity" 2
    put "$q/scheduler" none
    put "$q/iostats" 0
done

log "done; no charging or thermal settings were changed"
