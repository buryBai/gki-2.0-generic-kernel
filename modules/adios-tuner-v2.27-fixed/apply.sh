#!/system/bin/sh
# Status is a line-oriented protocol. Never execute saved preferences as shell code.
MODDIR=${0%/*}
CONF=/data/adb/adios_tuner_v29.conf
LOGDIR=/storage/emulated/0/Android/adios_tuner
BOOTLOG=/data/adb/adios_tuner_v29_boot.log
KERNEL_CONFIG=/proc/config.gz
KERNEL_SYSCTL=/proc/sys/kernel
IPV4_SYSCTL=/proc/sys/net/ipv4
QDISC_NODE=/proc/sys/net/core/default_qdisc
KSM_DIR=/sys/kernel/mm/ksm
LRU_GEN_DIR=/sys/kernel/mm/lru_gen
BORE_KEYS='BORE_FORK_ATAVISTIC BORE_PENALTY_OFFSET BORE_PENALTY_SCALE BORE_SCORE_ROUNDING BORE_SMOOTHNESS_LONG BORE_SMOOTHNESS_SHORT BORE_CACHE_LIFETIME'
. "$MODDIR/hmbird.sh"

read_node() {
    value=
    [ -r "$1" ] || return 0
    case "$1" in
        "$KERNEL_SYSCTL"/*|"$IPV4_SYSCTL"/*|"$QDISC_NODE")
            # mksh read can request one byte. Numeric sysctls then return EOF
            # at the next offset, so use a buffered read for /proc/sys nodes.
            value=$(cat "$1" 2>/dev/null) || value=
            value=${value%%'
'*}
            ;;
        *) IFS= read -r value 2>/dev/null < "$1" || : ;;
    esac
    return 0
}

bore_knob() {
    case "$1" in
        BORE_FORK_ATAVISTIC) bore_name=fork_atavistic; bore_max=3 ;;
        BORE_PENALTY_OFFSET) bore_name=penalty_offset; bore_max=64 ;;
        BORE_PENALTY_SCALE) bore_name=penalty_scale; bore_max=4095 ;;
        BORE_SCORE_ROUNDING) bore_name=score_rounding; bore_max=1 ;;
        BORE_SMOOTHNESS_LONG) bore_name=smoothness_long; bore_max=1 ;;
        BORE_SMOOTHNESS_SHORT) bore_name=smoothness_short; bore_max=1 ;;
        BORE_CACHE_LIFETIME) bore_name=cache_lifetime; bore_max=4294967295 ;;
        *) return 1 ;;
    esac
    bore_node=$KERNEL_SYSCTL/sched_burst_$bore_name
}

valid_uint() {
    case "$1" in ''|*[!0-9]*|0[0-9]*) return 1 ;; esac
    [ "${#1}" -le "${#2}" ] || return 1
    [ "${#1}" -eq "${#2}" ] || return 0
    # Avoid overflowing 32-bit shell comparisons for BORE's unsigned nanoseconds.
    if [ "${#1}" -eq 10 ]; then
        awk -v n="$1" -v max="$2" 'BEGIN { exit !(n + 0 <= max + 0) }'
    else
        [ "$1" -le "$2" ]
    fi
}

normalize_ttl() {
    ttl_ms=$1
    while [ "${#ttl_ms}" -gt 1 ] && [ "${ttl_ms#0}" != "$ttl_ms" ]; do
        ttl_ms=${ttl_ms#0}
    done
}

valid() {
    case "$1:$2" in
        SCHED:adios|SCHED:bfq|SCHED:kyber|SCHED:mq-deadline|SCHED:none|\
        QDISC:fq|QDISC:fq_codel|QDISC:cake|QDISC:pfifo_fast|\
        KSM:0|KSM:1|BBR3:0|BBR3:1|BORE:0|BORE:1|MGLRU:0|MGLRU:1|OPT:1|OPT:128|OPT:256|OPT:512) return 0 ;;
    esac
    case "$1" in
        TTL|MGLRU_TTL)
            [ "${#2}" -le 5 ] || return 1
            normalize_ttl "$2"
            valid_uint "$ttl_ms" 60000 ;;
        BORE_*) bore_knob "$1" && valid_uint "$2" "$bore_max" ;;
        *) return 1 ;;
    esac
}

load() {
    saved_bore_knobs=
    [ -f "$CONF" ] || return 0
    while IFS='=' read -r key setting; do
        valid "$key" "$setting" || continue
        case "$key" in
            SCHED) sched=$setting ;; QDISC) qdisc=$setting ;; KSM) ksm=$setting ;;
            BBR3) bbr3=$setting ;; BORE) bore_target=$setting ;; OPT) opt=$setting ;;
            MGLRU) mglru_target=$setting ;; TTL) ttl=$ttl_ms ;;
            BORE_*) saved_bore_knobs="$saved_bore_knobs $key=$setting" ;;
        esac
    done < "$CONF"
}

bore_saved() {
    bore_saved_value=
    for bore_entry in $saved_bore_knobs; do
        if [ "${bore_entry%%=*}" = "$1" ]; then bore_saved_value=${bore_entry#*=}; fi
    done
}

lock_settings() {
    # Use flock when available and an atomic directory lock otherwise.
    if ! hmbird_find_flock; then
        adios_fallback_lock "$CONF.lock" || {
            echo '无法取得模块设置锁，请稍后重试。' >&2
            return 1
        }
        return 0
    fi
    umask 077
    exec 8<>"$CONF.lock" || return 1
    lock_result=0
    hmbird_try_lock 8 || lock_result=$?
    case "$lock_result" in
        0) return 0 ;;
        1) echo '另一项设置正在应用，刷新后重试。' >&2 ;;
        *) echo '无法取得模块设置锁。' >&2 ;;
    esac
    return 1
}

save() (
    umask 077
    tmp=$(mktemp "${CONF}.XXXXXX") || exit 1
    if [ -f "$CONF" ]; then
        awk -F= -v key="$1" -v other="${3:-}" '$1 != key && (other == "" || $1 != other)' \
            "$CONF" > "$tmp" || { rm -f "$tmp"; exit 1; }
    fi
    if { printf '%s=%s\n' "$1" "$2" &&
         { [ "$#" -eq 2 ] || printf '%s=%s\n' "$3" "$4"; }; } >> "$tmp" &&
        mv -f "$tmp" "$CONF"; then
        exit 0
    fi
    rm -f "$tmp"
    exit 1
)

write_checked() {
    if [ ! -w "$1" ]; then printf '节点不可写：%s\n' "$1" >&2; return 1; fi
    printf '%s\n' "$2" > "$1" || return 1
    read_node "$1"
    if [ "$value" != "$2" ]; then printf '回读值为 %s，目标为 %s。\n' "$value" "$2" >&2; return 1; fi
}

read_ksm() {
    read_node "$KSM_DIR/run"
    ksm_state=$value
    if [ ! -e "$KSM_DIR/run" ]; then
        ksm_health=missing
    else
        case "$ksm_state" in
            0|1|2)
                if [ -w "$KSM_DIR/run" ]; then ksm_health=ready; else ksm_health=read-only; fi ;;
            *) ksm_health=unreadable ;;
        esac
    fi
}

read_mglru() {
    read_node "$LRU_GEN_DIR/enabled"
    mglru_mask=$value
    mglru_state=
    case "$mglru_mask" in
        0[xX]*)
            mglru_digits=${mglru_mask#??}
            case "$mglru_digits" in ''|*[!0-9a-fA-F]*) return 1 ;; esac
            [ "${#mglru_digits}" -le 7 ] || return 1
            mglru_bits=$((0x$mglru_digits)) ;;
        *)
            mglru_digits=$mglru_mask
            case "$mglru_digits" in ''|*[!0-9]*) return 1 ;; esac
            while [ "${#mglru_digits}" -gt 1 ] && [ "${mglru_digits#0}" != "$mglru_digits" ]; do
                mglru_digits=${mglru_digits#0}
            done
            valid_uint "$mglru_digits" 2147483647 || return 1
            mglru_bits=$((mglru_digits)) ;;
    esac
    mglru_state=$((mglru_bits & 1))
}

write_mglru_mask() {
    mglru_node=$LRU_GEN_DIR/enabled
    if [ ! -w "$mglru_node" ]; then printf '节点不可写：%s\n' "$mglru_node" >&2; return 1; fi
    mglru_requested=$1
    printf '0x%04x\n' "$mglru_requested" > "$mglru_node" || return 1
    read_mglru || { echo 'MGLRU 掩码回读失败。' >&2; return 1; }
    if [ "$mglru_bits" -ne "$mglru_requested" ]; then
        printf 'MGLRU 回读掩码为 %s，目标为 0x%04x。\n' "$mglru_mask" "$mglru_requested" >&2
        return 1
    fi
}

write_mglru() {
    read_mglru || { echo 'MGLRU 掩码不可读。' >&2; return 1; }
    if [ "$mglru_state" != "$1" ]; then
        # Bit 0 is LRU_GEN_CORE. Preserve the bits for optional aging features.
        write_mglru_mask "$(((mglru_bits & ~1) | $1))" || return 1
    fi
    if [ "$1" = 1 ]; then echo 'MGLRU 已开启。'; else echo 'MGLRU 已关闭。'; fi
}

write_ttl() {
    ttl_node=$LRU_GEN_DIR/min_ttl_ms
    if [ ! -w "$ttl_node" ]; then printf '节点不可写：%s\n' "$ttl_node" >&2; return 1; fi
    expected_ttl=$1
    if [ -r "$KERNEL_CONFIG" ] && command -v zcat >/dev/null 2>&1; then
        ttl_hz=$(zcat "$KERNEL_CONFIG" 2>/dev/null | awk -F= '$1 == "CONFIG_HZ" { print $2 }')
        # For these tick rates, msecs_to_jiffies() rounds up to a whole number of milliseconds.
        case "$ttl_hz" in
            100|200|250|500|1000)
                ttl_tick=$((1000 / ttl_hz))
                expected_ttl=$((($1 + ttl_tick - 1) / ttl_tick * ttl_tick)) ;;
        esac
    fi
    printf '%s\n' "$1" > "$ttl_node" || return 1
    read_node "$ttl_node"
    if [ "$value" != "$expected_ttl" ]; then
        printf 'MGLRU 回读 %s，预期 %s ms。\n' "${value:-不可读}" "$expected_ttl" >&2
        return 1
    fi
    if [ "$value" != "$1" ]; then
        printf 'MGLRU 请求 %s ms，内核按时钟节拍取整为 %s ms。\n' "$1" "$value"
    else
        printf 'MGLRU 最短保留时间已设为 %s ms。\n' "$value"
    fi
}

apply_mglru_ttl() {
    read_mglru || { echo 'MGLRU 掩码不可读。' >&2; return 1; }
    [ -w "$LRU_GEN_DIR/enabled" ] || { echo 'MGLRU 开关不可写。' >&2; return 1; }
    previous_mglru_bits=$mglru_bits
    read_node "$LRU_GEN_DIR/min_ttl_ms"
    valid_uint "$value" 4294967295 || { echo '原 TTL 不可读。' >&2; return 1; }
    previous_ttl=$value
    if write_ttl "$1"; then
        if write_mglru 1; then
            read_node "$LRU_GEN_DIR/min_ttl_ms"
            [ "$value" != "$expected_ttl" ] || return 0
            echo '开启 MGLRU 后 TTL 回读发生变化。' >&2
        fi
        if ! read_mglru || [ "$mglru_bits" -ne "$previous_mglru_bits" ]; then
            write_mglru_mask "$previous_mglru_bits" || echo '原 MGLRU 掩码未能确认恢复，请刷新。' >&2
        fi
    fi

    # Keep the previous TTL if the combined action could not be confirmed.
    if printf '%s\n' "$previous_ttl" > "$LRU_GEN_DIR/min_ttl_ms"; then
        read_node "$LRU_GEN_DIR/min_ttl_ms"
        [ "$value" = "$previous_ttl" ] || echo '原 TTL 回读不一致，请刷新。' >&2
    else
        echo '原 TTL 恢复失败，请刷新。' >&2
    fi
    return 1
}

apply() {
    valid "$1" "$2" || { echo '参数不支持。' >&2; return 2; }
    case "$1" in
        BORE) write_checked "$KERNEL_SYSCTL/sched_bore" "$2" || return 1
              if [ "$2" = 1 ]; then echo 'BORE 已开启。'; else echo 'BORE 已关闭。'; fi ;;
        BORE_*) write_checked "$bore_node" "$2" || return 1
                printf 'BORE %s 已设为 %s。\n' "$bore_name" "$value" ;;
        KSM) read_ksm
             [ "$ksm_health" = ready ] || { echo '当前内核的 KSM 开关不可用。' >&2; return 1; }
             if [ "$2" = 1 ]; then
                 read_node "$KSM_DIR/pages_to_scan"
                 if [ "$value" = 0 ]; then
                     write_checked "$KSM_DIR/pages_to_scan" 100 || return 1
                     echo 'KSM 扫描预算已恢复为每轮 100 页。'
                 fi
             fi
             write_checked "$KSM_DIR/run" "$2" || return 1
             if [ "$2" = 1 ]; then
                 echo 'KSM 已允许扫描。实际扫描进度见页面计数。'
             else
                 echo 'KSM 已停止扫描。'
             fi ;;
        BBR3) cc=cubic
              [ "$2" != 1 ] || cc=bbr3
              read_node "$IPV4_SYSCTL/tcp_available_congestion_control"
              case " $value " in *" $cc "*) ;; *) echo "$cc 当前不可用。" >&2; return 1 ;; esac
              write_checked "$IPV4_SYSCTL/tcp_congestion_control" "$cc" || return 1
              printf 'TCP 默认拥塞控制已设为 %s。\n' "$cc" ;;
        QDISC) write_checked "$QDISC_NODE" "$2" && echo "默认队列已设为 $2。" || return 1 ;;
        MGLRU) write_mglru "$2" || return 1 ;;
        TTL) write_ttl "$ttl_ms" || return 1 ;;
        MGLRU_TTL) apply_mglru_ttl "$ttl_ms" || return 1 ;;
        SCHED|OPT)
            count=0 failed=0
            rollback_file=$(mktemp /data/adb/adios_tuner_rollback.XXXXXX) || {
                echo '无法创建回滚记录，本次未修改块设备。' >&2
                return 1
            }
            for node in /sys/block/*/queue/scheduler; do
                case "$node" in /sys/block/zram*|/sys/block/loop*|/sys/block/ram*|/sys/block/dm-*) continue ;; esac
                read_node "$node"
                [ -n "$value" ] || continue
                queue=${node%/scheduler}
                disk=${queue%/queue}; disk=${disk##*/}
                if [ "$1" = SCHED ]; then
                    available=$(printf '%s' "$value" | tr -d '[]')
                    case " $available " in *" $2 "*) ;; *) continue ;; esac
                    old_scheduler=
                    case "$value" in
                        *'['*']'*) old_scheduler=${value#*\[}; old_scheduler=${old_scheduler%%\]*} ;;
                        *) failed=$((failed+1)); echo "$disk 原调度器不可读。" >&2; continue ;;
                    esac
                    printf '%s\t%s\n' "$node" "$old_scheduler" >> "$rollback_file" || {
                        while IFS="$(printf '\t')" read -r rollback_node rollback_value; do
                            [ -n "$rollback_node" ] || continue
                            printf '%s\n' "$rollback_value" > "$rollback_node" 2>/dev/null || :
                        done < "$rollback_file"
                        rm -f "$rollback_file"
                        echo '无法记录块设备原值，本次未修改。' >&2
                        return 1
                    }
                    if printf '%s\n' "$2" 2>/dev/null > "$node"; then
                        read_node "$node"
                        case "$value" in *"[$2]"*) count=$((count+1)); echo "$disk → $2"; continue ;; esac
                    fi
                else
                    case "$value" in *'[adios]'*) ;; *) continue ;; esac
                    preset=$2
                    [ "$preset" != 1 ] || preset=512
                    read_node "$queue/read_ahead_kb"
                    old_ahead=$value
                    case "$old_ahead" in ''|*[!0-9]*)
                        failed=$((failed+1)); echo "$disk 原预读值不可读。" >&2; continue ;;
                    esac
                    printf '%s\t%s\n' "$queue/read_ahead_kb" "$old_ahead" >> "$rollback_file" || {
                        while IFS="$(printf '\t')" read -r rollback_node rollback_value; do
                            [ -n "$rollback_node" ] || continue
                            printf '%s\n' "$rollback_value" > "$rollback_node" 2>/dev/null || :
                        done < "$rollback_file"
                        rm -f "$rollback_file"
                        echo '无法记录块设备原值，本次未修改。' >&2
                        return 1
                    }
                    if write_checked "$queue/read_ahead_kb" "$preset"; then
                        count=$((count+1)); echo "$disk 预读已设为 $preset KiB。"; continue
                    fi
                fi
                failed=$((failed+1)); echo "$disk 写入失败。" >&2
            done
            if [ "$count" -eq 0 ] || [ "$failed" -ne 0 ]; then
                while IFS="$(printf '\t')" read -r rollback_node rollback_value; do
                    [ -n "$rollback_node" ] || continue
                    printf '%s\n' "$rollback_value" > "$rollback_node" 2>/dev/null || :
                done < "$rollback_file"
                rm -f "$rollback_file"
                [ "$count" -gt 0 ] || echo '没有成功应用的块设备。' >&2
                [ "$failed" -eq 0 ] || echo '部分设备写入失败，已尝试恢复原值。' >&2
                return 1
            fi
            rm -f "$rollback_file"
            ;;
    esac
}

emit() { printf '%s=%s\n' "$1" "$2"; }

emit_node() {
    read_node "$2"
    emit "$1" "$value"
}

emit_writable() {
    if [ -w "$2" ]; then emit "${1}_writable" 1; else emit "${1}_writable" 0; fi
}

log_action() {
    [ -d /storage/emulated/0/Android ] || return 0
    mkdir -p "$LOGDIR" 2>/dev/null || return 0
    printf '[%s] %s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$2" >> "$LOGDIR/action.log" 2>/dev/null || :
}
active() {
    selected=
    case "$1" in *'['*']'*) selected=${1#*\[}; selected=${selected%%\]*} ;; esac
}

bore_status() {
    emit_node bore "$KERNEL_SYSCTL/sched_bore"
    emit_writable bore "$KERNEL_SYSCTL/sched_bore"
    emit bore_target "${bore_target:-}"
    for bore_key in $BORE_KEYS; do
        bore_knob "$bore_key" || continue
        emit_node "bore_$bore_name" "$bore_node"
        emit_writable "bore_$bore_name" "$bore_node"
        bore_saved "$bore_key"
        emit "bore_${bore_name}_saved" "$bore_saved_value"
    done
}

mglru_status() {
    read_mglru || :
    emit mglru_mask "$mglru_mask"
    emit mglru "$mglru_state"
    emit_writable mglru "$LRU_GEN_DIR/enabled"
    emit mglru_target "${mglru_target:-}"
    emit_node ttl "$LRU_GEN_DIR/min_ttl_ms"
    emit_writable ttl "$LRU_GEN_DIR/min_ttl_ms"
    emit ttl_target "${ttl:-}"
}

live_status() {
    bore_status
    read_ksm
    emit ksm "$ksm_state"
    emit ksm_health "$ksm_health"
    if [ "$ksm_health" = ready ]; then emit ksm_writable 1; else emit ksm_writable 0; fi
    emit_node ksm_shared "$KSM_DIR/pages_shared"
    emit_node ksm_sharing "$KSM_DIR/pages_sharing"
    emit_node ksm_full_scans "$KSM_DIR/full_scans"
    emit_node ksm_pages_scanned "$KSM_DIR/pages_scanned"
    emit_node ksm_zero_pages "$KSM_DIR/ksm_zero_pages"
    emit_node ksm_pages_to_scan "$KSM_DIR/pages_to_scan"
    emit_node ksm_sleep_ms "$KSM_DIR/sleep_millisecs"
    emit_node ksm_unshared "$KSM_DIR/pages_unshared"
    emit ksm_target "${ksm:-}"
    emit_node cc "$IPV4_SYSCTL/tcp_congestion_control"
    emit_writable cc "$IPV4_SYSCTL/tcp_congestion_control"
    emit_node cc_available "$IPV4_SYSCTL/tcp_available_congestion_control"
    emit_node cc_allowed "$IPV4_SYSCTL/tcp_allowed_congestion_control"
    emit bbr3_target "${bbr3:-}"
    emit_node qdisc "$QDISC_NODE"
    emit_writable qdisc "$QDISC_NODE"
    emit qdisc_target "${qdisc:-}"
    mglru_status
    hmbird_status
}

status() {
    emit_node kernel "$KERNEL_SYSCTL/osrelease"
    live_status
    emit sched_target "${sched:-}"
    emit opt "${opt:-}"
    seen=0
    for node in /sys/block/*/queue/scheduler; do
        case "$node" in /sys/block/zram*|/sys/block/loop*|/sys/block/ram*|/sys/block/dm-*) continue ;; esac
        read_node "$node"
        case "$value" in *'['*']'*) ;; *) continue ;; esac
        disk=${node%/queue/scheduler}; disk=${disk##*/}
        emit "disk_$disk" "$value"
        case "$value" in
            *'[adios]'*)
                read_node "${node%/scheduler}/iosched/adios_version"
                [ -z "$value" ] || emit "adios_version_$disk" "$value"
                ;;
        esac
        read_node "${node%/scheduler}/read_ahead_kb"; emit "ahead_$disk" "$value"
        seen=$((seen+1))
    done
    emit disks "$seen"
    read_node /sys/block/zram0/comp_algorithm; active "$value"; emit zram_algorithm "$selected"
    read_node /sys/block/zram0/disksize; emit zram_size "$value"
    read_node /sys/block/zram0/mm_stat; emit zram_stats "$value"
    read_node /sys/block/zram0/backing_dev; emit backing "$value"
    read_node /sys/block/zram0/bd_stat; emit backing_stats "$value"
    [ ! -e /sys/block/zram0/writeback ] || emit writeback 1
    if [ -e /sys/block/zram0/recompress ] && [ -e /sys/block/zram0/recomp_algorithm ]; then emit multicomp 1; fi
    if [ -r /sys/block/zram0/recomp_algorithm ]; then
        algorithms=
        while IFS= read -r entry; do
            [ -n "$entry" ] || continue
            algorithms="${algorithms:+$algorithms / }$entry"
        done < /sys/block/zram0/recomp_algorithm
        emit recomp "$algorithms"
    fi
    if [ -r /proc/swaps ]; then
        awk 'NR > 1 && $3 ~ /^[0-9]+$/ && $4 ~ /^[0-9]+$/ { total += $3; used += $4; if ($1 ~ /(^|\/)zram0$/) z = $4 }
             END { printf "swap_total=%.0f\nswap_used=%.0f\nzram_swap=%.0f\n", total, used, z }' /proc/swaps
    fi
}

capabilities() {
    if [ ! -r "$KERNEL_CONFIG" ] || ! command -v zcat >/dev/null 2>&1; then return 0; fi
    zcat "$KERNEL_CONFIG" 2>/dev/null | awk '
        /^CONFIG_(SCHED_BORE|HMBIRD_SCHED|KSM|LRU_GEN|MQ_IOSCHED_ADIOS|ZRAM_WRITEBACK|ZRAM_MULTI_COMP|NET_SCH_FQ|NET_SCH_FQ_CODEL|NET_SCH_CAKE|F2FS_FS_LZ4HC|F2FS_FS_ZSTD|TCP_CONG_(BBR3|BIC|CDG|DCTCP|HTCP|VEGAS|WESTWOOD|YEAH|ILLINOIS))=[ym]$/ { print }
        /^# CONFIG_(SCHED_BORE|HMBIRD_SCHED|KSM|LRU_GEN|MQ_IOSCHED_ADIOS|ZRAM_WRITEBACK|ZRAM_MULTI_COMP|NET_SCH_FQ|NET_SCH_FQ_CODEL|NET_SCH_CAKE|F2FS_FS_LZ4HC|F2FS_FS_ZSTD|TCP_CONG_(BBR3|BIC|CDG|DCTCP|HTCP|VEGAS|WESTWOOD|YEAH|ILLINOIS)) is not set$/ { print $2 "=n" }
        /^CONFIG_ARM64=/ { print "config_readable=1" }'
}

if [ "${1:-}" = onyx ]; then
    shift
    exec /system/bin/sh "$MODDIR/onyx.sh" "$@"
fi

if [ "${1:-}" = diagnostics ] && [ "$#" -eq 1 ]; then
    exec /system/bin/sh "$MODDIR/diagnostics.sh"
fi

if [ "${1:-}" = hmbird-service ]; then
    hmbird_service
    exit $?
fi

case "${1:-}" in
    set) lock_settings "${2:-}" || exit 1 ;;
    bore|boot) lock_settings "$1" || exit 1 ;;
esac
load
case "$1" in
    probe) echo TUNER_READY ;;
    stat|status) status ;;
    caps) capabilities ;;
    live) live_status ;;
    hmbird) shift; hmbird_action "$@" ;;
    bore|set)
        if [ "$1" = bore ]; then set -- set BORE "$2"; fi
        [ "$#" -eq 3 ] || { echo '参数不支持。' >&2; exit 2; }
        apply "$2" "$3" || exit $?
        case "$2" in
            TTL) set -- set TTL "$ttl_ms" ;;
            MGLRU_TTL) set -- set TTL "$ttl_ms" MGLRU 1 ;;
        esac
        shift
        save "$@" || { echo '当前值已修改，保存失败。' >&2; exit 1; }
        log_action "$1" "$2"
        if [ "$#" -eq 4 ]; then log_action "$3" "$4"; fi
        echo '已保存开机设置。' ;;
    boot)
        result=0 ttl_restored=1
        [ -z "${sched:-}" ] || apply SCHED "$sched" || result=1
        [ -z "${opt:-}" ] || apply OPT "$opt" || result=1
        if [ -n "${ksm:-}" ]; then
            read_ksm
            if [ "$ksm_health" = ready ]; then
                apply KSM "$ksm" || result=1
            else
                echo 'KSM 接口不可用，跳过开机恢复，保留已保存的设置。'
            fi
        fi
        [ -z "${bbr3:-}" ] || apply BBR3 "$bbr3" || result=1
        [ -z "${qdisc:-}" ] || apply QDISC "$qdisc" || result=1
        if [ -n "${ttl:-}" ] && ! apply TTL "$ttl"; then
            result=1 ttl_restored=0
        fi
        if [ "${mglru_target:-}" = 1 ] && [ "$ttl_restored" = 0 ]; then
            echo 'TTL 恢复失败，本次跳过 MGLRU 开启。' >&2
        elif [ -n "${mglru_target:-}" ]; then
            apply MGLRU "$mglru_target" || result=1
        fi
        for bore_key in $BORE_KEYS; do
            bore_saved "$bore_key"
            [ -n "$bore_saved_value" ] || continue
            bore_knob "$bore_key" || continue
            if [ -w "$bore_node" ]; then
                apply "$bore_key" "$bore_saved_value" || result=1
            else
                printf 'BORE %s 接口不可写，跳过开机恢复。\n' "$bore_name"
            fi
        done
        if [ -n "${bore_target:-}" ]; then
            if [ -w "$KERNEL_SYSCTL/sched_bore" ]; then
                apply BORE "$bore_target" || result=1
            else
                echo 'BORE 接口不可写，跳过开机恢复。'
            fi
        fi
        exit "$result" ;;
    log)
        for file in "$BOOTLOG" "$LOGDIR/action.log"; do
            [ ! -f "$file" ] || tail -n 60 "$file"
        done
        for file in "$HMBIRD_RUNTIME/heartbeat.prev.log" "$HMBIRD_RUNTIME/heartbeat.log"; do
            if [ -r "$file" ]; then
                printf '\n--- 风驰心跳服务 ---\n'
                tail -n 40 "$file"
            fi
        done
        if [ -e "$HMBIRD_PROC/scx_enable" ]; then
            printf '\n--- 风驰内核事件（本次启动） ---\n'
            hmbird_events=$(dmesg 2>/dev/null | grep -E 'onyx_hmbird: (heartbeat rollback|switch request=|switch returned|suspend rollback|suspend deferred)|<hmbird_sched>.*type\([0-9]+\)' | tail -n 30)
            printf '%s\n' "${hmbird_events:-暂未读取到风驰内核事件。}"
        fi ;;
    *) echo '不支持的操作。' >&2; exit 2 ;;
esac

