#!/system/bin/sh
# WSA-AOSP16 r46b Event-Driven Dynamic Memory Manager (wsa_dynmem.sh)
# Design:
#   - Boot +5s : Enable 3 GiB zram0 (lzo-rle), apply gentle VM knobs, and lock Arknights (CN/JP) to 60 FPS
#                while keeping system-wide high refresh rate (game_default_frame_rate_override=0).
#   - Boot +25s: One-shot boot cache reclaim to return ~1.7 GB boot read-ahead burst to Windows.
#   - Runtime  : ZERO periodic polling / ZERO active-game interruptions.
#                Blocks on `logcat -b events` (0% CPU idle) and reclaims ONLY when an app window/task closes:
#                  * Wait 5s for process & EGL teardown (15s cooldown debouncing).
#                  * Scan ALL displays' resumed activities (multi-display safe):
#                      - No other user app running -> deep reclaim (drop_caches=3 + compact_memory + zram compact)
#                      - Another user app/game still active -> cache-only (drop_caches=1, NO compact_memory!)

STATE_FILE="/data/local/tmp/wsa_dynmem.state"
LOG_TAG="wsa_dynmem"
ZRAM_BYTES=3221225472   # 3 GiB ZRAM (lzo-rle)
COOLDOWN_SEC=15
CLOSE_SETTLE_SEC=5
RECLAIM_COUNT=0
LAST_RECLAIM_TS=0
LAST_TRIGGER="init"
ARKNIGHTS_FPS_STATUS="pending"

log_msg() {
    log -t "$LOG_TAG" -p i "$1" 2>/dev/null || true
}

read_meminfo_mb() {
    awk '
      /^MemTotal:/     { tot=int($2/1024) }
      /^MemFree:/      { fre=int($2/1024) }
      /^MemAvailable:/ { avl=int($2/1024) }
      /^Cached:/       { cac=int($2/1024) }
      /^SwapTotal:/    { stot=int($2/1024) }
      /^SwapFree:/     { sfre=int($2/1024) }
      END { printf "%d %d %d %d %d %d\n", tot, fre, avl, cac, stot, (stot-sfre) }
    ' /proc/meminfo
}

setup_zram_and_vm() {
    if [ -b /dev/block/zram0 ] && ! grep -q '/dev/block/zram0' /proc/swaps 2>/dev/null; then
        echo 1 > /sys/block/zram0/reset 2>/dev/null || true
        echo lzo-rle > /sys/block/zram0/comp_algorithm 2>/dev/null || true
        echo "$ZRAM_BYTES" > /sys/block/zram0/disksize 2>/dev/null || true
        mkswap /dev/block/zram0 >/dev/null 2>&1 && swapon /dev/block/zram0 -p 100 >/dev/null 2>&1
        log_msg "zram0 initialized (${ZRAM_BYTES} bytes, lzo-rle)"
    fi

    # Gentle VM tuning: avoid aggressive swapping or compaction spikes during gaming
    echo 60  > /proc/sys/vm/swappiness 2>/dev/null || true
    echo 130 > /proc/sys/vm/vfs_cache_pressure 2>/dev/null || true
    echo 0   > /proc/sys/vm/page-cluster 2>/dev/null || true
    echo 125 > /proc/sys/vm/watermark_scale_factor 2>/dev/null || true

    if [ -w /sys/module/page_reporting/parameters/page_reporting_order ]; then
        echo 5 > /sys/module/page_reporting/parameters/page_reporting_order 2>/dev/null || true
    fi

    setprop persist.sys.wsa.dynmem.ready 1 2>/dev/null || true
    log_msg "VM tuning applied (swappiness=60, vfs_cache_pressure=130, watermark=125)"
}

lock_arknights_60fps() {
    # Lock CN & JP Arknights to 60 FPS via AOSP 16 GameManagerService while preserving global high-Hz
    res=""
    for pkg in com.hypergryph.arknights com.YoStarJP.Arknights; do
        if pm path "$pkg" >/dev/null 2>&1; then
            if cmd game set --fps 60 "$pkg" >/dev/null 2>&1 && cmd game mode custom "$pkg" >/dev/null 2>&1; then
                res="${res}${pkg}=60fps "
            else
                # Fallback via device_config game_overlay if package lacks CATEGORY_GAME
                device_config put game_overlay "$pkg" "mode=2,fps=60:mode=3,fps=60" >/dev/null 2>&1 || true
                cmd game mode performance "$pkg" >/dev/null 2>&1 || true
                res="${res}${pkg}=60fps(overlay) "
            fi
        fi
    done
    ARKNIGHTS_FPS_STATUS="${res:-none_installed}"
    log_msg "Arknights 60fps lock: $ARKNIGHTS_FPS_STATUS"
}

has_active_user_app() {
    # Scan ALL displays' resumed activities (never grep -m1) to avoid false idle under multi-display WSA
    resumed="$(dumpsys activity activities 2>/dev/null | grep -E 'mResumedActivity:|topResumedActivity=' || true)"
    active="$(printf '%s\n' "$resumed" | grep -vE 'com\.android\.launcher3|com\.microsoft\.windows\.homeapp|com\.microsoft\.windows\.systemapp|com\.microsoft\.windows\.userapp|com\.android\.systemui|null' | grep -E 'ActivityRecord\{' || true)"
    [ -n "$active" ]
}

do_reclaim() {
    mode="$1"
    trigger="$2"
    before="$(read_meminfo_mb)"
    if [ "$mode" = "deep" ]; then
        sync
        echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
        echo 1 > /proc/sys/vm/compact_memory 2>/dev/null || true
        echo 1 > /sys/block/zram0/compact 2>/dev/null || true
    elif [ "$mode" = "boot" ]; then
        sync
        echo 1 > /proc/sys/vm/drop_caches 2>/dev/null || true
        echo 1 > /proc/sys/vm/compact_memory 2>/dev/null || true
    else
        # cache_only: safe while another game/app is still foreground (NO sync stall, NO compact_memory!)
        echo 1 > /proc/sys/vm/drop_caches 2>/dev/null || true
    fi
    after="$(read_meminfo_mb)"
    RECLAIM_COUNT=$((RECLAIM_COUNT + 1))
    LAST_RECLAIM_TS="$(date +%s)"
    LAST_TRIGGER="$trigger"
    log_msg "reclaim($mode, trigger=$trigger) #$RECLAIM_COUNT | before=[$before] after=[$after]"
}

write_state() {
    mode="$1"
    mem="$(read_meminfo_mb)"
    cat > "$STATE_FILE" <<EOF
timestamp=$(date '+%Y-%m-%d %H:%M:%S')
version=r46b-event-driven
enabled=$(getprop persist.sys.wsa.dynmem)
mode=$mode
last_trigger=$LAST_TRIGGER
reclaim_count=$RECLAIM_COUNT
arknights_fps_lock=$ARKNIGHTS_FPS_STATUS
mem_tot_free_avail_cached_swaptot_swapused_mb=$mem
zram_mm_stat=$(cat /sys/block/zram0/mm_stat 2>/dev/null || echo none)
EOF
    chmod 0644 "$STATE_FILE" 2>/dev/null || true
}

# 1. Boot settle + initialize ZRAM, gentle VM tuning, and per-app Arknights 60fps lock
sleep 5
setup_zram_and_vm
lock_arknights_60fps
write_state "initialized"

# 2. One-shot boot cache reclaim (+25s total)
sleep 20
if [ "$(getprop persist.sys.wsa.dynmem)" != "0" ]; then
    do_reclaim "boot" "boot_settled"
fi
write_state "event_wait"

# 3. Pure event-driven loop: block on Android events logcat, reclaim ONLY when an app closes
while true; do
    logcat -b events -T 1 -v tag wm_task_removed:I wm_destroy_activity:I *:S 2>/dev/null | while IFS= read -r line; do
        if [ "$(getprop persist.sys.wsa.dynmem)" = "0" ]; then
            continue
        fi

        trigger=""
        case "$line" in
            *wm_task_removed:*)
                # Ignore transient system/recents removals without real user task impact only if needed;
                # wm_task_removed fires cleanly when closing a WSA app window (X button / finishAndRemoveTask)
                trigger="wm_task_removed"
                ;;
            *wm_destroy_activity:*)
                # Ignore launchers, WSA shells, system dialogs, and config relaunches
                case "$line" in
                    *com.android.launcher3*|*com.microsoft.windows.*|*com.android.systemui*|*com.android.permissioncontroller*|*com.android.packageinstaller*|*relaunch*)
                        continue
                        ;;
                    *finish*|*remove*|*died*|*destroy*)
                        trigger="wm_destroy_activity"
                        ;;
                    *)
                        continue
                        ;;
                esac
                ;;
            *)
                continue
                ;;
        esac

        now="$(date +%s)"
        elapsed=$((now - LAST_RECLAIM_TS))
        if [ "$elapsed" -lt "$COOLDOWN_SEC" ]; then
            continue
        fi

        # Wait briefly so the closing app finishes process exit & EGL/GPU surface teardown cleanly
        sleep "$CLOSE_SETTLE_SEC"

        if [ "$(getprop persist.sys.wsa.dynmem)" = "0" ]; then
            continue
        fi

        if has_active_user_app; then
            # Another game/app is still active -> light page-cache trim only, NEVER compact_memory!
            do_reclaim "cache_only" "$trigger"
            write_state "closed_app_cache_only"
        else
            # All user apps closed -> full deep reclaim + Hyper-V page_reporting return to Windows
            do_reclaim "deep" "$trigger"
            write_state "closed_app_deep"
        fi
    done
    # Auto-recover if logd restarts
    sleep 5
done
