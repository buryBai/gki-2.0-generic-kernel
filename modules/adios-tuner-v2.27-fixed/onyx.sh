#!/system/bin/sh
# Bounded, explicit runtime controls for the Onyx public kernel.
MODDIR=${0%/*}
. "$MODDIR/hmbird.sh"
SYS=/sys
PROC=/proc
RUNLOCK=/data/adb/adios_tuner_onyx_runtime.lock
PUB=$SYS/kernel/onyx
DAMON=$SYS/module/damon_reclaim/parameters
THP=$SYS/kernel/mm/transparent_hugepage/enabled
PREFS=/data/adb/adios_tuner_onyx.conf

# Store data only. Every restored operation passes the normal command validation.
save_runtime() (
    [ "${ONYX_RESTORING:-0}" != 1 ] || exit 0
    umask 077
    pref_key=$command
    case "$command" in f2fs-stat|f2fs-period) pref_key=$command.$1 ;; esac
    pref_tmp=$(mktemp "${PREFS}.XXXXXX") || exit 1
    if [ -f "$PREFS" ]; then
        awk -F= -v key="$pref_key" '$1 != key' "$PREFS" > "$pref_tmp" || { rm -f "$pref_tmp"; exit 1; }
    fi
    if { printf '%s=%s' "$pref_key" "$command"; printf ' %s' "$@"; printf '\n'; } >> "$pref_tmp" &&
        mv -f "$pref_tmp" "$PREFS"; then
        echo '已保存，开机后自动恢复。'
    else
        rm -f "$pref_tmp"
        fail '当前值已应用，开机设置保存失败。'
        exit 1
    fi
)

restore_runtime() {
    [ -r "$PREFS" ] || return 0
    restore_result=0
    restore_tune_failed=0
    # DAMON requires a stopped worker while restoring its parameters.
    if grep -q '^damon-tune=' "$PREFS"; then
        checked "$DAMON/enabled" N || return 1
    fi
    for restore_phase in settings damon; do
        while IFS='=' read -r pref_key pref_args; do
            case "$pref_args" in ''|*[!a-zA-Z0-9_.:[:space:]-]*)
                [ "$pref_key" != damon-tune ] || restore_tune_failed=1
                restore_result=1
                continue ;;
            esac
            case "$pref_key:$restore_phase" in
                damon:damon) ;;
                async:settings|headroom:settings|thp:settings|kcompressd:settings|nodecache:settings|damon-tune:settings|f2fs-stat.*:settings|f2fs-period.*:settings) ;;
                *) continue ;;
            esac
            # Globbing is disabled and shell syntax is never evaluated.
            set -f
            set -- $pref_args
            case "$pref_key" in
                f2fs-stat.*|f2fs-period.*) expected_key=$1.${2:-} ;;
                *) expected_key=$1 ;;
            esac
            [ "$expected_key" = "$pref_key" ] || { restore_result=1; continue; }
            case "$1" in async|headroom|thp|kcompressd|nodecache|damon-tune|f2fs-stat|f2fs-period|damon) ;;
                *) restore_result=1; continue ;; esac
            if [ "$1:${2:-}:$restore_tune_failed" = damon:1:1 ]; then
                fail 'DAMON 参数恢复失败，本次跳过开启。'
                restore_result=1
                continue
            fi
            if ! ONYX_RESTORING=1 sh "$MODDIR/onyx.sh" "$@"; then
                restore_result=1
                [ "$pref_key" != damon-tune ] || restore_tune_failed=1
            fi
        done < "$PREFS"
    done
    return "$restore_result"
}

emit() { printf '%s=%s\n' "$1" "$2"; }
get() { [ -r "$1" ] && cat "$1" 2>/dev/null; }
first() { get "$1" | head -n 1; }
probe() {
    if [ -w "$2" ]; then emit "$1" rw
    elif [ -e "$2" ]; then emit "$1" ro
    else emit "$1" missing; fi
}
field() { emit "$1" "$(first "$2")"; }
thp_mode() { first "$THP" | sed -n 's/.*\[\([^]]*\)\].*/\1/p'; }
cfg() { [ -r "$PROC/config.gz" ] && zcat "$PROC/config.gz" 2>/dev/null; }
uint() {
    case "$1" in ''|*[!0-9]*|0[0-9]*) return 1 ;; esac
    [ "${#1}" -le "${#2}" ] || return 1
    [ "${#1}" -eq "${#2}" ] || return 0
    if [ "${#1}" -eq 10 ]; then
        awk -v n="$1" -v cap="$2" 'BEGIN {exit !(n+0 <= cap+0)}'
        return $?
    fi
    [ "$1" -le "$2" ]
}
between() { uint "$1" "$3" && [ "$1" -ge "$2" ]; }
boolean() { [ "$1" = 0 ] || [ "$1" = 1 ]; }
yn() { if [ "$1" = 1 ]; then printf Y; else printf N; fi; }
fail() { printf '%s\n' "$*" >&2; return 1; }

kernel_build_number() {
    first "$PROC/version" | sed -n 's/^Linux version [^ ]* (gki@gki-bore411-adios4-hmbird) .* #\([0-9][0-9]*\) SMP .*/\1/p'
}

is_target() {
    case "$(first "$PROC/sys/kernel/osrelease"):$1" in
        6.6.163-android15-8-bore411-adios4-4k:5|\
        6.6.163-android15-8-bore411-adios4-4k:6|\
        6.6.165-android15-8-bore411-adios4-4k:7|\
        6.6.165-android15-8-bore411-adios4-4k:8) ;;
        *) return 1 ;;
    esac
    [ -r "$PUB/status" ] || return 1
    for product_key in ro.product.device ro.product.vendor.device ro.product.odm.device; do
        case "$(getprop "$product_key" 2>/dev/null)" in [Oo][Nn][Yy][Xx]) return 0 ;; esac
    done
    return 1
}

write_node() {
    [ -e "$1" ] && [ -w "$1" ] || { fail "节点不可写：${1##*/}"; return 1; }
    printf '%s\n' "$2" > "$1" || { fail "内核拒绝：${1##*/}"; return 1; }
}
checked() {
    write_node "$1" "$2" || return 1
    [ "$(first "$1")" = "$2" ] || fail "回读不一致：${1##*/}"
}
set_default_node() {
    [ -e "$1" ] && [ -w "$1" ] || return 0
    printf '%s\n' "$2" > "$1" 2>/dev/null || :
}
drop_hidden_preferences() (
    [ -f "$PREFS" ] || exit 0
    tmp=$(mktemp "${PREFS}.XXXXXX") || exit 0
    awk -F= '$1 !~ /^(headroom|thp|kcompressd|nodecache|f2fs-stat\.|f2fs-period\.)/' "$PREFS" > "$tmp" || {
        rm -f "$tmp"
        exit 0
    }
    mv -f "$tmp" "$PREFS" || rm -f "$tmp"
)
apply_defaults() {
    # These controls are intentionally fixed in the compact WebUI profile.
    set_default_node "$PUB/async_reclaim" 1
    set_default_node "$PUB/headroom_bp" 0
    set_default_node "$THP" madvise
    set_default_node "$SYS/module/page_io/parameters/onyx_kcompressd" Y
    set_default_node "$SYS/module/f2fs/parameters/onyx_node_cache" Y
    for mount in "$SYS"/fs/f2fs/*/iostat_enable; do
        set_default_node "$mount" 1
    done
}
lock_runtime() {
    umask 077
    if ! hmbird_find_flock; then
        adios_fallback_lock "$RUNLOCK" || {
            fail '无法取得运行时锁，未写入设置。'
            return 1
        }
        return 0
    fi
    # Use a group: a failed exec redirection can terminate some Android shells.
    { exec 9<>"$RUNLOCK"; } 2>/dev/null || { fail '无法打开运行时锁文件，未写入设置。'; return 1; }
    lock_result=0
    hmbird_try_lock 9 || lock_result=$?
    case "$lock_result" in
        0) return 0 ;;
        1) fail '另一个调校操作正在执行，请稍后重试。' ;;
        *) fail '运行时锁获取失败，未写入设置。' ;;
    esac
}

snapshot() {
    build_number=$(kernel_build_number)
    build_release=$(first "$PROC/sys/kernel/osrelease")
    emit onyx_protocol 1
    emit persistence 1
    probe autostart_access "$PROC/hmbird_sched/scx_enable"
    if grep -qx 'autostart=autostart 1' "$PREFS" 2>/dev/null; then emit autostart 1; else emit autostart 0; fi
    emit saved_count "$(awk 'END {print NR+0}' "$PREFS" 2>/dev/null || echo 0)"
    if [ -r "$PREFS" ]; then
        while IFS='=' read -r pref_key pref_args; do
            case "$pref_key" in async|headroom|thp|kcompressd|nodecache|damon|damon-tune|autostart|f2fs-stat.*|f2fs-period.*)
                emit "saved_$pref_key" "$pref_args" ;;
            esac
        done < "$PREFS"
    fi
    emit kernel_release "$build_release"
    emit kernel_build_number "$build_number"
    if [ "$build_release:$build_number" = 6.6.165-android15-8-bore411-adios4-4k:8 ]; then
        build_evidence="$MODDIR/build-evidence-6.6.165-8.prop"
    elif [ "$build_release:$build_number" = 6.6.165-android15-8-bore411-adios4-4k:7 ]; then
        build_evidence="$MODDIR/build-evidence-6.6.165-7.prop"
    elif [ "$build_release:$build_number" = 6.6.163-android15-8-bore411-adios4-4k:6 ]; then
        build_evidence="$MODDIR/build-evidence.prop"
    else
        build_evidence=
    fi
    if [ -n "$build_evidence" ] && [ -r "$build_evidence" ]; then
        while IFS='=' read -r key value; do
            case "$key" in
                kernel_release|kernel_build|repository|commit|actions_run|artifact_id|artifact_sha256|autofdo|public_config|image_markers|kmi|kmi_new_regressions|kmi_preexisting)
                    emit "build_$key" "$value" ;;
            esac
        done < "$build_evidence"
    fi
    if is_target "$build_number"; then emit target 1; else emit target 0; fi
    cfg | awk '
      /^CONFIG_(AUTOFDO_CLANG|LTO_CLANG_THIN|ONYX_PUBLIC_POLICY|ONYX_EROFS_IOSTAT|F2FS_IOSTAT|LRU_GEN_ENABLED|TRANSPARENT_HUGEPAGE_MADVISE|KSM|ZRAM_TRACK_ENTRY_ACTIME|HMBIRD_SCHED|IRQ_WORK|PM_SLEEP|MODVERSIONS)=[ym]$/ {print}
      /^# CONFIG_(AUTOFDO_CLANG|LTO_CLANG_THIN|ONYX_PUBLIC_POLICY|ONYX_EROFS_IOSTAT|F2FS_IOSTAT|LRU_GEN_ENABLED|TRANSPARENT_HUGEPAGE_MADVISE|KSM|ZRAM_TRACK_ENTRY_ACTIME|HMBIRD_SCHED|IRQ_WORK|PM_SLEEP|MODVERSIONS) is not set$/ {print $2 "=n"}
      /^CONFIG_ARM64=y$/ {print "config_readable=1"}'
    field bore "$PROC/sys/kernel/sched_bore"
    field hmbird "$PROC/hmbird_sched/scx_enable"
    field mglru_mask "$SYS/kernel/mm/lru_gen/enabled"
    field onyx_status "$PUB/status"
    for pair in async:async_reclaim headroom:headroom_bp; do
        probe "${pair%%:*}_access" "$PUB/${pair#*:}"
        field "${pair%%:*}" "$PUB/${pair#*:}"
    done
    probe render_access "$PUB/render_hint"
    probe freq_access "$PUB/freq_floor"
    probe thp_access "$THP"; emit thp "$(thp_mode)"; field thp_choices "$THP"
    field thp_defrag "$SYS/kernel/mm/transparent_hugepage/defrag"
    awk '/^MemAvailable:/ {print "mem_available_kib=" $2}' "$PROC/meminfo" 2>/dev/null
    get "$PROC/pressure/memory" | awk '$1=="some" || $1=="full" {print "psi_" $1 "=" $2 " " $3 " " $4}'
    field vm_scale "$PROC/sys/vm/watermark_scale_factor"
    field vm_boost "$PROC/sys/vm/watermark_boost_factor"
    probe kcompressd_access "$SYS/module/page_io/parameters/onyx_kcompressd"
    field kcompressd "$SYS/module/page_io/parameters/onyx_kcompressd"
    probe nodecache_access "$SYS/module/f2fs/parameters/onyx_node_cache"
    field nodecache "$SYS/module/f2fs/parameters/onyx_node_cache"
    probe damon_access "$DAMON/enabled"
    damon_tune=rw
    for arg in enabled min_age quota_ms quota_sz quota_reset_interval_ms wmarks_high wmarks_mid wmarks_low skip_anon wmarks_interval kdamond_pid nr_reclaimed_regions bytes_reclaimed_regions nr_quota_exceeds; do
        field "damon_$arg" "$DAMON/$arg"
        case "$arg" in min_age|quota_ms|quota_sz|wmarks_high|wmarks_mid|wmarks_low|skip_anon)
            [ -w "$DAMON/$arg" ] || damon_tune=ro ;;
        esac
    done
    emit damon_tune_access "$damon_tune"
    count=0
    for d in "$SYS"/devices/system/cpu/cpufreq/policy*; do
        [ -d "$d" ] || continue
        id=${d##*/policy}
        uint "$id" 4095 || continue
        emit "policy_$id" "$(first "$d/related_cpus")|$(first "$d/scaling_min_freq")|$(first "$d/scaling_max_freq")|$(first "$d/scaling_cur_freq")"
        count=$((count + 1)); [ "$count" -lt 16 ] || break
    done
    for d in "$SYS"/block/zram*; do
        [ -d "$d" ] || continue
        id=${d##*/zram}; uint "$id" 31 || continue
        probe "zram_${id}_repack" "$d/onyx_repack"
        probe "zram_${id}_idle" "$d/idle"
        field "zram_${id}_size" "$d/disksize"
        field "zram_${id}_stats" "$d/mm_stat"
        emit "zram_${id}_primary" "$(first "$d/comp_algorithm" | sed -n 's/.*\[\([^]]*\)\].*/\1/p')"
        emit "zram_${id}_codec" "$(get "$d/recomp_algorithm" | awk 'NR<=4 {printf "%s%s", (NR==1?"":" / "), $0}')"
    done
    for fs in f2fs erofs; do
        count=0
        for d in "$SYS/fs/$fs/"*; do
            [ -d "$d" ] || continue
            id=${d##*/}; case "$id" in ''|*[!a-zA-Z0-9_.:-]*|.|..) continue ;; esac
            if [ "$fs" = f2fs ] && [ -e "$d/iostat_enable" ]; then
                emit "f2fs_mount_$id" "$(first "$d/iostat_enable")|$(first "$d/iostat_period_ms")"
                probe "f2fs_access_$id" "$d/iostat_enable"
                probe "f2fs_period_$id" "$d/iostat_period_ms"
                emit "f2fs_stats_$id" "$(get "$PROC/fs/f2fs/$id/iostat_info" | awk '
                    /^\[(READ|WRITE)\]$/ {type=substr($1,2,length($1)-2); next}
                    $1=="fs" && $2=="data:" && $3~/^[0-9]+$/ && $4~/^[0-9]+$/ {
                        printf "%s%s:%s:%s", (seen++?" ":""), type, $3, $4
                    }')"
            elif [ "$fs" = erofs ] && [ -e "$d/iostat" ]; then
                emit "erofs_$id" "$(get "$d/iostat" | awk 'NR<=4 && $2~/^[0-9]+$/ {printf "%s%s:%s",(NR==1?"":" "),$1,$2}')"
            else continue; fi
            count=$((count + 1)); [ "$count" -lt 24 ] || break
        done
    done
}

damon_tune() (
    [ "$#" -eq 7 ] || exit 2
    between "$1" 30 1800 && between "$2" 1 20 && between "$3" 4 128 &&
        between "$4" 30 900 && between "$5" 20 899 && between "$6" 10 898 &&
        [ "$4" -gt "$5" ] && [ "$5" -gt "$6" ] && boolean "$7" || exit 2
    [ "$(first "$DAMON/enabled")" = N ] || { fail '先停止 DAMON，再调整参数。'; exit 1; }
    keys='min_age quota_ms quota_sz wmarks_high wmarks_mid wmarks_low skip_anon'
    old=
    for key in $keys; do
        [ -w "$DAMON/$key" ] || { fail "节点不可写：$key"; exit 1; }
        before=$(first "$DAMON/$key")
        case "$key:$before" in skip_anon:Y|skip_anon:N) ;;
            skip_anon:*) exit 1 ;;
            *) case "$before" in ''|*[!0-9]*) exit 1 ;; esac ;;
        esac
        old="$old $before"
    done
    set -- "$(($1 * 1000000))" "$2" "$(($3 * 1048576))" "$4" "$5" "$6" "$(yn "$7")"
    for key in $keys; do
        if [ "$(first "$DAMON/enabled")" != N ] || ! checked "$DAMON/$key" "$1"; then
            if [ "$(first "$DAMON/enabled")" = N ]; then
                # Values above are validated and contain no shell syntax.
                set -- $old
                for restore in $keys; do
                    checked "$DAMON/$restore" "$1" || fail "未能恢复 $restore，请刷新核对。"
                    shift
                done
            else
                fail '检测到其他工具已启动 DAMON；停止写入，请核对参数。'
            fi
            exit 1
        fi
        shift
    done
    echo 'DAMON 参数已回读；启用后才会生效。'
)

select_policy() {
    policy=
    for candidate in "$SYS"/devices/system/cpu/cpufreq/policy*; do
        [ -d "$candidate" ] || continue
        for cpu in $(first "$candidate/related_cpus"); do
            if [ "$cpu" = "$1" ]; then policy=$candidate; return 0; fi
        done
    done
    return 1
}

command=${1:-}
[ "$#" -gt 0 ] && shift
if [ "$command" = status ] && [ "$#" -eq 0 ]; then snapshot; exit 0; fi
is_target "$(kernel_build_number)" || { fail '运行时调校需要经验证的 Onyx GKI 6.6.163 #5/#6 或 6.6.165 #7/#8。'; exit 1; }
if [ "${ONYX_RESTORING:-0}" != 1 ]; then lock_runtime || exit 1; fi
if [ "$command" = boot ] && [ "$#" -eq 0 ]; then
    drop_hidden_preferences
    apply_defaults
    restore_runtime
    exit $?
fi

case "$command" in
    autostart)
        [ "$#" -eq 1 ] && boolean "$1" || exit 2
        save_runtime "$@" || exit 1 ;;
    async|headroom|kcompressd|nodecache|thp|damon)
        [ "$#" -eq 1 ] || exit 2
        case "$command" in
            async) boolean "$1" && checked "$PUB/async_reclaim" "$1" || exit 1 ;;
            headroom) uint "$1" 50 && checked "$PUB/headroom_bp" "$1" || exit 1 ;;
            kcompressd) boolean "$1" && checked "$SYS/module/page_io/parameters/onyx_kcompressd" "$(yn "$1")" || exit 1 ;;
            nodecache) boolean "$1" && checked "$SYS/module/f2fs/parameters/onyx_node_cache" "$(yn "$1")" || exit 1 ;;
            damon) boolean "$1" && checked "$DAMON/enabled" "$(yn "$1")" || exit 1 ;;
            thp)
                case "$1" in always|madvise|never) ;; *) exit 2 ;; esac
                write_node "$THP" "$1" && [ "$(thp_mode)" = "$1" ] || { fail 'THP 回读不一致。'; exit 1; } ;;
        esac
        save_runtime "$@" || exit 1 ;;
    damon-tune) damon_tune "$@" && save_runtime "$@" || exit 1 ;;
    f2fs-stat|f2fs-period)
        [ "$#" -eq 2 ] || exit 2
        case "$1" in ''|*[!a-zA-Z0-9_.:-]*|.|..) exit 2 ;; esac
        if [ "$command" = f2fs-stat ]; then
            boolean "$2" && checked "$SYS/fs/f2fs/$1/iostat_enable" "$2" || exit 1
            echo 'F2FS 统计状态已回读。关闭会清零该分区统计。'
        else
            between "$2" 1000 60000 && checked "$SYS/fs/f2fs/$1/iostat_period_ms" "$2" || exit 1
            echo 'F2FS 统计周期已回读。'
        fi
        save_runtime "$@" || exit 1 ;;
    clear)
        [ "$#" -eq 0 ] || exit 2
        write_node "$PUB/freq_floor" 0 || exit 1
        [ ! -e "$PUB/render_hint" ] || write_node "$PUB/render_hint" 0 || exit 1
        echo '已撤销共享的短时频率与渲染提示。' ;;
    freq)
        [ "$#" -eq 3 ] && uint "$1" 4095 && between "$2" 1 10000000 && between "$3" 1 250 || exit 2
        select_policy "$1" || { fail '该 CPU 没有可观测的调频策略。'; exit 1; }
        min=$(first "$policy/scaling_min_freq"); max=$(first "$policy/scaling_max_freq")
        uint "$min" 10000000 && uint "$max" 10000000 && [ "$2" -ge "$min" ] &&
            [ "$2" -le "$max" ] || { fail '请求超出该策略当前频率范围。'; exit 1; }
        if [ -e "$SYS/devices/system/cpu/cpu$1/online" ] &&
            [ "$(first "$SYS/devices/system/cpu/cpu$1/online")" != 1 ]; then
            fail '请选择在线 CPU。'; exit 1
        fi
        write_node "$PUB/freq_floor" "$1 $2 $3" || exit 1
        echo "频率下限请求已提交，最长保持 $3 ms；不是实际运行频率。" ;;
    render)
        [ "$#" -eq 3 ] && uint "$1" 2147483647 && [ "$1" != 0 ] && between "$2" 1 1000000 &&
            between "$3" 2000 100000 || exit 2
        [ -d "$PROC/$1" ] || { fail '找不到这个线程，重新获取实际 TID。'; exit 1; }
        write_node "$PUB/render_hint" "$1 $2 $3" || exit 1
        echo '已提交一帧实际样本。提示很快到期；持续运行需要渲染端上报。' ;;
    repack|zram-idle)
        [ "$#" -ge 1 ] && uint "$1" 31 || exit 2
        zdir=$SYS/block/zram$1
        bytes=$(first "$zdir/disksize")
        case "$bytes" in ''|0|*[!0-9]*) fail 'ZRAM 未初始化。'; exit 1 ;; esac
        [ -e "$zdir/onyx_repack" ] || { fail '此设备没有公开重压缩接口。'; exit 1; }
        if [ "$command" = zram-idle ]; then
            # Both supported builds lack access-time tracking.
            [ "$#" -eq 2 ] && [ "$2" = all-confirmed ] || exit 2
            write_node "$zdir/idle" all || exit 1
            echo '已标记现有可标记槽位。标记不等于压缩，需要另行提交一批重压缩。'
        else
            [ "$#" -eq 3 ] && uint "$2" 4294963199 && between "$3" 1 4096 || exit 2
            # Both supported builds use 4 KiB pages.
            awk -v bytes="$bytes" -v s="$2" -v n="$3" 'BEGIN{exit !((s+n)*4096 <= bytes)}' ||
                { fail '请求超出 ZRAM 已分配槽位。'; exit 1; }
            write_node "$zdir/onyx_repack" "$2 $3" || exit 1
            echo '已执行这一批；只尝试符合条件的 idle 槽，大小差值也会受并发交换影响。'
        fi ;;
    *) exit 2 ;;
esac

